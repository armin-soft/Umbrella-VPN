import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/app_config.dart';
import '../core/malicious_link_guard.dart';
import '../core/utils.dart';
import '../models/models.dart';
import '../platform/native.dart';
import '../platform/services.dart';
import '../vpn/clash_api.dart';
import 'auth_controller.dart';
import 'security_allowlist.dart';

class SecurityScannerController extends ChangeNotifier {
  SecurityScannerController({
    required NativeBridge native,
    AuthController? auth,
    this.isVpnActive,
    this.autoDeleteMaliciousDownloads = true,
    SecurityAllowlist? allowlist,
  })  : _native = native,
        _auth = auth,
        _allowlist = allowlist ?? SecurityAllowlist() {
    _allowlist.addListener(_syncAllowlistToNative);
    unawaited(_allowlist.ready.then((_) => _syncAllowlistToNative()));
  }

  void _syncAllowlistToNative() {
    final String entriesJson = jsonEncode(
      _allowlist.entries
          .map((SecurityAllowlistEntry e) => <String, String>{
                'path': e.path,
                'sha256': e.sha256,
              })
          .toList(),
    );
    unawaited(NativeBridge.syncSecurityAllowlist(_native, entriesJson));
  }

  final NativeBridge _native;
  final AuthController? _auth;

  final SecurityAllowlist _allowlist;

  SecurityAllowlist get allowlist => _allowlist;

  final bool autoDeleteMaliciousDownloads;

  bool Function()? isVpnActive;

  void Function(List<SecurityThreat> threats)? onThreatBlockedWhileConnected;

  void Function(NeutralizedSecurityEvent event)? onThreatNeutralized;

  static const Duration scanInterval = Duration(seconds: 45);
  static const Duration batteryScanInterval = Duration(seconds: 180);
  static const Duration _linkCooldown = Duration(seconds: 60);

  Timer? _timer;
  Timer? _watchDebounce;
  StreamSubscription<AndroidServiceEvent>? _nativeWatcherSub;
  final List<StreamSubscription<FileSystemEvent>> _dirWatchers =
      <StreamSubscription<FileSystemEvent>>[];
  Future<SecurityScanResult>? _inflightScan;
  SecurityScanResult _lastResult = const SecurityScanResult();
  bool _scanning = false;
  bool _remediating = false;
  bool _batterySaving = false;
  bool _monitoringActive = false;
  String _lastMessage = '';
  DateTime? _lastScannedAt;

  final List<NeutralizedSecurityEvent> _neutralizedEvents =
      <NeutralizedSecurityEvent>[];
  final List<NeutralizedSecurityEvent> _pendingNeutralizedForTelegram =
      <NeutralizedSecurityEvent>[];
  final Map<String, DateTime> _recentBlockedLinks = <String, DateTime>{};

  Set<String> _reportedActiveKeys = <String>{};
  bool _hasCompletedInitialScan = false;
  bool _initialStateSynced = false;

  Map<String, dynamic> buildSecurityStatePayload() {
    final int scannedAt = _lastResult.scannedAtMs > 0
        ? _lastResult.scannedAtMs
        : (_lastScannedAt?.millisecondsSinceEpoch ?? 0);
    return <String, dynamic>{
      'security_status': degraded
          ? 'degraded'
          : (_lastResult.hasThreats ? 'warning' : 'safe'),
      if (scannedAt > 0) 'scanned_at_ms': scannedAt,
      'scanned_files': _lastResult.scannedFiles,
      'scanned_apps': _lastResult.scannedApps,
      'scanned_processes': _lastResult.scannedProcesses,
    };
  }

  bool get alwaysActive => true;
  bool get scanning => _scanning;
  bool get remediating => _remediating;
  SecurityScanResult get lastResult => _lastResult;
  List<SecurityThreat> get threats => _lastResult.threats;
  List<NeutralizedSecurityEvent> get neutralizedEvents =>
      List<NeutralizedSecurityEvent>.unmodifiable(_neutralizedEvents);
  bool get hasThreats => _lastResult.hasThreats;

  List<SecurityThreat> get blockingThreats => _lastResult.threats
      .where((SecurityThreat t) => !t.isConflictingVpn)
      .toList(growable: false);
  bool get hasBlockingThreats => blockingThreats.isNotEmpty;
  bool get onlyConflictingVpns =>
      hasThreats && !hasBlockingThreats;

  bool get degraded => !_native.available;
  bool get isClean => !degraded && !_lastResult.hasThreats;
  bool get hasCompletedInitialScan => _hasCompletedInitialScan;
  DateTime? get lastScannedAt => _lastScannedAt;
  String get lastMessage => _lastMessage;

  String get shortBadgeLabel {
    if (degraded) {
      return 'سپر امنیتی در دسترس نیست';
    }
    if (_scanning && !_hasCompletedInitialScan) {
      return 'در حال پایش امنیتی';
    }
    if (hasBlockingThreats) {
      return 'هشدار امنیتی (${Fa.num(blockingThreats.length)})';
    }
    if (onlyConflictingVpns) {
      return 'فیلترشکن دیگری شناسایی شد';
    }
    return 'دستگاه ایمن است';
  }

  void startMonitoring({bool watchDownloadFolders = true}) {
    if (_monitoringActive) return;
    _monitoringActive = true;
    unawaited(scanNow(silent: true));
    _restartScanTimer();
    if (watchDownloadFolders) {
      _attachDownloadWatchers();
    }
  }

  void setBatterySaving(bool value) {
    if (_batterySaving == value) return;
    _batterySaving = value;
    if (_monitoringActive) {
      _restartScanTimer();
    }
  }

  void _restartScanTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(
      _batterySaving ? batteryScanInterval : scanInterval,
      (_) {
        unawaited(scanNow(silent: true));
      },
    );
  }

  bool _nativeWatcherStarted = false;

  void _attachDownloadWatchers() {
    if (_native.available && _nativeWatcherSub == null) {
      try {
        _nativeWatcherStarted = true;
        unawaited(_native.startSecurityFileWatcher().catchError((_) => false));
        _nativeWatcherSub = _native.serviceEvents().listen(
          (AndroidServiceEvent event) {
            if (event.type != 'security_file') return;
            if (event.path.startsWith('storage_access:true') ||
                event.path == 'all_files_access' ||
                event.path == 'legacy_storage_access') {
              _refreshDirWatchers();
            }
            _watchDebounce?.cancel();
            _watchDebounce = Timer(const Duration(milliseconds: 650), () {
              unawaited(scanNow(silent: true));
            });
          },
          onError: (_) {},
        );
      } catch (_) {
        _nativeWatcherStarted = false;
      }
    }
    _attachDirWatchers();
  }

  void _refreshDirWatchers() {
    for (final StreamSubscription<FileSystemEvent> s in _dirWatchers) {
      unawaited(s.cancel());
    }
    _dirWatchers.clear();
    _attachDirWatchers();
  }

  void _attachDirWatchers() {
    if (_dirWatchers.isNotEmpty) return;
    const List<String> candidates = <String>[
      '/storage/emulated/0/Download',
      '/storage/emulated/0/Download/Telegram',
      '/storage/emulated/0/Telegram/Telegram Images',
      '/storage/emulated/0/Telegram/Telegram Documents',
      '/storage/emulated/0/Pictures',
      '/storage/emulated/0/Movies',
      '/storage/emulated/0/Music',
      '/storage/emulated/0/Documents',
    ];
    for (final String path in candidates) {
      try {
        final Directory dir = Directory(path);
        if (!dir.existsSync()) continue;
        final StreamSubscription<FileSystemEvent> sub = dir
            .watch(events: FileSystemEvent.create | FileSystemEvent.modify)
            .listen(
          (FileSystemEvent event) {
            final String lower = event.path.toLowerCase();
            if (lower.endsWith('.tmp') ||
                lower.endsWith('.crdownload') ||
                lower.endsWith('.part')) {
              return;
            }
            _watchDebounce?.cancel();
            _watchDebounce = Timer(const Duration(milliseconds: 500), () {
              unawaited(scanNow(silent: true));
            });
          },
          onError: (_) {},
        );
        _dirWatchers.add(sub);
      } catch (_) {}
    }
  }

  void stopMonitoring() {
    _monitoringActive = false;
    _timer?.cancel();
    _timer = null;
    _watchDebounce?.cancel();
    _watchDebounce = null;
    final StreamSubscription<AndroidServiceEvent>? sub = _nativeWatcherSub;
    _nativeWatcherSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (_nativeWatcherStarted && _native.available) {
      _nativeWatcherStarted = false;
      try {
        unawaited(_native.stopSecurityFileWatcher().catchError((_) => false));
      } catch (_) {}
    }
    for (final StreamSubscription<FileSystemEvent> s in _dirWatchers) {
      unawaited(s.cancel());
    }
    _dirWatchers.clear();
  }

  Future<bool> requestStorageScanAccess() async {
    final bool opened = await _native.requestStorageScanAccess();
    if (opened) {
      unawaited(scanNow(silent: false));
    }
    return opened;
  }

  Future<SecurityScanResult> scanNow({bool silent = false}) {
    final Future<SecurityScanResult>? running = _inflightScan;
    if (running != null) {
      return running;
    }
    final Future<SecurityScanResult> task = _performScan(silent: silent);
    _inflightScan = task;
    task.whenComplete(() {
      if (identical(_inflightScan, task)) {
        _inflightScan = null;
      }
    });
    return task;
  }

  Future<void> _absorbPendingBackgroundEvents() async {
    final List<Map<String, dynamic>> bgEvents =
        await NativeBridge.consumePendingBackgroundSecurityEvents(_native);
    if (bgEvents.isEmpty) return;
    for (final Map<String, dynamic> raw in bgEvents) {
      final String key = JsonX.text(raw['key']);
      final String name = JsonX.text(raw['name']);
      if (key.isEmpty || name.isEmpty) continue;
      final bool alreadyRecorded = _neutralizedEvents.any(
        (NeutralizedSecurityEvent e) =>
            e.key == key &&
            (e.timestampMs - JsonX.integer(raw['timestampMs'])).abs() < 5000,
      );
      if (alreadyRecorded) continue;
      final bool syncedByBg = JsonX.boolean(raw['synced']);
      final NeutralizedSecurityEvent event = NeutralizedSecurityEvent(
        key: key,
        name: name,
        category: JsonX.text(raw['category'], 'malicious_download'),
        severity: JsonX.text(raw['severity'], 'critical'),
        target: JsonX.text(raw['target']),
        detail: JsonX.text(raw['detail']),
        action: JsonX.text(raw['action'], 'deleted'),
        timestampMs: JsonX.integer(
          raw['timestampMs'],
          DateTime.now().millisecondsSinceEpoch,
        ),
      );
      _recordNeutralizedEvent(event, queueTelegram: !syncedByBg);
      AppLogger.instance.add(
        'سپر پس زمینه آمبرلا تهدید را خنثی کرد: $name',
        level: 'warning',
      );
    }
  }

  Future<SecurityScanResult> _performScan({required bool silent}) async {
    _scanning = true;
    if (!silent) {
      notifyListeners();
    }
    try {
      await _absorbPendingBackgroundEvents();
      final SecurityScanResult rawResult = await _native.scanDeviceSecurity();
      return await _evaluateScanResult(rawResult, updateLastResult: true);
    } catch (error) {
      _hasCompletedInitialScan = true;
      _lastScannedAt ??= DateTime.now();
      AppLogger.instance.add('خطا در پایش امنیتی: $error', level: 'warning');
      return _lastResult;
    } finally {
      _scanning = false;
      notifyListeners();
    }
  }

  Future<SecurityScanResult> _evaluateScanResult(
    SecurityScanResult rawResult, {
    required bool updateLastResult,
  }) async {
    await _allowlist.ready;
    rawResult = rawResult.copyWith(
      threats: rawResult.threats
          .where((SecurityThreat t) => !_allowlist.allows(t))
          .toList(growable: false),
    );
    final List<SecurityThreat> remaining = <SecurityThreat>[];
    final List<NeutralizedSecurityEvent> newlyDeleted =
        <NeutralizedSecurityEvent>[];

    for (final SecurityThreat threat in rawResult.threats) {
      if (autoDeleteMaliciousDownloads && threat.isAutoRemediableFile) {
        final RemediationResult outcome =
            await _native.remediateSecurityThreat(threat);
        if (outcome.ok) {
          final NeutralizedSecurityEvent event = NeutralizedSecurityEvent(
            key: threat.key,
            name: threat.name,
            category: threat.category == 'malicious_link'
                ? 'malicious_link'
                : 'malicious_download',
            severity: threat.severity,
            target: threat.target.isNotEmpty ? threat.target : threat.path,
            detail: threat.detail.isNotEmpty
                ? threat.detail
                : 'فایل دانلود شده حاوی بدافزار شناسایی و به صورت خودکار حذف شد.',
            action: 'deleted',
            timestampMs: DateTime.now().millisecondsSinceEpoch,
          );
          newlyDeleted.add(event);
          _recordNeutralizedEvent(event, queueTelegram: true);
          AppLogger.instance.add(
            'سپر امنیتی آمبرلا فایل آلوده را خودکار حذف کرد: ${threat.name}',
            level: 'warning',
          );
          continue;
        }
      }
      remaining.add(threat);
    }

    final SecurityScanResult effective = rawResult.copyWith(
      clean: remaining.isEmpty,
      threats: remaining,
    );

    if (updateLastResult || effective.hasThreats || !_hasCompletedInitialScan) {
      final bool gainedStorageAccess =
          !_lastResult.storageAccessGranted && effective.storageAccessGranted;
      final Set<String> prevKeys =
          _lastResult.threats.map((SecurityThreat t) => t.key).toSet();
      final Set<String> nextKeys =
          effective.threats.map((SecurityThreat t) => t.key).toSet();

      _lastResult = effective;
      _hasCompletedInitialScan = true;
      _lastScannedAt = DateTime.now();

      if (gainedStorageAccess && _monitoringActive) {
        _refreshDirWatchers();
      }

      final bool changed =
          prevKeys.length != nextKeys.length || !prevKeys.containsAll(nextKeys);
      if (changed && effective.hasThreats) {
        final String summary =
            effective.threats.map((SecurityThreat t) => t.name).join('، ');
        AppLogger.instance.add(
          'سپر امنیتی آمبرلا تهدید شناسایی کرد: $summary',
          level: 'warning',
        );
      }

      final List<SecurityThreat> blockingNow = effective.threats
          .where((SecurityThreat t) => !t.isConflictingVpn)
          .toList(growable: false);
      if (blockingNow.isNotEmpty && (isVpnActive?.call() ?? false)) {
        onThreatBlockedWhileConnected?.call(blockingNow);
      }
    }

    if (newlyDeleted.isNotEmpty) {
      _lastMessage = newlyDeleted.length == 1
          ? 'فایل بدافزار «${newlyDeleted.first.name}» شناسایی و به صورت خودکار حذف شد.'
          : '${Fa.num(newlyDeleted.length)} فایل آلوده شناسایی و خودکار حذف شدند.';
    }

    if (updateLastResult || effective.hasThreats || newlyDeleted.isNotEmpty) {
      await _syncServerAlertsIfNeeded(effective);
    }
    return effective;
  }

  void _recordNeutralizedEvent(
    NeutralizedSecurityEvent event, {
    required bool queueTelegram,
  }) {
    _neutralizedEvents.insert(0, event);
    if (_neutralizedEvents.length > 24) {
      _neutralizedEvents.removeRange(24, _neutralizedEvents.length);
    }
    if (queueTelegram) {
      _pendingNeutralizedForTelegram.add(event);
    }
    onThreatNeutralized?.call(event);
  }

  Future<int> inspectLiveConnections(
    List<CoreActivitySample> samples, {
    Future<bool> Function(String id)? closeConnection,
  }) async {
    int blockedCount = 0;
    bool addedNotice = false;
    final DateTime now = DateTime.now();

    for (final CoreActivitySample sample in samples) {
      final String host = sample.host.trim();
      if (host.isEmpty) continue;
      final MaliciousLinkMatch? hit = MaliciousLinkGuard.inspectHost(host);
      if (hit == null) continue;

      blockedCount++;
      if (sample.id.isNotEmpty) {
        try {
          final Future<bool> Function(String id) closer =
              closeConnection ?? ClashApi.closeConnection;
          await closer(sample.id);
        } catch (_) {}
      }

      final DateTime? last = _recentBlockedLinks[hit.key];
      if (last != null && now.difference(last) < _linkCooldown) {
        continue;
      }
      _recentBlockedLinks[hit.key] = now;
      final String friendlyProc = sample.process.isNotEmpty
          ? ClashApi.friendlyProcessName(sample.process)
          : '';
      final String procNote =
          friendlyProc.isNotEmpty ? ' (برنامه: $friendlyProc)' : '';
      final NeutralizedSecurityEvent event = NeutralizedSecurityEvent(
        key: hit.key,
        name: hit.title,
        category: 'malicious_link',
        severity: hit.severity,
        target: hit.target,
        detail: '${hit.detail}$procNote',
        action: 'blocked_connection',
        timestampMs: now.millisecondsSinceEpoch,
      );
      _lastMessage = 'ارتباط با لینک یا دامنه تروجانی ${hit.host} مسدود شد.';
      AppLogger.instance.add(
        'سپر امنیتی لینک تروجانی را مسدود کرد: ${hit.host}$procNote',
        level: 'warning',
      );
      _recordNeutralizedEvent(event, queueTelegram: true);
      addedNotice = true;
    }

    if (addedNotice) {
      notifyListeners();
      await _syncServerAlertsIfNeeded(_lastResult);
    }
    return blockedCount;
  }

  Future<MaliciousLinkMatch?> handleObservedMaliciousHost(
    String rawHost, {
    String process = '',
  }) async {
    final MaliciousLinkMatch? hit = MaliciousLinkGuard.inspectHost(rawHost);
    if (hit == null) {
      return null;
    }

    final DateTime now = DateTime.now();
    final DateTime? last = _recentBlockedLinks[hit.key];
    if (last != null && now.difference(last) < const Duration(seconds: 90)) {
      return hit;
    }
    _recentBlockedLinks[hit.key] = now;
    final String friendlyProc =
        process.isNotEmpty ? ClashApi.friendlyProcessName(process) : '';
    final String procNote =
        friendlyProc.isNotEmpty ? ' (برنامه: $friendlyProc)' : '';
    final NeutralizedSecurityEvent event = NeutralizedSecurityEvent(
      key: hit.key,
      name: hit.title,
      category: 'malicious_link',
      severity: hit.severity,
      target: hit.target,
      detail: '${hit.detail}$procNote',
      action: 'blocked_connection',
      timestampMs: now.millisecondsSinceEpoch,
    );
    _lastMessage = 'ارتباط با لینک یا دامنه تروجانی ${hit.host} مسدود شد.';
    AppLogger.instance.add(
      'سپر امنیتی لینک تروجانی را به صورت خودکار مسدود کرد: ${hit.host}$procNote',
      level: 'warning',
    );
    _recordNeutralizedEvent(event, queueTelegram: true);
    notifyListeners();
    await _syncServerAlertsIfNeeded(_lastResult);
    return hit;
  }

  Future<void> recordBlockedExternalUrl(MaliciousLinkMatch hit) async {
    final DateTime now = DateTime.now();
    final DateTime? last = _recentBlockedLinks[hit.key];
    if (last != null && now.difference(last) < _linkCooldown) {
      return;
    }
    _recentBlockedLinks[hit.key] = now;
    final NeutralizedSecurityEvent event = NeutralizedSecurityEvent(
      key: hit.key,
      name: hit.title,
      category: 'malicious_link',
      severity: hit.severity,
      target: hit.target,
      detail: hit.detail,
      action: 'blocked_url',
      timestampMs: now.millisecondsSinceEpoch,
    );
    _lastMessage = hit.title;
    _recordNeutralizedEvent(event, queueTelegram: true);
    notifyListeners();
    await _syncServerAlertsIfNeeded(_lastResult);
  }

  Future<SecurityScanResult> ensureCleanBeforeConnect() async {
    if (_native.runtimeType == NativeBridge && !_lastResult.hasThreats) {
      SecurityScanResult? quick;
      try {
        quick = await NativeBridge.quickScanDeviceSecurity(_native).timeout(
          const Duration(milliseconds: 600),
          onTimeout: () => null,
        );
      } catch (_) {
        quick = null;
      }
      if (quick == null) {
        return _lastResult;
      }
      final int prevNeutralizedCount = _neutralizedEvents.length;
      final SecurityScanResult evaluated =
          await _evaluateScanResult(quick, updateLastResult: false);
      if (evaluated.threats
          .any((SecurityThreat t) => !t.isConflictingVpn)) {
        _lastMessage =
            'پیش از برقراری اتصال باید برنامه ها یا تهدیدهای مسدود شده حذف شوند.';
        notifyListeners();
      } else if (_neutralizedEvents.length != prevNeutralizedCount) {
        notifyListeners();
      }
      return evaluated;
    }
    final SecurityScanResult result = await scanNow(silent: false);
    if (result.threats.any((SecurityThreat t) => !t.isConflictingVpn)) {
      _lastMessage =
          'پیش از برقراری اتصال باید برنامه ها یا تهدیدهای مسدود شده حذف شوند.';
      notifyListeners();
    }
    return result;
  }

  Future<RemediationResult> remediateThreat(SecurityThreat threat) async {
    if (_remediating) {
      return const RemediationResult(
        ok: false,
        stillPresent: true,
        message: 'عملیات پاکسازی قبلی در حال انجام است.',
      );
    }
    _remediating = true;
    _lastMessage = 'در حال اقدام برای پاکسازی ${threat.name}...';
    notifyListeners();
    try {
      final RemediationResult outcome =
          await _native.remediateSecurityThreat(threat);
      _lastMessage = outcome.message;
      AppLogger.instance.add(
        'نتیجه اقدام امنیتی (${threat.name}): ${outcome.message}',
        level: outcome.ok ? 'info' : 'warning',
      );
      if (outcome.ok && threat.remediationKind == 'file') {
        _recordNeutralizedEvent(
          NeutralizedSecurityEvent(
            key: threat.key,
            name: threat.name,
            category: threat.category == 'malicious_link'
                ? 'malicious_link'
                : 'malicious_download',
            severity: threat.severity,
            target: threat.target.isNotEmpty ? threat.target : threat.path,
            detail: threat.detail,
            action: 'deleted',
            timestampMs: DateTime.now().millisecondsSinceEpoch,
          ),
          queueTelegram: true,
        );
      }
      await scanNow(silent: true);
      return outcome;
    } finally {
      _remediating = false;
      notifyListeners();
    }
  }

  Future<SecurityScanResult> remediateAll() async {
    if (_remediating || threats.isEmpty) {
      return _lastResult;
    }
    _remediating = true;
    _lastMessage = 'در حال توقف و پاکسازی موارد شناسایی شده...';
    notifyListeners();
    try {
      final List<SecurityThreat> copy = List<SecurityThreat>.from(threats);
      for (final SecurityThreat threat in copy) {
        await _native.remediateSecurityThreat(threat);
      }
      final SecurityScanResult after = await scanNow(silent: true);
      _lastMessage = after.clean
          ? 'تمام تهدیدها و برنامه های ناسازگار با موفقیت برطرف شدند.'
          : 'درخواست حذف یا قطع برای تایید سیستم عامل نمایش داده شد؛ پس از تایید، سپر امنیتی خودکار سبز می شود.';
      return after;
    } finally {
      _remediating = false;
      notifyListeners();
    }
  }

  Future<void> _syncServerAlertsIfNeeded(SecurityScanResult result) async {
    final AuthController? auth = _auth;
    if (auth == null || !auth.signedIn) return;
    final SessionData? session = auth.session;
    if (session == null || session.token.isEmpty) return;

    final Set<String> currentKeys =
        result.threats.map((SecurityThreat t) => t.key).toSet();
    final List<String> resolved = _reportedActiveKeys
        .where((String k) => !currentKeys.contains(k))
        .toList();

    final bool hasNew =
        currentKeys.any((String k) => !_reportedActiveKeys.contains(k));
    final List<NeutralizedSecurityEvent> pendingBatch =
        List<NeutralizedSecurityEvent>.from(_pendingNeutralizedForTelegram);
    final bool needInitialSync = !_initialStateSynced && _hasCompletedInitialScan;
    if (!hasNew && resolved.isEmpty && pendingBatch.isEmpty && !needInitialSync) {
      return;
    }

    final Map<String, dynamic> state = buildSecurityStatePayload();
    try {
      await auth.gateway.reportSecurityAlert(
        token: session.token,
        deviceId: auth.deviceId,
        platform: Platform.isAndroid ? 'Android' : 'Windows',
        appVersion: AppConfig.version,
        threats: result.threats,
        neutralized: pendingBatch,
        resolvedKeys: resolved,
        syncAll: true,
        securityStatus: state['security_status'] as String?,
        scannedAtMs: state['scanned_at_ms'] as int?,
        scannedFiles: state['scanned_files'] as int?,
        scannedApps: state['scanned_apps'] as int?,
        scannedProcesses: state['scanned_processes'] as int?,
      );
      _reportedActiveKeys = currentKeys;
      _initialStateSynced = true;
      for (final NeutralizedSecurityEvent sent in pendingBatch) {
        _pendingNeutralizedForTelegram.remove(sent);
      }
    } catch (_) {
    }
  }

  void resetReportedCache() {
    _reportedActiveKeys = <String>{};
    _initialStateSynced = false;
  }

  @override
  void dispose() {
    _allowlist.removeListener(_syncAllowlistToNative);
    stopMonitoring();
    super.dispose();
  }
}
