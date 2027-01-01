import 'direct_profile.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_config.dart';
import '../core/core_display.dart';
import '../core/malicious_link_guard.dart';
import '../core/safe_url_launcher.dart';
import '../core/storage.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../core/network_redaction.dart';
import '../data/emergency_feeds.dart';
import '../models/models.dart';
import '../platform/native.dart';
import '../platform/services.dart';
import 'anti_shutdown.dart';
import 'balancer.dart';
import 'connection_profiles.dart';
import 'clash_api.dart';
import 'content_block_server.dart';
import 'core_runtime.dart';
import 'https_ad_filter_proxy.dart';
import 'local_ca.dart';
import 'startup_verification.dart';
import 'cli_session.dart';
import 'cores.dart';
import 'umbrella_core.dart';
import 'connect_diagnostics.dart';
import 'core_ping.dart';
import 'link_preparation.dart';
import 'ping.dart';
import 'tunnel_probe.dart';
import 'verified_probe.dart';
import 'windows_crash.dart';

double trafficBytesPerSecond(int delta, Duration elapsed) {
  if (delta <= 0 || elapsed.inMicroseconds <= 0) return 0;
  return delta * Duration.microsecondsPerSecond / elapsed.inMicroseconds;
}

enum VpnStatus {
  disconnected,
  preparing,
  connecting,
  connected,
  switching,
  reconnecting,
  disconnecting,
  failed,
}

extension VpnStatusX on VpnStatus {
  String get label {
    switch (this) {
      case VpnStatus.disconnected:
        return 'قطع';
      case VpnStatus.preparing:
        return 'آماده سازی';
      case VpnStatus.connecting:
        return 'در حال اتصال';
      case VpnStatus.connected:
        return 'متصل';
      case VpnStatus.switching:
        return 'تغییر سرور';
      case VpnStatus.reconnecting:
        return 'اتصال دوباره';
      case VpnStatus.disconnecting:
        return 'در حال قطع';
      case VpnStatus.failed:
        return 'خطا در اتصال';
    }
  }

  String get image => BrandAssets.forOccasion(
    _baseImage,
    OccasionService.instance.today.value?.id,
  );

  String get _baseImage {
    switch (this) {
      case VpnStatus.connected:
        return BrandAssets.connected;
      case VpnStatus.preparing:
      case VpnStatus.connecting:
        return BrandAssets.connecting;
      case VpnStatus.switching:
        return BrandAssets.switching;
      case VpnStatus.reconnecting:
        return BrandAssets.reconnecting;
      case VpnStatus.disconnecting:
        return BrandAssets.paused;
      case VpnStatus.failed:
        return BrandAssets.failed;
      case VpnStatus.disconnected:
        return BrandAssets.disconnected;
    }
  }

  bool get busy =>
      this == VpnStatus.preparing ||
      this == VpnStatus.connecting ||
      this == VpnStatus.switching ||
      this == VpnStatus.reconnecting ||
      this == VpnStatus.disconnecting;

  bool get active => this == VpnStatus.connected || busy;
}

class ConnectOutcome {
  const ConnectOutcome({
    required this.ok,
    required this.message,
    this.needsElevation = false,
    this.needsCores = false,
    this.needsRenewal = false,
    this.needsSecurityCleanup = false,
    this.cancelled = false,
  });

  final bool ok;
  final String message;
  final bool needsElevation;
  final bool needsCores;

  final bool needsRenewal;

  final bool needsSecurityCleanup;

  final bool cancelled;
}

class _AttemptResult {
  const _AttemptResult({
    required this.message,
    this.ok = false,
    this.needsCores = false,
    this.cancelled = false,
    this.unusable = false,
  });

  final String message;
  final bool ok;
  final bool needsCores;
  final bool cancelled;

  final bool unusable;
}

class CoreLaunch {
  const CoreLaunch({
    required this.exe,
    required this.args,
    required this.workDir,
    required this.name,
  });

  final String exe;

  final List<String> args;
  final String workDir;
  final String name;

  String get binaryName => exe.split(Platform.pathSeparator).last;
}

class LaunchPlan {
  const LaunchPlan({
    required this.cores,
    required this.linksPath,
    required this.runDir,
    required this.readinessPort,
    required this.primaryBinary,
    required this.tunnelHint,
    required this.chained,
    this.warning = '',
    this.proxyPort = 0,
    this.tun = true,
    this.systemProxy = false,
  });

  final List<CoreLaunch> cores;

  final String linksPath;

  final String runDir;

  final int readinessPort;
  final String primaryBinary;
  final String tunnelHint;
  final bool chained;
  final String warning;

  final int proxyPort;

  final bool tun;

  final bool systemProxy;
}

enum HttpsFilterState {
  off,
  adsCategoryOff,
  caUntrusted,
  running,
  startFailed;

  String get labelFa => switch (this) {
    HttpsFilterState.off => 'فیلتر عمیق خاموش است',
    HttpsFilterState.adsCategoryOff => 'دسته «تبلیغات و ردیاب ها» در کنترل محتوا خاموش است؛ فیلتر عمیق بدون آن اجرا نمی شود',
    HttpsFilterState.caUntrusted =>
      'گواهی محلی نصب/تایید نشده است؛ فیلتر عمیق در حالت ایمن متوقف است',
    HttpsFilterState.running => 'فیلتر عمیق در حال اجرا است',
    HttpsFilterState.startFailed => 'راه اندازی فیلتر عمیق ناموفق بود',
  };
}

class VpnController extends ChangeNotifier {
  VpnController({
    required NativeBridge native,
    required IpService ipService,
    required SoundService sound,
    required TrayService tray,
    required CoreProvisioner provisioner,
    required AppSettings settings,
    this.onSettingsChanged,
    this.onRequireElevation,
    this.onElevationRelaunched,
    this.onRequireCores,
    this.accessGuard,
    this.securityGuard,
    this.canAutoConnect,
  }) : _native = native,
       _ip = ipService,
       _sound = sound,
       _tray = tray,
       _provisioner = provisioner,
       _settings = settings,
       _ping = PingService(native),
       _corePing = CorePinger(provisioner);

  final NativeBridge _native;
  final IpService _ip;
  final SoundService _sound;
  final TrayService _tray;
  final CoreProvisioner _provisioner;
  final PingService _ping;
  final CorePinger _corePing;
  final NodeBalancer _balancer = NodeBalancer(
    onRoundRobinCursorChanged: (int cursor) {
      if (LocalStore.instance.isReady) {
        unawaited(
          LocalStore.instance.writeInt(StoreKeys.roundRobinCursor, cursor),
        );
      }
    },
  );
  bool _balancerCursorRestored = false;

  String get _deviceSeed {
    if (_device.machineId.isNotEmpty) return _device.machineId;
    final LocalStore store = LocalStore.instance;
    if (store.isReady) {
      final String? saved = store.read(StoreKeys.hashSeed);
      if (saved != null && saved.isNotEmpty) return saved;
      final String seed =
          'umbrella-${_device.hostname}-${DateTime.now().microsecondsSinceEpoch}';
      unawaited(store.write(StoreKeys.hashSeed, seed));
      return seed;
    }
    return _device.hostname.isNotEmpty ? _device.hostname : 'umbrella-device';
  }

  void _restoreBalancerCursor() {
    if (_balancerCursorRestored || !LocalStore.instance.isReady) return;
    _balancerCursorRestored = true;
    _balancer.restoreRoundRobinCursor(
      LocalStore.instance.readInt(StoreKeys.roundRobinCursor),
    );
  }

  final AppLogger _log = AppLogger.instance;

  final ValueChanged<AppSettings>? onSettingsChanged;
  Future<void> Function(Map<String, dynamic> report)?
  onConnectFailureDiagnostic;
  final VoidCallback? onRequireElevation;
  final VoidCallback? onElevationRelaunched;
  VoidCallback? onTunnelConnected;
  Future<void> Function(List<CoreActivitySample> samples)?
  onNetworkConnectionsObserved;
  Future<void> Function(String host, String category)? onBlockedMaliciousHost;
  Future<bool> Function(Uri uri, {required String title, required String body})?
  onLaunchBlockedPage;

  final String Function()? accessGuard;

  final Future<String> Function()? securityGuard;

  final bool Function()? canAutoConnect;

  bool get _mayAutoConnectNow =>
      _settings.autoConnect && (canAutoConnect?.call() ?? true);

  final VoidCallback? onRequireCores;

  AppSettings _settings;
  AppSettings get settings => _settings;

  List<VpnNode> _nodes = <VpnNode>[];
  List<VpnNode> get nodes => List<VpnNode>.unmodifiable(_nodes);
  List<VpnNode> _emergencyNodes = <VpnNode>[];
  bool _emergencySession = false;
  List<VpnNode> get emergencyNodes =>
      List<VpnNode>.unmodifiable(_emergencyNodes);
  List<VpnNode> get _sessionNodes =>
      _emergencySession ? _emergencyNodes : _nodes;

  void setEmergencyNodes(List<VpnNode> nodes, {required bool enabled}) {
    final bool allowed = enabled && _settings.emergencyClientEnabled;
    _emergencyNodes = allowed ? List<VpnNode>.of(nodes) : <VpnNode>[];
    if (!enabled &&
        _emergencySession &&
        (_connectInFlight || _status.active || _status.busy)) {
      unawaited(cancel());
    }
    if (!_disposed) notifyListeners();
  }

  VpnStatus _status = VpnStatus.disconnected;
  VpnStatus get status => _status;

  VpnNode? _activeNode;
  VpnNode? get activeNode => _activeNode;

  String _message = 'برای اتصال دکمه را بزنید.';
  String get message => _message;

  TunnelStats _stats = TunnelStats.empty;
  TunnelStats get stats => _stats;
  bool _batterySaving = false;
  bool get batterySaving => _batterySaving;
  bool _appVisible = true;
  bool get appVisible => _appVisible;
  final Stopwatch _statsClock = Stopwatch();
  Duration? _lastStatsSample;
  Duration? _lastTraySpeedUpdate;

  void setBatterySaving(bool value) {
    if (_disposed || _batterySaving == value) return;
    _batterySaving = value;
    if (_statsTimer?.isActive ?? false) _scheduleStatsTimer();
    if (_liveTimer?.isActive ?? false) _scheduleLiveTimer();
    _notify();
  }

  void setAppVisible(bool visible) {
    if (_disposed || _appVisible == visible) return;
    _appVisible = visible;
    if (_statsTimer?.isActive ?? false) _scheduleStatsTimer();
    if (_liveTimer?.isActive ?? false) _scheduleLiveTimer();
    if (visible && _status == VpnStatus.connected) {
      unawaited(_tickStats());
      unawaited(_refreshLivePing());
    }
  }

  GeoInfo _geo = GeoInfo.empty;
  GeoInfo get geo => _geo;

  String _realIp = '';
  String _realCountryCode = '';
  int _sameIpWarnedEpoch = -1;
  String get realIp => _realIp;

  bool get _canCaptureBaselineIp =>
      !_disposed &&
      !_shuttingDown &&
      !_connectInFlight &&
      _status == VpnStatus.disconnected &&
      _exitIp.isEmpty &&
      !_hasTrackedCoreProcesses;

  static bool isUntunneledExitIp({
    required String exitIp,
    required String exitCountryCode,
    required String realIp,
    required String realCountryCode,
    required bool fromCoreMonitor,
  }) {
    final String cleanExit = exitIp.trim();
    if (cleanExit.isEmpty) {
      return false;
    }
    final String exitCc = exitCountryCode.trim().toLowerCase();
    if (exitCc == 'ir') {
      return true;
    }
    if (fromCoreMonitor && exitCc.isNotEmpty) {
      return false;
    }
    final String cleanReal = realIp.trim();
    if (cleanReal.isEmpty || cleanExit != cleanReal) {
      return false;
    }
    final String realCc = realCountryCode.trim().toLowerCase();
    if (exitCc.isNotEmpty && realCc.isNotEmpty && realCc != 'ir') {
      return false;
    }
    return true;
  }

  String _exitIp = '';
  String get exitIp => _exitIp;

  bool _tunnelVerified = false;

  DeviceProfile _device = DeviceProfile.empty;
  DeviceProfile get device => _device;

  DateTime? _connectedAt;

  int _proxyPort = 0;
  final Map<String, Process> _coreProcesses = <String, Process>{};

  bool _lastPlanNeedsCore = false;
  int _livePing = 0;
  DateTime? _livePingAt;

  int? get livePing {
    if (_status != VpnStatus.connected ||
        !PingService.plausible(_livePing) ||
        _livePingAt == null ||
        DateTime.now().difference(_livePingAt!) >
            const Duration(seconds: 120)) {
      return null;
    }
    return _livePing;
  }

  void _setLivePing(int ms) {
    _livePing = PingService.plausible(ms) ? ms : 0;
    _livePingAt = _livePing > 0 ? DateTime.now() : null;
  }

  DualPathPlan? _dualPlan;
  final List<SecurityEvent> _securityEvents = <SecurityEvent>[];

  void recordSecurityEvent(String kind, String detail) {
    _securityEvents.add(
      SecurityEvent(at: DateTime.now(), kind: kind, detail: detail),
    );
    if (_securityEvents.length > 1000) {
      _securityEvents.removeRange(0, _securityEvents.length - 1000);
    }
    _saveSecurityEvents();
  }

  void _saveSecurityEvents() {
    unawaited(
      LocalStore.instance.write(
        'security.events.v1',
        jsonEncode(<Map<String, dynamic>>[
          for (final SecurityEvent event in _securityEvents) event.toJson(),
        ]),
      ),
    );
  }

  void loadSecurityEvents() {
    try {
      final String? rawEvents = LocalStore.instance.read('security.events.v1');
      if (rawEvents != null && rawEvents.isNotEmpty) {
        final Object? decoded = jsonDecode(rawEvents);
        if (decoded is List) {
          for (final Object? item in decoded) {
            if (item is Map) {
              _securityEvents.add(
                SecurityEvent.fromJson(
                  item.map<String, dynamic>(
                    (Object? k, Object? v) =>
                        MapEntry<String, dynamic>('$k', v),
                  ),
                ),
              );
            }
          }
        }
      }
    } on FormatException {}
  }

  final Set<String> _networkSecrets = <String>{};
  ChainSettings _activeChain = const ChainSettings();
  FilterSettings _contentFilter = FilterSettings.empty;
  FilterSettings get contentFilter => _contentFilter;
  Timer? _filterReloadTimer;
  Timer? _autoConnectRetryTimer;
  bool _shuttingDown = false;
  bool _pendingLiveReload = false;
  String _launchedFilterSignature = FilterSettings.empty.effectSignature;
  bool _activePlanTun = false;
  int _activeMixedPort = AppConfig.httpPortUmbrella;
  bool _activeLocalProxyOpen = true;
  String _activeLocalProxySecret = '';
  ProxyLink? _link;
  Timer? _liveTimer;

  int get _configuredMixedPort => LanSharing.isValidPort(_settings.mixedPort)
      ? _settings.mixedPort
      : _umbrellaPort;

  int get _probeProxyPort {
    if (_activePlanTun && !_activeLocalProxyOpen) {
      return 0;
    }
    if (_proxyPort > 0) {
      return _proxyPort;
    }
    return _activeMixedPort > 0 ? _activeMixedPort : _configuredMixedPort;
  }

  String get _probeProxyUser =>
      _probeProxyPort > 0 && _activeLocalProxySecret.isNotEmpty
      ? LanSharing.coreAuthUser
      : '';

  String get _probeProxyPassword =>
      _probeProxyPort > 0 ? _activeLocalProxySecret : '';

  String get _desiredSelectGroup => switch (_settings.selectionMode) {
    SelectionMode.roundRobin ||
    SelectionMode.consistentHash ||
    SelectionMode.stickySession => 'balance',
    SelectionMode.loadBalance => 'balance',
    SelectionMode.auto || SelectionMode.manual || SelectionMode.defaultProxy || SelectionMode.fastest || SelectionMode.mostStable || SelectionMode.firstHealthy || SelectionMode.gaming || SelectionMode.streaming => 'lowest',
  };

  Future<bool> _selectAndVerifyOutbound() async {
    if (_singleNodeSession) return true;
    final String desired = _desiredSelectGroup;
    final bool selected = await ClashApi.selectOutbound('select', desired);
    if (!selected) {
      _log.add(
        'انتخاب گروه خروجی «$desired» توسط هسته تایید نشد.',
        level: 'error',
      );
      return false;
    }
    for (int attempt = 0; attempt < 2; attempt++) {
      final CoreProxySnapshot snapshot = await ClashApi.status(
        timeout: const Duration(milliseconds: 400),
      );
      if (_cancelRequested || _disposed) return false;
      if (snapshot.reachable && snapshot.selectNow == desired) {
        if (PingService.plausible(snapshot.activeDelayMs)) {
          _setLivePing(snapshot.activeDelayMs);
        }
        return true;
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }
    return true;
  }

  void updateContentFilter(FilterSettings next) {
    if (_contentFilter.sameEffectAs(next)) {
      _contentFilter = next;
      return;
    }
    _contentFilter = next;
    if (_disposed || _shuttingDown) {
      return;
    }
    _filterReloadTimer?.cancel();
    if (_connectInFlight) {
      return;
    }
    if (_status == VpnStatus.connected) {
      _scheduleFilterHotReload(next);
    } else if (!_status.active && !_status.busy) {
      _scheduleRuntimePrewarm();
    }
  }

  void _scheduleFilterHotReload(FilterSettings targetFilter) {
    _filterReloadTimer?.cancel();
    _filterReloadTimer = Timer(const Duration(milliseconds: 500), () {
      if (_disposed ||
          _shuttingDown ||
          _connectInFlight ||
          _status != VpnStatus.connected) {
        return;
      }
      _log.add(
        targetFilter.hasActiveRules
            ? 'اعمال قوانین جدید کنترل محتوا روی اتصال فعال...'
            : 'غیرفعال سازی قوانین کنترل محتوا روی اتصال فعال...',
      );
      unawaited(() async {
        final VpnNode? requested = _autoSession
            ? null
            : (_singleNodeSession ? _activeNode : null);
        final bool emergency = _emergencySession;
        unawaited(ClashApi.closeAllConnections());
        await disconnect(silent: true);
        unawaited(_native.flushDns());
        if (!_disposed && !_shuttingDown) {
          await connect(requested: requested, emergency: emergency);
          unawaited(_native.flushDns());
        }
      }());
    });
  }

  int get activePingMs {
    final int? live = livePing;
    if (live != null) {
      return live;
    }
    if (_status.busy || _status == VpnStatus.failed) {
      return 0;
    }
    final VpnNode? node = _activeNode;
    if (node == null) {
      return 0;
    }
    return PingService.freshPingMs(node) ?? 0;
  }

  bool _measuring = false;
  bool get measuring => _measuring;

  final List<int> _runningPids = <int>[];
  final List<String> _runningBinaries = <String>[];
  Timer? _statsTimer;
  Timer? _healthTimer;
  Timer? _ipTimer;
  Timer? _pingTimer;
  Timer? _prewarmTimer;
  Future<void>? _prewarmInFlight;
  bool _prewarmCancelled = false;
  final Set<Process> _prewarmProcesses = <Process>{};
  DateTime? _sessionStartUtc;
  int _healthFailures = 0;

  final Map<String, String> _preferredCore = <String, String>{};
  int _reconnectAttempts = 0;

  VpnNode? _requestedNode;
  bool _autoSession = false;

  bool _waitingForNetwork = false;

  String get orbImage {
    final String? occasionId = OccasionService.instance.today.value?.id;
    if (_status == VpnStatus.connected) {
      if (_settings.turboMode) {
        return BrandAssets.forOccasion(BrandAssets.turbo, occasionId);
      }
      if (activePingMs >= 450) {
        return BrandAssets.forOccasion(BrandAssets.weakSignal, occasionId);
      }
    }
    if ((_status == VpnStatus.disconnected || _status == VpnStatus.failed) &&
        _waitingForNetwork) {
      return BrandAssets.forOccasion(BrandAssets.noInternet, occasionId);
    }
    return _status.image;
  }

  bool _lastNetworkOnline = true;
  String _lastNetworkFingerprint = '';
  Timer? _networkWatchTimer;
  bool _networkProbeInFlight = false;
  final Map<String, String> _resolvedProcessLabels = <String, String>{};
  final Map<String, DateTime> _processLabelRetryAfter = <String, DateTime>{};

  final Set<String> _unusableInThisRun = <String>{};
  bool _disposed = false;
  bool _healthInFlight = false;
  int _connectionEpoch = 0;

  Future<void> bootstrap() async {
    await _provisioner.init();
    unawaited(refreshHttpsCaStatus());
    _device = await _native.deviceInfo();
    if (_device.elevated && _native.available) {
      await _native.restoreNetworkDefaults();
    }
    await _loadCachedNodes();
    final String last = _settings.lastNodeId;
    if (last.isNotEmpty) {
      for (final VpnNode node in _nodes) {
        if (node.id == last) {
          _activeNode = node;
          break;
        }
      }
    }
    _notify();
    if (_mayAutoConnectNow && _nodes.isNotEmpty) {
      unawaited(_runStartupAutoConnect());
    } else {
      _autoConnectRetryTimer?.cancel();
      _autoConnectRetryTimer = null;
      _scheduleRuntimePrewarm();
    }
    unawaited(_discoverInitialIp());
  }

  Future<void> _runStartupAutoConnect() async {
    if (!_mayAutoConnectNow || _status.active || _status.busy) {
      return;
    }
    final int startedCancelGeneration = _cancelGeneration;
    _log.add(
      'اتصال خودکار در شروع برنامه فعال است؛ در حال برقراری اتصال '
      '(برای غیرفعال سازی به تنظیمات > عمومی بروید).',
    );
    final ConnectOutcome outcome = await connect();
    if (outcome.ok ||
        outcome.cancelled ||
        _cancelGeneration != startedCancelGeneration ||
        _disposed ||
        _shuttingDown ||
        !_mayAutoConnectNow) {
      return;
    }
    _autoConnectRetryTimer?.cancel();
    _autoConnectRetryTimer = Timer(const Duration(seconds: 8), () {
      _autoConnectRetryTimer = null;
      if (_disposed ||
          _shuttingDown ||
          _cancelGeneration != startedCancelGeneration ||
          !_mayAutoConnectNow ||
          _status.active ||
          _status.busy ||
          _nodes.isEmpty) {
        return;
      }
      unawaited(connect());
    });
  }

  Future<void> _discoverInitialIp() async {
    if (!_canCaptureBaselineIp) return;
    final GeoInfo fetched = await _ip.fetch(force: true);
    if (!_canCaptureBaselineIp) return;
    if (fetched.ip.isNotEmpty) {
      _realIp = fetched.ip;
      _realCountryCode = fetched.flagCode.toLowerCase();
      _geo = fetched;
      _notify();
      return;
    }
    final String local = await _native.localIp();
    if (!_canCaptureBaselineIp) return;
    if (local.isNotEmpty && _realIp.isEmpty) {
      _realIp = local;
      _realCountryCode = '';
      _notify();
    }
  }

  Future<void> _loadCachedNodes() async {
    await LocalStore.instance.deleteFile(StoreKeys.legacyPanelProfile);
    try {
      final String? raw = await LocalStore.instance.readFile(
        StoreKeys.nodesCache,
      );
      if (raw == null || raw.isEmpty) {
        return;
      }
      final List<dynamic> list = JsonX.asList(jsonDecode(raw));
      _nodes = list
          .map((Object? item) => VpnNode.fromJson(JsonX.asMap(item)))
          .map(
            (VpnNode node) => node.hasPing && node.pingMs < 4
                ? node.copyWith(pingMs: 0, jitterMs: 0, stability: 0)
                : node,
          )
          .toList();
    } on Exception {
      _nodes = <VpnNode>[];
    }
  }

  Future<void> _cacheNodes({String lastGoodNodeId = ''}) async {
    if (_disposed || _nodes.isEmpty) {
      return;
    }
    final String raw = jsonEncode(
      _nodes.map((VpnNode node) => node.toJson()).toList(),
    );
    if (_disposed) {
      return;
    }
    await LocalStore.instance.writeFile(StoreKeys.nodesCache, raw);
    if (_cacheOwner.isNotEmpty &&
        (!_usingCachedNodes || lastGoodNodeId.isNotEmpty)) {
      if (lastGoodNodeId.isNotEmpty) {
        _lastGoodNodeId = lastGoodNodeId;
      }
      _lastGoodSavedAt = DateTime.now().toUtc();
      final LastGoodCache cache = LastGoodCache(
        owner: _cacheOwner,
        savedAt: _lastGoodSavedAt!,
        nodes: List<VpnNode>.of(_nodes),
        lastGoodNodeId: _lastGoodNodeId,
      );
      await LocalStore.instance.writeFile(
        StoreKeys.lastGoodNodes,
        jsonEncode(cache.toJson()),
      );
    }
  }

  Future<void> applyNodes(
    List<VpnNode> nodes, {
    bool measure = true,
    bool fromCache = false,
  }) async {
    if (_disposed) {
      return;
    }
    final Map<String, VpnNode> previous = <String, VpnNode>{
      for (final VpnNode node in _nodes) node.id: node,
    };
    _nodes = nodes.map((VpnNode node) {
      final VpnNode? old = previous[node.id];
      if (old == null) {
        return node;
      }
      return node.copyWith(
        pingMs: old.pingMs,
        jitterMs: old.jitterMs,
        stability: old.stability,
        checkedAt: old.checkedAt,
        favorite: old.favorite,
      );
    }).toList();
    _usingCachedNodes = fromCache && _nodes.isNotEmpty;
    await _cacheNodes();
    if (_disposed) {
      return;
    }
    _notify();
    if (_nodes.isNotEmpty && !_status.active && !_status.busy) {
      _scheduleRuntimePrewarm();
      if (measure) {
        unawaited(refreshPings(all: false, tunnelProbe: false));
      }
    }
  }

  final int _tunnelProbeCount = 8;

  bool _tunnelFailureReported = false;

  Future<void> refreshPings({bool all = true, bool tunnelProbe = true}) async {
    if (_disposed || _measuring || _nodes.isEmpty) {
      return;
    }
    if (_status.busy) {
      return;
    }
    final bool liveTunnel = _status.active;
    _measuring = true;
    final String activeId = _activeNode?.id ?? '';
    final VpnNode? active =
        _activeNode ?? (_nodes.isEmpty ? null : _nodes.first);
    final List<VpnNode> pool = _nodes
        .where((VpnNode node) => node.id != activeId)
        .toList();
    if (pool.isEmpty) {
      _measuring = false;
      if (active != null) {
        await _measureActiveNetworkPing(active);
      }
      _notify();
      return;
    }
    _notify();
    final List<VpnNode> target = all ? pool : pool.take(24).toList();
    List<VpnNode> measured = target;
    try {
      measured = await _ping.measureAll(
        target,
        concurrency: 8,
        onProgress: (int done, int total) {
          if (_disposed) return;
          _notify();
        },
      );
    } on Exception catch (error) {
      _log.add('سنجش پینگ ناموفق بود: ${error.toString()}', level: 'warning');
    }
    if (_disposed) {
      _measuring = false;
      return;
    }
    Map<String, int> tunnelDelays = <String, int>{};
    if (tunnelProbe && !liveTunnel && !_status.busy && !_cancelRequested) {
      try {
        tunnelDelays = await _corePing.measure(
          target,
          settings: _settings,
          maxNodes: _tunnelProbeCount,
          budget: const Duration(seconds: 45),
        );
      } catch (_) {
        tunnelDelays = <String, int>{};
      }
    }
    if (_disposed || _status.active) {
      _measuring = false;
      _notify();
      return;
    }
    final List<VpnNode> fused = measured.map((VpnNode node) {
      final int? delay = tunnelDelays[node.id];
      return delay == null ? node : _ping.withTunnelDelay(node, delay);
    }).toList();
    final Map<String, VpnNode> results = <String, VpnNode>{
      for (final VpnNode node in fused) node.id: node,
    };
    _nodes = _nodes.map((VpnNode node) => results[node.id] ?? node).toList()
      ..sort(_sortNodes);
    if (active != null && !results.containsKey(active.id)) {
      await _measureActiveNetworkPing(active);
    }
    _measuring = false;
    if (_disposed) {
      return;
    }
    await _cacheNodes();
    if (!_status.active && !_disposed) {
      _scheduleRuntimePrewarm();
    }
    if (tunnelDelays.isNotEmpty) {
      _tunnelFailureReported = false;
    }
    if (!tunnelProbe) {
      _notify();
      return;
    }
    final bool nothing =
        tunnelDelays.isEmpty &&
        !liveTunnel &&
        !fused.any((VpnNode node) => node.hasPing);
    _log.add(
      'سنجش پینگ: تاخیر تونل برای ${Fa.num(tunnelDelays.length)} سرور و '
      'پینگ شبکه برای ${Fa.num(fused.where((VpnNode node) => node.hasPing).length)} '
      'سرور به دست آمد.'
      '${_medianNote(fused)}'
      '${_tunnelNote(tunnelDelays)}',
      level: nothing ? 'warning' : 'info',
    );
    if (nothing && !_tunnelFailureReported) {
      _tunnelFailureReported = true;
      final String detail = await _corePing.lastError();
      _log.add(
        'سنجش تاخیر تونل نتیجه نداد${detail.isEmpty ? '' : ': $detail'}',
        level: 'warning',
        details: <LogDetail>[
          LogDetail(
            title: 'وضعیت سنجش',
            text: <String>[
              'سرورهای سنجیده شده در این دور: '
                  '${Fa.num(_tunnelProbeCount)}',
              'پینگ شبکه (تی سی پی) برای '
                  '${Fa.num(fused.where((VpnNode node) => node.hasPing).length)} '
                  'سرور به دست آمد؛ همان عدد در فهرست نشان داده می شود.',
              if (detail.isNotEmpty) 'آخرین خطای هسته سنجش: $detail',
              if (detail.isEmpty)
                'هسته سنجش هیچ خطایی نداد؛ احتمالا مهلت ۶۰ ثانیه ای برای '
                    'این سرورها کافی نبود.',
              'پورت های ثابت هسته در همین لحظه: '
                  '${(await UmbrellaCore.heldReservedPorts()).isEmpty ? 'آزاد' : 'گرفته شده'}',
            ].join('\n'),
          ),
        ],
      );
    }
    _notify();
  }

  Future<void> _stopProbes() async {
    if (!_measuring && !_corePing.busy) {
      return;
    }
    _measuring = false;
    await _corePing.stopAll();
    final DateTime deadline = DateTime.now().add(const Duration(milliseconds: 600));
    while (DateTime.now().isBefore(deadline)) {
      final List<int> held = await UmbrellaCore.heldReservedPorts();
      if (held.isEmpty) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void> _measureActiveNetworkPing(VpnNode node) async {
    if (_disposed) {
      return;
    }
    final VpnNode updated = await _ping.measure(node, attempts: 1);
    if (_disposed || !updated.hasPing) {
      return;
    }
    _nodes = _nodes
        .map((VpnNode item) => item.id == node.id ? updated : item)
        .toList();
    if (_activeNode?.id == node.id) {
      _activeNode = updated;
    }
  }

  static String _tunnelNote(Map<String, int> delays) {
    if (delays.isEmpty) {
      return '';
    }
    final List<int> values = delays.values.toList()..sort();
    return ' بازه تاخیر تونل: ${Fa.num(values.first)} تا ${Fa.num(values.last)} '
        'میلی ثانیه.';
  }

  static String _medianNote(List<VpnNode> nodes) {
    final List<int> values = <int>[
      for (final VpnNode node in nodes)
        if (node.hasPing) node.pingMs,
    ]..sort();
    if (values.isEmpty) {
      return '';
    }
    return ' کمترین ${Fa.num(values.first)} و میانه '
        '${Fa.num(values[values.length ~/ 2])} میلی ثانیه.';
  }

  int _sortNodes(VpnNode a, VpnNode b) {
    switch (_settings.selectionMode) {
      case SelectionMode.roundRobin:
        return 0;
      case SelectionMode.consistentHash:
        return _stableHash(NodeBalancer.stableIdentity(a)).compareTo(_stableHash(NodeBalancer.stableIdentity(b)));
      case SelectionMode.stickySession:
        final bool aPinned = a.id == _settings.lastNodeId;
        final bool bPinned = b.id == _settings.lastNodeId;
        if (aPinned != bPinned) {
          return aPinned ? -1 : 1;
        }
        return _byPing(a, b);
      case SelectionMode.auto:
      case SelectionMode.manual:
      case SelectionMode.defaultProxy:
      case SelectionMode.fastest:
      case SelectionMode.mostStable:
      case SelectionMode.loadBalance:
      case SelectionMode.firstHealthy:
      case SelectionMode.gaming:
      case SelectionMode.streaming:
        break;
    }
    return _byPing(a, b);
  }

  static int _byPing(VpnNode a, VpnNode b) {
    if (a.hasPing != b.hasPing) {
      return a.hasPing ? -1 : 1;
    }
    if (!a.hasPing) {
      return a.name.compareTo(b.name);
    }
    return a.pingMs.compareTo(b.pingMs);
  }

  static int _stableHash(String value) {
    int hash = 5381;
    for (final int code in value.codeUnits) {
      hash = ((hash << 5) + hash + code) & 0x7fffffff;
    }
    return hash;
  }

  void updateSettings(AppSettings settings) {
    final AppSettings previous = _settings;
    _settings = settings;
    if (!settings.autoConnect) {
      _autoConnectRetryTimer?.cancel();
      _autoConnectRetryTimer = null;
    }
    _sound.enabled = settings.soundEnabled;
    final bool pingChanged =
        _pingTimer == null ||
        previous.pingIntervalSeconds != settings.pingIntervalSeconds;
    if (pingChanged) {
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(
        Duration(seconds: settings.pingIntervalSeconds.clamp(120, 3600)),
        (_) {
          if (_status.active) {
            return;
          }
          unawaited(refreshPings(all: false));
        },
      );
    }
    if (previous.emergencyClientEnabled != settings.emergencyClientEnabled) {
      if (!settings.emergencyClientEnabled) {
        setEmergencyNodes(const <VpnNode>[], enabled: false);
      } else {
        final Future<List<VpnNode>> Function()? loader =
            EmergencyFeeds.loadForFailover;
        if (loader != null) unawaited(loader());
      }
    }
    final bool runtimeChanged = _runtimeSettingsChanged(previous, settings);
    if (runtimeChanged) {
      _scheduleRuntimePrewarm();
    }
    final bool traySpeedChanged =
        previous.showSpeedInTray != settings.showSpeedInTray;
    if (traySpeedChanged && _status == VpnStatus.connected) {
      final String tooltip = settings.showSpeedInTray && _stats.available
          ? '${AppConfig.appName} - ${Fa.speed(_stats.downSpeed)} / ${Fa.speed(_stats.upSpeed)}'
          : '${AppConfig.appName} - متصل';
      unawaited(
        _tray.update(state: 'connected', tooltip: tooltip, connected: true),
      );
    }
    if (runtimeChanged || pingChanged || traySpeedChanged) {
      _notify();
    }
  }

  static bool _runtimeSettingsChanged(AppSettings a, AppSettings b) {
    if (a.selectionMode != b.selectionMode ||
        a.autoFailover != b.autoFailover ||
        a.antiShutdownMode != b.antiShutdownMode ||
        a.stickyMinutes != b.stickyMinutes ||
        a.freeCorePorts != b.freeCorePorts ||
        a.showCli != b.showCli ||
        a.tunStack != b.tunStack ||
        a.mtu != b.mtu ||
        a.blockIpv6 != b.blockIpv6 ||
        a.ipv6RouteMode != b.ipv6RouteMode ||
        a.strictRoute != b.strictRoute ||
        a.mixedPort != b.mixedPort ||
        a.localProxyInVpn != b.localProxyInVpn ||
        a.localProxyAuth != b.localProxyAuth ||
        a.allowConnectionFromLan != b.allowConnectionFromLan ||
        a.lanSharingPort != b.lanSharingPort ||
        a.lanSharingPassword != b.lanSharingPassword ||
        a.remoteDns != b.remoteDns ||
        a.directDns != b.directDns ||
        a.remoteDnsStrategy != b.remoteDnsStrategy ||
        a.directDnsStrategy != b.directDnsStrategy ||
        a.enableFakeDns != b.enableFakeDns ||
        a.routingRegion != b.routingRegion ||
        a.bypassLan != b.bypassLan ||
        a.httpsAdFilter != b.httpsAdFilter ||
        a.httpsAdFilterMode != b.httpsAdFilterMode ||
        a.resolveDestination != b.resolveDestination ||
        a.blockQuic != b.blockQuic ||
        a.tlsTricks != b.tlsTricks ||
        a.logLevel != b.logLevel ||
        a.serverRegionCode != b.serverRegionCode ||
        a.lastNodeId != b.lastNodeId ||
        _chainChanged(a.chain, b.chain) ||
        a.appRoutes.length != b.appRoutes.length) {
      return true;
    }
    if (identical(a.appRoutes, b.appRoutes)) {
      return false;
    }
    for (int i = 0; i < a.appRoutes.length; i++) {
      final AppRouteRule x = a.appRoutes[i];
      final AppRouteRule y = b.appRoutes[i];
      if (x.process != y.process ||
          x.action != y.action ||
          x.enabled != y.enabled) {
        return true;
      }
    }
    return false;
  }

  static bool _chainChanged(ChainSettings a, ChainSettings b) {
    if (identical(a, b)) {
      return false;
    }
    return a.position != b.position ||
        a.transport != b.transport ||
        a.endpoint != b.endpoint ||
        a.address != b.address ||
        a.port != b.port ||
        a.mtu != b.mtu ||
        a.scanCount != b.scanCount ||
        a.scanConcurrency != b.scanConcurrency ||
        a.scanTimeout != b.scanTimeout ||
        a.scanMaxRtt != b.scanMaxRtt ||
        a.searchNoise != b.searchNoise ||
        a.configurationInvalid != b.configurationInvalid ||
        a.masqueProtocol != b.masqueProtocol ||
        a.licenseKey != b.licenseKey ||
        a.psiphonRegion != b.psiphonRegion ||
        a.noiseMode != b.noiseMode ||
        a.noiseCount != b.noiseCount ||
        a.noiseSize != b.noiseSize ||
        a.noiseDelay != b.noiseDelay;
  }

  Timer? _liveReloadTimer;

  void scheduleLiveReload() {
    _liveReloadTimer?.cancel();
    if (_connectInFlight) {
      _pendingLiveReload = true;
      return;
    }
    if (!_status.active) {
      return;
    }
    _liveReloadTimer = Timer(const Duration(milliseconds: 350), () {
      if (_disposed || _shuttingDown) {
        return;
      }
      if (_connectInFlight) {
        _pendingLiveReload = true;
        return;
      }
      if (!_status.active) {
        return;
      }
      unawaited(() async {
        final VpnNode? target = _autoSession
            ? null
            : (_singleNodeSession ? _activeNode : null);
        final bool emergency = _emergencySession;
        await disconnect(silent: true);
        if (!_disposed && !_shuttingDown) {
          await connect(requested: target, emergency: emergency);
        }
      }());
    });
  }

  int _cancelGeneration = 0;
  int _lastLoggedCancelGeneration = -1;
  bool _cancelRequested = false;
  bool _singleNodeSession = false;
  String _activeCoreLogPath = '';

  Future<void> cancel() async {
    _autoConnectRetryTimer?.cancel();
    _autoConnectRetryTimer = null;
    if (!_waitingForNetwork &&
        !_connectInFlight &&
        !_status.busy &&
        _status != VpnStatus.connected) {
      return;
    }
    _cancelGeneration++;
    _cancelRequested = true;
    _waitingForNetwork = false;
    _stopNetworkWatcher();
    _requestedNode = null;
    _autoSession = false;
    _log.add('درخواست لغو اتصال از طرف کاربر.', level: 'warning');
    _setStatus(VpnStatus.disconnecting, 'لغو اتصال...');
    await _stopCores();
    await _stopHttpsFilterProxy();
    await _disableProxy();
    _finishCancel();
  }

  void _finishCancel() {
    _statsTimer?.cancel();
    _healthTimer?.cancel();
    _ipTimer?.cancel();
    _waitingForNetwork = false;
    _stopNetworkWatcher();
    _stopLiveMeasurement();
    _connectedAt = null;
    _stats = TunnelStats.empty;
    _tunnelVerified = false;
    _exitIp = '';
    if (!_connectInFlight) {
      _cancelRequested = false;
      _requestedNode = null;
      _autoSession = false;
    }
    _activeNode = null;
    _setStatus(VpnStatus.disconnected, 'اتصال قطع شد.');
    unawaited(
      _tray.update(
        state: 'disconnected',
        tooltip: '${AppConfig.appName} - قطع',
        connected: false,
      ),
    );
    if (_lastLoggedCancelGeneration != _cancelGeneration) {
      _lastLoggedCancelGeneration = _cancelGeneration;
      _log.add('اتصال لغو شد و تنظیمات شبکه به حالت عادی بازگشت.');
    }
  }

  Future<ConnectOutcome> connect({
    VpnNode? requested,
    bool isAutoReconnect = false,
    bool emergency = false,
  }) async {
    if (ForceUpdateControl.instance.requiresUpdate) {
      return const ConnectOutcome(
        ok: false,
        message:
            'برای اتصال باید نرم افزار را به آخرین نسخه پایدار بروزرسانی کنید.',
      );
    }
    if (_connectInFlight) {
      return const ConnectOutcome(
        ok: false,
        message: 'یک اتصال در حال انجام است؛ چند لحظه صبر کنید.',
      );
    }
    if (_status.active) {
      return const ConnectOutcome(
        ok: false,
        message: 'اتصال از قبل برقرار است.',
      );
    }
    if (!isAutoReconnect) {
      _waitingForNetwork = false;
      _reconnectAttempts = 0;
      _emergencySession = emergency;
      _requestedNode = requested;
      _autoSession = requested == null && !emergency;
    }
    _connectInFlight = true;
    _cancelRequested = false;
    _setStatus(
      isAutoReconnect ? VpnStatus.reconnecting : VpnStatus.connecting,
      isAutoReconnect ? 'در حال اتصال دوباره...' : 'در حال آماده سازی اتصال...',
    );
    try {
      final ConnectOutcome outcome = await _connectInner(requested: requested);
      return _cancelRequested
          ? const ConnectOutcome(
              ok: false,
              cancelled: true,
              message: 'اتصال لغو شد.',
            )
          : outcome;
    } finally {
      final bool wasCancelled = _cancelRequested;
      if (wasCancelled) {
        await _stopCores();
        await _stopHttpsFilterProxy();
        await _disableProxy();
        _finishCancel();
      }
      _connectInFlight = false;
      _cancelRequested = false;
      final bool reloadQueued = _pendingLiveReload;
      _pendingLiveReload = false;
      if (!wasCancelled &&
          !_disposed &&
          !_shuttingDown &&
          _status == VpnStatus.connected) {
        if (reloadQueued) {
          scheduleLiveReload();
        } else if (_launchedFilterSignature != _contentFilter.effectSignature) {
          _scheduleFilterHotReload(_contentFilter);
        }
      }
    }
  }

  @visibleForTesting
  static List<VpnNode> buildAutoCandidates({
    required List<VpnNode> personalNodes,
    required List<VpnNode> emergencyNodes,
    required NodeBalancer balancer,
    required SelectionMode mode,
    required String deviceSeed,
    required String preferredNodeId,
    required int stickyMinutes,
    required bool allowFailover,
    required bool emergencyOnly,
    required bool Function(VpnNode node) accepts,
    bool advanceRoundRobin = true,
    ConnectionProfile profile = ConnectionProfile.balanced,
    bool dualConnection = false,
  }) {
    List<VpnNode> orderStages(
      VpnNode? picked,
      List<VpnNode> pool,
      List<VpnNode> direct,
    ) {
      final List<VpnNode> stages = <VpnNode>[];
      final Set<String> queued = <String>{};
      void add(VpnNode? node) {
        if (node != null && queued.add(node.id)) {
          stages.add(node);
        }
      }

      add(picked);
      if (mode == SelectionMode.consistentHash) {
        for (final VpnNode node in balancer.hashOrder(direct, deviceSeed)) {
          add(node);
        }
      } else {
        for (final VpnNode node in direct.where((VpnNode n) => n.favorite)) {
          add(node);
        }
        for (final VpnNode node in direct.where((VpnNode n) => !n.favorite)) {
          add(node);
        }
      }
      final List<VpnNode> restPool =
          pool.where((VpnNode n) => !queued.contains(n.id)).toList()
            ..sort((VpnNode a, VpnNode b) {
              final int failed =
                  (balancer.recentlyFailed(a) ? 1 : 0) -
                  (balancer.recentlyFailed(b) ? 1 : 0);
              if (failed != 0) return failed;
              if (mode == SelectionMode.consistentHash) {
                return balancer
                    .hashScore(b, deviceSeed)
                    .compareTo(balancer.hashScore(a, deviceSeed));
              }
              final int favorite = (a.favorite ? 0 : 1) - (b.favorite ? 0 : 1);
              if (favorite != 0) return favorite;
              return _byPing(a, b);
            });
      for (final VpnNode node in restPool) {
        add(node);
      }
      return stages;
    }

    VpnNode? pickFrom(
      List<VpnNode> pool,
      List<VpnNode> direct, {
      bool advance = true,
      String preferred = '',
    }) {
      final List<VpnNode> all = <VpnNode>[...pool, ...direct];
      if (all.isEmpty) {
        return null;
      }
      final bool unmeasuredAuto =
          (mode == SelectionMode.auto || mode == SelectionMode.stickySession) &&
          pool.isNotEmpty &&
          !all.any(balancer.hasFreshPing);
      final SelectionResult result = balancer.pick(
        nodes: unmeasuredAuto ? pool : all,
        mode: mode,
        deviceSeed: deviceSeed,
        preferredNodeId: preferred,
        stickyMinutes: stickyMinutes,
        allowFailover: allowFailover,
        advanceRoundRobin: advance,
        profile: profile,
      );
      return result.node ?? all.first;
    }

    if (emergencyOnly) {
      final List<VpnNode> emUsable = emergencyNodes.where(accepts).toList();
      if (emUsable.isEmpty) return const <VpnNode>[];
      final List<VpnNode> emPool = emUsable
          .where((VpnNode n) => !DirectProfile.handles(n))
          .toList();
      final List<VpnNode> emDirect = emUsable
          .where((VpnNode n) => DirectProfile.handles(n))
          .toList();
      return orderStages(
        pickFrom(emPool, emDirect, preferred: preferredNodeId),
        emPool,
        emDirect,
      );
    }

    final List<VpnNode> usablePersonal = personalNodes.where(accepts).toList();
    final List<VpnNode> poolNodes = usablePersonal
        .where((VpnNode n) => !DirectProfile.handles(n))
        .toList();
    final List<VpnNode> directNodes = usablePersonal
        .where((VpnNode n) => DirectProfile.handles(n))
        .toList();

    final VpnNode? picked = pickFrom(
      poolNodes,
      directNodes,
      advance: advanceRoundRobin,
      preferred: preferredNodeId,
    );

    List<VpnNode> stages = orderStages(picked, poolNodes, directNodes);
    if (dualConnection && stages.length > 1) {
      final DualPathPlan? plan = DualPathPlan.plan(stages);
      final VpnNode? standby = plan?.standby;
      if (standby != null && standby.id != stages.first.id) {
        stages = <VpnNode>[
          stages.first,
          standby,
          ...stages.where(
            (VpnNode n) => n.id != stages.first.id && n.id != standby.id,
          ),
        ];
      }
    }

    final List<VpnNode> emUsable = emergencyNodes.where(accepts).toList();
    final List<VpnNode> emPool = emUsable
        .where((VpnNode n) => !DirectProfile.handles(n))
        .toList();
    final List<VpnNode> emDirect = emUsable
        .where((VpnNode n) => DirectProfile.handles(n))
        .toList();
    final VpnNode? emPicked = pickFrom(emPool, emDirect, advance: false);
    if (emPicked != null && !stages.any((VpnNode n) => n.id == emPicked.id)) {
      stages.add(emPicked);
    }
    for (final VpnNode node in emDirect.take(24)) {
      if (!stages.any((VpnNode n) => n.id == node.id)) {
        stages.add(node);
      }
    }
    return stages;
  }

  Future<ConnectOutcome> _connectInner({VpnNode? requested}) async {
    _cancelRequested = false;
    _singleNodeSession =
        requested != null ||
        (!_emergencySession &&
            (_settings.selectionMode == SelectionMode.manual ||
                !_settings.autoFailover));
    _foreignCoresTerminated = false;
    await _cancelRuntimePrewarm();
    if (_cancelRequested)
      return const ConnectOutcome(
        ok: false,
        cancelled: true,
        message: 'اتصال لغو شد.',
      );
    await _stopProbes();
    if (_cancelRequested)
      return const ConnectOutcome(
        ok: false,
        cancelled: true,
        message: 'اتصال لغو شد.',
      );
    final String blocked = accessGuard?.call() ?? '';
    if (blocked.isNotEmpty) {
      _log.add('اتصال رد شد: $blocked', level: 'warning');
      _setStatus(VpnStatus.failed, blocked);
      return ConnectOutcome(ok: false, message: blocked, needsRenewal: true);
    }
    if (_native.available) {
      await _terminateForeignCores();
      if (_cancelRequested) {
        return const ConnectOutcome(
          ok: false,
          cancelled: true,
          message: 'اتصال لغو شد.',
        );
      }
    }
    if (securityGuard != null) {
      final String secBlocked = await securityGuard!();
      if (_cancelRequested) {
        return const ConnectOutcome(
          ok: false,
          cancelled: true,
          message: 'اتصال لغو شد.',
        );
      }
      if (secBlocked.isNotEmpty) {
        _log.add(
          'اتصال به دلیل سپر امنیتی رد شد: $secBlocked',
          level: 'warning',
        );
        _setStatus(VpnStatus.failed, secBlocked);
        return ConnectOutcome(
          ok: false,
          message: secBlocked,
          needsSecurityCleanup: true,
        );
      }
    }
    final String? chainError = _settings.chain.enabled
        ? _settings.chain.validationError
        : null;
    final String? routeError = _settings.appRoutes
        .map((AppRouteRule rule) => rule.validationError)
        .whereType<String>()
        .firstOrNull;
    if (chainError != null ||
        routeError != null ||
        _settings.appRoutes.length > 64) {
      final String msg =
          chainError ?? routeError ?? 'حداکثر ۶۴ قانون برنامه مجاز است';
      _setStatus(VpnStatus.failed, msg);
      return ConnectOutcome(ok: false, message: msg);
    }
    if (_settings.appRoutes.any((AppRouteRule rule) => rule.enabled) &&
        !_device.elevated) {
      const String msg =
          'قواعد برنامه و تونل کامل به دسترسی مدیر ویندوز نیاز دارند.';
      _setStatus(VpnStatus.failed, msg);
      return const ConnectOutcome(
        ok: false,
        needsElevation: true,
        message: msg,
      );
    }
    final bool canLoadEmergency =
        requested == null &&
        !_emergencySession &&
        _settings.emergencyClientEnabled &&
        EmergencyFeeds.loadForFailover != null;
    final bool hasAnyPool =
        _sessionNodes.isNotEmpty ||
        canLoadEmergency ||
        (requested == null &&
            !_emergencySession &&
            _settings.emergencyClientEnabled &&
            _emergencyNodes.isNotEmpty);
    if (!hasAnyPool) {
      const String msg =
          'هیچ سروری موجود نیست؛ اشتراک در حال دریافت از سرور است.';
      _setStatus(VpnStatus.failed, msg);
      return const ConnectOutcome(ok: false, message: msg);
    }
    final List<VpnNode> usableSessionNodes = _sessionNodes
        .where((VpnNode node) => usable(node) && !node.disabled && RelayVariants.allowed(node, _settings.antiShutdownMode))
        .toList();
    final List<VpnNode> usableEmergencyFallback =
        (requested == null &&
                !_emergencySession &&
                _settings.emergencyClientEnabled)
        ? _emergencyNodes
              .where((VpnNode node) => usable(node) && !node.disabled && RelayVariants.allowed(node, _settings.antiShutdownMode))
              .toList()
        : const <VpnNode>[];
    if (usableSessionNodes.isEmpty &&
        usableEmergencyFallback.isEmpty &&
        !canLoadEmergency) {
      _log.add(
        'هیچ سروری از ${Fa.num(_nodes.length)} سرور اشتراک برای هسته آمبرلا '
        'ورودی معتبر نداشت.',
        level: 'error',
        details: <LogDetail>[
          LogDetail(
            title: 'چرا هیچ سروری قبول نشد',
            text: _whyNoUsableServer(),
          ),
          LogDetail(title: 'پروتکل سرورهای اشتراک', text: _protocolBreakdown()),
        ],
      );
      const String msg = 'سروری که با این نسخه کار کند در اشتراک شما نیست.';
      _setStatus(VpnStatus.failed, msg);
      return const ConnectOutcome(ok: false, message: msg);
    }

    if (requested != null &&
        !_settings.antiShutdownMode &&
        RelayVariants.isSubscriptionRelay(requested)) {
      const String msg =
          'سرور رله ایران فقط با روشن بودن حالت اینترنت ملی قابل استفاده است.';
      _setStatus(VpnStatus.failed, msg);
      return const ConnectOutcome(ok: false, message: msg);
    }
    if (requested != null &&
        !usableSessionNodes.any((VpnNode node) => node.id == requested.id)) {
      const String msg = 'پروفایل انتخابی معتبر نیست.';
      _setStatus(VpnStatus.failed, msg);
      return const ConnectOutcome(ok: false, message: msg);
    }

    final String deviceSeed = _deviceSeed;
    _restoreBalancerCursor();
    final List<VpnNode> autoStages = requested == null
        ? buildAutoCandidates(
            personalNodes: _nodes,
            emergencyNodes: _emergencyNodes,
            balancer: _balancer,
            mode: _settings.selectionMode,
            deviceSeed: deviceSeed,
            preferredNodeId: _settings.lastNodeId,
            stickyMinutes: _settings.stickyMinutes,
            allowFailover: _settings.autoFailover,
            emergencyOnly: _emergencySession,
            accepts: (VpnNode node) => usable(node) && !node.disabled && RelayVariants.allowed(node, _settings.antiShutdownMode),
            profile: _settings.connectionProfile,
            dualConnection: _settings.dualConnection,
          )
        : const <VpnNode>[];

    final List<VpnNode> candidates;
    if (requested != null) {
      candidates = _singleNodeSession
          ? _candidates(requested, 'سرور انتخابی شما.')
          : <VpnNode>[requested];
    } else {
      if (autoStages.isEmpty && !canLoadEmergency) {
        const String message =
            'سروری که با این نسخه کار کند در اشتراک شما نیست.';
        _setStatus(VpnStatus.failed, message);
        return const ConnectOutcome(ok: false, message: message);
      }
      candidates = autoStages.isEmpty
          ? <VpnNode>[]
          : _singleNodeSession
          ? <VpnNode>[autoStages.first]
          : autoStages;
    }

    if (_settings.antiShutdownMode && requested == null && !_emergencySession) {
      final List<VpnNode> ordered = AntiShutdown.orderNodes(
        candidates,
        lastGoodNodeId: _lastGoodNodeId.isNotEmpty
            ? _lastGoodNodeId
            : _settings.lastNodeId,
      );
      final Set<String> seenIdentity = <String>{};
      final List<VpnNode> deduped = ordered
          .where(
            (VpnNode n) =>
                seenIdentity.add(NodeBalancer.stableIdentity(n)),
          )
          .take(12)
          .toList();
      final List<VpnNode> relay = deduped
          .map(RelayVariants.of)
          .whereType<VpnNode>()
          .where(usable)
          .take(6)
          .toList();
      candidates
        ..clear()
        ..addAll(<VpnNode>[
          if (deduped.isNotEmpty) deduped.first,
          ...relay,
          ...deduped.skip(1),
        ]);
      if (relay.isNotEmpty) {
        _log.add(
          'رله ایران: ${Fa.num(relay.length)} گونه رله پس از مسیر مستقیم '
          'نخست و پیش از مسیرهای اضطراری آزمایش می شود.',
        );
      }
      _log.add(
        'حالت اینترنت ملی: ${Fa.num(candidates.length)} مسیر اشتراک به ترتیب '
        'ریالیتی، ایکس اچ تی تی پی، هیستریا و بقیه پروتکل ها با تست واقعی داده '
        'آزمایش می شود${_usingCachedNodes ? ' (از آخرین پیکربندی سالم ذخیره شده)' : ''}.',
      );
    }
    final String profileLabel = _emergencySession
        ? 'اضطراری'
        : (requested == null ? 'خودکار' : requested.protocol.label);
    _log.add(
      'درخواست اتصال: نوع «$profileLabel»، ${Fa.num(requested == null ? candidates.length : 1)} مرحله مسیر برای این انتخاب، '
      'حالت «تونل کامل» با هسته آمبرلا؛ اتصال به هیچ حالت پروکسی جایگزین نمی شود.',
    );
    _setStatus(VpnStatus.connecting, 'آماده سازی هسته و بررسی شبکه...');
    try {
      if (!_device.elevated) {
        final bool relaunched =
            _native.available && await _native.relaunchElevated();
        _setStatus(VpnStatus.disconnected, 'نیاز به دسترسی مدیر');
        onRequireElevation?.call();
        if (relaunched) {
          onElevationRelaunched?.call();
        }
        return ConnectOutcome(
          ok: false,
          needsElevation: true,
          message: relaunched
              ? 'برنامه با دسترسی مدیر دوباره باز می شود.'
              : 'برای ساخت تونل کامل، برنامه را با دسترسی مدیر اجرا کنید.',
        );
      }

      if (_cancelRequested)
        return const ConnectOutcome(
          ok: false,
          cancelled: true,
          message: 'اتصال لغو شد.',
        );

      _unusableInThisRun.clear();
      _hostCheckSummary = '';
      final DateTime connectDeadline = DateTime.now().add(
        _settings.antiShutdownMode
            ? AntiShutdown.connectBudget
            : _connectBudget,
      );
      String lastMessage = '';
      int attempted = 0;
      final List<VpnNode> failedNodes = <VpnNode>[];
      int firstEmergency = candidates.indexWhere(
        (VpnNode node) => node.sourceId.startsWith('emergency-'),
      );
      bool emergencyLoaded = false;
      DateTime emergencyDeadline = connectDeadline;
      for (int index = 0; ; index++) {
        if (index >= candidates.length) {
          if (!canLoadEmergency || emergencyLoaded || firstEmergency >= 0)
            break;
          emergencyLoaded = true;
          final List<VpnNode> stage = await _loadEmergencyStage(
            deviceSeed: deviceSeed,
            accepts: (VpnNode node) => usable(node) && !node.disabled && RelayVariants.allowed(node, _settings.antiShutdownMode),
          );
          if (_cancelRequested) {
            return const ConnectOutcome(
              ok: false,
              cancelled: true,
              message: 'اتصال لغو شد.',
            );
          }
          if (stage.isEmpty) {
            if (attempted == 0) {
              const String message =
                  'سروری که با این نسخه کار کند در اشتراک شما نیست.';
              _setStatus(VpnStatus.failed, message);
              return const ConnectOutcome(ok: false, message: message);
            }
            break;
          }
          firstEmergency = candidates.length;
          candidates.addAll(stage);
        }
        if (_cancelRequested) {
          return const ConnectOutcome(
            ok: false,
            cancelled: true,
            message: 'اتصال لغو شد.',
          );
        }
        final bool emergencyStage = candidates[index].sourceId.startsWith(
          'emergency-',
        );
        if (index > 0 &&
            !emergencyStage &&
            DateTime.now().isAfter(connectDeadline)) {
          final bool canFallBack =
              firstEmergency >= 0 || (canLoadEmergency && !emergencyLoaded);
          if (!canFallBack) {
            _log.add(
              'بودجه زمانی اتصال تمام شد: ${Fa.num(attempted)} مرحله از '
              '${Fa.num(candidates.length)} مسیر امتحان شد و هیچ '
              'کدام تونل نساخت.',
              level: 'warning',
            );
            break;
          }
          _log.add(
            'بودجه زمانی سرورهای اشتراک تمام شد: ${Fa.num(attempted)} سرور '
            'امتحان شد؛ به سرورهای اضطراری می رویم.',
            level: 'warning',
          );
          index = firstEmergency >= 0
              ? firstEmergency - 1
              : candidates.length - 1;
          continue;
        }
        if (index == firstEmergency) {
          emergencyDeadline = DateTime.now().add(
            _settings.antiShutdownMode
                ? AntiShutdown.emergencyBudget
                : _connectBudget,
          );
        }
        if (index > 0 &&
            emergencyStage &&
            DateTime.now().isAfter(emergencyDeadline)) {
          _log.add('بودجه زمانی سرورهای اضطراری تمام شد.', level: 'warning');
          break;
        }
        final VpnNode candidate = candidates[index];
        if (candidates.length > 1) {
          final String stageLabel = candidate.sourceId.startsWith('emergency-')
              ? 'اضطراری'
              : _settings.antiShutdownMode
              ? AntiShutdown.familyLabelFa(candidate)
              : (DirectProfile.handles(candidate)
                    ? candidate.protocol.label
                    : 'اشتراک');
          _setStatus(
            VpnStatus.connecting,
            'تلاش ${Fa.num(index + 1)} از ${Fa.num(candidates.length)}: $stageLabel',
          );
          if (index > 0) {
            _log.add(
              'مسیر قبلی پاسخ نداد؛ تلاش خودکار روی مسیر «$stageLabel»...',
              level: 'info',
            );
          }
        }
        attempted++;
        final _AttemptResult attempt = await _attempt(candidate);
        if (attempt.cancelled) {
          return const ConnectOutcome(
            ok: false,
            cancelled: true,
            message: 'اتصال لغو شد.',
          );
        }
        if (attempt.ok) {
          return const ConnectOutcome(ok: true, message: 'اتصال برقرار شد.');
        }
        lastMessage = attempt.message;
        _balancer.markFailedNode(candidate);
        failedNodes.add(candidate);
        if (attempt.unusable) {
          _unusableInThisRun.add(candidate.id);
        }
        if (attempt.needsCores) {
          return ConnectOutcome(
            ok: false,
            needsCores: true,
            message: attempt.message,
          );
        }
      }

      final String failureMessage =
          lastMessage.isEmpty ? 'اتصال برقرار نشد.' : lastMessage;
      await _failAndCleanup(failureMessage);
      if (_settings.antiShutdownMode && !_emergencySession) {
        final String diagnosis = await _diagnoseShutdown(
          failedNodes.isEmpty ? candidates : failedNodes,
          failureMessage,
          attempted: attempted,
        );
        if (diagnosis.isNotEmpty) {
          return ConnectOutcome(ok: false, message: diagnosis);
        }
      } else {
        _scheduleConnectDiagnostic(failedNodes, failureMessage);
      }
      return ConnectOutcome(ok: false, message: failureMessage);
    } on ApiError catch (error) {
      await _failAndCleanup(error.message);
      return ConnectOutcome(ok: false, message: error.message);
    } on Exception catch (error) {
      await _failAndCleanup('خطای غیرمنتظره: $error');
      return const ConnectOutcome(
        ok: false,
        message: 'خطای غیرمنتظره در اتصال؛ گزارش ها را ببینید.',
      );
    }
  }

  Future<List<VpnNode>> _loadEmergencyStage({
    required String deviceSeed,
    required bool Function(VpnNode node) accepts,
  }) async {
    final Future<List<VpnNode>> Function()? loader =
        EmergencyFeeds.loadForFailover;
    if (loader == null) return <VpnNode>[];
    _setStatus(
      VpnStatus.connecting,
      'همه سرورهای اصلی ناموفق بودند؛ دریافت منبع اضطراری...',
    );
    _log.add(
      'همه سرورهای اصلی آزمایش شدند؛ منبع اضطراری دریافت می شود.',
      level: 'info',
    );
    final List<VpnNode> loaded = (await loader()).where(accepts).toList();
    if (loaded.isEmpty) {
      _log.add('منبع اضطراری مسیر سازگاری نداشت.', level: 'warning');
      return <VpnNode>[];
    }
    final List<VpnNode> stage = buildAutoCandidates(
      personalNodes: const <VpnNode>[],
      emergencyNodes: loaded,
      balancer: _balancer,
      mode: _settings.selectionMode,
      deviceSeed: deviceSeed,
      preferredNodeId: '',
      stickyMinutes: _settings.stickyMinutes,
      allowFailover: _settings.autoFailover,
      emergencyOnly: true,
      advanceRoundRobin: false,
      accepts: accepts,
      profile: _settings.connectionProfile,
      dualConnection: _settings.dualConnection,
    );
    const int maxAttempts = 24;
    final Set<String> seen = stage.map((VpnNode n) => n.id).toSet();
    final List<VpnNode> more =
        loaded
            .where(
              (VpnNode n) => !seen.contains(n.id) && !DirectProfile.handles(n),
            )
            .toList()
          ..sort(_byPing);
    final int room = maxAttempts - stage.length;
    if (room > 0) stage.addAll(more.take(room));
    return stage;
  }

  List<VpnNode> _candidates(VpnNode first, String reason) {
    final List<VpnNode> list = <VpnNode>[first];
    if (_singleNodeSession) {
      return list;
    }
    final List<VpnNode> rest = _nodes
        .where(
          (VpnNode node) =>
              node.id != first.id &&
              !node.disabled &&
              usable(node) &&
              !_unusableInThisRun.contains(node.id),
        )
        .toList();
    switch (_settings.selectionMode) {
      case SelectionMode.roundRobin:
        final int start = _nodes.indexWhere(
          (VpnNode node) => node.id == first.id,
        );
        if (start >= 0 && _nodes.length > 1) {
          final List<VpnNode> rotation = <VpnNode>[];
          for (int step = 1; step < _nodes.length; step++) {
            final VpnNode candidate = _nodes[(start + step) % _nodes.length];
            if (candidate.id != first.id &&
                !candidate.disabled &&
                usable(candidate) &&
                !_unusableInThisRun.contains(candidate.id)) {
              rotation.add(candidate);
            }
          }
          rotation.addAll(
            rest.where(
              (VpnNode node) =>
                  !rotation.any((VpnNode item) => item.id == node.id),
            ),
          );
          rest
            ..clear()
            ..addAll(rotation);
        }
        break;
      case SelectionMode.consistentHash:
        rest.sort(
          (VpnNode a, VpnNode b) => _stableHash(
            NodeBalancer.stableIdentity(a),
          ).compareTo(_stableHash(NodeBalancer.stableIdentity(b))),
        );
        break;
      case SelectionMode.stickySession:
      case SelectionMode.auto:
      case SelectionMode.manual:
      case SelectionMode.defaultProxy:
      case SelectionMode.fastest:
      case SelectionMode.mostStable:
      case SelectionMode.loadBalance:
      case SelectionMode.firstHealthy:
      case SelectionMode.gaming:
      case SelectionMode.streaming:
        rest.sort(_byPing);
    }
    final List<VpnNode> pinned = rest
        .where((VpnNode node) => node.favorite)
        .toList();
    final List<VpnNode> ordinary = rest
        .where((VpnNode node) => !node.favorite)
        .toList();
    list
      ..addAll(pinned)
      ..addAll(ordinary);
    return list;
  }

  Future<_AttemptResult> _attempt(VpnNode node) async {
    _activeNode = node;
    _setLivePing(0);
    _stats = TunnelStats.empty;
    _notify();

    await _terminateForeignCores();
    _proxyPort = 0;

    for (final CoreInfo core in _provisioner.catalog) {
      if (core.requiredCore) {
        await _provisioner.provision(core);
      }
    }
    final List<LaunchPlan> plans = await _buildPlans(node);
    if (plans.isEmpty) {
      if (_lastPlanNeedsCore) {
        _setStatus(VpnStatus.failed, 'هسته لازم در دسترس نیست.');
        onRequireCores?.call();
        return const _AttemptResult(
          message: 'هسته اتصال در دسترس نیست؛ برنامه را با نصب کننده رسمی دوباره نصب کنید.',
          needsCores: true,
        );
      }
      _setStatus(VpnStatus.connecting, 'سرور بعدی امتحان می شود.');
      return const _AttemptResult(
        message: 'هسته آمبرلا برای این سرور ورودی معتبری نداشت؛ سرور بعدی امتحان می شود.',
      );
    }

    for (final LaunchPlan plan in plans) {
      if (_cancelRequested) {
        await _stopCores();
        await _disableProxy();
        return const _AttemptResult(cancelled: true, message: 'اتصال لغو شد.');
      }
      if (plan.warning.isNotEmpty) {
        _log.add(plan.warning, level: 'warning');
      }
      await _stopCores();
      if (_cancelRequested)
        return const _AttemptResult(cancelled: true, message: 'اتصال لغو شد.');
      final bool portFree = await _freeCorePortsWithRetry();
      if (!portFree) {
        _log.add(
          'پورت هسته پیش از تلاش بعدی آزاد نشد؛ این حالت امتحان نمی شود.',
          level: 'warning',
        );
        continue;
      }
      if (_cancelRequested)
        return const _AttemptResult(cancelled: true, message: 'اتصال لغو شد.');
      _setStatus(VpnStatus.connecting, 'اجرای هسته و ساخت تونل...');
      final DateTime sessionStart = DateTime.now().toUtc();
      final bool started = await _launch(plan);
      if (!started) {
        final bool unusable = _lastLaunchUnusable;
        await _stopCores();
        await _disableProxy();
        if (unusable) {
          return _AttemptResult(
            message:
                '${_nodeLabel(node)} با موتور هسته خوانده نشد؛ سرور بعدی '
                'امتحان می شود.',
            unusable: true,
          );
        }
        continue;
      }

      final bool ready = await _waitForTunnel(plan);
      if (_cancelRequested) {
        await _stopCores();
        await _disableProxy();
        return const _AttemptResult(cancelled: true, message: 'اتصال لغو شد.');
      }
      if (!ready) {
        final String coreLog = _coreLogPath(plan);
        final String tail = await _readLogTail(coreLog);
        _log.add(
          plan.tun
              ? 'کارت شبکه تونل در ${Fa.num(_tunnelTimeout.inSeconds)} ثانیه '
                    'آماده نشد.'
                    '${tail.isEmpty ? '' : ' خروجی هسته: $tail'}'
              : 'پورت محلی هسته (${Fa.num(plan.readinessPort)}) در '
                    '${Fa.num(_tunnelTimeout.inSeconds)} ثانیه باز نشد.'
                    '${tail.isEmpty ? '' : ' خروجی هسته: $tail'}',
          level: 'error',
          details: await _coreDiagnostics(
            plan.cores.first,
            coreLog,
            plan: plan,
          ),
        );
        final String full = await _readLogFull(coreLog);
        final String why = _explainCoreExit(full);
        if (why.isNotEmpty) {
          _log.add(why, level: 'error');
        }
        final bool unusable = _linkUnusable(full);
        await _stopCores();
        await _disableProxy();
        if (unusable) {
          return _AttemptResult(
            message:
                '${_nodeLabel(node)} با موتور هسته خوانده نشد؛ سرور بعدی '
                'امتحان می شود.',
            unusable: true,
          );
        }
        continue;
      }

      _setStatus(VpnStatus.connecting, 'در انتظار پاسخ سرور...');
      bool poolExhausted = false;
      bool directRetested = false;
      int initialDelayMs = 0;
      CoreExitIpInfo? initialIpInfo;
      final Stopwatch waitClock = Stopwatch()..start();
      final bool flows = await StartupVerification.wait(
        cancelled: () => _cancelRequested || _disposed || poolExhausted,
        alive: () async =>
            _coreProcesses.isNotEmpty ||
            await _native.isRunning(plan.primaryBinary),
        budget: _settings.antiShutdownMode
            ? (DirectProfile.handles(node)
                  ? AntiShutdown.directAttemptBudget
                  : AntiShutdown.poolAttemptBudget)
            : (_singleNodeSession || DirectProfile.handles(node)) &&
                    !_activeChain.enabled
            ? const Duration(seconds: 20)
            : const Duration(seconds: 60),
        interval: const Duration(milliseconds: 60),
        attemptTimeout: const Duration(seconds: 5),
        probe: (Duration timeout) async {
          final CoreProxySnapshot snapshot = await ClashApi.status(
            since: sessionStart,
            timeout: const Duration(milliseconds: 400),
          );
          if (_cancelRequested || _disposed) {
            return false;
          }
          if (snapshot.reachable) {
            if (snapshot.connectivity ==
                CoreConnectivityState.noAvailableProxies) {
              if (DirectProfile.handles(node) &&
                  !_activeChain.enabled &&
                  !directRetested) {
                directRetested = true;
                _log.add(
                  'مسیر «${node.protocol.label}» پاسخ نداد؛ همان مسیر با نشانی سنجش دیگری دوباره بررسی می شود.',
                  level: 'warning',
                );
                final int delay = await ClashApi.testDelay(
                  'umbrella-direct-profile',
                  testUrl: AppConfig.connectionTestUrls[2],
                  timeout: const Duration(seconds: 6),
                );
                if (_cancelRequested || _disposed) return false;
                if (PingService.plausible(delay)) {
                  initialDelayMs = delay;
                  return true;
                }
              }
              poolExhausted = true;
              return false;
            }
            if (snapshot.connectivity == CoreConnectivityState.started) {
              if (PingService.plausible(snapshot.activeDelayMs)) {
                initialDelayMs = snapshot.activeDelayMs;
              }
              initialIpInfo = snapshot.exitIpInfo;
              if (!_activeChain.enabled) {
                return true;
              }
              final Duration cap = timeout < const Duration(seconds: 6)
                  ? timeout
                  : const Duration(seconds: 6);
              final bool chainOk = await VerifiedProbe.check(
                proxyPort: _probeProxyPort,
                proxyUser: _probeProxyUser,
                proxyPassword: _probeProxyPassword,
                timeout: cap,
              );
              return chainOk;
            }
            return false;
          }
          if (waitClock.elapsed < const Duration(milliseconds: 600)) {
            return false;
          }
          final Duration proxyCap = timeout < const Duration(seconds: 5)
              ? timeout
              : const Duration(seconds: 5);
          final bool proxy = await VerifiedProbe.check(
            proxyPort: _probeProxyPort,
            proxyUser: _probeProxyUser,
            proxyPassword: _probeProxyPassword,
            timeout: proxyCap,
          );
          return proxy;
        },
      );
      if (_cancelRequested) {
        await _stopCores();
        await _disableProxy();
        return const _AttemptResult(cancelled: true, message: 'اتصال لغو شد.');
      }
      if (!flows) {
        final String coreLog = _coreLogPath(plan);
        final String tail = await _readLogTail(coreLog);
        _log.add(
          _singleNodeSession
              ? 'مسیر انتخاب شده «${node.protocol.label}» در مهلت سنجش پاسخ نداد. '
                    'این خطا به تنهایی علت مشکل یا وضعیت سایر مسیرها را مشخص نمی کند.'
                    '${tail.isEmpty ? '' : ' خروجی هسته: $tail'}'
              : poolExhausted
              ? 'هسته برای مسیرهای حالت خودکار پاسخی دریافت نکرد.'
                    '${tail.isEmpty ? '' : ' خروجی هسته: $tail'}'
              : 'هسته بالا آمد ولی در مهلت تعیین شده پاسخی دریافت نشد.'
                    '${tail.isEmpty ? '' : ' خروجی هسته: $tail'}',
          level: 'error',
          details: await _coreDiagnostics(
            plan.cores.first,
            coreLog,
            plan: plan,
          ),
        );
        await _stopCores();
        await _disableProxy();
        if (poolExhausted && !_singleNodeSession) {
          return const _AttemptResult(message: 'هیچ سرور در دسترسی پاسخ نداد.');
        }
        continue;
      }

      if (_cancelRequested || _disposed) {
        await _stopCores();
        await _disableProxy();
        return const _AttemptResult(cancelled: true, message: 'اتصال لغو شد.');
      }
      if (!await _selectAndVerifyOutbound()) {
        await _stopCores();
        await _disableProxy();
        continue;
      }
      if (_settings.antiShutdownMode &&
          !await _trafficReturns(timeout: const Duration(seconds: 5))) {
        _log.add(
          'مسیر «${AntiShutdown.familyLabelFa(node)}» بالا آمد ولی داده واقعی '
          'از تونل رد نشد؛ مسیر بعدی آزمایش می شود.',
          level: 'warning',
        );
        await _stopCores();
        await _disableProxy();
        continue;
      }
      if (_cancelRequested || _disposed) {
        await _stopCores();
        await _disableProxy();
        return const _AttemptResult(cancelled: true, message: 'اتصال لغو شد.');
      }
      _connectedAt = DateTime.now();
      _sessionStartUtc = sessionStart;
      _activeCoreLogPath = _coreLogPath(plan);
      _tunnelVerified = true;
      _healthFailures = 0;
      if (initialDelayMs > 0) {
        _setLivePing(initialDelayMs);
      }
      if (initialIpInfo != null && initialIpInfo!.ip.isNotEmpty) {
        _geo = GeoInfo.fromJson(initialIpInfo!.toGeoJson());
        _exitIp = initialIpInfo!.ip;
      }
      _setStatus(VpnStatus.connected, 'اتصال برقرار شد.');
      recordSecurityEvent(
        'connect',
        'اتصال با ${node.protocol.label} برقرار شد.',
      );
      if (_settings.dualConnection) {
        _dualPlan = DualPathPlan.plan(<VpnNode>[
          node,
          ..._nodes.where(
            (VpnNode n) => n.id != node.id && usable(n) && !n.disabled,
          ),
        ]);
        final VpnNode? standby = _dualPlan?.standby;
        if (standby != null) {
          _log.add(
            'مسیر دوگانه آماده است: اصلی ${node.protocol.label}، '
            'پشتیبان ${standby.protocol.label} روی همان سرور.',
          );
        }
      }
      unawaited(_applyKillSwitch());
      _ensureNetworkWatcherStarted();
      onTunnelConnected?.call();
      _balancer.markConnected(node.id);
      _lastShutdownKind = ShutdownKind.none;
      unawaited(_cacheNodes(lastGoodNodeId: node.id));
      _startTimers(initialPingMs: initialDelayMs);
      unawaited(
        _sound.play(
          OccasionService.instance.active != null && _settings.occasionSound
              ? 'occasion'
              : 'connect',
        ),
      );
      unawaited(
        _tray.update(
          state: 'connected',
          tooltip: '${AppConfig.appName} - متصل شد',
          connected: true,
        ),
      );
      if (initialIpInfo != null && initialIpInfo!.ip.isNotEmpty) {
        _log.add(
          'آی پی خروجی: ${_geo.ip}'
          '${_geo.flagEmojiFreeLabel.isEmpty ? '' : ' | ${_geo.flagEmojiFreeLabel}'}',
        );
      }
      if (_settings.notificationsEnabled) {
        final int shownPing = activePingMs;
        unawaited(
          _tray.balloon(
            'به سرور آمبرلا متصل شد',
            shownPing > 0 ? 'پینگ ${Fa.ms(shownPing)}' : 'اتصال امن برقرار است',
          ),
        );
      }

      final int connectedEpoch = _connectionEpoch;
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 900), () async {
          if (!_disposed &&
              connectedEpoch == _connectionEpoch &&
              _status == VpnStatus.connected) {
            await _verifyTunnel();
          }
        }),
      );
      if (_contentFilter.hasActiveRules) {
        unawaited(_native.flushDns());
      }
      _preferredCore[node.id] = plan.cores.first.name;
      _log.add('اتصال امن آمبرلا با تونل کامل برقرار شد.');
      _settings = _settings.copyWith(lastNodeId: node.id);
      onSettingsChanged?.call(_settings);
      return const _AttemptResult(message: 'اتصال برقرار شد.', ok: true);
    }

    _preferredCore.remove(node.id);
    final String failure = _singleNodeSession
        ? 'اتصال «${node.protocol.label}» تأیید نشد؛ گزارش ها را ببینید.'
        : 'اتصال خودکار تأیید نشد؛ گزارش ها را ببینید.';
    _setStatus(VpnStatus.failed, failure);
    return _AttemptResult(message: failure);
  }

  bool _foreignCoresTerminated = false;

  Future<void> _terminateForeignCores({bool force = false}) async {
    if (_foreignCoresTerminated && !force) return;
    _foreignCoresTerminated = true;
    if (!_native.available) {
      return;
    }
    int nativeClosed = 0;
    try {
      nativeClosed = await _native.closeConflictingVpns(
        excludeDirs: <String>[
          if (_provisioner.dataDir.isNotEmpty) _provisioner.dataDir,
        ],
        excludePids: List<int>.of(_runningPids),
      );
    } catch (_) {}
    if (nativeClosed > 0) {
      _log.add(
        'فیلترشکن ها یا اتصالات وی پی ان باز قبلی بسته شدند (${Fa.num(nativeClosed)} مورد).',
        level: 'warning',
      );
    }
    final List<Object> results = await Future.wait<Object>(<Future<Object>>[
      _native.runningCores(),
      _native.systemProxyEnabled(),
    ]);
    final List<String> running = results[0] as List<String>;
    final bool proxy = results[1] as bool;
    final List<String> targets = running
        .where((String core) => !_runningBinaries.contains(core))
        .toList(growable: false);
    final List<Future<void>> tasks = <Future<void>>[
      for (final String core in targets)
        _native.killByName(core).then((int killed) {
          if (killed > 0) {
            _log.add(
              'فیلترشکن یا هسته فعال دیگر بسته شد: $core',
              level: 'warning',
            );
          }
        }),
      if (proxy)
        _native.disableSystemProxy().then((_) {
          _log.add('پروکسی سیستمی غیرفعال شد.', level: 'warning');
        }),
    ];
    if (tasks.isNotEmpty) {
      await Future.wait(tasks);
    }
  }

  static bool supports(VpnNode node) {
    switch (node.protocol) {
      case NodeProtocol.vless:
      case NodeProtocol.vmess:
      case NodeProtocol.trojan:
      case NodeProtocol.shadowsocks:
      case NodeProtocol.ssh:
      case NodeProtocol.naive:
      case NodeProtocol.anytls:
      case NodeProtocol.socks:
      case NodeProtocol.mieru:
      case NodeProtocol.hysteria2:
      case NodeProtocol.tuic:
      case NodeProtocol.wireguard:
      case NodeProtocol.amnezia:
      case NodeProtocol.http:
      case NodeProtocol.snell:
        return true;
      case NodeProtocol.shadowtls:
      case NodeProtocol.hysteria:
      case NodeProtocol.openvpn:
      case NodeProtocol.openconnect:
      case NodeProtocol.sstp:
      case NodeProtocol.ikev2:
      case NodeProtocol.masque:
      case NodeProtocol.juicity:
      case NodeProtocol.shadowquic:
      case NodeProtocol.trusttunnel:
      case NodeProtocol.tailscale:
      case NodeProtocol.tor:
      case NodeProtocol.dnsTunnel:
      case NodeProtocol.direct:
      case NodeProtocol.gooseRelay:
      case NodeProtocol.shadowsocksConfig:
        return true;
      case NodeProtocol.clash:
        return false;
    }
  }

  static bool usable(VpnNode node) {
    if (!supports(node)) {
      return false;
    }
    if (node.host.isEmpty || node.port <= 0) {
      return false;
    }
    final Map<String, dynamic> params = node.params;
    if (!transportSupported(node)) {
      return false;
    }
    if (node.raw.trim().toLowerCase().startsWith('vpn://')) {
      return true;
    }
    switch (node.protocol) {
      case NodeProtocol.vless:
      case NodeProtocol.vmess:
        return JsonX.text(params['id'] ?? params['uuid']).isNotEmpty;
      case NodeProtocol.tuic:
        return JsonX.text(params['id'] ?? params['uuid']).isNotEmpty &&
            JsonX.text(params['password']).isNotEmpty;
      case NodeProtocol.trojan:
      case NodeProtocol.hysteria2:
      case NodeProtocol.anytls:
        return JsonX.text(params['password']).isNotEmpty;
      case NodeProtocol.shadowsocks:
        return JsonX.text(params['password']).isNotEmpty &&
            JsonX.text(params['method'] ?? params['cipher']).isNotEmpty;
      case NodeProtocol.ssh:
        return JsonX.text(params['username']).isNotEmpty &&
            (JsonX.text(params['password']).isNotEmpty ||
                JsonX.text(
                  params['privateKey'] ?? params['pk'] ?? params['private_key'],
                ).isNotEmpty);
      case NodeProtocol.naive:
        return JsonX.text(params['username']).isNotEmpty ||
            JsonX.text(params['password']).isNotEmpty;
      case NodeProtocol.mieru:
        return JsonX.text(params['username']).isNotEmpty &&
            JsonX.text(params['password']).isNotEmpty;
      case NodeProtocol.socks:
      case NodeProtocol.http:
        return true;
      case NodeProtocol.snell:
        return JsonX.text(params['password'] ?? params['psk']).isNotEmpty;
      case NodeProtocol.wireguard:
      case NodeProtocol.amnezia:
        return JsonX.text(params['privateKey']).isNotEmpty &&
            JsonX.text(params['publicKey']).isNotEmpty &&
            JsonX.asList(params['address']).isNotEmpty;
      case NodeProtocol.shadowtls:
      case NodeProtocol.hysteria:
      case NodeProtocol.openvpn:
      case NodeProtocol.openconnect:
      case NodeProtocol.sstp:
      case NodeProtocol.ikev2:
      case NodeProtocol.masque:
      case NodeProtocol.juicity:
      case NodeProtocol.shadowquic:
      case NodeProtocol.trusttunnel:
      case NodeProtocol.tailscale:
      case NodeProtocol.tor:
      case NodeProtocol.dnsTunnel:
      case NodeProtocol.direct:
      case NodeProtocol.gooseRelay:
      case NodeProtocol.shadowsocksConfig:
        return node.raw.trim().isNotEmpty || params.isNotEmpty;
      case NodeProtocol.clash:
        return false;
    }
  }

  String _umbrellaDir(String exe) => _dirOf(exe);

  static const String pingDns = UmbrellaCore.defaultRemoteDns;

  Future<List<LaunchPlan>> _buildPlans(VpnNode node) async {
    if (!usable(node)) {
      return <LaunchPlan>[];
    }
    final String binary = CliSession.wanted(_settings)
        ? umbrellaCliBinary
        : UmbrellaCore.engineBinary;
    final String? exe = await _provisioner.locateBinary(binary);
    if (exe == null || exe.isEmpty) {
      _lastPlanNeedsCore = true;
      _log.add(
        'هسته آمبرلا ($binary) در نسخه نصب نیست؛ برنامه را با نصب کننده '
        'رسمی دوباره نصب کنید.',
        level: 'error',
        details: <LogDetail>[
          LogDetail(
            title: 'کجای نصب را بگردید',
            text: <String>[
              'فایل اجرایی: $binary',
              'پوشه برنامه: ${_provisioner.appDir}',
              'پوشه هسته ها: ${_provisioner.bundledDir}',
              'پوشه داده: ${_provisioner.dataDir}',
              '',
              'این مسیرها بررسی شد و فایل در هیچ کدام نبود:',
              for (final String path in _binaryCandidates(binary))
                '  • $path ${await File(path).exists() ? '(هست)' : '(نیست)'}',
            ].join('\n'),
          ),
        ],
      );
      return <LaunchPlan>[];
    }
    final Directory runDir = Directory(
      '${_provisioner.dataDir}${Platform.pathSeparator}run',
    );
    await runDir.create(recursive: true);
    final String link = _umbrellaLink(node);
    if (link.isEmpty) {
      _log.add(
        '${_nodeLabel(node)} لینک قابل اجرا ندارد؛ هسته آمبرلا برای این '
        'سرور ورودی نمی شناسد.',
        level: 'info',
      );
      return <LaunchPlan>[];
    }
    final File links = File(
      '${runDir.path}${Platform.pathSeparator}umbrella-core-link.txt',
    );
    final List<String> pool = _linkPool(node);
    await links.writeAsString('${pool.join('\n')}\n', flush: true);
    if (pool.length > 1) {
      _log.add(
        'فایل لینک هسته ${Fa.num(pool.length)} سرور از اشتراک را دارد؛ خود '
        'هسته همه را می سنجد، سریع ترین را انتخاب می کند و اگر افت کرد '
        'به بعدی سوییچ می کند.',
      );
    }

    return <LaunchPlan>[
      LaunchPlan(
        cores: <CoreLaunch>[
          CoreLaunch(
            exe: exe,
            args: _umbrellaArgs(links: links.path, runDir: runDir.path),
            workDir: _umbrellaDir(exe),
            name: 'umbrella-tun',
          ),
        ],
        linksPath: links.path,
        readinessPort: 0,
        primaryBinary: binary,
        tunnelHint: AppConfig.tunAdapterHint,
        chained: false,
        proxyPort: 0,
        runDir: runDir.path,
        tun: true,
        systemProxy: false,
      ),
    ];
  }

  static const String umbrellaCoreId = UmbrellaCore.id;

  static String get umbrellaCliBinary => UmbrellaCore.cliBinary;

  int _orphansKilled = 0;

  bool _lastLaunchUnusable = false;

  static const int _umbrellaPort = AppConfig.httpPortUmbrella;

  List<String> _umbrellaArgs({required String links, required String runDir}) {
    return UmbrellaCore.args(
      links: links,
      runDir: runDir,
      port: _configuredMixedPort,
      tun: true,
      systemProxy: false,
      logLevel: CoreLogLevel.normalize(_settings.logLevel),
    );
  }

  static String linkFor(VpnNode node, {bool batterySaving = false}) {
    if (DirectProfile.handles(node)) {
      try {
        return DirectProfile.encode(node, batterySaving: batterySaving);
      } on FormatException {
        return '';
      }
    }
    final String raw = node.raw.trim();
    if (raw.contains('://')) {
      final String normalized =
          node.protocol == NodeProtocol.vless ||
              node.protocol == NodeProtocol.trojan
          ? _normalizeLegacyTransportLink(raw)
          : raw;
      return LinkPreparation.normalizeLink(normalized);
    }
    return _linkFromNode(node);
  }

  static String _normalizeLegacyTransportLink(String link) {
    return link.replaceAllMapped(
      RegExp(r'([?&]type=)h2(?=(&|#|$))', caseSensitive: false),
      (Match match) => '${match.group(1)}http',
    );
  }

  String _umbrellaLink(VpnNode node) =>
      linkFor(node, batterySaving: _batterySaving);

  List<String> _linkPool(VpnNode chosen) {
    final List<String> pool = <String>[];
    final Set<String> seen = <String>{};
    final bool balanceMode =
        _settings.selectionMode == SelectionMode.consistentHash ||
        _settings.selectionMode == SelectionMode.roundRobin ||
        _settings.selectionMode == SelectionMode.stickySession ||
        _settings.selectionMode == SelectionMode.loadBalance;
    final bool emergency = chosen.sourceId.startsWith('emergency-');

    void add(VpnNode n) {
      if (!usable(n)) {
        return;
      }
      String link = linkFor(n, batterySaving: _batterySaving).trim();
      if (link.isEmpty) {
        return;
      }
      final String key = LinkPreparation.canonicalTarget(link);
      if (!seen.add(key)) {
        return;
      }
      if ((balanceMode || _settings.antiShutdownMode || emergency) &&
          !link.startsWith('{')) {
        final int hash = link.indexOf('#');
        final String base = hash < 0 ? link : link.substring(0, hash);
        link = '$base#${NodeBalancer.stableTag(n)}';
      }
      pool.add(link);
    }

    if (_singleNodeSession || DirectProfile.handles(chosen)) {
      add(chosen);
      return pool.isEmpty
          ? <String>[linkFor(chosen, batterySaving: _batterySaving).trim()]
          : pool;
    }
    final List<VpnNode> candidates =
        (emergency ? _emergencyNodes : _nodes)
            .where((VpnNode n) => !n.disabled && !DirectProfile.handles(n) && RelayVariants.allowed(n, _settings.antiShutdownMode))
            .toList();
    final Map<String, int> originalOrder = <String, int>{
      for (int i = 0; i < candidates.length; i++) candidates[i].id: i,
    };
    int rankPoolNode(VpnNode a, VpnNode b) {
      final bool aFailed = _balancer.recentlyFailed(a);
      final bool bFailed = _balancer.recentlyFailed(b);
      if (aFailed != bFailed) {
        return aFailed ? 1 : -1;
      }
      if (a.hasPing != b.hasPing) {
        return a.hasPing ? -1 : 1;
      }
      if (a.hasPing && b.hasPing) {
        final int cmp = _balancer.score(a).compareTo(_balancer.score(b));
        if (cmp != 0) return cmp;
      }
      return (originalOrder[a.id] ?? 0).compareTo(originalOrder[b.id] ?? 0);
    }

    if (_settings.antiShutdownMode && RelayVariants.isRelay(chosen)) {
      final int chosenTier = AntiShutdown.tier(chosen);
      final List<VpnNode> relayPool = candidates
          .where((VpnNode n) => AntiShutdown.tier(n) == chosenTier)
          .map(RelayVariants.of)
          .whereType<VpnNode>()
          .toList();
      for (final VpnNode n in AntiShutdown.orderNodes(relayPool).take(32)) {
        add(n);
      }
      if (pool.isEmpty) add(chosen);
    } else if (_settings.antiShutdownMode && !emergency) {
      final int chosenTier = AntiShutdown.tier(chosen);
      final List<VpnNode> sameTier = candidates
          .where((VpnNode n) => AntiShutdown.tier(n) == chosenTier)
          .toList();
      for (final VpnNode n in AntiShutdown.orderNodes(
        sameTier.isEmpty ? candidates : sameTier,
        lastGoodNodeId: _lastGoodNodeId.isNotEmpty
            ? _lastGoodNodeId
            : _settings.lastNodeId,
      ).take(32)) {
        add(n);
      }
    } else if (emergency) {
      final List<VpnNode> ordered = AntiShutdown.orderNodes(candidates);
      final int index = ordered.indexWhere(
        (VpnNode n) =>
            NodeBalancer.stableIdentity(n) ==
            NodeBalancer.stableIdentity(chosen),
      );
      final int start = index < 0 ? 0 : (index ~/ 96) * 96;
      for (final VpnNode n in ordered.skip(start).take(96)) {
        add(n);
      }
      if (pool.isEmpty) add(chosen);
    } else if (balanceMode) {
      final List<VpnNode> ordered = NodeBalancer.dedupeByIdentity(candidates)
        ..sort(
          (VpnNode a, VpnNode b) => NodeBalancer.stableIdentity(
            a,
          ).compareTo(NodeBalancer.stableIdentity(b)),
        );
      for (final VpnNode n in ordered) {
        add(n);
      }
      if (pool.isEmpty) add(chosen);
    } else {
      add(chosen);
      final List<VpnNode> pinned =
          candidates.where((VpnNode n) => n.favorite).toList()
            ..sort(rankPoolNode);
      final List<VpnNode> ordinary =
          candidates.where((VpnNode n) => !n.favorite).toList()
            ..sort(rankPoolNode);
      for (final VpnNode n in pinned) {
        add(n);
      }
      for (final VpnNode n in ordinary) {
        add(n);
      }
    }
    return pool.isEmpty
        ? <String>[linkFor(chosen, batterySaving: _batterySaving).trim()]
        : pool;
  }

  VpnNode? _pickPrewarmPoolNode() {
    final String deviceSeed = _deviceSeed;
    final List<VpnNode> stages = buildAutoCandidates(
      personalNodes: _nodes,
      emergencyNodes: const <VpnNode>[],
      balancer: _balancer,
      mode: _settings.selectionMode,
      deviceSeed: deviceSeed,
      preferredNodeId: _settings.lastNodeId,
      stickyMinutes: _settings.stickyMinutes,
      allowFailover: _settings.autoFailover,
      emergencyOnly: false,
      advanceRoundRobin: false,
      accepts: (VpnNode n) =>
          usable(n) && !n.disabled && !DirectProfile.handles(n) && RelayVariants.allowed(n, _settings.antiShutdownMode),
      profile: _settings.connectionProfile,
      dualConnection: _settings.dualConnection,
    );
    return stages.isEmpty ? null : stages.first;
  }

  void _scheduleRuntimePrewarm() {
    if (!Platform.isWindows || _disposed) {
      return;
    }
    _prewarmTimer?.cancel();
    if (_status.active ||
        _status.busy ||
        _connectInFlight ||
        _nodes.isEmpty ||
        _settings.selectionMode == SelectionMode.manual ||
        !_settings.autoFailover) {
      return;
    }
    _prewarmTimer = Timer(const Duration(milliseconds: 350), () {
      _prewarmTimer = null;
      if (_disposed ||
          _status.active ||
          _status.busy ||
          _connectInFlight ||
          _measuring ||
          _corePing.busy) {
        return;
      }
      final Future<void> job = _runRuntimePrewarm();
      _prewarmInFlight = job;
      unawaited(
        job.whenComplete(() {
          if (identical(_prewarmInFlight, job)) {
            _prewarmInFlight = null;
          }
        }),
      );
    });
  }

  Future<void> _cancelRuntimePrewarm() async {
    _prewarmTimer?.cancel();
    _prewarmTimer = null;
    for (final Process process in List<Process>.of(_prewarmProcesses)) {
      try {
        process.kill();
      } catch (_) {}
    }
    final Future<void>? running = _prewarmInFlight;
    if (running == null) {
      return;
    }
    _prewarmCancelled = true;
    try {
      await running.timeout(
        const Duration(milliseconds: 80),
        onTimeout: () {},
      );
    } catch (_) {
    } finally {
      _prewarmCancelled = false;
      if (identical(_prewarmInFlight, running)) {
        _prewarmInFlight = null;
      }
    }
  }

  Future<void> _runRuntimePrewarm() async {
    _prewarmCancelled = false;
    bool shouldAbort() =>
        _prewarmCancelled ||
        _disposed ||
        _cancelRequested ||
        _status.active ||
        _status.busy ||
        _connectInFlight;
    try {
      if (shouldAbort() || !_device.elevated) return;
      final VpnNode? picked = _pickPrewarmPoolNode();
      if (picked == null) return;
      final String binary = CliSession.wanted(_settings)
          ? umbrellaCliBinary
          : UmbrellaCore.engineBinary;
      final String? exe = await _provisioner.locateBinary(binary);
      if (exe == null || exe.isEmpty || shouldAbort()) return;
      final String workDir = _umbrellaDir(exe);
      final Directory runDir = Directory(
        '${_provisioner.dataDir}${Platform.pathSeparator}run',
      );
      await runDir.create(recursive: true);

      final bool savedSingle = _singleNodeSession;
      _singleNodeSession = false;
      final List<String> pool;
      try {
        pool = _linkPool(picked);
      } finally {
        _singleNodeSession = savedSingle;
      }
      if (pool.isEmpty || shouldAbort()) return;

      final PreparedLinks prepared = await LinkPreparation.prepare(
        pool,
        resolveEndpoints: false,
      );
      if (prepared.links.isEmpty || shouldAbort()) return;

      final int activeMixedPort = LanSharing.isValidPort(_settings.mixedPort)
          ? _settings.mixedPort
          : _umbrellaPort;
      final String logPath =
          '${runDir.path}${Platform.pathSeparator}umbrella-core.log';
      final File prewarmLinks = File(
        '${runDir.path}${Platform.pathSeparator}prewarm-links.txt',
      );
      final File prewarmSettings = File(
        '${runDir.path}${Platform.pathSeparator}prewarm-settings.json',
      );
      await prewarmLinks.writeAsString(
        '${prepared.links.join('\n')}\n',
        flush: true,
      );
      await prewarmSettings.writeAsString(
        jsonEncode(
          UmbrellaCore.settingsJson(
            tun: true,
            systemProxy: false,
            port: activeMixedPort,
            logFile: logPath,
            networkSettings: _settings,
            contentFilter: _contentFilter,
            batterySaving: _batterySaving,
          ),
        ),
        flush: true,
      );
      if (shouldAbort()) return;
      final ContentBlockServer? blockServer = await ensureBlockServerStarted();
      if (shouldAbort()) return;
      await _provisioner.ensureDataRuleSets(
        extraDataDir: '${runDir.path}${Platform.pathSeparator}data',
      );
      await CoreRuntime.compile(
        executable: exe,
        workDir: workDir,
        runDir: runDir.path,
        linksPath: prewarmLinks.path,
        settingsPath: prewarmSettings.path,
        stickyMinutes: _settings.stickyMinutes,
        blockPagePort: (blockServer != null && blockServer.proxyPort > 0)
            ? blockServer.proxyPort
            : null,
        localRuleSetPaths: _provisioner.localRuleSetPaths,
        cancelled: shouldAbort,
        onStarted: _prewarmProcesses.add,
        onFinished: _prewarmProcesses.remove,
      );
    } catch (_) {}
  }

  static bool _transportKnown(Map<String, dynamic> params) {
    final String raw = JsonX.text(params['network']).trim().toLowerCase();
    if (raw.isEmpty) {
      return true;
    }
    return _coreTransports.contains(raw) || raw == 'mkcp';
  }

  static String _vlessLink(VpnNode node, String transport) {
    final Map<String, dynamic> params = node.params;
    final String host = _hostForLink(
      node.host.isEmpty ? '127.0.0.1' : node.host,
    );
    final String sni = JsonX.text(params['sni'], node.host);
    final String security = JsonX.text(params['security'], 'none');
    final bool streamed =
        transport == 'ws' ||
        transport == 'http' ||
        transport == 'h2' ||
        transport == 'httpupgrade' ||
        transport == 'xhttp' ||
        transport == 'splithttp';
    final List<String> query = <String>[
      'encryption=${Uri.encodeComponent(JsonX.text(params['encryption'], 'none'))}',
      'security=$security',
      'type=$transport',
      'sni=${Uri.encodeComponent(sni)}',
    ];
    if (streamed) {
      final String path = JsonX.text(params['path'], '/');
      query.add('path=${Uri.encodeComponent(path)}');
      final String streamHost = JsonX.text(params['host'], sni);
      if (streamHost.isNotEmpty) {
        query.add('host=${Uri.encodeComponent(streamHost)}');
      }
    }
    if (transport == 'xhttp' || transport == 'splithttp') {
      for (final String key in <String>['mode', 'extra']) {
        final dynamic value = params[key];
        final String text = value is Map || value is List
            ? jsonEncode(value)
            : JsonX.text(value);
        if (text.isNotEmpty) query.add('$key=${Uri.encodeComponent(text)}');
      }
    }
    if (transport == 'grpc') {
      final String service = JsonX.text(
        params['serviceName'] ?? params['service_name'],
      );
      if (service.isNotEmpty) {
        query.add('serviceName=${Uri.encodeComponent(service)}');
      }
    }
    for (final String key in <String>[
      'pbk',
      'sid',
      'spx',
      'headers',
      'authority',
      'headerType',
      'seed',
      'packetEncoding',
    ]) {
      final String value = JsonX.text(params[key]);
      if (value.isNotEmpty) {
        query.add('$key=${Uri.encodeComponent(value)}');
      }
    }
    final String flow = JsonX.text(params['flow']);
    if (flow.isNotEmpty) {
      query.add('flow=${Uri.encodeComponent(flow)}');
    }
    final String alpn = JsonX.text(params['alpn']);
    if (alpn.isNotEmpty) {
      query.add('alpn=${Uri.encodeComponent(alpn)}');
    }
    final String fp = JsonX.text(params['fp']);
    if (fp.isNotEmpty) {
      query.add('fp=${Uri.encodeComponent(fp)}');
    }
    if (JsonX.boolean(params['allowInsecure'])) {
      query.add('allowInsecure=1');
    }
    final String id = JsonX.text(params['id'] ?? params['uuid']);
    final String name = Uri.encodeComponent(node.name);
    return 'vless://$id@$host:${node.port}?${query.join('&')}#$name';
  }

  static const List<String> _coreTransports = <String>[
    'tcp',
    'ws',
    'grpc',
    'http',
    'h2',
    'quic',
    'httpupgrade',
    'xhttp',
    'splithttp',
    'mkcp',
    'kcp',
  ];

  static bool transportSupported(VpnNode node) {
    if (node.protocol != NodeProtocol.vless &&
        node.protocol != NodeProtocol.vmess &&
        node.protocol != NodeProtocol.trojan) {
      return true;
    }
    final String network = _networkOf(node);
    if (network.isEmpty) {
      return true;
    }
    return _coreTransports.contains(network);
  }

  static String _networkOf(VpnNode node) {
    final String fromParams = JsonX.text(node.params['network'])
        .trim()
        .toLowerCase();
    if (fromParams.isNotEmpty) {
      return fromParams;
    }
    final String raw = node.raw.trim();
    if (!raw.contains('://')) {
      return '';
    }
    try {
      final Uri? uri = Uri.tryParse(raw);
      final String type = (uri?.queryParameters['type'] ?? '')
          .trim()
          .toLowerCase();
      return type;
    } on FormatException {
      return '';
    }
  }

  static String _transportOf(Map<String, dynamic> params) {
    final String raw = JsonX.text(params['network']).trim().toLowerCase();
    if (raw.isNotEmpty && _transportKnown(params)) {
      return raw == 'h2' ? 'http' : raw;
    }
    if (JsonX.boolean(params['grpc'])) {
      return 'grpc';
    }
    if (JsonX.boolean(params['ws']) ||
        JsonX.text(params['ws-opts']).isNotEmpty) {
      return 'ws';
    }
    return 'tcp';
  }

  static String _hostForLink(String host) =>
      host.contains(':') && !host.startsWith('[') ? '[$host]' : host;

  static String _coreLinkFromNode(VpnNode node) {
    final String raw = node.raw.trim();
    if (raw.contains('://')) return raw;
    final Map<String, dynamic> params = node.params;
    String text(List<String> keys, [String fallback = '']) {
      for (final String key in keys) {
        final String value = JsonX.text(params[key]).trim();
        if (value.isNotEmpty) return value;
      }
      return fallback;
    }

    final String host = node.host.contains(':') && !node.host.startsWith('[')
        ? '[${node.host}]'
        : node.host;
    final String name = Uri.encodeComponent(node.name);
    final String username = text(<String>['username', 'user']);
    final String password = text(<String>['password', 'pass', 'psk']);
    final String sni = text(<String>['sni', 'servername', 'server_name'], node.host);
    final bool insecure = JsonX.boolean(params['allowInsecure']) ||
        JsonX.boolean(params['skip-cert-verify']) ||
        JsonX.boolean(params['insecure']);
    String auth(String user, String pass) {
      if (user.isEmpty) return '';
      return pass.isEmpty
          ? '${Uri.encodeComponent(user)}@'
          : '${Uri.encodeComponent(user)}:${Uri.encodeComponent(pass)}@';
    }

    String withSni(String base) {
      final List<String> query = <String>[
        if (sni.isNotEmpty) 'sni=${Uri.encodeQueryComponent(sni)}',
        if (insecure) 'insecure=1',
      ];
      return query.isEmpty ? '$base#$name' : '$base?${query.join('&')}#$name';
    }

    switch (node.protocol) {
      case NodeProtocol.juicity:
        final String uuid = text(<String>['uuid', 'id']);
        if (uuid.isNotEmpty) {
          return withSni(
            'juicity://${Uri.encodeComponent(uuid)}:${Uri.encodeComponent(password)}@$host:${node.port}',
          );
        }
        break;
      case NodeProtocol.shadowquic:
        return withSni(
          'shadowquic://${auth(username, password)}$host:${node.port}',
        );
      case NodeProtocol.openconnect:
        return withSni(
          'openconnect://${auth(username, password)}$host:${node.port}',
        );
      case NodeProtocol.sstp:
        return withSni('sstp://${auth(username, password)}$host:${node.port}');
      case NodeProtocol.masque:
        final String key = text(<String>['privateKey', 'private_key', 'key']);
        if (key.isNotEmpty) {
          return withSni(
            'masque://${Uri.encodeComponent(key)}@$host:${node.port}',
          );
        }
        break;
      case NodeProtocol.dnsTunnel:
        final String type = text(<String>['type'], 'dnstt').toLowerCase();
        final String scheme = <String>{'dnstt', 'masterdns', 'soar', 'dnst'}
                .contains(type)
            ? type
            : 'dnstt';
        final List<String> query = <String>[
          if (text(<String>['pubkey', 'public_key', 'publicKey']).isNotEmpty)
            'pubkey=${Uri.encodeQueryComponent(text(<String>['pubkey', 'public_key', 'publicKey']))}',
          if (text(<String>['key', 'encryption_key']).isNotEmpty)
            'key=${Uri.encodeQueryComponent(text(<String>['key', 'encryption_key']))}',
          if (text(<String>['resolvers', 'resolver']).isNotEmpty)
            'resolvers=${Uri.encodeQueryComponent(text(<String>['resolvers', 'resolver']))}',
          if (scheme == 'dnstt') 'domain=${Uri.encodeQueryComponent(node.host)}',
        ];
        return query.isEmpty
            ? '$scheme://$host:${node.port}#$name'
            : '$scheme://$host:${node.port}?${query.join('&')}#$name';
      case NodeProtocol.gooseRelay:
        final String key = text(<String>['key', 'tunnel_key', 'tunnelKey']);
        final String script = text(<String>['script', 'script_keys']);
        final List<String> query = <String>[
          if (script.isNotEmpty) 'script=${Uri.encodeQueryComponent(script)}',
          if (sni.isNotEmpty && sni != node.host)
            'sni=${Uri.encodeQueryComponent(sni)}',
        ];
        final String base = key.isEmpty
            ? 'gooserelay://$host:${node.port}'
            : 'gooserelay://${Uri.encodeComponent(key)}@$host:${node.port}';
        return query.isEmpty ? '$base#$name' : '$base?${query.join('&')}#$name';
      case NodeProtocol.shadowsocksConfig:
        final String configUrl = text(<String>['configUrl', 'url']);
        if (configUrl.startsWith('ssconf://')) return configUrl;
        break;
      case NodeProtocol.direct:
        return 'direct://$host:${node.port}#$name';
      case NodeProtocol.tor:
        return 'tor://#$name';
      default:
        break;
    }

    if (!raw.startsWith('{')) return '';
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return '';
    }
    if (decoded is! Map) return '';
    final Map<String, dynamic> item = JsonX.asMap(decoded);
    String type = JsonX.text(item['type']).toLowerCase();
    if (type == 'openvpn') type = 'openvpn-client';
    if (type == 'sstp') type = 'sstp-client';
    if (type == 'ikev2') type = 'ikev2-client';
    item['type'] = type;
    item['tag'] = node.name;
    item.remove('name');
    if (node.host.endsWith('.local') &&
        <String>{'tor', 'tailscale', 'direct'}.contains(type)) {
      item.remove('server');
      item.remove('server_port');
      item.remove('port');
    } else {
      item['server'] = node.host;
      item['server_port'] = node.port;
      item.remove('port');
    }
    final String itemSni = JsonX.text(
      item['sni'] ?? item['servername'] ?? item['server-name'] ?? item['server_name'],
    );
    if (itemSni.isNotEmpty && item['tls'] == null) {
      item['tls'] = <String, dynamic>{
        'enabled': true,
        'server_name': itemSni,
        if (insecure) 'insecure': true,
      };
    }
    for (final String key in <String>[
      'sni', 'servername', 'server-name', 'server_name', 'udp',
      'skip-cert-verify', 'client-fingerprint', 'allowInsecure',
    ]) {
      item.remove(key);
    }
    if (item['congestion-controller'] != null) {
      item['congestion_control'] = item.remove('congestion-controller');
    }
    if (item['udp-relay-mode'] != null) {
      item['udp_relay_mode'] = item.remove('udp-relay-mode');
    }
    const Set<String> endpointTypes = <String>{
      'wireguard', 'awg', 'openvpn-client', 'openconnect', 'sstp-client',
      'ikev2-client', 'tailscale', 'masque-client',
    };
    return jsonEncode(<String, dynamic>{
      endpointTypes.contains(type) ? 'endpoints' : 'outbounds': <dynamic>[item],
    });
  }

  static String _linkFromNode(VpnNode node) {
    final Map<String, dynamic> params = node.params;
    final String host = _hostForLink(node.host);
    final int port = node.port;
    final String name = Uri.encodeComponent(node.name);

    String text(List<String> keys, [String fallback = '']) {
      for (final String key in keys) {
        final String value = JsonX.text(params[key]);
        if (value.isNotEmpty) {
          return value;
        }
      }
      return fallback;
    }

    List<String> queryOf(List<String> keys) {
      final List<String> query = <String>[];
      for (final String key in keys) {
        final Object? raw = params[key];
        final String value = raw is Map || raw is List
            ? jsonEncode(raw)
            : JsonX.text(raw);
        if (value.isNotEmpty) {
          query.add('$key=${Uri.encodeQueryComponent(value)}');
        }
      }
      return query;
    }

    String withQuery(String base, List<String> query) =>
        query.isEmpty ? '$base#$name' : '$base?${query.join('&')}#$name';

    List<String> streamQuery({required bool trojanStyle}) {
      final String transport = _transportOf(params);
      final String security = text(<String>[
        'security',
      ], trojanStyle ? 'tls' : 'none');
      final List<String> query = <String>[
        'security=$security',
        'type=$transport',
        'sni=${Uri.encodeQueryComponent(text(<String>['sni'], node.host))}',
      ];
      if (transport == 'ws' ||
          transport == 'http' ||
          transport == 'httpupgrade' ||
          transport == 'xhttp' ||
          transport == 'splithttp') {
        query.add(
          'path=${Uri.encodeQueryComponent(text(<String>['path'], '/'))}',
        );
        final String streamHost = text(<String>['host']);
        if (streamHost.isNotEmpty) {
          query.add('host=${Uri.encodeQueryComponent(streamHost)}');
        }
      }
      if (transport == 'grpc') {
        query.addAll(queryOf(<String>['serviceName', 'authority', 'mode']));
      }
      if (transport == 'xhttp' || transport == 'splithttp') {
        query.addAll(queryOf(<String>['mode', 'extra']));
      }
      query.addAll(
        queryOf(<String>[
          'pbk',
          'sid',
          'spx',
          'flow',
          'alpn',
          'fp',
          'headers',
          'headerType',
          'seed',
          'packetEncoding',
        ]),
      );
      if (JsonX.boolean(params['allowInsecure'])) {
        query.add('allowInsecure=1');
      }
      return query;
    }

    switch (node.protocol) {
      case NodeProtocol.vless:
        return _vlessLink(node, _transportOf(params));
      case NodeProtocol.vmess:
        final String transport = _transportOf(params);
        final String headerType = text(<String>['type', 'headerType']);
        return 'vmess://${base64Encode(utf8.encode(jsonEncode(<String, dynamic>{
          'v': '2',
          'ps': node.name,
          'add': node.host,
          'port': '$port',
          'id': text(<String>['id', 'uuid']),
          'aid': '${JsonX.integer(params['alterId'])}',
          'scy': text(<String>['method', 'cipher'], 'auto'),
          'net': transport,
          'type': headerType.isEmpty || headerType == 'vmess' ? (transport == 'xhttp' ? text(<String>['mode'], 'auto') : 'none') : headerType,
          'host': text(<String>['host'], node.host),
          'path': transport == 'grpc' ? text(<String>['serviceName', 'path']) : text(<String>['path'], '/'),
          'tls': text(<String>['security']) == 'tls' || text(<String>['tls']) == 'tls' ? 'tls' : '',
          'sni': text(<String>['sni'], node.host),
          'alpn': text(<String>['alpn']),
          'fp': text(<String>['fp']),
          if (text(<String>['extra']).isNotEmpty) 'extra': text(<String>['extra']),
          if (text(<String>['fragment']).isNotEmpty) 'fragment': text(<String>['fragment']),
          if (JsonX.boolean(params['allowInsecure'])) 'allowInsecure': true,
        })))}';
      case NodeProtocol.trojan:
        return withQuery(
          'trojan://${Uri.encodeComponent(text(<String>['password']))}@$host:$port',
          streamQuery(trojanStyle: true),
        );
      case NodeProtocol.shadowsocks:
        final String user = base64Encode(
          utf8.encode(
            '${text(<String>['method', 'cipher'], 'aes-256-gcm')}:'
            '${text(<String>['password'])}',
          ),
        );
        final List<String> query = queryOf(<String>['plugin']);
        final String uot = text(<String>['uot']);
        if (uot == '1' || uot.toLowerCase() == 'true') {
          query.add('uot=1');
        }
        return withQuery('ss://$user@$host:$port', query);
      case NodeProtocol.hysteria2:
        final bool v1 = text(<String>['hysteriaVersion']) == '1';
        final List<String> query = <String>[
          'sni=${Uri.encodeQueryComponent(text(<String>['sni'], node.host))}',
          ...queryOf(<String>[
            'obfs',
            'obfs-password',
            'mport',
            'hop-interval',
            'alpn',
            'up',
            'down',
            'protocol',
          ]),
        ];
        if (JsonX.boolean(params['allowInsecure'])) {
          query.add('insecure=1');
        }
        return withQuery(
          '${v1 ? 'hysteria' : 'hysteria2'}://'
          '${Uri.encodeComponent(text(<String>['password']))}@$host:$port',
          query,
        );
      case NodeProtocol.tuic:
        final List<String> query = <String>[
          'sni=${Uri.encodeQueryComponent(text(<String>['sni'], node.host))}',
          ...queryOf(<String>[
            'congestion_control',
            'udp_relay_mode',
            'alpn',
            'heartbeat',
          ]),
        ];
        if (text(<String>['reduce-rtt']) == 'true' ||
            JsonX.boolean(params['zero_rtt_handshake'])) {
          query.add('reduce-rtt=true');
        }
        if (JsonX.boolean(params['allowInsecure'])) {
          query.add('allow-insecure=true');
        }
        if (JsonX.boolean(params['disableSni'])) {
          query.add('disable-sni=true');
        }
        return withQuery(
          'tuic://${text(<String>['id', 'uuid'])}:'
          '${Uri.encodeComponent(text(<String>['password']))}@$host:$port',
          query,
        );
      case NodeProtocol.ssh:
        final String user = Uri.encodeComponent(
          text(<String>['username', 'user']),
        );
        final String pass = text(<String>['password']);
        final String auth = pass.isEmpty
            ? user
            : '$user:${Uri.encodeComponent(pass)}';
        final List<String> query = <String>[];
        final String pk = text(<String>[
          'privateKey',
          'pk',
          'private_key',
          'private-key',
        ]);
        if (pk.isNotEmpty) {
          query.add('pk=${Uri.encodeQueryComponent(pk)}');
        }
        final String hk = text(<String>['hostKey', 'hk', 'host_key']);
        if (hk.isNotEmpty) {
          query.add('hk=${Uri.encodeQueryComponent(hk)}');
        }
        return withQuery('ssh://$auth@$host:$port', query);
      case NodeProtocol.naive:
        final String user = Uri.encodeComponent(text(<String>['username']));
        final String pass = text(<String>['password']);
        final String auth = pass.isEmpty
            ? user
            : '$user:${Uri.encodeComponent(pass)}';
        final String scheme = JsonX.boolean(params['quic'])
            ? 'naive+quic'
            : 'naive+https';
        return withQuery('$scheme://$auth@$host:$port', <String>[
          'sni=${Uri.encodeQueryComponent(text(<String>['sni'], node.host))}',
        ]);
      case NodeProtocol.anytls:
        final List<String> query = <String>[
          'sni=${Uri.encodeQueryComponent(text(<String>['sni'], node.host))}',
          ...queryOf(<String>['alpn', 'padding']),
        ];
        if (JsonX.boolean(params['allowInsecure'])) {
          query.add('insecure=true');
        }
        return withQuery(
          'anytls://${Uri.encodeComponent(text(<String>['password']))}@$host:$port',
          query,
        );
      case NodeProtocol.mieru:
        final List<String> query = <String>[
          'transport=${text(<String>['transport'], 'TCP').toUpperCase()}',
          ...queryOf(<String>['multiplexing', 'handshakeMode']),
        ];
        return withQuery(
          'mieru://${Uri.encodeComponent(text(<String>['username']))}:'
          '${Uri.encodeComponent(text(<String>['password']))}@$host:$port',
          query,
        );
      case NodeProtocol.socks:
        final String user = Uri.encodeComponent(text(<String>['username']));
        final String pass = text(<String>['password']);
        final String auth = user.isEmpty
            ? ''
            : (pass.isEmpty ? '$user@' : '$user:${Uri.encodeComponent(pass)}@');
        return 'socks5://$auth$host:$port#$name';
      case NodeProtocol.http:
        final String user = Uri.encodeComponent(text(<String>['username']));
        final String pass = text(<String>['password']);
        final String auth = user.isEmpty
            ? ''
            : (pass.isEmpty ? '$user@' : '$user:${Uri.encodeComponent(pass)}@');
        final bool tls =
            text(<String>['security']) == 'tls' || JsonX.boolean(params['tls']);
        return withQuery(
          '${tls ? 'https' : 'http'}://$auth$host:$port',
          tls
              ? <String>[
                  'sni=${Uri.encodeQueryComponent(text(<String>['sni'], node.host))}',
                  if (JsonX.boolean(params['allowInsecure'])) 'insecure=true',
                ]
              : const <String>[],
        );
      case NodeProtocol.snell:
        final List<String> query = queryOf(<String>[
          'version',
          'obfs',
          'obfs-host',
        ]);
        return withQuery(
          'snell://${Uri.encodeComponent(text(<String>['password', 'psk']))}@$host:$port',
          query,
        );
      case NodeProtocol.shadowtls:
      case NodeProtocol.hysteria:
      case NodeProtocol.openvpn:
      case NodeProtocol.openconnect:
      case NodeProtocol.sstp:
      case NodeProtocol.ikev2:
      case NodeProtocol.masque:
      case NodeProtocol.juicity:
      case NodeProtocol.shadowquic:
      case NodeProtocol.trusttunnel:
      case NodeProtocol.tailscale:
      case NodeProtocol.tor:
      case NodeProtocol.dnsTunnel:
      case NodeProtocol.direct:
      case NodeProtocol.gooseRelay:
      case NodeProtocol.shadowsocksConfig:
        return _coreLinkFromNode(node);
      case NodeProtocol.wireguard:
      case NodeProtocol.amnezia:
      case NodeProtocol.clash:
        return '';
    }
  }

  static String _nodeLabel(VpnNode node) => 'مسیر انتخابی آمبرلا';

  String _dirOf(String path) {
    final int index = path.lastIndexOf(Platform.pathSeparator);
    return index <= 0 ? path : path.substring(0, index);
  }

  String _coreLogPath(LaunchPlan plan) =>
      '${plan.runDir}${Platform.pathSeparator}'
      '${plan.cores.first.name}-core.log';

  final Set<Process> _preparingProcesses = <Process>{};

  Future<bool> _launch(LaunchPlan plan) async {
    if (_cancelRequested || _disposed) return false;
    _lastLaunchUnusable = false;
    if (!plan.tun ||
        plan.systemProxy ||
        plan.proxyPort != 0 ||
        plan.readinessPort != 0) {
      const String message =
          'اتصال فقط با تونل کامل مجاز است؛ طرح پروکسی جایگزین رد شد.';
      _log.add(message, level: 'error');
      return false;
    }
    if (_coreProcesses.isNotEmpty || _runningPids.isNotEmpty) {
      await _stopCores();
    }
    final int preparationEpoch = _connectionEpoch;
    final Directory runDir = Directory(plan.runDir);
    await runDir.create(recursive: true);
    final CoreLaunch core = plan.cores.first;
    final String coreLog = _coreLogPath(plan);

    final String settingsPath =
        '${plan.runDir}${Platform.pathSeparator}${AppConfig.coreSettingsFile}';
    _activeChain = _settings.chain;
    if (_activeChain.licenseKey.isNotEmpty) {
      _networkSecrets.add(_activeChain.licenseKey);
    }
    if (_settings.lanSharingPassword.trim().isNotEmpty) {
      _networkSecrets.add(_settings.lanSharingPassword.trim());
    }
    final int configuredMixedPort = _configuredMixedPort;
    final int effectivePort = plan.proxyPort > 0
        ? plan.proxyPort
        : configuredMixedPort;
    final String proxySecret = _settings.lanSharingPassword.trim();
    final bool localAuthEnabled =
        _settings.localProxyAuth && proxySecret.isNotEmpty;
    _activePlanTun = plan.tun;
    _activeMixedPort = effectivePort;
    _activeLocalProxyOpen = !plan.tun || _settings.localProxyInVpn;
    _activeLocalProxySecret = localAuthEnabled ? proxySecret : '';
    _launchedFilterSignature = _contentFilter.effectSignature;
    await File(settingsPath).writeAsString(
      jsonEncode(
        DirectProfile.sessionSettings(
          _activeNode,
          UmbrellaCore.settingsJson(
            tun: plan.tun,
            systemProxy: false,
            port: effectivePort,
            logFile: coreLog,
            networkSettings: _settings,
            contentFilter: _contentFilter,
            batterySaving: _batterySaving,
          ),
        ),
      ),
      flush: true,
    );

    final List<String> originalLinks = await File(plan.linksPath).readAsLines();
    final PreparedLinks prepared = await LinkPreparation.prepare(
      originalLinks.where((String line) => line.trim().isNotEmpty).toList(),
      resolveEndpoints: _settings.antiShutdownMode,
      expandEndpoints: _settings.antiShutdownMode,
      budget: const Duration(seconds: 4),
      dohLookup: AntiShutdown.resolveViaDoh,
    );
    if (_settings.antiShutdownMode && prepared.links.length > 1) {
      _log.add(
        'حالت اینترنت ملی: ${Fa.num(prepared.links.length)} ورودی '
        '(نام میزبان و نشانی های آی پی با نام امن سرور) برای هسته آماده شد.',
      );
    }
    if (_cancelRequested || _disposed || preparationEpoch != _connectionEpoch)
      return false;
    final File sessionLinks = File(
      '${plan.runDir}${Platform.pathSeparator}prepared-links.txt',
    );
    await sessionLinks.writeAsString(
      '${prepared.links.join('\n')}\n',
      flush: true,
    );

    final ContentBlockServer? blockServer =
        (_contentFilter.hasActiveRules || _settings.httpsAdFilter)
        ? await ensureBlockServerStarted()
        : null;
    final ({int? filterPort, int? egressPort, String secret, bool broadMode})
    httpsCfg = await _prepareHttpsFilterForSession();
    await _provisioner.ensureDataRuleSets(
      extraDataDir: '${plan.runDir}${Platform.pathSeparator}data',
    );
    final File runtime;
    try {
      runtime = await CoreRuntime.compile(
        executable: core.exe,
        workDir: core.workDir,
        runDir: plan.runDir,
        linksPath: sessionLinks.path,
        settingsPath: settingsPath,
        stickyMinutes: _settings.stickyMinutes,
        blockPagePort: (blockServer != null && blockServer.proxyPort > 0)
            ? blockServer.proxyPort
            : null,
        httpsFilterPort: httpsCfg.filterPort,
        httpsFilterEgressPort: httpsCfg.egressPort,
        httpsFilterSecret: httpsCfg.secret,
        httpsFilterBroadMode: httpsCfg.broadMode,
        localRuleSetPaths: _provisioner.localRuleSetPaths,
        cancelled: () =>
            _cancelRequested ||
            _disposed ||
            preparationEpoch != _connectionEpoch,
        onStarted: _preparingProcesses.add,
        onFinished: _preparingProcesses.remove,
      );
    } on Exception catch (error) {
      if (!_cancelRequested)
        _log.add(
          'ساخت پیکربندی اجرایی هسته ناموفق بود: $error',
          level: 'error',
        );
      return false;
    }
    final List<String> args = <String>[
      'srun',
      '-c',
      runtime.path,
      '-D',
      plan.runDir,
    ];
    if (_cancelRequested || _disposed || preparationEpoch != _connectionEpoch)
      return false;

    try {
      if (CliSession.wanted(_settings) && Platform.isWindows) {
        final String sessionPath = await CliSession.writeSession(
          CliSessionFile(
            exe: core.exe,
            args: args,
            workDir: core.workDir,
            coreName: core.binaryName,
            logPath: coreLog,
            title: CliSession.connectionTitle,
          ),
          plan.runDir,
        );
        final bool opened = await CliSession.openWindow(
          session: sessionPath,
          title: CliSession.connectionTitle,
        );
        if (!opened) {
          _log.add(
            'پنجره فرمان هسته باز نشد؛ هسته بدون پنجره اجرا می شود.',
            level: 'warning',
          );
        } else {
          _log.add(
            'هسته در پنجره فرمان اجرا شد (پورت ${Fa.num(plan.proxyPort)})',
          );
          _runningBinaries.add(core.binaryName);
          _log.add('فایل تنظیمات هسته: $settingsPath');
          return true;
        }
      }

      final Process process = await Process.start(
        core.exe,
        args,
        workingDirectory: core.workDir,
        environment: UmbrellaCore.ownerEnvironment(),
        runInShell: false,
      );
      unawaited(_native.attachCoreJob(process.pid));
      if (_cancelRequested ||
          _disposed ||
          preparationEpoch != _connectionEpoch) {
        process.kill();
        await process.exitCode.timeout(
          const Duration(seconds: 3),
          onTimeout: () => -1,
        );
        return false;
      }
      final bool started = await _track(process, core, coreLog);
      _log.add('فایل تنظیمات هسته: $settingsPath');
      return started;
    } on ProcessException catch (error) {
      _log.add(
        'اجرای ${core.binaryName} ناموفق بود: ${error.message} '
        '(کد ${Fa.num(error.errorCode)})',
        level: 'error',
        details: <LogDetail>[
          LogDetail(
            title: 'فرمان اجرا و مسیرها',
            text: <String>[
              'برنامه: ${core.binaryName}',
              'مسیر: ${core.exe}',
              'پوشه اجرا: ${core.workDir}',
              'کد خطای ویندوز: ${Fa.num(error.errorCode)}',
              'نوع خطا: ${error.runtimeType}',
              if (args.isNotEmpty) 'آرگومان ها: ${args.join(' ')}',
            ].join('\n'),
          ),
          LogDetail(
            title: 'آیا فایل اجرایی هست؟',
            text: await _executableState(core.exe),
          ),
        ],
      );
      _log.add('مسیر هسته: ${core.exe}', level: 'error');
      _logLaunchHint(error.errorCode);
      return false;
    } on FileSystemException catch (error) {
      _log.add(
        'اجرای ${core.binaryName} ناموفق بود: ${error.message}',
        level: 'error',
        details: <LogDetail>[
          LogDetail(
            title: 'فرمان اجرا و مسیرها',
            text: <String>[
              'برنامه: ${core.binaryName}',
              'مسیر: ${core.exe}',
              'پوشه اجرا: ${core.workDir}',
              'مسیر مشکل دار: ${error.path ?? 'نامشخص'}',
              'آیا فایل اجرایی هست؟ ${await _executableState(core.exe)}',
            ].join('\n'),
          ),
        ],
      );
      _log.add('مسیر هسته: ${core.exe}', level: 'error');
      return false;
    }
  }

  List<String> _binaryCandidates(String binary) => <String>[
    '${_provisioner.appDir}${Platform.pathSeparator}$binary',
    '${_provisioner.bundledDir}${Platform.pathSeparator}$binary',
    '${_provisioner.bundledDir}${Platform.pathSeparator}umbrella'
        '${Platform.pathSeparator}$binary',
    '${_provisioner.bundledDir}${Platform.pathSeparator}bin'
        '${Platform.pathSeparator}$binary',
    '${_provisioner.binDir}${Platform.pathSeparator}$binary',
  ];

  String _whyNoUsableServer() {
    final List<VpnNode> disabled = _nodes
        .where((VpnNode node) => node.disabled)
        .toList();
    final List<VpnNode> noHost = _nodes
        .where((VpnNode node) => node.host.trim().isEmpty)
        .toList();
    final List<VpnNode> notUsable = _nodes
        .where((VpnNode node) => !usable(node))
        .toList();
    return <String>[
      'کل مسیرها: ${Fa.num(_nodes.length)}',
      'غیرفعال شده: ${Fa.num(disabled.length)}',
      'ناقص: ${Fa.num(noHost.length)}',
      'ناسازگار با این نسخه: ${Fa.num(notUsable.length)}',
    ].join('\n');
  }

  String _protocolBreakdown() {
    if (_nodes.isEmpty) {
      return 'هیچ مسیری خوانده نشده است.';
    }
    final int ready = _nodes
        .where((VpnNode node) => usable(node) && !node.disabled && RelayVariants.allowed(node, _settings.antiShutdownMode))
        .length;
    return <String>[
      'مسیرهای دریافت شده: ${Fa.num(_nodes.length)}',
      'مسیرهای قابل استفاده: ${Fa.num(ready)}',
    ].join('\n');
  }

  Future<String> _executableState(String path) async {
    try {
      final File file = File(path);
      if (!await file.exists()) {
        return 'فایل وجود ندارد: $path';
      }
      final FileStat stat = await file.stat();
      final double mb = stat.size / (1024 * 1024);
      return 'هست (${Fa.num(mb.toStringAsFixed(1)).replaceAll('.', '٫')} مگابایت، آخرین تغییر: '
          '${Fa.dateTime(stat.modified)})';
    } on FileSystemException catch (error) {
      return 'وضعیت فایل خوانده نشد: ${error.message}';
    }
  }

  Future<bool> _track(Process process, CoreLaunch core, String coreLog) async {
    _coreProcesses[core.name] = process;
    _runningPids.add(process.pid);
    _runningBinaries.add(core.binaryName);
    final File logFile = File(coreLog);
    await logFile.parent.create(recursive: true);
    final IOSink sink = logFile.openWrite(mode: FileMode.write);
    bool sinkClosed = false;
    Future<void>? closingSink;
    void writeLogBytes(List<int> data) {
      if (!sinkClosed) {
        try {
          sink.add(data);
        } catch (_) {}
      }
    }

    final StreamSubscription<List<int>> stdoutSub = process.stdout.listen(
      writeLogBytes,
      onError: (Object _) {},
    );
    final StreamSubscription<List<int>> stderrSub = process.stderr.listen(
      writeLogBytes,
      onError: (Object _) {},
    );

    Future<void> closeSinkSafely() {
      return closingSink ??= () async {
        try {
          await Future.wait<void>(<Future<void>>[
            stdoutSub.asFuture<void>().timeout(
              const Duration(milliseconds: 150),
              onTimeout: () {},
            ),
            stderrSub.asFuture<void>().timeout(
              const Duration(milliseconds: 150),
              onTimeout: () {},
            ),
          ]);
        } catch (_) {}
        sinkClosed = true;
        try {
          await stdoutSub.cancel();
        } catch (_) {}
        try {
          await stderrSub.cancel();
        } catch (_) {}
        try {
          await sink.flush();
        } catch (_) {}
        try {
          await sink.close();
        } catch (_) {}
      }();
    }

    final int? exited = await Future.any<int?>(<Future<int?>>[
      process.exitCode,
      Future<int?>.delayed(const Duration(milliseconds: 60), () => null),
    ]);
    if (exited != null) {
      if (identical(_coreProcesses[core.name], process))
        _coreProcesses.remove(core.name);
      _runningPids.remove(process.pid);
      await closeSinkSafely();
      await _reportCoreExit(core, coreLog, exited, pid: process.pid);
      return false;
    }

    unawaited(
      process.exitCode.then((int code) async {
        await closeSinkSafely();
        if (identical(_coreProcesses[core.name], process)) {
          _coreProcesses.remove(core.name);
        }
        _runningPids.remove(process.pid);
        if (_runningPids.isEmpty) {
          _runningBinaries.clear();
        }
        if (_reportedExitFor == code) {
          _reportedExitFor = null;
          return;
        }
        if (_stoppingOwnCore) {
          return;
        }
        final String full = await _readLogFull(coreLog);
        final String goHeadline = WindowsCrash.goCrashHeadline(full);
        final String crashReason = UmbrellaCore.describeWindowsExitCode(code);
        final String winEvent =
            (code != 0 && (full.trim().isEmpty || crashReason.isNotEmpty))
            ? await WindowsCrash.lookupApplicationError(process.pid)
            : '';
        final List<LogDetail> extraDetails = <LogDetail>[
          if (goHeadline.isNotEmpty)
            LogDetail(title: 'جزئیات خرابی هسته', text: goHeadline),
          if (winEvent.isNotEmpty)
            LogDetail(title: 'رویداد خطای ویندوز (شناسه ۱۰۰۰)', text: winEvent),
        ];
        _log.add(
          crashReason.isNotEmpty
              ? '${core.binaryName}: $crashReason'
              : winEvent.isNotEmpty
              ? winEvent
              : goHeadline.isNotEmpty
              ? 'هسته آمبرلا با خطای داخلی متوقف شد (کد خروج ${Fa.num(code)}).'
              : 'هسته آمبرلا بسته شد (کد خروج ${Fa.num(code)}).',
          level:
              (crashReason.isNotEmpty ||
                  goHeadline.isNotEmpty ||
                  winEvent.isNotEmpty)
              ? 'error'
              : 'warning',
          details: extraDetails,
        );
      }),
    );
    if (_cancelRequested || _disposed) return false;
    _log.add('هسته آمبرلا اجرا شد (شناسه ${Fa.num(process.pid)}).');
    return true;
  }

  Future<bool> _freeCorePortsWithRetry() async {
    if ((await _heldPorts(UmbrellaCore.allPorts)).isEmpty) {
      return true;
    }
    const List<Duration> gaps = <Duration>[
      Duration(milliseconds: 200),
      Duration(milliseconds: 400),
      Duration(milliseconds: 800),
      Duration(milliseconds: 1500),
    ];
    for (int attempt = 0; attempt < gaps.length; attempt++) {
      if (await _freeCorePorts()) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if ((await UmbrellaCore.heldReservedPorts()).isEmpty &&
            (await _heldPorts(UmbrellaCore.appPorts)).isEmpty) {
          return true;
        }
      }
      await Future<void>.delayed(gaps[attempt]);
    }
    return _freeCorePorts();
  }

  Future<bool> _freeCorePorts() async {
    List<int> held = await UmbrellaCore.heldReservedPorts();
    final List<int> defaultAppHeld = await _heldPorts(UmbrellaCore.appPorts);
    final List<int> extraAppPorts = <int>[
      if (!UmbrellaCore.appPorts.contains(_configuredMixedPort))
        _configuredMixedPort,
      if (_settings.allowConnectionFromLan &&
          LanSharing.isValidPort(_settings.lanSharingPort) &&
          !UmbrellaCore.appPorts.contains(_settings.lanSharingPort) &&
          _settings.lanSharingPort != _configuredMixedPort)
        _settings.lanSharingPort,
    ];
    final List<int> appHeld = extraAppPorts.isEmpty
        ? defaultAppHeld
        : <int>[...defaultAppHeld, ...await _heldPorts(extraAppPorts)];
    if (held.isEmpty && appHeld.isEmpty) {
      return true;
    }
    if (held.isEmpty) {
      final int killed = await _killOwnCores();
      if (await _waitForPorts(appHeld)) {
        _log.add(
          'پورت پروکسی از اجرای قبلی باز مانده بود و آزاد شد'
          '${killed > 0 ? ' (${Fa.num(killed)} فرایند)' : ''}.',
          level: 'warning',
        );
        return true;
      }
    }

    final int own = await _killOwnCores();
    _orphansKilled += own;
    if (await _waitForPorts(held)) {
      _log.add(
        'پورت هسته از اجرای قبلی باز مانده بود و آزاد شد'
        '${_orphansKilled > 0 ? ' (${Fa.num(_orphansKilled)} فرایند)' : ''}.',
        level: 'warning',
      );
      _orphansKilled = 0;
      return true;
    }

    held = await UmbrellaCore.heldReservedPorts();
    final List<PortHolder> holders = await UmbrellaCore.holders(
      held,
      native: _native,
    );
    final List<PortHolder> cores = holders
        .where((PortHolder holder) => holder.isForeignCore)
        .toList();
    final List<PortHolder> strangers = holders
        .where((PortHolder holder) => !holder.isForeignCore)
        .toList();

    if (cores.isNotEmpty && _settings.freeCorePorts) {
      final String names = cores
          .map((PortHolder holder) => holder.label)
          .join('، ');
      _log.add(
        'برنامه دیگری پورت هسته را گرفته بود ($names)؛ خودکار بسته شد تا '
        'اتصال ممکن شود.',
        level: 'warning',
        details: <LogDetail>[
          LogDetail(title: 'چه چیزی بسته شد', text: _holderText(cores)),
          LogDetail(
            title: 'چرا',
            text:
                'هسته آمبرلا پورت های ثابت ۱۷۰۷۸ و ۱۶۷۵۶ را می خواهد و '
                'راهی برای عوض کردنشان ندارد؛ تا وقتی برنامه دیگری روی آن '
                'ها گوش می دهد، هسته اصلا بالا نمی آید.\n'
                'اگر نمی خواهید برنامه دیگری بسته شود، در تنظیمات '
                '«آزادسازی خودکار پورت های هسته» را خاموش کنید.',
          ),
        ],
      );
      for (int round = 0; round < 3; round++) {
        final List<PortHolder> current = await UmbrellaCore.holders(
          await UmbrellaCore.heldReservedPorts(),
          native: _native,
        );
        final List<PortHolder> stillCores = current
            .where((PortHolder holder) => holder.holdsPortAgainstUs)
            .toList();
        for (final PortHolder holder in current) {
          if (!holder.holdsPortAgainstUs && !holder.isOurs) {
            await _native.killPid(holder.pid);
          }
        }
        if (stillCores.isEmpty) {
          if (await _waitForPorts(held, timeout: const Duration(seconds: 3))) {
            return true;
          }
          continue;
        }
        for (final PortHolder holder in stillCores) {
          await _native.killPid(holder.pid);
        }
        if (await _waitForPorts(held, timeout: const Duration(seconds: 3))) {
          return true;
        }
        if (round < 2) {
          _log.add(
            'پورت هسته هنوز گرفته بود؛ دوباره بررسی و آزادسازی می شود '
            '(تلاش ${Fa.num(round + 2)} از ۳).',
            level: 'warning',
          );
        }
      }
      if (await _waitForPorts(held)) {
        return true;
      }
    }

    final List<int> still = await UmbrellaCore.heldReservedPorts();
    if (still.isEmpty) {
      return true;
    }
    final String ports = still.map((int port) => Fa.num(port)).join('، ');
    final String names = strangers
        .map((PortHolder holder) => holder.label)
        .join('، ');
    final bool blockedByStranger = strangers.isNotEmpty;
    _log.add(
      'پورت $ports آزاد نشد و هسته برای کار به همان ها نیاز دارد.'
      '${names.isEmpty ? '' : ' (در اختیار: $names)'}',
      level: 'error',
      details: <LogDetail>[
        LogDetail(
          title: 'پورت های هسته در همین لحظه',
          text: <String>[
            for (final int port in UmbrellaCore.reservedPorts)
              '${Fa.num(port)}: '
                  '${still.contains(port) ? 'گرفته شده' : 'آزاد'}',
          ].join('\n'),
        ),
        if (holders.isNotEmpty)
          LogDetail(title: 'برنامه های صاحب پورت', text: _holderText(holders)),
        LogDetail(
          title: 'چرا خودکار بسته نشد',
          text: blockedByStranger
              ? 'این برنامه ها هسته فیلترشکن نیستند (یا ویندوز اجازه بستنشان '
                    'را نداد)، پس برنامه عمداً آن ها را نبست. اگر می دانید کار '
                    'همان برنامه را مختل نمی کند، خودتان ببندیدش و دوباره وصل '
                    'شوید.'
              : _settings.freeCorePorts
              ? 'برنامه تلاش کرد صاحب پورت را ببندد ولی پورت آزاد نشد؛ '
                    'احتمالاً ویندوز اجازه نداد. برنامه را با دسترسی مدیر '
                    'اجرا کنید.'
              : '«آزادسازی خودکار پورت های هسته» در تنظیمات خاموش است. '
                    'با روشن کردن آن، آمبرلا خودش برنامه مزاحم را می بندد.',
        ),
      ],
    );
    return false;
  }

  Future<int> _killOwnCores() async {
    int killed = 0;
    for (final String binary in <String>[
      umbrellaCliBinary,
      UmbrellaCore.engineBinary,
      UmbrellaCore.adminBinary,
    ]) {
      killed += await _native.killByName(binary);
    }
    return killed;
  }

  Future<List<int>> _heldPorts(List<int> ports) async {
    final List<bool> states = await Future.wait<bool>(
      ports.map(UmbrellaCore.inUse),
    );
    return <int>[
      for (int i = 0; i < ports.length; i++)
        if (states[i]) ports[i],
    ];
  }

  Future<bool> _waitForPorts(
    List<int> ports, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (ports.isEmpty) {
      return true;
    }
    final DateTime deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if ((await _heldPorts(ports)).isEmpty) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    return (await _heldPorts(ports)).isEmpty;
  }

  static String _holderText(List<PortHolder> holders) {
    if (holders.isEmpty) {
      return 'نام برنامه خوانده نشد (ویندوز اجازه نداد).';
    }
    return holders
        .map(
          (PortHolder holder) => <String>[
            '${holder.label} (شناسه ${Fa.num(holder.pid)})',
            if (holder.path.isNotEmpty && !holder.isForeignCore)
              '  مسیر: ${holder.path}',
            '  پورت: '
                '${holder.ports.map((int port) => Fa.num(port)).join('، ')}',
          ].join('\n'),
        )
        .join('\n');
  }

  static bool _linkUnusable(String output) {
    final String text = output.toLowerCase();
    return text.contains('unable to determine config format') ||
        text.contains('no outbounds found');
  }

  int? _reportedExitFor;

  bool _connectInFlight = false;

  bool _stoppingOwnCore = false;

  Future<void> _reportCoreExit(
    CoreLaunch core,
    String coreLog,
    int code, {
    int pid = 0,
  }) async {
    final String full = await _readLogFull(coreLog);
    if (_stoppingOwnCore && code == 0) {
      _lastLaunchUnusable = false;
      return;
    }
    final String tail = await _readLogTail(coreLog);
    final String ntDesc = UmbrellaCore.describeWindowsExitCode(code);
    final String goHeadline = WindowsCrash.goCrashHeadline(full);
    final String winEvent =
        (pid > 0 &&
            (full.trim().isEmpty ||
                ntDesc.isNotEmpty ||
                code < 0 ||
                code > 255))
        ? await WindowsCrash.lookupApplicationError(pid)
        : '';
    final List<LogDetail> details = await _coreDiagnostics(
      core,
      coreLog,
      code: code,
    );
    if (goHeadline.isNotEmpty) {
      details.add(LogDetail(title: 'نشانه خطای هسته', text: goHeadline));
    }
    if (winEvent.isNotEmpty) {
      details.add(
        LogDetail(title: 'رویداد خطای ویندوز (شناسه ۱۰۰۰)', text: winEvent),
      );
    }
    _log.add(
      ntDesc.isNotEmpty
          ? '$ntDesc${tail.isEmpty ? '' : ' خروجی هسته: $tail'}'
          : 'هسته آمبرلا بلافاصله بسته شد (کد خروج ${Fa.num(code)}).'
                '${tail.isEmpty ? '' : ' خروجی هسته: $tail'}',
      level: 'error',
      details: details,
    );
    final String cause = _explainCoreExit(full);
    if (cause.isNotEmpty) {
      _log.add(cause, level: 'error');
    }
    _lastLaunchUnusable = _linkUnusable(full);
    _reportedExitFor = code;
  }

  Future<List<LogDetail>> _coreDiagnostics(
    CoreLaunch core,
    String coreLog, {
    int? code,
    LaunchPlan? plan,
  }) async {
    final List<LogDetail> details = <LogDetail>[];

    final String full = (await _readLogFull(coreLog)).trim();
    details.add(
      LogDetail(
        title: 'خروجی کامل هسته (${core.name})',
        text: full.isEmpty
            ? 'هسته هیچ خروجی ای نداد. یعنی پیش از نوشتن هر خطی بسته شد؛ '
                  'بیشتر وقت ها دلیلش نبود دسترسی، آنتی ویروس یا فایل اجرایی '
                  'ناقص است.'
            : displayOwnCoreOutput(full, engineId: UmbrellaCore.id),
      ),
    );

    details.add(
      LogDetail(
        title: 'فرمان اجرا و مسیرها',
        text: <String>[
          'برنامه: ${core.binaryName}',
          'مسیر: ${core.exe}',
          'پوشه اجرا: ${core.workDir}',
          'فایل گزارش هسته: $coreLog',
          if (plan != null) 'حالت اتصال: تونل کامل',
          if (code != null) 'کد خروج: ${Fa.num(code)}',
        ].join('\n'),
      ),
    );

    final List<int> held = await UmbrellaCore.heldReservedPorts();
    if (held.isNotEmpty) {
      final List<PortHolder> holders = await UmbrellaCore.holders(
        held,
        native: _native,
      );
      details.add(
        LogDetail(
          title: 'پورت های هسته در همین لحظه',
          text: <String>[
            for (final int port in held)
              '${Fa.num(port)}: '
                  '${holders.any((PortHolder holder) => holder.ports.contains(port)) ? 'گرفته شده' : 'آزاد'}',
            if (holders.isNotEmpty) '─ صاحب پورت ─',
            if (holders.isNotEmpty) _holderText(holders),
          ].join('\n'),
        ),
      );
    }

    if (plan != null) {
      final String settingsPath =
          '${plan.runDir}'
          '${Platform.pathSeparator}${AppConfig.coreSettingsFile}';
      final String settings = (await _readLogFull(settingsPath)).trim();
      if (settings.isNotEmpty) {
        details.add(LogDetail(title: 'فایل تنظیمات هسته', text: settings));
      }
    }
    return details;
  }

  Future<bool> _tunnelFlowsNow() async {
    if (_settings.antiShutdownMode) {
      return VerifiedProbe.check(
        proxyPort: _probeProxyPort,
        proxyUser: _probeProxyUser,
        proxyPassword: _probeProxyPassword,
        timeout: const Duration(seconds: 5),
      );
    }
    if (!_activeChain.enabled) {
      final CoreProxySnapshot snapshot = await ClashApi.status(
        since: _sessionStartUtc,
        timeout: const Duration(milliseconds: 900),
      );
      if (snapshot.reachable) {
        if (snapshot.connectivity == CoreConnectivityState.started) {
          return true;
        }
        if (snapshot.connectivity == CoreConnectivityState.noAvailableProxies) {
          return false;
        }
      }
    }
    return VerifiedProbe.check(
      proxyPort: _probeProxyPort,
      proxyUser: _probeProxyUser,
      proxyPassword: _probeProxyPassword,
      timeout: const Duration(seconds: 5),
    );
  }

  Future<String> _coreExitIp(String coreLog) async {
    final String full = await _readLogFull(coreLog);
    if (full.isEmpty) {
      return '';
    }
    final RegExp pattern = RegExp(
      r'MONITORING result [^:]*:\s*[0-9.]+\s*ms,\s*IP:\s*([0-9a-fA-F.:]+),'
      r'\s*Country:\s*([A-Za-z]{2})(?:,|\s|$)',
      caseSensitive: false,
    );
    for (final RegExpMatch match in pattern.allMatches(full)) {
      final String ip = match.group(1) ?? '';
      final String country = (match.group(2) ?? '').toLowerCase();
      if (ip.isEmpty || country == 'ir') {
        continue;
      }
      _exitIp = ip;
      return ip;
    }
    return '';
  }

  Future<String> _readLogFull(String path) async {
    try {
      final File file = File(path);
      if (!await file.exists()) {
        return '';
      }
      return redactNetworkSecrets(
        await file.readAsString(),
        knownSecrets: _networkSecrets,
      );
    } on FileSystemException {
      return '';
    }
  }

  static String _explainCoreExit(String output) {
    final String text = output.toLowerCase();
    if (text.contains('already in use')) {
      return 'پورت هسته هنگام این تلاش گرفته شده بود. آمبرلا پیش از هر تلاش '
          'خودش هسته قبلی را می بندد و پورت را آزاد می کند؛ این حالت دوباره '
          'امتحان می شود. اگر همه حالت ها همین را گفتند، تنظیم «آزادسازی '
          'خودکار پورت های هسته» را روشن بگذارید تا برنامه مزاحم هم خودکار '
          'بسته شود.';
    }
    if (text.contains('failed to serve grpc') ||
        text.contains('start core grpc server')) {
      return 'هسته نتوانست سرور داخلی خودش را بالا بیاورد (پورت ۱۷۰۷۸ یا '
          '۱۶۷۵۶ گرفته شده است). یک نمونه بازمانده یا یک فیلترشکن دیگر را '
          'ببندید و دوباره وصل شوید.';
    }
    if (text.contains('unknown flag')) {
      return 'این نسخه از هسته پرچمی را که برنامه فرستاده نمی شناسد؛ نسخه '
          'برنامه و هسته با هم نمی خوانند. برنامه را با نصب کننده رسمی همین '
          'نسخه دوباره نصب کنید.';
    }
    if (text.contains('unable to determine config format') ||
        text.contains('no outbounds found')) {
      return 'هسته نتوانست سرور را از لینک بسازد؛ این سرور قابل اجرا نبود و '
          'سرور بعدی امتحان می شود.';
    }
    if (text.contains('permission') || text.contains('access is denied')) {
      return 'ویندوز اجازه اجرای هسته را نداد؛ برنامه را با دسترسی مدیر اجرا '
          'کنید یا پوشه نصب را در استثناهای آنتی ویروس بگذارید.';
    }
    final RegExpMatch? ntstatus = RegExp(
      r'exception\s+0x([0-9a-f]{8})',
      caseSensitive: false,
    ).firstMatch(output);
    if (ntstatus != null) {
      final int? parsed = int.tryParse(ntstatus.group(1)!, radix: 16);
      if (parsed != null) {
        final String decoded = UmbrellaCore.describeWindowsExitCode(parsed);
        if (decoded.isNotEmpty) {
          return decoded;
        }
      }
    }
    return '';
  }

  void _logLaunchHint(int code) {
    if (code == 225 || code == 1260) {
      _log.add(
        'آنتی ویروس یا سیاست ویندوز اجرای هسته را مسدود کرده است. '
        'پوشه نصب برنامه را در استثناهای آنتی ویروس اضافه کنید.',
        level: 'error',
      );
    } else if (code == 5) {
      _log.add(
        'دسترسی به فایل هسته ممکن نیست؛ برنامه را با دسترسی مدیر اجرا کنید.',
        level: 'error',
      );
    } else if (code == 2 || code == 3) {
      _log.add(
        'فایل هسته در پوشه نصب پیدا نشد؛ نسخه نصب را دوباره اجرا کنید.',
        level: 'error',
      );
    }
  }

  Future<String> _readLogTail(String path, {int maxChars = 300}) async {
    try {
      final File file = File(path);
      if (!await file.exists()) {
        return '';
      }
      final String text = redactNetworkSecrets(
        await file.readAsString(),
        knownSecrets: _networkSecrets,
      );
      final List<String> rows = text
          .split(RegExp(r'\r?\n'))
          .map((String row) => row.trim())
          .where(
            (String row) =>
                row.isNotEmpty && !RegExp(r'^[\-=_*\s]+$').hasMatch(row),
          )
          .toList();
      if (rows.isEmpty) {
        return '';
      }
      String last = rows.last;
      if (last.length > maxChars) {
        last = '…${last.substring(last.length - maxChars)}';
      }
      return displayOwnCoreOutput(last, engineId: UmbrellaCore.id);
    } on FileSystemException {
      return '';
    }
  }

  Future<void> _disableProxy() async {
    if (_proxyPort == 0) {
      return;
    }
    await _native.disableSystemProxy();
    _proxyPort = 0;
    _log.add('پروکسی سیستمی برداشته شد.');
  }

  static const Duration _tunnelTimeout = Duration(seconds: 10);

  static const Duration _connectBudget = Duration(minutes: 5);

  Future<bool> _waitForTunnel(LaunchPlan plan) async {
    final DateTime deadline = DateTime.now().add(_tunnelTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (_disposed || _cancelRequested) {
        return false;
      }
      final bool alive = _coreProcesses.isNotEmpty
          ? true
          : await _native.isRunning(plan.primaryBinary);
      if (!alive && plan.readinessPort <= 0) {
        final TunnelStats probe = await _native.tunnelStats(
          hint: plan.tunnelHint,
        );
        if (probe.available) {
          return true;
        }
      }
      if (!alive) {
        return false;
      }
      if (plan.readinessPort > 0) {
        final int probe = await _native.tcpPing(
          '127.0.0.1',
          plan.readinessPort,
        );
        if (probe >= 0) {
          return true;
        }
      } else {
        final TunnelStats stats = await _native.tunnelStats(
          hint: plan.tunnelHint,
        );
        if (stats.available) {
          return true;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 35));
    }
    return false;
  }

  Future<void> _nudgeCoreFailover() async {
    final CoreProxySnapshot snapshot = await ClashApi.status(
      timeout: const Duration(milliseconds: 1200),
    );
    if (!snapshot.reachable) {
      return;
    }
    if (snapshot.activeTag.isNotEmpty) {
      await ClashApi.testDelay(
        snapshot.activeTag,
        timeout: const Duration(milliseconds: 3000),
      );
    }
    await ClashApi.testDelay(
      'select',
      timeout: const Duration(milliseconds: 3500),
    );
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }

  bool _verifyInFlight = false;

  Future<bool> _trafficReturns({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final int port = _probeProxyPort;
    if (port == 0) {
      return VerifiedProbe.check(
        proxyPort: 0,
        minimumSuccesses: 2,
        timeout: timeout,
      );
    }
    final bool proxy = await VerifiedProbe.check(
      proxyPort: port,
      proxyUser: _probeProxyUser,
      proxyPassword: _probeProxyPassword,
      minimumSuccesses: 2,
      timeout: timeout,
    );
    return proxy &&
        (!_activePlanTun ||
            _proxyPort > 0 ||
            await VerifiedProbe.check(proxyPort: 0, timeout: timeout));
  }

  Future<void> _verifyTunnel({bool allowRetry = true}) async {
    if (_verifyInFlight || _status != VpnStatus.connected) {
      return;
    }
    _verifyInFlight = true;
    final int epoch = _connectionEpoch;
    try {
      final String previousExitIp = _exitIp;
      final CoreProxySnapshot snapshot = await ClashApi.status(
        since: _sessionStartUtc,
        timeout: const Duration(milliseconds: 900),
      );
      if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
      GeoInfo geo = GeoInfo.empty;
      final CoreExitIpInfo? coreIpInfo = snapshot.exitIpInfo;
      if (coreIpInfo != null && coreIpInfo.ip.isNotEmpty) {
        geo = GeoInfo.fromJson(coreIpInfo.toGeoJson());
      }
      if (PingService.plausible(snapshot.activeDelayMs) &&
          _livePing != snapshot.activeDelayMs) {
        _setLivePing(snapshot.activeDelayMs);
      }

      if (geo.ip.isEmpty && allowRetry && !_activeChain.enabled) {
        unawaited(
          Future<void>.delayed(const Duration(milliseconds: 1800), () async {
            if (!_disposed &&
                epoch == _connectionEpoch &&
                _status == VpnStatus.connected) {
              await _verifyTunnel(allowRetry: false);
            }
          }),
        );
        _notify();
        return;
      }
      if (geo.ip.isEmpty) {
        final int localProxy = _probeProxyPort;
        geo = await _ip.fetch(
          force: true,
          proxy: localProxy > 0 ? '127.0.0.1:$localProxy' : '',
          proxyUser: _probeProxyUser,
          proxyPassword: _probeProxyPassword,
        );
        if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
      }
      if (geo.ip.isEmpty && _activeCoreLogPath.isNotEmpty) {
        final String loggedIp = await _coreExitIp(_activeCoreLogPath);
        if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
        if (loggedIp.isNotEmpty) {
          geo = GeoInfo.fromJson(<String, dynamic>{'ip': loggedIp});
        }
      }
      if (geo.ip.isNotEmpty) {
        _geo = geo;
        _exitIp = geo.ip;
      }
      final bool coreHealthy =
          !_activeChain.enabled &&
          snapshot.connectivity == CoreConnectivityState.started;
      if (geo.ip.isEmpty) {
        if (coreHealthy) {
          _tunnelVerified = true;
          _healthFailures = 0;
          _notify();
          return;
        }
        bool alive = await _trafficReturns();
        if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
        if (!alive && !_singleNodeSession) {
          await _nudgeCoreFailover();
          if (epoch != _connectionEpoch || _status != VpnStatus.connected)
            return;
          alive = await _trafficReturns();
          if (epoch != _connectionEpoch || _status != VpnStatus.connected)
            return;
        }
        if (alive) {
          _tunnelVerified = true;
          _healthFailures = 0;
          _notify();
          return;
        }
        _tunnelVerified = false;
        _healthFailures++;
        _log.add(
          'سنجش دوره ای آی پی و ترافیک پاسخ نگرفت؛ پایش سلامت در حال جابه جایی '
          'خودکار مسیر است.',
          level: 'warning',
        );
        _notify();
        return;
      }
      final bool fromCoreMonitor =
          coreIpInfo != null &&
          coreIpInfo.ip.isNotEmpty &&
          geo.ip == coreIpInfo.ip;
      if (fromCoreMonitor &&
          geo.flagCode.isNotEmpty &&
          geo.flagCode.toLowerCase() != 'ir' &&
          _realIp == geo.ip) {
        _realIp = '';
        _realCountryCode = '';
      }
      final bool untunneled = isUntunneledExitIp(
        exitIp: geo.ip,
        exitCountryCode: geo.flagCode,
        realIp: _realIp,
        realCountryCode: _realCountryCode,
        fromCoreMonitor: fromCoreMonitor,
      );
      final bool ipChanged = !untunneled;
      bool passes = coreHealthy;
      if (!passes && ipChanged) {
        passes = await _trafficReturns();
        if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
        if (!passes && !_singleNodeSession) {
          await _nudgeCoreFailover();
          if (epoch != _connectionEpoch || _status != VpnStatus.connected)
            return;
          passes = await _trafficReturns();
          if (epoch != _connectionEpoch || _status != VpnStatus.connected)
            return;
        }
      }
      _tunnelVerified = ipChanged && passes;
      if (!ipChanged) {
        if (!_singleNodeSession && _settings.autoFailover) {
          await _nudgeCoreFailover();
          if (epoch != _connectionEpoch || _status != VpnStatus.connected)
            return;
        }
        final bool flows = coreHealthy || await _trafficReturns();
        if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
        if (flows) {
          _tunnelVerified = true;
          _healthFailures = 0;
          if (_sameIpWarnedEpoch != epoch) {
            _sameIpWarnedEpoch = epoch;
            _log.add(
              'سرویس تشخیص آی پی نشانی قبلی را برگرداند اما مسیر امن هسته فعال و برقرار است.',
              level: 'info',
            );
          }
          _notify();
          return;
        }
        if (_sameIpWarnedEpoch != epoch) {
          _sameIpWarnedEpoch = epoch;
          _log.add(
            'آی پی خروجی با آی پی قبلی یکسان است و ترافیک از تونل عبور نکرد.',
            level: 'warning',
          );
        }
        _notify();
        if (!_singleNodeSession && _activeNode != null) {
          _balancer.markFailedNode(_activeNode!);
        }
        if (_settings.autoFailover && _reconnectAttempts < 5) {
          _reconnectAttempts++;
          _verifyInFlight = false;
          await _reconnect();
        } else {
          _healthFailures++;
        }
        return;
      }
      if (!passes) {
        _healthFailures++;
        _log.add(
          'سنجش کمکی مسیر موقتاً کند بود؛ پایش سلامت ادامه دارد.',
          level: 'warning',
        );
        _notify();
        return;
      }
      _healthFailures = 0;
      _reconnectAttempts = 0;
      if (geo.ip != previousExitIp && previousExitIp.isNotEmpty) {
        _log.add('مسیر امن اتصال به روز شد.');
        if (_settings.notificationsEnabled) {
          final String where = countryNameFa(geo.flagCode);
          if (where.isNotEmpty) {
            unawaited(_tray.balloon('تغییر مسیر اتصال', 'موقعیت جدید: $where'));
          }
        }
      } else if (geo.ip != previousExitIp) {
        _log.add('مسیر امن اتصال تایید و فعال شد.');
      }
      _notify();
    } on Exception {
      _log.add('بررسی دوره ای سلامت مسیر موقتاً پاسخ نداد.', level: 'warning');
    } finally {
      _verifyInFlight = false;
    }
  }

  void _startTimers({int initialPingMs = 0}) {
    _startLiveMeasurement(initialPingMs: initialPingMs);
    _startCoreBlockLogMonitor();
    _statsClock
      ..reset()
      ..start();
    _lastStatsSample = null;
    _lastTraySpeedUpdate = null;
    _scheduleStatsTimer();
    _healthTimer?.cancel();
    _healthTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _tickHealth(),
    );
    _ensureNetworkWatcherStarted();
    _ipTimer?.cancel();
    _ipTimer = Timer.periodic(const Duration(seconds: 120), (_) {
      unawaited(_verifyTunnel());
    });
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(
      Duration(seconds: _settings.pingIntervalSeconds.clamp(120, 3600)),
      (_) {
        if (_status.active || _status.busy) {
          return;
        }
        unawaited(refreshPings(all: false, tunnelProbe: false));
      },
    );
  }

  void _scheduleStatsTimer() {
    _statsTimer?.cancel();
    final int seconds = !_appVisible
        ? (_batterySaving ? 20 : 12)
        : (_batterySaving ? 5 : 1);
    _statsTimer = Timer.periodic(
      Duration(seconds: seconds),
      (_) => _tickStats(),
    );
  }

  void _scheduleLiveTimer() {
    _liveTimer?.cancel();
    final int seconds = !_appVisible
        ? (_batterySaving ? 90 : 45)
        : (_batterySaving ? 30 : 10);
    _liveTimer = Timer.periodic(
      Duration(seconds: seconds),
      (_) => unawaited(_refreshLivePing()),
    );
  }

  void _startLiveMeasurement({int initialPingMs = 0}) {
    _liveTimer?.cancel();
    _setLivePing(initialPingMs);
    _link?.close();
    _link = null;
    final int epoch = _connectionEpoch;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 1500), () {
        if (!_disposed &&
            epoch == _connectionEpoch &&
            _status == VpnStatus.connected) {
          unawaited(_refreshLivePing());
        }
      }),
    );
    unawaited(
      Future<void>.delayed(const Duration(seconds: 4), () {
        if (!_disposed &&
            epoch == _connectionEpoch &&
            _status == VpnStatus.connected) {
          unawaited(_refreshLivePing());
        }
      }),
    );
    _scheduleLiveTimer();
  }

  Future<void> _refreshLivePing() async {
    if (_status != VpnStatus.connected || _disposed) {
      return;
    }
    final CoreProxySnapshot snapshot = await ClashApi.status(
      since: _sessionStartUtc,
      timeout: const Duration(milliseconds: 900),
    );
    if (_status != VpnStatus.connected || _disposed) {
      return;
    }
    bool changed = false;
    final int delay = PingService.plausible(snapshot.activeDelayMs)
        ? snapshot.activeDelayMs
        : 0;
    if (delay > 0 && _livePing != delay) {
      _setLivePing(delay);
      changed = true;
    } else if (delay > 0) {
      _livePingAt = DateTime.now();
    }
    final CoreExitIpInfo? coreIp = snapshot.exitIpInfo;
    if (!_activeChain.enabled &&
        coreIp != null &&
        coreIp.ip.isNotEmpty &&
        coreIp.countryCode.toLowerCase() != 'ir' &&
        coreIp.ip != _exitIp) {
      if (_realIp == coreIp.ip && coreIp.countryCode.isNotEmpty) {
        _realIp = '';
        _realCountryCode = '';
      }
      _geo = GeoInfo.fromJson(coreIp.toGeoJson());
      _exitIp = coreIp.ip;
      changed = true;
    }
    if (changed) {
      _notify();
    }
    if (delay > 0) {
      return;
    }
    if (_probeProxyPort > 0) {
      await _measureLiveLink();
    } else {
      await _measureLiveTunnel();
    }
  }

  Future<void> _measureLiveLink() async {
    final int port = _probeProxyPort;
    if (!_status.active || port <= 0) {
      return;
    }
    ProxyLink? link = _link;
    if (link == null || !link.alive) {
      link = await TunnelProbe.openLink(
        port,
        proxyUser: _probeProxyUser,
        proxyPassword: _probeProxyPassword,
      );
      _link = link;
    }
    if (link == null) {
      return;
    }
    final int ms = await link.fetch(TunnelProbe.probeUrl);
    if (ms > 0) {
      _setLivePing(ms);
      _notify();
    }
  }

  Future<void> _measureLiveTunnel() async {
    if (!_status.active) {
      return;
    }
    final int ms = await TunnelProbe.latency(
      proxyPort: _probeProxyPort,
      proxyUser: _probeProxyUser,
      proxyPassword: _probeProxyPassword,
      timeout: const Duration(seconds: 4),
    );
    if (ms > 0) {
      _setLivePing(ms);
      _notify();
    }
  }

  Future<bool> _applyKillSwitch() async {
    if (!_settings.killSwitch) {
      return true;
    }
    if (!Platform.isWindows) {
      _log.add(
        'کلید قطع اضطراری روی این سیستم هنوز پشتیبانی نمی شود و فعال نشد.',
        level: 'warning',
      );
      recordSecurityEvent(
        'kill-switch',
        'کلید قطع اضطراری روی لینوکس و مک پشتیبانی نمی شود.',
      );
      return true;
    }
    final List<String> programs = <String>[Platform.resolvedExecutable];
    for (final String binary in <String>[
      UmbrellaCore.engineBinary,
      umbrellaCliBinary,
    ]) {
      final String? exe = await _provisioner.locateBinary(binary);
      if (exe != null && exe.isNotEmpty && !programs.contains(exe)) {
        programs.add(exe);
      }
    }
    final bool ok = await _native.killSwitchEnable(programs);
    recordSecurityEvent(
      'kill-switch',
      ok
          ? 'کلید قطع اضطراری فعال شد.'
          : 'فعال سازی کلید قطع اضطراری ناموفق بود؛ دسترسی مدیر لازم است.',
    );
    if (!ok) {
      _log.add(
        'کلید قطع اضطراری فعال نشد؛ برنامه را با دسترسی مدیر اجرا کنید.',
        level: 'warning',
      );
    }
    return ok;
  }

  Future<void> _releaseKillSwitch() async {
    if (!Platform.isWindows) {
      return;
    }
    if (await _native.killSwitchActive()) {
      await _native.killSwitchDisable();
      recordSecurityEvent('kill-switch', 'کلید قطع اضطراری غیر فعال شد.');
    }
  }

  void _stopLiveMeasurement() {
    _liveTimer?.cancel();
    _liveTimer = null;
    _link?.close();
    _link = null;
    _setLivePing(0);
    _sessionStartUtc = null;
  }

  bool _statsInFlight = false;
  DateTime? _lastActivitySample;

  Future<void> _sampleActivityIfDue({bool force = false}) async {
    final DateTime now = DateTime.now();
    if (!force &&
        _lastActivitySample != null &&
        now.difference(_lastActivitySample!) < const Duration(seconds: 6)) {
      return;
    }
    _lastActivitySample = now;
    try {
      final List<CoreActivitySample> samples = await ClashApi.activeConnections(
        timeout: Duration(milliseconds: force ? 300 : 650),
      );
      if (samples.isNotEmpty) {
        String foregroundProcess = '';
        if (_native.available) {
          foregroundProcess = await _native.foregroundProcess().timeout(
            const Duration(milliseconds: 450),
            onTimeout: () => '',
          );
        }
        final List<CoreActivitySample> foregroundSamples = samples
            .where(
              (CoreActivitySample sample) =>
                  foregroundProcess.isNotEmpty &&
                  ClashApi.sameProcess(sample.process, foregroundProcess),
            )
            .toList(growable: false);
        if (!force && _native.available && foregroundSamples.isNotEmpty) {
          final DateTime labelResolutionTime = DateTime.now();
          final List<String> missing = foregroundSamples
              .map((CoreActivitySample s) => s.process)
              .where((String p) {
                final String lower = p.toLowerCase();
                final DateTime? retry =
                    _processLabelRetryAfter[p] ??
                    _processLabelRetryAfter[lower];
                return p.isNotEmpty &&
                    !_resolvedProcessLabels.containsKey(p) &&
                    !_resolvedProcessLabels.containsKey(lower) &&
                    (retry == null || !retry.isAfter(labelResolutionTime));
              })
              .toSet()
              .take(16)
              .toList(growable: false);
          if (missing.isNotEmpty) {
            Map<String, String> resolved = const <String, String>{};
            try {
              resolved = await _native
                  .resolveProcessLabels(missing)
                  .timeout(
                    const Duration(milliseconds: 350),
                    onTimeout: () => const <String, String>{},
                  );
            } on Object {}
            if (_resolvedProcessLabels.length > 256 ||
                _processLabelRetryAfter.length > 256) {
              _resolvedProcessLabels.clear();
              _processLabelRetryAfter.clear();
            }
            for (final String p in missing) {
              final String? label = resolved[p] ?? resolved[p.toLowerCase()];
              if (label != null && label.trim().isNotEmpty) {
                final String trimmed = label.trim();
                _resolvedProcessLabels[p] = trimmed;
                _resolvedProcessLabels[p.toLowerCase()] = trimmed;
                _processLabelRetryAfter.remove(p);
                _processLabelRetryAfter.remove(p.toLowerCase());
              } else {
                final DateTime retryAt = labelResolutionTime.add(
                  const Duration(minutes: 5),
                );
                _processLabelRetryAfter[p] = retryAt;
                _processLabelRetryAfter[p.toLowerCase()] = retryAt;
              }
            }
          }
        }
        ActivityMonitorBuffer.instance.recordConnections(
          samples,
          resolvedLabels: _resolvedProcessLabels,
          foregroundProcess: foregroundProcess,
          requireForeground: true,
        );
        if (onNetworkConnectionsObserved != null) {
          unawaited(onNetworkConnectionsObserved!(samples));
        }
      }
    } catch (_) {}
  }

  Future<void> _tickStats() async {
    if (!_status.active || _statsInFlight) {
      return;
    }
    _statsInFlight = true;
    try {
      TunnelStats raw = !_activePlanTun
          ? TunnelStats.empty
          : await _native.tunnelStats(hint: AppConfig.tunAdapterHint);
      if (!raw.available) {
        final CoreTrafficTotals? clash = await ClashApi.trafficTotals(
          timeout: const Duration(milliseconds: 700),
        );
        if (clash != null) {
          raw = TunnelStats(
            rx: clash.rxBytes,
            tx: clash.txBytes,
            available: true,
            adapter: _proxyPort > 0
                ? 'SystemProxy'
                : (!_activePlanTun ? 'Proxy' : 'Core'),
          );
        }
      }
      if (!_status.active) {
        return;
      }
      final Duration now = _statsClock.elapsed;
      final Duration elapsed = _lastStatsSample == null
          ? Duration.zero
          : now - _lastStatsSample!;
      final bool hadPrevious =
          raw.available && _stats.available && _stats.adapter == raw.adapter;
      _lastStatsSample = raw.available ? now : null;
      final int downDelta = hadPrevious ? raw.rx - _stats.rx : 0;
      final int upDelta = hadPrevious ? raw.tx - _stats.tx : 0;
      _stats = _stats.copyWith(
        rx: raw.rx,
        tx: raw.tx,
        available: raw.available,
        adapter: raw.adapter,
        downSpeed: trafficBytesPerSecond(downDelta, elapsed),
        upSpeed: trafficBytesPerSecond(upDelta, elapsed),
        connectedFor: _connectedAt == null
            ? Duration.zero
            : DateTime.now().difference(_connectedAt!),
      );
      if (_settings.showSpeedInTray && _connectedAt != null) {
        if (_lastTraySpeedUpdate == null ||
            now - _lastTraySpeedUpdate! >= const Duration(seconds: 5)) {
          _lastTraySpeedUpdate = now;
          await _tray.update(
            state: 'connected',
            tooltip:
                '${AppConfig.appName} - ${Fa.speed(_stats.downSpeed)} / ${Fa.speed(_stats.upSpeed)}',
            connected: true,
          );
        }
      }
      await _sampleActivityIfDue();
      _notify();
    } finally {
      _statsInFlight = false;
    }
  }

  Future<void> _tickHealth() async {
    if (_healthInFlight || _status != VpnStatus.connected) return;
    _healthInFlight = true;
    try {
      await _tickHealthInner();
    } finally {
      _healthInFlight = false;
    }
  }

  Future<void> _tickHealthInner() async {
    final int epoch = _connectionEpoch;
    if (!_status.active) {
      return;
    }
    final VpnNode? node = _activeNode;
    if (node == null) {
      return;
    }
    final bool alive =
        _coreProcesses.isNotEmpty ||
        (_runningBinaries.isEmpty
            ? true
            : await _native.isRunning(_runningBinaries.first));
    if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
    if (!alive) {
      final ({bool online, String adapter, String ip, String fingerprint})?
      netState = await _native.networkState();
      if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
      if (netState != null && !netState.online) {
        await _enterWaitingForNetwork();
        return;
      }
      _log.add(
        'هسته اتصال متوقف شد؛ تلاش برای بازیابی فوری...',
        level: 'warning',
      );
      if (!_singleNodeSession) {
        _balancer.markFailedNode(node);
      }
      if (_settings.autoFailover && _reconnectAttempts < 5) {
        _reconnectAttempts++;
        await _reconnect();
      } else {
        await _failAndCleanup('هسته اتصال به صورت غیرمنتظره متوقف شد.');
      }
      return;
    }

    bool flows = await _tunnelFlowsNow();
    if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
    if (!flows && !_singleNodeSession && _settings.autoFailover) {
      await _nudgeCoreFailover();
      if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
      flows = await _tunnelFlowsNow();
      if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
      if (flows) {
        _log.add(
          'سرور فعال کند شد؛ هسته بدون قطع اتصال به مسیر سالم بعدی جابه جا شد.',
        );
        unawaited(_refreshLivePing());
      }
    }
    if (flows) {
      if (_healthFailures > 0) {
        _log.add('تونل دوباره سالم شد.');
      }
      _healthFailures = 0;
      if (_reconnectAttempts > 0 &&
          _connectedAt != null &&
          DateTime.now().difference(_connectedAt!) >=
              const Duration(seconds: 30)) {
        _reconnectAttempts = 0;
      }
      if (!_tunnelVerified) {
        _tunnelVerified = true;
        _notify();
      }
      return;
    }

    final ({bool online, String adapter, String ip, String fingerprint})?
    netState = await _native.networkState();
    if (epoch != _connectionEpoch || _status != VpnStatus.connected) return;
    if (netState != null && !netState.online) {
      await _enterWaitingForNetwork();
      return;
    }

    _healthFailures++;
    _tunnelVerified = false;
    _log.add(
      'ترافیک از تونل رد نمی شود؛ بررسی سلامت ناموفق بود '
      '(${Fa.num(_healthFailures)} از ۲).',
      level: 'warning',
    );
    _notify();
    if (_healthFailures >= 2) {
      if (!_singleNodeSession) {
        _balancer.markFailedNode(node);
      }
      if (_settings.autoFailover && _reconnectAttempts < 5) {
        _reconnectAttempts++;
        await _reconnect();
      } else {
        await _failAndCleanup('اتصال پایدار نماند؛ دوباره تلاش کنید.');
      }
    }
  }

  void _ensureNetworkWatcherStarted() {
    if (_disposed || _shuttingDown) return;
    if (_networkWatchTimer != null && _networkWatchTimer!.isActive) return;
    _networkWatchTimer = Timer.periodic(
      const Duration(milliseconds: 2500),
      (_) => unawaited(_pollNetworkState()),
    );
  }

  void _stopNetworkWatcher() {
    _networkWatchTimer?.cancel();
    _networkWatchTimer = null;
  }

  Future<void> _pollNetworkState() async {
    if (_disposed ||
        _shuttingDown ||
        _networkProbeInFlight ||
        (!_waitingForNetwork && !_status.active && !_status.busy)) {
      return;
    }
    _networkProbeInFlight = true;
    try {
      final ({bool online, String adapter, String ip, String fingerprint})?
      state = await _native.networkState();
      if (state == null || _disposed || _shuttingDown) return;
      _onNetworkStateChanged(state.online, state.fingerprint);
    } finally {
      _networkProbeInFlight = false;
    }
  }

  void _onNetworkStateChanged(bool online, String fingerprint) {
    if (_disposed || _shuttingDown) return;
    if (!online) {
      _lastNetworkOnline = false;
      if (_status == VpnStatus.connected && !_waitingForNetwork) {
        unawaited(_enterWaitingForNetwork());
      }
      return;
    }
    final bool wasOffline = !_lastNetworkOnline;
    final bool interfaceChanged =
        _lastNetworkFingerprint.isNotEmpty &&
        fingerprint.isNotEmpty &&
        fingerprint != _lastNetworkFingerprint;
    _lastNetworkOnline = true;
    _lastNetworkFingerprint = fingerprint;

    if (_waitingForNetwork && !_connectInFlight) {
      _waitingForNetwork = false;
      _stopNetworkWatcher();
      _reconnectAttempts = 0;
      _log.add('اینترنت دستگاه برقرار شد؛ اتصال خودکار مجدد به آمبرلا...');
      unawaited(_resumeAfterNetworkRestore());
      return;
    }

    if (!wasOffline &&
        interfaceChanged &&
        _status == VpnStatus.connected &&
        !_connectInFlight &&
        !_healthInFlight) {
      final int epoch = _connectionEpoch;
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 1200), () async {
          if (_disposed ||
              _shuttingDown ||
              epoch != _connectionEpoch ||
              _status != VpnStatus.connected) {
            return;
          }
          final bool flows = await _tunnelFlowsNow();
          if (!flows &&
              epoch == _connectionEpoch &&
              _status == VpnStatus.connected &&
              _settings.autoFailover) {
            _log.add('شبکه دستگاه تغییر کرد؛ بازیابی سریع مسیر امن...');
            _reconnectAttempts = 1;
            await _reconnect();
          }
        }),
      );
    }
  }

  Future<void> _enterWaitingForNetwork() async {
    if (_disposed || _shuttingDown || _waitingForNetwork) return;
    _waitingForNetwork = true;
    _lastNetworkOnline = false;
    _statsTimer?.cancel();
    _healthTimer?.cancel();
    _ipTimer?.cancel();
    _stopLiveMeasurement();
    _connectedAt = null;
    _activeCoreLogPath = '';
    _stats = TunnelStats.empty;
    _tunnelVerified = false;
    _setStatus(
      VpnStatus.reconnecting,
      'اتصال اینترنت قطع شد؛ در انتظار برقراری مجدد...',
    );
    _log.add(
      'اتصال اینترنت دستگاه قطع شد؛ به محض برقراری شبکه اتصال به صورت خودکار ادامه می یابد.',
      level: 'warning',
    );
    await _stopCoreBlockLogMonitor();
    await _stopCores();
    await _disableProxy();
    _ensureNetworkWatcherStarted();
  }

  Future<void> _resumeAfterNetworkRestore() async {
    final int generation = _cancelGeneration;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (_disposed ||
        _shuttingDown ||
        generation != _cancelGeneration ||
        _connectInFlight ||
        _status == VpnStatus.connected) {
      return;
    }
    _status = VpnStatus.disconnected;
    final ConnectOutcome outcome = await connect(
      requested: _requestedNode,
      isAutoReconnect: true,
      emergency: _emergencySession,
    );
    if (!outcome.ok && !outcome.cancelled && !_waitingForNetwork) {
      await _failAndCleanup(outcome.message);
    }
  }

  Future<void> _reconnect() async {
    final int generation = _cancelGeneration;
    _statsTimer?.cancel();
    _healthTimer?.cancel();
    _ipTimer?.cancel();
    _stopLiveMeasurement();
    _connectedAt = null;
    _activeCoreLogPath = '';
    _stats = TunnelStats.empty;
    _setStatus(VpnStatus.reconnecting, 'اتصال دوباره...');
    await _stopCores();
    await _disableProxy();
    final ({bool online, String adapter, String ip, String fingerprint})?
    netState = await _native.networkState();
    if (netState != null && !netState.online) {
      await _enterWaitingForNetwork();
      return;
    }
    final int backoffMs = (1000 * _reconnectAttempts.clamp(1, 5)).clamp(
      1000,
      10000,
    );
    await Future<void>.delayed(Duration(milliseconds: backoffMs));
    if (_disposed || _shuttingDown || generation != _cancelGeneration) return;
    final ({bool online, String adapter, String ip, String fingerprint})?
    postWaitNet = await _native.networkState();
    if (_disposed || _shuttingDown || generation != _cancelGeneration) return;
    if (postWaitNet != null && !postWaitNet.online) {
      await _enterWaitingForNetwork();
      return;
    }
    _status = VpnStatus.disconnected;
    final ConnectOutcome outcome = await connect(
      requested: _requestedNode,
      isAutoReconnect: true,
      emergency: _emergencySession,
    );
    if (!outcome.ok && !outcome.cancelled && !_waitingForNetwork) {
      final ({bool online, String adapter, String ip, String fingerprint})?
      afterNet = await _native.networkState();
      if (afterNet != null && !afterNet.online) {
        await _enterWaitingForNetwork();
        return;
      }
      await _failAndCleanup(outcome.message);
    }
  }

  ContentBlockServer? _blockServer;
  WebSocket? _coreLogsSocket;
  StreamSubscription<dynamic>? _coreLogsSub;
  bool _blockLaunchInFlight = false;
  DateTime? _lastAnyBlockLaunch;
  final Map<String, DateTime> _recentBlockLaunches = <String, DateTime>{};
  final Map<String, DateTime> _recentDirect403Hosts = <String, DateTime>{};
  final Map<String, DateTime> _recentMaliciousAlertHosts = <String, DateTime>{};
  final Map<String, String> _recentLogConnHosts = <String, String>{};

  static const Duration _blockHostCooldown = Duration(seconds: 45);
  static const Duration _blockBurstCooldown = Duration(seconds: 12);
  static const Duration _directHttp403Cooldown = Duration(seconds: 20);

  int get contentBlockUiPort => _blockServer?.uiPort ?? 0;

  LocalCaManager? _httpsCaManager;
  HttpsAdFilterProxy? _httpsFilterProxy;
  int _httpsFilterEgressPort = 0;
  String _httpsFilterSecret = '';
  bool _httpsCaTrusted = false;
  bool _httpsCaStatusChecked = false;
  HttpsFilterStats _httpsFilterStats = const HttpsFilterStats();
  Timer? _httpsStatsNotifyTimer;

  bool get httpsCaTrusted => _httpsCaTrusted;
  bool get httpsCaStatusChecked => _httpsCaStatusChecked;
  String get httpsCaCertPath => _httpsCaManager?.certPath ?? '';
  HttpsFilterStats get httpsFilterStats => _httpsFilterStats;
  bool get isHttpsFilterProxyActive => _httpsFilterProxy?.isRunning ?? false;

  HttpsFilterState _httpsFilterState = HttpsFilterState.off;
  HttpsFilterState get httpsFilterState => _httpsFilterState;

  String get _httpsCaStorageDir {
    final String base = _provisioner.dataDir.trim();
    if (base.isNotEmpty) {
      return '$base${Platform.pathSeparator}ca';
    }
    return '${Directory.systemTemp.path}${Platform.pathSeparator}umbrella-ca';
  }

  Future<LocalCaManager> _ensureCaInitialized() async {
    final LocalCaManager manager = _httpsCaManager ??= LocalCaManager(
      storageDir: _httpsCaStorageDir,
    );
    await manager.ensureInitialized();
    return manager;
  }

  Future<bool> refreshHttpsCaStatus({bool notify = true}) async {
    try {
      final LocalCaManager ca = await _ensureCaInitialized();
      final bool trusted = _native.available
          ? await _native.isHttpsCaTrusted(sha1Hex: ca.caSha1Hex)
          : false;
      _httpsCaTrusted = trusted;
      _httpsCaStatusChecked = true;
      if (notify) {
        _notify();
      }
      return trusted;
    } catch (_) {
      _httpsCaTrusted = false;
      _httpsCaStatusChecked = true;
      if (notify) {
        _notify();
      }
      return false;
    }
  }

  Future<({bool ok, bool needsManualConfirm, String message})>
  installHttpsCa() async {
    final LocalCaManager ca = await _ensureCaInitialized();
    final ({bool ok, bool needsManualConfirm, String message}) res =
        await _native.installHttpsCa(
          certPath: ca.certPath,
          certPem: ca.caCertPem,
        );
    await refreshHttpsCaStatus();
    if (_httpsCaTrusted && _settings.httpsAdFilter && _status.active) {
      scheduleLiveReload();
    }
    return res;
  }

  Future<({bool ok, String message})> removeHttpsCa() async {
    final LocalCaManager ca = await _ensureCaInitialized();
    final bool removed = await _native.removeHttpsCa(sha1Hex: ca.caSha1Hex);
    await refreshHttpsCaStatus();
    if (!_httpsCaTrusted && _settings.httpsAdFilter && _status.active) {
      scheduleLiveReload();
    }
    final bool ok = removed || !_httpsCaTrusted;
    return (
      ok: ok,
      message: ok
          ? 'گواهی محلی آمبرلا از مخزن ویندوز حذف شد.'
          : 'حذف گواهی از مخزن ویندوز لغو شد یا ناموفق بود.',
    );
  }

  static String _generateSessionSecret() {
    final Random rng = Random.secure();
    const String alphabet =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return List<String>.generate(
      24,
      (_) => alphabet[rng.nextInt(alphabet.length)],
    ).join();
  }

  static Future<int> _reserveFreeLoopbackPort() async {
    final ServerSocket sock = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final int port = sock.port;
    await sock.close();
    return port;
  }

  void _onHttpsFilterStats(HttpsFilterStats stats) {
    _httpsFilterStats = stats;
    if (_httpsStatsNotifyTimer != null) {
      return;
    }
    _httpsStatsNotifyTimer = Timer(const Duration(milliseconds: 800), () {
      _httpsStatsNotifyTimer = null;
      if (!_disposed && !_shuttingDown) {
        _notify();
      }
    });
  }

  Future<({int? filterPort, int? egressPort, String secret, bool broadMode})>
  _prepareHttpsFilterForSession() async {
    final bool broad = _settings.httpsAdFilterMode == 'broad';
    final bool adsFilteringEnabled =
        _contentFilter.hasActiveRules &&
        _contentFilter.activeBotCategories.contains('ads');
    if (!adsFilteringEnabled ||
        !_settings.httpsAdFilter ||
        _disposed ||
        _shuttingDown) {
      _httpsFilterState = !_settings.httpsAdFilter
          ? HttpsFilterState.off
          : HttpsFilterState.adsCategoryOff;
      await _stopHttpsFilterProxy();
      return (filterPort: null, egressPort: null, secret: '', broadMode: broad);
    }

    final bool trusted = await refreshHttpsCaStatus(notify: false);
    if (!trusted) {
      _httpsFilterState = HttpsFilterState.caUntrusted;
      await _stopHttpsFilterProxy();
      _log.add(
        'فیلتر عمیق HTTPS به دلیل نصب نبودن گواهی محلی روی ویندوز متوقف ماند تا مرورگرها خطای گواهی ندهند.',
        level: 'warning',
      );
      return (filterPort: null, egressPort: null, secret: '', broadMode: broad);
    }

    try {
      final LocalCaManager ca = await _ensureCaInitialized();
      if (_httpsFilterEgressPort <= 0) {
        _httpsFilterEgressPort = await _reserveFreeLoopbackPort();
      }
      if (_httpsFilterSecret.isEmpty) {
        _httpsFilterSecret = _generateSessionSecret();
      }
      final HttpsAdFilterProxy proxy = _httpsFilterProxy ??= HttpsAdFilterProxy(
        caManager: ca,
        broadMode: broad,
        egressPort: _httpsFilterEgressPort,
        egressUsername: 'umbrella',
        egressSecret: _httpsFilterSecret,
        onStatsChanged: _onHttpsFilterStats,
        onLog: (String msg, {String level = 'info'}) =>
            _log.add('[HTTPS-Filter] $msg', level: level),
      );
      proxy.updateRoutingConfig(
        broadMode: broad,
        egressPort: _httpsFilterEgressPort,
        egressUsername: 'umbrella',
        egressSecret: _httpsFilterSecret,
      );
      await proxy.start();
      _httpsFilterState = HttpsFilterState.running;
      _httpsFilterStats = proxy.stats;
      return (
        filterPort: proxy.proxyPort,
        egressPort: _httpsFilterEgressPort,
        secret: _httpsFilterSecret,
        broadMode: broad,
      );
    } catch (error) {
      _httpsFilterState = HttpsFilterState.startFailed;
      await _stopHttpsFilterProxy();
      _log.add(
        'راه اندازی موتور فیلتر عمیق HTTPS ممکن نشد: $error',
        level: 'warning',
      );
      return (filterPort: null, egressPort: null, secret: '', broadMode: broad);
    }
  }

  Future<void> _stopHttpsFilterProxy() async {
    _httpsFilterEgressPort = 0;
    _httpsFilterSecret = '';
    _httpsStatsNotifyTimer?.cancel();
    _httpsStatsNotifyTimer = null;
    try {
      await _httpsFilterProxy?.stop();
    } catch (_) {}
  }

  static String _throttleHostKey(String host) {
    final String clean = ContentBlockServer.sanitizeHost(host);
    if (clean.isEmpty ||
        clean.contains(':') ||
        RegExp(r'^\d+(?:\.\d+)+$').hasMatch(clean)) {
      return clean;
    }
    final List<String> parts = clean
        .split('.')
        .where((String p) => p.isNotEmpty)
        .toList(growable: false);
    if (parts.length <= 2) {
      return clean;
    }
    const Set<String> multiPartTlds = <String>{
      'co.uk',
      'org.uk',
      'ac.uk',
      'gov.uk',
      'co.ir',
      'ac.ir',
      'org.ir',
      'net.ir',
      'gov.ir',
      'com.tr',
      'com.au',
      'com.br',
      'co.jp',
      'co.kr',
    };
    final String tail2 = '${parts[parts.length - 2]}.${parts.last}';
    if (multiPartTlds.contains(tail2) && parts.length >= 3) {
      return '${parts[parts.length - 3]}.$tail2';
    }
    return tail2;
  }

  bool _isDirect403Recent(String host) {
    final String key = _throttleHostKey(host);
    if (key.isEmpty) return false;
    final DateTime? at = _recentDirect403Hosts[key];
    return at != null && DateTime.now().difference(at) < _directHttp403Cooldown;
  }

  void _recordDirect403(String host) {
    final String key = _throttleHostKey(host);
    if (key.isEmpty) return;
    _recentDirect403Hosts[key] = DateTime.now();
    if (_recentDirect403Hosts.length > 64) {
      _recentDirect403Hosts.remove(_recentDirect403Hosts.keys.first);
    }
  }

  void _notifyBlockedMaliciousHost(String host, String category) {
    final String key = _throttleHostKey(host);
    if (key.isEmpty) return;
    final DateTime now = DateTime.now();
    final DateTime? last = _recentMaliciousAlertHosts[key];
    if (last != null && now.difference(last) < _blockHostCooldown) {
      return;
    }
    _recentMaliciousAlertHosts[key] = now;
    if (_recentMaliciousAlertHosts.length > 64) {
      _recentMaliciousAlertHosts.remove(_recentMaliciousAlertHosts.keys.first);
    }
    unawaited(
      onBlockedMaliciousHost?.call(host, category) ?? Future<void>.value(),
    );
  }

  void _clearBlockThrottleState() {
    _blockLaunchInFlight = false;
    _lastAnyBlockLaunch = null;
    _recentBlockLaunches.clear();
    _recentDirect403Hosts.clear();
    _recentMaliciousAlertHosts.clear();
  }

  @visibleForTesting
  void debugHandleInterceptedBlock(InterceptedBlockEvent event) {
    _handleInterceptedBlockEvent(event);
  }

  @visibleForTesting
  void debugProcessCoreLogLine(String rawLine) {
    final CoreLogEntry? entry = ClashApi.parseCoreLogLine(rawLine);
    if (entry != null) {
      _processCoreLogEntry(entry);
    }
  }

  Future<ContentBlockServer?> ensureBlockServerStarted() async {
    if (_disposed || _shuttingDown) return null;
    final ContentBlockServer? existing = _blockServer;
    if (existing != null && existing.isRunning) {
      return existing;
    }
    final ContentBlockServer server =
        existing ??
        ContentBlockServer(
          filterProvider: () => _contentFilter,
          onIntercepted: _handleInterceptedBlockEvent,
        );
    _blockServer = server;
    try {
      await server.start();
      return server;
    } catch (_) {
      return null;
    }
  }

  Future<bool> openBlockedPreviewPage({
    String sampleDomain = 'content-control.umbrella.vpn',
  }) async {
    final ContentBlockServer? server = await ensureBlockServerStarted();
    if (server == null || !server.isRunning) {
      return false;
    }
    final String firstCategory = _contentFilter.activeBotCategories.firstWhere(
      (String c) => c != 'ads',
      orElse: () => 'content_control',
    );
    final Uri uri = server.buildBlockedPageUri(
      sampleDomain,
      categoryHint: firstCategory,
      filter: _contentFilter,
    );
    return _launchBlockedPageUri(
      uri,
      title: 'سپر کنترل محتوای آمبرلا فعال است',
      body: 'پیش نمایش صفحه مسدودی مرورگر آمبرلا',
    );
  }

  void _handleInterceptedBlockEvent(InterceptedBlockEvent event) {
    if (_disposed || _shuttingDown) return;
    final BlockedHostDetails details = event.details;
    if (details.domain.isEmpty) return;
    if (MaliciousLinkGuard.isTrustedInfraHost(details.domain)) return;
    if (!_contentFilter.hasActiveRules && !details.isSecurityThreat) return;

    if (details.isSecurityThreat) {
      _notifyBlockedMaliciousHost(details.domain, details.category);
    }

    if (!event.needsBrowserLaunch) {
      _recordDirect403(details.domain);
      return;
    }
    if (details.category == 'ads') {
      return;
    }

    unawaited(
      _openBlockedBrowserPage(details.domain, categoryHint: details.category),
    );
  }

  Future<void> _openBlockedBrowserPage(
    String host, {
    String? categoryHint,
  }) async {
    if (_disposed || _shuttingDown || _blockLaunchInFlight) return;
    final String clean = ContentBlockServer.sanitizeHost(host);
    if (clean.isEmpty || clean == '127.0.0.1' || clean == 'localhost') {
      return;
    }
    if (MaliciousLinkGuard.isTrustedInfraHost(clean)) return;
    if (!_contentFilter.hasActiveRules &&
        MaliciousLinkGuard.inspectHost(clean) == null) {
      return;
    }
    final String rootKey = _throttleHostKey(clean);
    if (_isDirect403Recent(clean)) {
      return;
    }
    final DateTime now = DateTime.now();
    final DateTime? lastForHost = _recentBlockLaunches[rootKey];
    if (lastForHost != null &&
        now.difference(lastForHost) < _blockHostCooldown) {
      return;
    }
    if (_lastAnyBlockLaunch != null &&
        now.difference(_lastAnyBlockLaunch!) < _blockBurstCooldown) {
      return;
    }
    _blockLaunchInFlight = true;
    _recentBlockLaunches[rootKey] = now;
    _lastAnyBlockLaunch = now;
    if (_recentBlockLaunches.length > 64) {
      _recentBlockLaunches.remove(_recentBlockLaunches.keys.first);
    }

    try {
      final ContentBlockServer? server = await ensureBlockServerStarted();
      if (server == null || !server.isRunning || _disposed || _shuttingDown) {
        return;
      }
      final BlockedHostDetails details = ContentBlockServer.classifyBlockedHost(
        clean,
        filter: _contentFilter,
        categoryHint: categoryHint,
      );
      if (details.category == 'ads') {
        return;
      }
      final Uri uri = server.buildBlockedPageUri(
        clean,
        categoryHint: details.category,
        filter: _contentFilter,
      );
      final String title = details.isSecurityThreat
          ? 'لینک مخرب توسط سپر امنیتی آمبرلا مسدود شد'
          : 'سپر کنترل محتوای آمبرلا فعال است';
      final String body = '${details.domain} (${details.categoryLabel})';
      _log.add(
        'صفحه مسدودی آمبرلا برای $clean (${details.categoryLabel}) در مرورگر باز شد.',
        level: details.isSecurityThreat ? 'warning' : 'info',
      );
      await _launchBlockedPageUri(uri, title: title, body: body);
    } finally {
      _blockLaunchInFlight = false;
    }
  }

  Future<bool> _launchBlockedPageUri(
    Uri uri, {
    required String title,
    required String body,
  }) async {
    if (onLaunchBlockedPage != null) {
      try {
        return await onLaunchBlockedPage!(uri, title: title, body: body);
      } catch (_) {
        return false;
      }
    }
    try {
      return await SafeUrlLauncher.open(
        uri,
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }

  void _startCoreBlockLogMonitor() {
    unawaited(_stopCoreBlockLogMonitor());
    final int epoch = _connectionEpoch;
    final String logLevel = _contentFilter.hasActiveRules ? 'debug' : 'info';
    unawaited(() async {
      await ensureBlockServerStarted();
      final WebSocket? socket = await ClashApi.openLogsStream(
        level: logLevel,
        timeout: const Duration(seconds: 2),
      );
      if (socket == null) return;
      if (_disposed ||
          _shuttingDown ||
          epoch != _connectionEpoch ||
          _status != VpnStatus.connected) {
        try {
          await socket.close();
        } catch (_) {}
        return;
      }
      _coreLogsSocket = socket;
      _coreLogsSub = socket.listen(
        (dynamic raw) {
          if (_disposed || _shuttingDown || epoch != _connectionEpoch) return;
          if (raw is! String) return;
          final CoreLogEntry? entry = ClashApi.parseCoreLogLine(raw);
          if (entry == null) return;
          _processCoreLogEntry(entry);
        },
        onError: (_) {},
        onDone: () {
          _coreLogsSocket = null;
          _coreLogsSub = null;
        },
        cancelOnError: true,
      );
    }());
  }

  void _processCoreLogEntry(CoreLogEntry entry) {
    if (entry.host.isNotEmpty && entry.connectionTag.isNotEmpty) {
      _recentLogConnHosts[entry.connectionTag] = '${entry.host}|${entry.port}';
      if (_recentLogConnHosts.length > 128) {
        _recentLogConnHosts.remove(_recentLogConnHosts.keys.first);
      }
    }

    String host = entry.host;
    int port = entry.port;
    if (host.isEmpty && entry.connectionTag.isNotEmpty) {
      final String? stored = _recentLogConnHosts[entry.connectionTag];
      if (stored != null) {
        final List<String> parts = stored.split('|');
        host = parts.first;
        if (parts.length > 1) {
          port = int.tryParse(parts[1]) ?? 0;
        }
      }
    }
    if (host.isEmpty) return;
    if (MaliciousLinkGuard.isTrustedInfraHost(host)) return;

    final MaliciousLinkMatch? malicious = MaliciousLinkGuard.inspectHost(host);
    if (malicious != null) {
      _notifyBlockedMaliciousHost(host, 'malicious_link');
      if (entry.isBlockedEvent && port != 80 && !_isDirect403Recent(host)) {
        unawaited(
          _openBlockedBrowserPage(host, categoryHint: 'malicious_link'),
        );
      }
      return;
    }

    if (!entry.isBlockedEvent) return;
    final String? matchedCategory =
        UmbrellaCore.matchesContentFilterCategory(_contentFilter, host) ??
        (_contentFilter.hasActiveRules &&
                _contentFilter.activeBotCategories.contains(
                  entry.matchedRuleHint,
                )
            ? entry.matchedRuleHint
            : null);
    if (matchedCategory == 'ads') return;
    if (matchedCategory == null && !_contentFilter.hasActiveRules) return;

    if ((port == 80 && !entry.isDnsRejection) || _isDirect403Recent(host)) {
      return;
    }
    unawaited(_openBlockedBrowserPage(host, categoryHint: matchedCategory));
  }

  Future<void> _stopCoreBlockLogMonitor() async {
    final StreamSubscription<dynamic>? sub = _coreLogsSub;
    final WebSocket? socket = _coreLogsSocket;
    _coreLogsSub = null;
    _coreLogsSocket = null;
    _recentLogConnHosts.clear();
    _clearBlockThrottleState();
    if (sub != null) {
      try {
        await sub.cancel();
      } catch (_) {}
    }
    if (socket != null) {
      try {
        await socket.close();
      } catch (_) {}
    }
  }

  bool get _hasTrackedCoreProcesses =>
      _runningPids.isNotEmpty ||
      _runningBinaries.isNotEmpty ||
      _coreProcesses.isNotEmpty ||
      _preparingProcesses.isNotEmpty ||
      CliSession.instance.running;

  Future<void> disconnect({bool silent = false}) async {
    _cancelGeneration++;
    _filterReloadTimer?.cancel();
    _autoConnectRetryTimer?.cancel();
    if (_connectInFlight || _waitingForNetwork) {
      await cancel();
      return;
    }
    if (_status == VpnStatus.disconnected && !_hasTrackedCoreProcesses) {
      return;
    }
    _stopNetworkWatcher();
    _requestedNode = null;
    _autoSession = false;
    _setStatus(VpnStatus.disconnecting, 'قطع اتصال...');
    await _sampleActivityIfDue(force: true);
    await _stopProbes();
    await _stopCoreBlockLogMonitor();
    await _stopCores();
    await _stopHttpsFilterProxy();
    await _disableProxy();
    _statsTimer?.cancel();
    _healthTimer?.cancel();
    _ipTimer?.cancel();
    _stopLiveMeasurement();
    _connectedAt = null;
    _activeCoreLogPath = '';
    _stats = TunnelStats.empty;
    _tunnelVerified = false;
    _exitIp = '';
    _sameIpWarnedEpoch = -1;
    _setStatus(VpnStatus.disconnected, 'اتصال قطع شد.');
    _dualPlan = null;
    recordSecurityEvent('disconnect', 'اتصال قطع شد.');
    await _releaseKillSwitch();
    if (!silent) {
      unawaited(refreshIp());
    }
    await _tray.update(
      state: 'disconnected',
      tooltip: '${AppConfig.appName} - قطع',
      connected: false,
    );
    if (!silent) {
      await _sound.play('disconnect');
    }
    _log.add('اتصال قطع شد و تنظیمات شبکه به حالت عادی بازگشت.');
  }

  Future<void>? _shutdownInFlight;

  Future<void> shutdownForExit() {
    return _shutdownInFlight ??= _performShutdownForExit();
  }

  Future<void> _performShutdownForExit() async {
    _shuttingDown = true;
    _cancelRequested = true;
    _cancelGeneration++;
    _connectionEpoch++;
    _prewarmCancelled = true;
    _prewarmTimer?.cancel();
    _filterReloadTimer?.cancel();
    _liveReloadTimer?.cancel();
    _autoConnectRetryTimer?.cancel();
    _waitingForNetwork = false;
    _stopNetworkWatcher();
    _statsTimer?.cancel();
    _healthTimer?.cancel();
    _ipTimer?.cancel();
    _pingTimer?.cancel();
    _stopLiveMeasurement();
    await _stopCoreBlockLogMonitor();
    await _blockServer?.stop();
    await _stopHttpsFilterProxy();

    try {
      await _tray.destroy().timeout(
        const Duration(milliseconds: 250),
        onTimeout: () {},
      );
    } catch (_) {}

    if (_measuring || _corePing.busy) {
      _measuring = false;
      try {
        await _corePing.stopAll().timeout(
          const Duration(milliseconds: 300),
          onTimeout: () {},
        );
      } catch (_) {}
    }
    for (final Process process in List<Process>.of(_prewarmProcesses)) {
      try {
        process.kill();
      } catch (_) {}
    }
    _prewarmProcesses.clear();
    for (final Process process in List<Process>.of(_preparingProcesses)) {
      try {
        process.kill();
      } catch (_) {}
    }
    _preparingProcesses.clear();
    for (final Process process in List<Process>.of(_coreProcesses.values)) {
      try {
        process.kill();
      } catch (_) {}
    }
    _coreProcesses.clear();
    CliSession.instance.dropForShutdown();

    final List<int> extraPids = List<int>.of(_runningPids);
    _runningPids.clear();
    _runningBinaries.clear();
    _activeChain = const ChainSettings();
    _activePlanTun = false;

    for (final int pid in extraPids) {
      try {
        await _native
            .killPid(pid)
            .timeout(const Duration(milliseconds: 150), onTimeout: () => false);
      } catch (_) {}
    }

    try {
      final File pidFile = File(
        '${_provisioner.dataDir}${Platform.pathSeparator}run'
        '${Platform.pathSeparator}umbrella-core.pid',
      );
      if (pidFile.existsSync()) {
        pidFile.deleteSync();
      }
    } catch (_) {}

    final bool hadProxy = _proxyPort != 0;
    _proxyPort = 0;
    try {
      await _native.shutdownCores().timeout(
        const Duration(milliseconds: 900),
        onTimeout: () => 0,
      );
    } catch (_) {}
    if (hadProxy) {
      try {
        await _native.disableSystemProxy().timeout(
          const Duration(milliseconds: 500),
          onTimeout: () => false,
        );
      } catch (_) {}
    }
  }

  Future<void>? _stopInFlight;
  Future<void> _stopCores() async {
    _connectionEpoch++;
    final Future<void>? pending = _stopInFlight;
    if (pending != null) return pending;
    final Future<void> stopping = _stopCoresOwned();
    _stopInFlight = stopping;
    try {
      await stopping;
    } finally {
      _stopInFlight = null;
    }
  }

  Future<void> _stopCoresOwned() async {
    _activeChain = const ChainSettings();
    _activePlanTun = false;
    _activeMixedPort = _configuredMixedPort;
    _activeLocalProxyOpen = true;
    _activeLocalProxySecret = '';
    _stoppingOwnCore = true;
    try {
      await _stopCoresInner();
    } finally {
      _stoppingOwnCore = false;
    }
  }

  Future<void> _stopCoresInner() async {
    for (final Process process in List<Process>.of(_prewarmProcesses)) {
      try {
        process.kill();
      } catch (_) {}
    }
    _prewarmProcesses.clear();
    final List<Process> prepping = List<Process>.of(_preparingProcesses);
    _preparingProcesses.clear();
    if (prepping.isNotEmpty) {
      await Future.wait(
        prepping.map((Process process) async {
          try {
            process.kill();
            await process.exitCode.timeout(
              const Duration(milliseconds: 250),
              onTimeout: () => -1,
            );
          } catch (_) {}
        }),
      );
    }
    await _sweepOrphanChildren();
    await _stopCliCore();
    await CliSession.instance.close();
    for (final Process process in List<Process>.of(_coreProcesses.values)) {
      try {
        process.kill();
        await process.exitCode.timeout(
          const Duration(milliseconds: 400),
          onTimeout: () => -1,
        );
      } on Exception {}
    }
    _coreProcesses.clear();
    for (final int pid in List<int>.of(_runningPids)) {
      await _native.killPid(pid);
    }
    for (final String binary in List<String>.of(_runningBinaries)) {
      await _native.killByName(binary);
    }
    _runningPids.clear();
    _runningBinaries.clear();
  }

  Future<void> _sweepOrphanChildren() async {
    try {
      final List<int> held = await UmbrellaCore.heldReservedPorts();
      if (held.isEmpty) {
        return;
      }
      final List<PortHolder> holders = await UmbrellaCore.holders(
        held,
        native: _native,
      );
      for (final PortHolder holder in holders) {
        if (holder.isOurs && !_runningPids.contains(holder.pid)) {
          await _native.killPid(holder.pid);
          _orphansKilled++;
        }
      }
    } on Object {}
  }

  Future<void> _stopCliCore() async {
    for (final String binary in <String>[
      umbrellaCliBinary,
      UmbrellaCore.engineBinary,
      UmbrellaCore.adminBinary,
    ]) {
      final int killed = await _native.killByName(binary);
      if (killed > 0) {
        _orphansKilled += killed;
      }
    }
    try {
      final File pid = File(
        '${_provisioner.dataDir}${Platform.pathSeparator}run'
        '${Platform.pathSeparator}umbrella-core.pid',
      );
      if (await pid.exists()) {
        await pid.delete();
      }
    } on FileSystemException {}
  }

  DateTime? _lastConnectDiagnosticAt;
  static const Duration _connectDiagnosticGap = Duration(minutes: 2);
  String _hostCheckSummary = '';

  String get hostCheckSummary => _hostCheckSummary;

  String _cacheOwner = '';
  DateTime? _lastGoodSavedAt;
  String _lastGoodNodeId = '';
  bool _usingCachedNodes = false;
  ShutdownKind _lastShutdownKind = ShutdownKind.none;

  bool get usingCachedNodes => _usingCachedNodes;
  ShutdownKind get lastShutdownKind => _lastShutdownKind;
  DateTime? get lastGoodSavedAt => _lastGoodSavedAt;

  String get antiShutdownStatusFa => AntiShutdown.statusFa(
        enabled: _settings.antiShutdownMode,
        nodeCount: _nodes.where((VpnNode node) => !node.disabled).length,
        endpointCount: AntiShutdown.endpointKeys(_nodes).length,
        cacheSavedAt: _lastGoodSavedAt,
        lastKind: _lastShutdownKind,
      );

  void setCacheOwner(String owner) {
    _cacheOwner = owner;
    if (owner.isNotEmpty && _nodes.isNotEmpty) {
      unawaited(_cacheNodes());
    }
  }

  Future<bool> restoreLastGoodNodes(String owner) async {
    if (owner.isEmpty) return false;
    _cacheOwner = owner;
    final String? raw =
        await LocalStore.instance.readFile(StoreKeys.lastGoodNodes);
    final LastGoodCache? cache = LastGoodCache.decode(raw, owner: owner);
    if (cache == null) return false;
    _lastGoodSavedAt = cache.savedAt;
    _lastGoodNodeId = cache.lastGoodNodeId;
    if (_nodes.isEmpty || _nodes.every((VpnNode n) => n.disabled)) {
      _usingCachedNodes = true;
      await applyNodes(cache.nodes, measure: false, fromCache: true);
      _log.add(
        'اشتراک در دسترس نیست؛ آخرین پیکربندی سالم ذخیره شده '
        '(${Fa.num(cache.nodes.length)} مسیر، ${Fa.relative(cache.savedAt)}) '
        'برای اتصال استفاده می شود.',
        level: 'warning',
      );
    }
    return true;
  }

  Future<void> clearLastGoodNodes() async {
    _cacheOwner = '';
    _lastGoodSavedAt = null;
    _lastGoodNodeId = '';
    _usingCachedNodes = false;
    await LocalStore.instance.deleteFile(StoreKeys.lastGoodNodes);
    await LocalStore.instance.deleteFile(StoreKeys.nodesCache);
  }

  Future<String> _diagnoseShutdown(
    List<VpnNode> failed,
    String reason, {
    required int attempted,
  }) async {
    try {
      _setStatus(
        VpnStatus.connecting,
        'همه مسیرها آزمایش شد؛ در حال تشخیص نوع قطع اینترنت...',
      );
      final netState = await _native.networkState();
      final Map<String, dynamic> report = await ConnectDiagnostics.run(
        nodes: failed
            .where((VpnNode node) => !node.sourceId.startsWith('emergency-'))
            .toList(growable: false),
        lastError: reason,
        deviceOnline: netState?.online ?? true,
      );
      if (_disposed || _cancelRequested) return '';
      _hostCheckSummary = ConnectDiagnostics.summaryFor(report);
      final String kindName = '${report['shutdown_kind'] ?? ''}';
      _lastShutdownKind = ShutdownKind.values.firstWhere(
        (ShutdownKind kind) => kind.name == kindName,
        orElse: () => ShutdownKind.unknown,
      );
      final ShutdownDiagnosis diagnosis = AntiShutdown.classify(
        interfaceOnline: netState?.online ?? true,
        domesticOk: report['domestic_ok'] == true,
        foreignOk: report['foreign_ok'] == true,
        dnsOk: report['dns_ok'] == true,
        serverOk: report['server_ok'] == true,
        attempted: failed
                    .where(
                      (VpnNode node) =>
                          !node.sourceId.startsWith('emergency-'),
                    )
                    .length >
                attempted
            ? failed
                .where(
                  (VpnNode node) => !node.sourceId.startsWith('emergency-'),
                )
                .length
            : attempted,
      );
      _setStatus(VpnStatus.failed, diagnosis.messageFa);
      _log.add(diagnosis.messageFa, level: 'error');
      final Future<void> Function(Map<String, dynamic> report)? send =
          onConnectFailureDiagnostic;
      if (send != null) {
        unawaited(send(report));
      }
      return diagnosis.messageFa;
    } on Object {
      return '';
    }
  }

  void _scheduleConnectDiagnostic(List<VpnNode> failed, String reason) {
    if (_emergencySession || _disposed) return;
    final List<VpnNode> targets = failed
        .where((VpnNode node) => !node.sourceId.startsWith('emergency-'))
        .toList(growable: false);
    if (targets.isEmpty) return;
    final DateTime now = DateTime.now();
    final DateTime? last = _lastConnectDiagnosticAt;
    if (last != null && now.difference(last) < _connectDiagnosticGap) return;
    _lastConnectDiagnosticAt = now;
    unawaited(_runConnectDiagnostic(targets, reason));
  }

  Future<void> _runConnectDiagnostic(
    List<VpnNode> targets,
    String reason,
  ) async {
    try {
      final netState = await _native.networkState();
      final Map<String, dynamic> report = await ConnectDiagnostics.run(
        nodes: targets,
        lastError: reason,
        deviceOnline: netState?.online ?? true,
      );
      if (_disposed) return;
      _hostCheckSummary = ConnectDiagnostics.summaryFor(report);
      notifyListeners();
      final Future<void> Function(Map<String, dynamic> report)? send =
          onConnectFailureDiagnostic;
      if (send != null) await send(report);
    } catch (_) {}
  }

  Future<void> _failAndCleanup(String reason) async {
    _waitingForNetwork = false;
    _stopNetworkWatcher();
    _requestedNode = null;
    _autoSession = false;
    await _stopCoreBlockLogMonitor();
    await _stopCores();
    await _stopHttpsFilterProxy();
    await _disableProxy();
    _statsTimer?.cancel();
    _healthTimer?.cancel();
    _ipTimer?.cancel();
    _stopLiveMeasurement();
    _connectedAt = null;
    _activeCoreLogPath = '';
    _tunnelVerified = false;
    _stats = TunnelStats.empty;
    _setStatus(VpnStatus.failed, reason);
    await _sound.play('error');
    await _tray.update(
      state: 'failed',
      tooltip: '${AppConfig.appName} - خطای اتصال',
      connected: false,
    );
    if (_settings.notificationsEnabled) {
      await _tray.balloon('اتصال برقرار نشد', reason, warning: true);
    }
    _log.add(reason, level: 'error');
  }

  Future<void> restoreNetwork() async {
    await _native.restoreNetworkDefaults();
    _proxyPort = 0;
    _log.add('تنظیمات شبکه به حالت پیش فرض بازگشت.', level: 'warning');
    _notify();
  }

  Future<void> refreshIp() async {
    if (_disposed || _shuttingDown || _connectInFlight || _status.busy) {
      return;
    }
    if (_status == VpnStatus.connected) {
      await _verifyTunnel(allowRetry: false);
      return;
    }
    if (!_canCaptureBaselineIp) {
      return;
    }
    final GeoInfo fetched = await _ip.fetch(force: true);
    if (!_canCaptureBaselineIp || fetched.ip.isEmpty) {
      return;
    }
    _geo = fetched;
    _realIp = fetched.ip;
    _realCountryCode = fetched.flagCode.toLowerCase();
    _notify();
  }

  void _setStatus(VpnStatus status, String message) {
    _status = status;
    _message = message;
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _prewarmCancelled = true;
    _prewarmTimer?.cancel();
    _filterReloadTimer?.cancel();
    _liveReloadTimer?.cancel();
    _autoConnectRetryTimer?.cancel();
    _waitingForNetwork = false;
    _stopNetworkWatcher();
    _statsTimer?.cancel();
    _healthTimer?.cancel();
    _ipTimer?.cancel();
    _pingTimer?.cancel();
    unawaited(_stopCoreBlockLogMonitor());
    unawaited(_blockServer?.stop());
    unawaited(_stopHttpsFilterProxy());
    super.dispose();
  }
}

class VpnVisuals {
  const VpnVisuals._();

  static Color color(BuildContext context, VpnStatus status) {
    final UmbrellaColors colors = context.colors;
    switch (status) {
      case VpnStatus.connected:
        return colors.success;
      case VpnStatus.failed:
        return colors.danger;
      case VpnStatus.disconnected:
        return colors.textSecondary;
      default:
        return colors.warning;
    }
  }

  static IconData icon(VpnStatus status) {
    switch (status) {
      case VpnStatus.connected:
        return Icons.shield_rounded;
      case VpnStatus.failed:
        return Icons.error_outline_rounded;
      case VpnStatus.disconnected:
        return Icons.shield_outlined;
      case VpnStatus.disconnecting:
        return Icons.pause_circle_outline_rounded;
      default:
        return Icons.sync_rounded;
    }
  }
}
