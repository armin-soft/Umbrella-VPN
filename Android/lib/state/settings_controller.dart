import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/storage.dart';
import '../models/models.dart';
import '../platform/native.dart';
import '../platform/services.dart';

class SettingsController extends ChangeNotifier {
  SettingsController({
    required NativeBridge native,
    required SoundService sound,
  }) : _native = native,
       _sound = sound;

  final NativeBridge _native;
  final SoundService _sound;

  Future<void> _pendingSave = Future<void>.value();
  int _saveSeq = 0;
  Timer? _debugRevertTimer;
  DateTime? _debugLogExpiresAt;

  DateTime? get debugLogExpiresAt => _debugLogExpiresAt;

  bool get diagnosticActive =>
      _debugLogExpiresAt != null && _debugLogExpiresAt!.isAfter(DateTime.now());

  Duration get diagnosticRemaining {
    final DateTime? expires = _debugLogExpiresAt;
    if (expires == null) return Duration.zero;
    final Duration left = expires.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  VoidCallback? onDebugLogExpired;

  AppSettings _settings = const AppSettings();
  AppSettings get settings => _settings;

  bool _landingSeen = false;
  bool get landingSeen => _landingSeen;

  ThemeMode get themeMode {
    switch (_settings.theme) {
      case ThemePreference.dark:
        return ThemeMode.dark;
      case ThemePreference.light:
        return ThemeMode.light;
      case ThemePreference.system:
        return ThemeMode.system;
    }
  }

  Brightness resolveBrightness(Brightness platformBrightness) {
    switch (_settings.theme) {
      case ThemePreference.dark:
        return Brightness.dark;
      case ThemePreference.light:
        return Brightness.light;
      case ThemePreference.system:
        return platformBrightness;
    }
  }

  Future<void> load() async {
    final Map<String, dynamic> json = LocalStore.instance.readJson(
      StoreKeys.settings,
    );
    if (json.isNotEmpty) {
      _settings = AppSettings.fromJson(json);
    }
    _landingSeen = LocalStore.instance.readBool(StoreKeys.landingSeen);
    _sound.enabled = _settings.soundEnabled;
    if (Platform.isAndroid && _settings.startOnBoot) {
      unawaited(_native.setAutostart(true));
    }
    if (Platform.isAndroid) {
      unawaited(
        _native.setNotificationsEnabled(_settings.notificationsEnabled),
      );
    }
    await _restoreOrExpireDebugSession();
    notifyListeners();
  }

  Future<void> markLandingSeen() async {
    _landingSeen = true;
    await LocalStore.instance.writeBool(StoreKeys.landingSeen, true);
    notifyListeners();
  }

  Future<void> update(AppSettings next, {bool applyNative = true}) async {
    final AppSettings previous = _settings;
    _settings = next;
    _sound.enabled = next.soundEnabled;
    if (previous.logLevel != next.logLevel) {
      _syncDebugRevertTimer(next.logLevel);
    }
    notifyListeners();
    final int seq = ++_saveSeq;
    final Future<void> save = _pendingSave.then((_) async {
      if (seq != _saveSeq) {
        return;
      }
      await LocalStore.instance.writeJson(
        StoreKeys.settings,
        _settings.toJson(),
      );
    });
    _pendingSave = save.catchError((Object error) {
      AppLogger.instance.add(
        'ذخیره تنظیمات ناموفق بود: $error',
        level: 'error',
      );
    });
    await save;
    if (!applyNative) {
      return;
    }
    if (Platform.isAndroid && previous.startOnBoot != next.startOnBoot) {
      await _native.setAutostart(next.startOnBoot);
    }
    if (previous.notificationsEnabled != next.notificationsEnabled) {
      await _native.setNotificationsEnabled(next.notificationsEnabled);
    }
    if (Platform.isAndroid &&
        (previous.perAppProxyMode != next.perAppProxyMode ||
        !_sameStrings(
          previous.perAppIncludePackages,
          next.perAppIncludePackages,
        ) ||
        !_sameStrings(
          previous.perAppExcludePackages,
          next.perAppExcludePackages,
        ))) {
      await _native.setPerAppProxy(
        mode: next.perAppProxyMode,
        includePackages: next.perAppIncludePackages,
        excludePackages: next.perAppExcludePackages,
      );
    }
  }

  static bool _sameStrings(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> resetToDefaults() async {
    await update(const AppSettings());
  }

  Future<void> setTheme(ThemePreference theme) async {
    if (_settings.theme == theme) {
      return;
    }
    await update(_settings.copyWith(theme: theme), applyNative: false);
  }

  Future<void> toggleTheme({Brightness? effectiveBrightness}) async {
    final bool isDark;
    if (_settings.theme == ThemePreference.dark) {
      isDark = true;
    } else if (_settings.theme == ThemePreference.light) {
      isDark = false;
    } else {
      final Brightness current =
          effectiveBrightness ??
          WidgetsBinding.instance.platformDispatcher.platformBrightness;
      isDark = current == Brightness.dark;
    }
    final ThemePreference next = isDark
        ? ThemePreference.light
        : ThemePreference.dark;
    await setTheme(next);
  }

  Future<void> setAutoConnect(bool value) async {
    await update(_settings.copyWith(autoConnect: value));
  }

  Future<void> setAntiShutdownMode(bool value) async {
    await update(_settings.copyWith(antiShutdownMode: value));
    _notifyUserSettingsChanged();
  }

  Future<void> setEmergencyClientEnabled(bool value) async {
    await update(_settings.copyWith(emergencyClientEnabled: value));
    _notifyUserSettingsChanged();
  }

  void Function(UserSettingsSync settings)? onUserSettingsChanged;
  bool _applyingRemoteUserSettings = false;

  void _notifyUserSettingsChanged() {
    if (_applyingRemoteUserSettings) return;
    onUserSettingsChanged?.call(
      UserSettingsSync(
        nationalInternet: _settings.antiShutdownMode,
        selectionMode: _settings.selectionMode,
        emergencyClient: _settings.emergencyClientEnabled,
      ),
    );
  }

  Future<void> applyRemoteUserSettings(UserSettingsSync remote) async {
    if (remote.isEmpty) return;
    final AppSettings next = _settings.copyWith(
      antiShutdownMode: remote.nationalInternet ?? _settings.antiShutdownMode,
      selectionMode: remote.selectionMode ?? _settings.selectionMode,
      emergencyClientEnabled:
          remote.emergencyClient ?? _settings.emergencyClientEnabled,
    );
    if (next.antiShutdownMode == _settings.antiShutdownMode &&
        next.selectionMode == _settings.selectionMode &&
        next.emergencyClientEnabled == _settings.emergencyClientEnabled) {
      return;
    }
    _applyingRemoteUserSettings = true;
    try {
      await update(next);
    } finally {
      _applyingRemoteUserSettings = false;
    }
  }

  Future<void> setFreeCorePorts(bool value) async {
    await update(_settings.copyWith(freeCorePorts: value));
  }

  Future<void> migrateConnectionMode() async {
    final Map<String, dynamic> stored = LocalStore.instance.readJson(
      StoreKeys.settings,
    );
    final bool needsModeMigration =
        stored.isNotEmpty &&
        (stored['connectionModeVersion'] !=
                AppSettings.currentTunnelOnlyVersion ||
            stored.containsKey('serviceMode') ||
            stored.containsKey('corePreference') ||
            stored.containsKey('modeChoiceExplicit') ||
            stored['tunMode'] != true);
    if (!needsModeMigration) return;
    await update(_settings, applyNative: false);
  }

  Future<void> setShowCli(bool value) async {
    await update(_settings.copyWith(showCli: value));
  }

  Future<void> setSound(bool value) async {
    await update(_settings.copyWith(soundEnabled: value));
  }

  Future<void> setBatteryOptimization(bool value) async {
    await update(
      _settings.copyWith(batteryOptimization: value),
      applyNative: false,
    );
  }

  Future<void> setNotifications(bool value) async {
    await update(_settings.copyWith(notificationsEnabled: value));
  }

  Future<void> setStartOnBoot(bool value) async {
    await update(_settings.copyWith(startWithWindows: value));
  }

  Future<void> setPerAppProxy({
    required String mode,
    List<String>? includePackages,
    List<String>? excludePackages,
  }) async {
    await update(
      _settings.copyWith(
        perAppProxyMode: mode,
        perAppIncludePackages: includePackages,
        perAppExcludePackages: excludePackages,
      ),
    );
  }

  Future<void> setSelectionMode(SelectionMode mode) async {
    await update(_settings.copyWith(selectionMode: mode));
    _notifyUserSettingsChanged();
  }

  Future<void> setServerRegion(String countryCode) async {
    await update(_settings.copyWith(serverRegionCode: countryCode));
  }

  Future<void> setStickyMinutes(int minutes) async {
    await update(_settings.copyWith(stickyMinutes: minutes));
  }

  Future<void> setAutoFailover(bool value) async {
    await update(_settings.copyWith(autoFailover: value));
  }

  Future<void> setTunStack(TunStack stack) async {
    await update(_settings.copyWith(tunStack: stack));
  }

  Future<void> setMtu(int mtu) async {
    await update(_settings.copyWith(mtu: mtu.clamp(1280, 9000)));
  }

  Future<void> setBlockIpv6(bool value) async {
    await setIpv6RouteMode(
      value ? Ipv6RouteMode.ipv4Only : Ipv6RouteMode.preferIpv4,
    );
  }

  Future<void> setIpv6RouteMode(Ipv6RouteMode mode) async {
    await update(_settings.copyWith(ipv6RouteMode: mode));
  }

  Future<void> setStrictRoute(bool value) async {
    await update(_settings.copyWith(strictRoute: value));
  }

  Future<void> setMixedPort(int port) async {
    if (!LanSharing.isValidPort(
      port,
      forbiddenPort: _settings.lanSharingPort,
    )) {
      throw const FormatException(
        'پورت باید بین ۱۰۲۴ تا ۶۵۵۳۵ و متفاوت از پورت اشتراک باشد',
      );
    }
    await update(_settings.copyWith(mixedPort: port));
  }

  Future<void> setLocalProxyInVpn(bool value) async {
    await update(_settings.copyWith(localProxyInVpn: value));
  }

  Future<void> setLocalProxyAuth(bool value) async {
    await update(_settings.copyWith(localProxyAuth: value));
  }

  Future<void> setAllowConnectionFromLan(bool value) async {
    await update(_settings.copyWith(allowConnectionFromLan: value));
  }

  Future<void> setLanSharingPort(int port) async {
    if (!LanSharing.isValidPort(port, forbiddenPort: _settings.mixedPort)) {
      throw const FormatException(
        'پورت باید بین ۱۰۲۴ تا ۶۵۵۳۵ و متفاوت از پورت پروکسی محلی باشد',
      );
    }
    await update(_settings.copyWith(lanSharingPort: port));
  }

  Future<void> setLanSharingPassword(String raw) async {
    final String clean = raw.trim();
    if (!LanSharing.isValidPassword(clean)) {
      throw const FormatException('رمز باید حداقل ۴ کاراکتر باشد');
    }
    await update(_settings.copyWith(lanSharingPassword: clean));
  }

  Future<void> setRemoteDns(String value) async {
    if (!NetworkDns.presets.containsKey(value)) {
      throw ArgumentError.value(value, 'remoteDns');
    }
    await update(_settings.copyWith(remoteDns: value));
  }

  Future<void> setDirectDns(String value) async {
    if (!NetworkDns.presets.containsKey(value)) {
      throw ArgumentError.value(value, 'directDns');
    }
    await update(_settings.copyWith(directDns: value));
  }

  Future<void> setRemoteDnsStrategy(DnsDomainStrategy strategy) async {
    await update(_settings.copyWith(remoteDnsStrategy: strategy));
  }

  Future<void> setDirectDnsStrategy(DnsDomainStrategy strategy) async {
    await update(_settings.copyWith(directDnsStrategy: strategy));
  }

  Future<void> setEnableFakeDns(bool value) async {
    await update(_settings.copyWith(enableFakeDns: value));
  }

  Future<void> setRoutingRegion(RoutingRegion region) async {
    await update(_settings.copyWith(routingRegion: region));
  }

  Future<void> setBypassLan(bool value) async {
    await update(_settings.copyWith(bypassLan: value));
  }

  Future<void> setHttpsAdFilter(bool value) async {
    await update(_settings.copyWith(httpsAdFilter: value));
  }

  Future<void> setHttpsAdFilterMode(String mode) async {
    await update(
      _settings.copyWith(
        httpsAdFilterMode: AppSettings.normalizeHttpsAdFilterMode(mode),
      ),
    );
  }

  Future<void> setResolveDestination(bool value) async {
    await update(_settings.copyWith(resolveDestination: value));
  }

  Future<void> setBlockQuic(bool value) async {
    await update(_settings.copyWith(blockQuic: value));
  }

  Future<void> setLogLevel(String level) async {
    await update(_settings.copyWith(logLevel: CoreLogLevel.normalize(level)));
  }

  Future<void> setTlsTricks(TlsTricksSettings tricks) async {
    await update(_settings.copyWith(tlsTricks: tricks));
  }

  Future<void> setChain(ChainSettings chain) async {
    if (chain.enabled && chain.validationError != null)
      throw FormatException(chain.validationError!);
    await update(_settings.copyWith(chain: chain));
  }

  Future<void> setAppRoutes(List<AppRouteRule> rules) async {
    if (rules.length > 64) throw const FormatException('حداکثر ۶۴ قانون');
    final Set<String> seen = <String>{};
    for (final AppRouteRule rule in rules) {
      if (rule.validationError != null)
        throw FormatException(rule.validationError!);
      if (!seen.add(rule.process.trim().toLowerCase()))
        throw const FormatException('قانون تکراری برای برنامه');
    }
    await update(_settings.copyWith(appRoutes: rules));
  }

  Future<void> setOccasionEffects(bool value) async {
    await update(_settings.copyWith(occasionEffects: value));
  }

  Future<void> setOccasionIntensity(double value) async {
    await update(_settings.copyWith(occasionIntensity: value.clamp(0.0, 1.0)));
  }

  Future<void> setOccasionSound(bool value) async {
    await update(_settings.copyWith(occasionSound: value));
  }

  Future<void> setOccasionIcon(bool value) async {
    await update(_settings.copyWith(occasionIcon: value));
  }

  Future<void> setCheckUpdates(bool value) async {
    await update(_settings.copyWith(checkUpdatesOnStart: value));
  }

  Future<void> setTurboMode(bool value) async {
    await update(_settings.copyWith(turboMode: value));
  }

  Future<void> setPingInterval(int seconds) async {
    await update(
      _settings.copyWith(pingIntervalSeconds: seconds.clamp(30, 900)),
    );
  }

  Future<void> rememberProfile({
    String? firstName,
    String? lastName,
    String? phone,
  }) async {
    await update(
      _settings.copyWith(
        firstName: firstName ?? _settings.firstName,
        lastName: lastName ?? _settings.lastName,
        phone: phone ?? _settings.phone,
      ),
      applyNative: false,
    );
  }

  Future<void> rememberNode(String nodeId) async {
    await update(_settings.copyWith(lastNodeId: nodeId), applyNative: false);
  }

  Future<void> startDiagnosticSession({String level = 'debug'}) async {
    final String normalized = CoreLogLevel.normalize(level);
    final String target = (normalized == 'debug' || normalized == 'trace')
        ? normalized
        : 'debug';
    final DateTime expires = DateTime.now().add(const Duration(minutes: 10));
    await _writeDebugUntil(expires);
    await update(_settings.copyWith(logLevel: target), applyNative: false);
    _scheduleDebugRevertAt(expires);
    notifyListeners();
  }

  Future<void> stopDiagnosticSession() async {
    _debugRevertTimer?.cancel();
    _debugRevertTimer = null;
    _debugLogExpiresAt = null;
    await _writeDebugUntil(null);
    await update(
      _settings.copyWith(logLevel: CoreLogLevel.defaultLevel),
      applyNative: false,
    );
  }

  Future<void> _restoreOrExpireDebugSession() async {
    final String normalized = CoreLogLevel.normalize(_settings.logLevel);
    if (normalized != 'debug' && normalized != 'trace') {
      _debugLogExpiresAt = null;
      await _writeDebugUntil(null);
      return;
    }
    final DateTime? savedUntil = _readDebugUntil();
    final DateTime now = DateTime.now();
    if (savedUntil == null || !savedUntil.isAfter(now)) {
      _debugLogExpiresAt = null;
      await _writeDebugUntil(null);
      _settings = _settings.copyWith(logLevel: CoreLogLevel.defaultLevel);
      if (LocalStore.instance.isReady) {
        await LocalStore.instance.writeJson(
          StoreKeys.settings,
          _settings.toJson(),
        );
      }
      return;
    }
    _scheduleDebugRevertAt(savedUntil);
  }

  DateTime? _readDebugUntil() {
    if (!LocalStore.instance.isReady) {
      return _debugLogExpiresAt;
    }
    final String? raw = LocalStore.instance.read(StoreKeys.debugLogUntil);
    if (raw == null || raw.trim().isEmpty) return null;
    return DateTime.tryParse(raw.trim())?.toLocal();
  }

  Future<void> _writeDebugUntil(DateTime? expires) async {
    if (!LocalStore.instance.isReady) return;
    await LocalStore.instance.write(
      StoreKeys.debugLogUntil,
      expires?.toUtc().toIso8601String(),
    );
  }

  void _syncDebugRevertTimer(String rawLevel) {
    _debugRevertTimer?.cancel();
    _debugRevertTimer = null;
    final String normalized = CoreLogLevel.normalize(rawLevel);
    if (normalized != 'debug' && normalized != 'trace') {
      _debugLogExpiresAt = null;
      unawaited(_writeDebugUntil(null));
      return;
    }
    final DateTime expires = DateTime.now().add(const Duration(minutes: 10));
    unawaited(_writeDebugUntil(expires));
    _scheduleDebugRevertAt(expires);
  }

  void _scheduleDebugRevertAt(DateTime expires) {
    _debugRevertTimer?.cancel();
    final Duration delay = expires.difference(DateTime.now());
    if (delay <= Duration.zero) {
      _debugLogExpiresAt = null;
      return;
    }
    _debugLogExpiresAt = expires;
    _debugRevertTimer = Timer(delay, () {
      if (_debugLogExpiresAt != expires) return;
      _debugLogExpiresAt = null;
      final String current = CoreLogLevel.normalize(_settings.logLevel);
      if (current == 'debug' || current == 'trace') {
        unawaited(() async {
          await _writeDebugUntil(null);
          await update(
            _settings.copyWith(logLevel: CoreLogLevel.defaultLevel),
            applyNative: false,
          );
          onDebugLogExpired?.call();
        }());
      }
    });
  }

  Future<bool> requestElevation() async {
    return _native.ensureVpnPermission();
  }

  @override
  void dispose() {
    _debugRevertTimer?.cancel();
    super.dispose();
  }
}
