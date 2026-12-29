library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/storage.dart';
import '../platform/native.dart';
import 'benchmark.dart';
import 'experience.dart';
import 'family.dart';
import 'feature_settings.dart';
import 'security_center.dart';

class FeatureController extends ChangeNotifier {
  FeatureController({required this.native});

  final NativeBridge native;

  static const String settingsKey = 'features.v1';
  static const String settingsPlainKey = 'features.v1.plain';
  static const String profilesKey = 'features.profiles.v1';
  static const String eventsKey = 'features.events.v1';
  static const String benchmarksKey = 'features.benchmarks.v1';
  static const String childRecordsKey = 'features.childRecords.v1';
  static const String wifiMemoryKey = 'features.wifiMemory.v1';

  FeatureSettings _settings = const FeatureSettings();
  FeatureSettings get settings => _settings;

  List<FamilyProfile> _profiles = const <FamilyProfile>[];
  List<FamilyProfile> get profiles => _profiles;

  final List<SecurityEvent> _events = <SecurityEvent>[];
  List<SecurityEvent> get events => List<SecurityEvent>.unmodifiable(_events);

  final Map<String, List<ChildDayRecord>> _childRecords =
      <String, List<ChildDayRecord>>{};

  final Map<String, WifiSnapshot> _wifiMemory = <String, WifiSnapshot>{};
  WifiSnapshot? _lastWifi;
  WifiSnapshot? get lastWifi => _lastWifi;
  EvilTwinVerdict? _lastEvilTwin;
  EvilTwinVerdict? get lastEvilTwin => _lastEvilTwin;

  bool _vaultAvailable = false;
  bool get vaultAvailable => _vaultAvailable;
  bool _alwaysOnVpn = false;
  bool get alwaysOnVpn => _alwaysOnVpn;
  String _biometricStatus = 'unavailable';
  String get biometricStatus => _biometricStatus;

  late final AppLockController appLock = AppLockController(
    enabled: false,
    timeoutMinutes: 5,
  );
  final TutorialController tutorial = TutorialController();

  Timer? _wifiTimer;
  bool _loaded = false;
  bool get loaded => _loaded;

  Future<void> Function()? onConnectRequested;
  Future<void> Function()? onDisconnectRequested;
  Future<void> Function()? onSpeedTestRequested;
  bool Function()? isVpnConnected;
  Future<void> Function(ConnectionMode mode)? applyModePreset;
  void Function(String message)? onNotice;

  FamilyProfile? get activeProfile {
    for (final FamilyProfile profile in _profiles) {
      if (profile.id == _settings.activeProfileId) return profile;
    }
    return null;
  }

  Future<void> load() async {
    _vaultAvailable = await native.vaultAvailable();
    _settings = await _readSettings();
    _profiles = _readProfiles();
    _events
      ..clear()
      ..addAll(_readEvents());
    _restoreBenchmarks();
    _restoreChildRecords();
    _restoreWifiMemory();
    _syncDerived();
    _alwaysOnVpn = await native.isAlwaysOnVpn();
    _biometricStatus = await native.biometricStatus();
    _loaded = true;
    notifyListeners();
    _startWifiPolling();
  }

  void _syncDerived() {
    BenchmarkRegistry.instance
      ..speedAwareEnabled = _settings.speedAwareSelection
      ..mode = _settings.mode
      ..onChanged = _persistBenchmarks;
    appLock
      ..enabled = _settings.appLock
      ..timeoutMinutes = _settings.appLockTimeoutMinutes;
    tutorial.onFinished = () {
      unawaited(update(_settings.copyWith(tutorialSeen: true)));
    };
  }

  Future<FeatureSettings> _readSettings() async {
    final String? encrypted = LocalStore.instance.read(settingsKey);
    if (encrypted != null && encrypted.isNotEmpty && _vaultAvailable) {
      final String? plain = await native.vaultDecrypt(encrypted);
      if (plain != null) {
        try {
          final Object? decoded = jsonDecode(plain);
          if (decoded is Map<String, dynamic>) {
            return FeatureSettings.fromJson(decoded);
          }
        } on FormatException {
        }
      }
    }
    final Map<String, dynamic> plain =
        LocalStore.instance.readJson(settingsPlainKey);
    return plain.isEmpty
        ? const FeatureSettings()
        : FeatureSettings.fromJson(plain);
  }

  Future<void> _persistSettings() async {
    final String encoded = jsonEncode(_settings.toJson());
    if (_vaultAvailable) {
      final String? encrypted = await native.vaultEncrypt(encoded);
      if (encrypted != null) {
        await LocalStore.instance.write(settingsKey, encrypted);
        await LocalStore.instance.remove(settingsPlainKey);
        return;
      }
    }
    await LocalStore.instance.write(settingsPlainKey, encoded);
  }

  Future<void> update(FeatureSettings next) async {
    final FeatureSettings previous = _settings;
    _settings = next;
    _syncDerived();
    notifyListeners();
    await _persistSettings();
    if (previous.killSwitch != next.killSwitch) {
      await native.setKillSwitchIntent(next.killSwitch);
      if (next.killSwitch) {
        _alwaysOnVpn = await native.isAlwaysOnVpn();
        notifyListeners();
      }
    }
    if (previous.mode != next.mode) {
      await applyModePreset?.call(next.mode);
    }
    if (previous.autoConnectUnknownWifi != next.autoConnectUnknownWifi ||
        previous.evilTwinGuard != next.evilTwinGuard) {
      _startWifiPolling();
    }
  }


  void recordEvent(SecurityEventKind kind, {String detail = ''}) {
    _events.add(SecurityEvent(kind: kind, at: DateTime.now(), detail: detail));
    if (_events.length > 500) {
      _events.removeRange(0, _events.length - 500);
    }
    unawaited(LocalStore.instance.writeJsonList(
      eventsKey,
      _events.map((SecurityEvent e) => e.toJson()).toList(),
    ));
    notifyListeners();
  }

  List<SecurityEvent> _readEvents() => <SecurityEvent>[
        for (final Object? raw in LocalStore.instance.readJsonList(eventsKey))
          if (SecurityEvent.fromJson(raw) case final SecurityEvent event) event,
      ];

  WeeklySecurityReport weeklyReport({DateTime? now}) =>
      buildWeeklySecurityReport(
        _events,
        now: now ?? DateTime.now(),
        killSwitchOn: _settings.killSwitch,
        leakProtectionOn: _settings.leakProtection,
        appLockOn: _settings.appLock,
        dnsBlockingOn:
            _settings.dnsTrackerBlocking || _settings.dnsMalwareBlocking,
      );


  void _restoreBenchmarks() {
    BenchmarkRegistry.instance.restore(<NodeBenchmark>[
      for (final Object? raw in LocalStore.instance.readJsonList(benchmarksKey))
        if (NodeBenchmark.fromJson(raw) case final NodeBenchmark b) b,
    ]);
  }

  void _persistBenchmarks() {
    unawaited(LocalStore.instance.writeJsonList(
      benchmarksKey,
      BenchmarkRegistry.instance.toJsonList(),
    ));
    notifyListeners();
  }


  List<FamilyProfile> _readProfiles() => <FamilyProfile>[
        for (final Object? raw in LocalStore.instance.readJsonList(profilesKey))
          if (FamilyProfile.fromJson(raw) case final FamilyProfile p) p,
      ];

  Future<void> saveProfile(FamilyProfile profile) async {
    final List<FamilyProfile> next = <FamilyProfile>[
      for (final FamilyProfile p in _profiles)
        if (p.id != profile.id) p,
      profile,
    ];
    _profiles = next;
    notifyListeners();
    await LocalStore.instance.writeJsonList(
      profilesKey,
      next.map((FamilyProfile p) => p.toJson()).toList(),
    );
  }

  Future<void> deleteProfile(String id) async {
    _profiles = _profiles.where((FamilyProfile p) => p.id != id).toList();
    if (_settings.activeProfileId == id) {
      await update(_settings.copyWith(activeProfileId: ''));
    }
    notifyListeners();
    await LocalStore.instance.writeJsonList(
      profilesKey,
      _profiles.map((FamilyProfile p) => p.toJson()).toList(),
    );
  }

  void _restoreChildRecords() {
    final Map<String, dynamic> raw =
        LocalStore.instance.readJson(childRecordsKey);
    raw.forEach((String profileId, dynamic list) {
      if (list is List) {
        _childRecords[profileId] = <ChildDayRecord>[
          for (final Object? item in list)
            if (ChildDayRecord.fromJson(item) case final ChildDayRecord r) r,
        ];
      }
    });
  }

  List<ChildDayRecord> childRecordsFor(String profileId) =>
      _childRecords[profileId] ?? const <ChildDayRecord>[];

  Future<void> recordChildDay({
    required String profileId,
    required Map<String, int> usageMinutesToday,
    int blockedAttemptsDelta = 0,
    Map<String, int> blockedByCategoryDelta = const <String, int>{},
  }) async {
    final DateTime now = DateTime.now();
    final String day =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final List<ChildDayRecord> records =
        List<ChildDayRecord>.of(_childRecords[profileId] ?? const []);
    final int index = records.indexWhere((ChildDayRecord r) => r.day == day);
    final ChildDayRecord previous =
        index >= 0 ? records[index] : ChildDayRecord(day: day);
    final Map<String, int> byCategory =
        Map<String, int>.of(previous.blockedByCategory);
    blockedByCategoryDelta.forEach(
        (String k, int v) => byCategory[k] = (byCategory[k] ?? 0) + v);
    final ChildDayRecord next = ChildDayRecord(
      day: day,
      blockedAttempts: previous.blockedAttempts + blockedAttemptsDelta,
      blockedByCategory: byCategory,
      usageMinutes:
          usageMinutesToday.values.fold(0, (int a, int b) => a + b),
      topApps: usageMinutesToday,
    );
    if (index >= 0) {
      records[index] = next;
    } else {
      records.add(next);
    }
    _childRecords[profileId] = records;
    notifyListeners();
    await LocalStore.instance.writeJson(
      childRecordsKey,
      <String, dynamic>{
        for (final MapEntry<String, List<ChildDayRecord>> e
            in _childRecords.entries)
          e.key: e.value.map((ChildDayRecord r) => r.toJson()).toList(),
      },
    );
  }

  WeeklyChildReport? weeklyChildReport(String profileId) {
    FamilyProfile? profile;
    for (final FamilyProfile p in _profiles) {
      if (p.id == profileId) profile = p;
    }
    if (profile == null) return null;
    return buildWeeklyChildReport(
      profile,
      childRecordsFor(profileId),
      now: DateTime.now(),
    );
  }

  Future<List<String>> exhaustedAppsNow() async {
    final FamilyProfile? profile = activeProfile;
    if (profile == null || profile.dailyAppLimitsMinutes.isEmpty) {
      return const <String>[];
    }
    final Map<String, int> usage = await native.usageMinutesToday();
    if (usage.isNotEmpty) {
      unawaited(recordChildDay(profileId: profile.id, usageMinutesToday: usage));
    }
    return FamilyPolicy.exhaustedApps(profile, usage);
  }


  void _restoreWifiMemory() {
    final Map<String, dynamic> raw =
        LocalStore.instance.readJson(wifiMemoryKey);
    raw.forEach((String ssid, dynamic value) {
      final WifiSnapshot? snapshot = WifiSnapshot.fromJson(value);
      if (snapshot != null) _wifiMemory[ssid] = snapshot;
    });
  }

  void _startWifiPolling() {
    _wifiTimer?.cancel();
    if (!_settings.autoConnectUnknownWifi && !_settings.evilTwinGuard) return;
    _wifiTimer = Timer.periodic(
      const Duration(seconds: 45),
      (_) => unawaited(checkWifiNow()),
    );
    unawaited(checkWifiNow());
  }

  Future<WifiDecision> checkWifiNow() async {
    final Map<String, dynamic>? raw = await native.wifiSnapshot();
    final WifiSnapshot? current = WifiSnapshot.fromJson(raw);
    _lastWifi = current;
    if (current == null || !current.isWifi || current.ssid.isEmpty) {
      notifyListeners();
      return WifiDecision.ignore;
    }
    EvilTwinVerdict? verdict;
    if (_settings.evilTwinGuard) {
      verdict = EvilTwinDetector.evaluate(
        current: current,
        remembered: _wifiMemory[current.ssid],
      );
      _lastEvilTwin = verdict;
      if (verdict.dnsHijackSuspected) {
        recordEvent(SecurityEventKind.dnsHijackSuspected,
            detail: verdict.reasons.join(' '));
      }
      if (verdict.suspected) {
        recordEvent(SecurityEventKind.evilTwinSuspected,
            detail: verdict.reasons.join(' '));
      }
    }
    final WifiDecision decision = WifiGuard.decide(
      current: current,
      knownSsids: _settings.knownWifiSsids,
      autoConnectEnabled: _settings.autoConnectUnknownWifi,
      vpnConnected: isVpnConnected?.call() ?? false,
      evilTwin: verdict,
    );
    switch (decision) {
      case WifiDecision.autoConnect:
        recordEvent(SecurityEventKind.unknownWifi, detail: current.ssid);
        onNotice?.call(
            'وای‌فای ناشناس «${current.ssid}» شناسایی شد؛ اتصال خودکار برقرار می‌شود.');
        await onConnectRequested?.call();
      case WifiDecision.warnEvilTwin:
        onNotice?.call(
            'هشدار: شبکه «${current.ssid}» مشکوک است. ${verdict?.reasons.join(' ') ?? ''}');
        if (!(isVpnConnected?.call() ?? false)) {
          await onConnectRequested?.call();
        }
      case WifiDecision.ignore:
        break;
    }
    final bool known = _settings.knownWifiSsids
        .any((String s) => s.toLowerCase() == current.ssid.toLowerCase());
    if (known && verdict?.suspected != true) {
      _wifiMemory[current.ssid] = current;
      unawaited(LocalStore.instance.writeJson(
        wifiMemoryKey,
        <String, dynamic>{
          for (final MapEntry<String, WifiSnapshot> e in _wifiMemory.entries)
            e.key: e.value.toJson(),
        },
      ));
    }
    notifyListeners();
    return decision;
  }

  Future<void> trustCurrentWifi() async {
    final WifiSnapshot? current = _lastWifi;
    if (current == null || current.ssid.isEmpty) return;
    final List<String> known = <String>{
      ..._settings.knownWifiSsids,
      current.ssid,
    }.toList();
    _wifiMemory[current.ssid] = current;
    await update(_settings.copyWith(knownWifiSsids: known));
  }


  Future<bool> unlockWithBiometric() async {
    final bool ok = await native.authenticateBiometric();
    if (ok) {
      appLock.markUnlocked(DateTime.now());
    } else {
      appLock.markFailed();
      recordEvent(SecurityEventKind.appLockFailed);
    }
    notifyListeners();
    return ok;
  }

  Future<VoiceAction> runVoiceCommand() async {
    final String? transcript = await native.recognizeSpeech();
    if (transcript == null || transcript.trim().isEmpty) {
      return VoiceAction.unknown;
    }
    final VoiceAction action = VoiceCommandParser.parse(transcript);
    await performVoiceAction(action);
    return action;
  }

  Future<void> performVoiceAction(VoiceAction action) async {
    switch (action) {
      case VoiceAction.connect:
      case VoiceAction.fastest:
        await onConnectRequested?.call();
      case VoiceAction.disconnect:
        await onDisconnectRequested?.call();
      case VoiceAction.gamingMode:
        await update(_settings.copyWith(mode: ConnectionMode.gaming));
        await onConnectRequested?.call();
      case VoiceAction.streamingMode:
        await update(_settings.copyWith(mode: ConnectionMode.streaming));
        await onConnectRequested?.call();
      case VoiceAction.downloadMode:
        await update(_settings.copyWith(mode: ConnectionMode.download));
        await onConnectRequested?.call();
      case VoiceAction.speedTest:
        await onSpeedTestRequested?.call();
      case VoiceAction.killSwitchOn:
        await update(_settings.copyWith(killSwitch: true));
      case VoiceAction.unknown:
        break;
    }
  }

  LinkScanResult scanLink(String url, {bool isDownload = false}) {
    final LinkScanResult result =
        LinkScanner.scan(url, isDownload: isDownload);
    if (_settings.linkScan && result.blocked) {
      recordEvent(SecurityEventKind.blockedLink, detail: url);
    }
    if (_settings.bankPhishingGuard && result.bankWarning != null) {
      recordEvent(SecurityEventKind.bankPhishingWarning, detail: url);
    }
    return result;
  }

  @override
  void dispose() {
    _wifiTimer?.cancel();
    super.dispose();
  }
}
