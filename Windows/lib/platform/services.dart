import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/legacy.dart';

import '../core/app_config.dart';
import '../core/utils.dart';
import '../data/resilient_mirrors.dart';
import '../models/models.dart';
import 'native.dart';

class SoundService {
  SoundService() {
    for (final AudioPlayer player in <AudioPlayer>[
      _clickPlayer,
      _statePlayer,
      _alertPlayer,
    ]) {
      unawaited(
        player.setReleaseMode(ReleaseMode.stop).catchError((Object _) {}),
      );
    }
  }

  final AudioPlayer _clickPlayer = AudioPlayer();
  final AudioPlayer _statePlayer = AudioPlayer();
  final AudioPlayer _alertPlayer = AudioPlayer();
  bool enabled = true;
  bool _failureReported = false;
  DateTime? _lastClick;
  String _lastStateEvent = '';
  DateTime? _lastStateEventAt;
  String _lastAlertEvent = '';
  DateTime? _lastAlertEventAt;

  Future<void> play(String name) async {
    if (!enabled ||
        !const <String>{
          'click',
          'connect',
          'disconnect',
          'error',
          'notify',
          'occasion',
        }.contains(name))
      return;
    final DateTime now = DateTime.now();
    final AudioPlayer player;
    if (name == 'click') {
      if (_lastClick != null &&
          now.difference(_lastClick!) < const Duration(milliseconds: 40)) {
        return;
      }
      _lastClick = now;
      player = _clickPlayer;
    } else if (name == 'connect' || name == 'disconnect') {
      if (_lastStateEvent == name &&
          _lastStateEventAt != null &&
          now.difference(_lastStateEventAt!) <
              const Duration(milliseconds: 500)) {
        return;
      }
      _lastStateEvent = name;
      _lastStateEventAt = now;
      player = _statePlayer;
    } else {
      if (_lastAlertEvent == name &&
          _lastAlertEventAt != null &&
          now.difference(_lastAlertEventAt!) <
              const Duration(milliseconds: 500)) {
        return;
      }
      _lastAlertEvent = name;
      _lastAlertEventAt = now;
      player = _alertPlayer;
    }
    try {
      await player.stop();
      if (!enabled) {
        return;
      }
      await player.play(
        name == 'occasion'
            ? BytesSource(_occasionChime())
            : AssetSource('sounds/$name.wav'),
        volume: name == 'click' ? 0.55 : 0.85,
      );
      _failureReported = false;
    } catch (_) {
      if (!_failureReported) {
        _failureReported = true;
        AppLogger.instance.add(
          'پخش صدای برنامه ناموفق بود؛ خروجی صدا و تنظیمات ویندوز را بررسی کنید.',
          level: 'warning',
        );
      }
    }
  }

  static Uint8List? _chimeCache;
  static Uint8List _occasionChime() {
    if (_chimeCache != null) return _chimeCache!;
    const int rate = 22050;
    const List<double> notes = <double>[659.25, 783.99, 1046.5];
    final int samples = (rate * 1.2).round();
    final ByteData data = ByteData(44 + samples * 2);
    void str(int off, String v) {
      for (int i = 0; i < v.length; i++) {
        data.setUint8(off + i, v.codeUnitAt(i));
      }
    }
    str(0, 'RIFF'); data.setUint32(4, 36 + samples * 2, Endian.little);
    str(8, 'WAVEfmt '); data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little); data.setUint16(22, 1, Endian.little);
    data.setUint32(24, rate, Endian.little);
    data.setUint32(28, rate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little); data.setUint16(34, 16, Endian.little);
    str(36, 'data'); data.setUint32(40, samples * 2, Endian.little);
    for (int i = 0; i < samples; i++) {
      final double t = i / rate;
      double v = 0;
      for (int n = 0; n < notes.length; n++) {
        final double start = n * 0.18;
        if (t >= start) {
          v += math.sin(2 * math.pi * notes[n] * (t - start)) *
              math.exp(-3.2 * (t - start));
        }
      }
      final int sample = (v * 0.32 * 32767).round().clamp(-32767, 32767);
      data.setInt16(44 + i * 2, sample, Endian.little);
    }
    return _chimeCache = data.buffer.asUint8List();
  }

  Future<void> dispose() async {
    await _clickPlayer.dispose();
    await _statePlayer.dispose();
    await _alertPlayer.dispose();
  }
}

class WindowService with WindowListener {
  WindowService(this._native);

  static const MethodChannel _sessionChannel = MethodChannel(
    'ir.umbrella.app/session',
  );

  final NativeBridge _native;
  bool closeToTray = true;
  bool notificationsEnabled = true;
  bool _initialized = false;
  bool _quitting = false;
  bool _hiddenToTray = false;
  bool _minimized = false;
  VoidCallback? onVisibilityChanged;

  bool get isHiddenToTray => _hiddenToTray;
  bool get isVisible => !_hiddenToTray && !_minimized;

  Future<void> Function()? onBeforeQuit;
  Brightness? _appliedBrightness;

  static Color _backgroundFor(Brightness brightness) =>
      brightness == Brightness.dark
      ? const Color(0xFF07080B)
      : const Color(0xFFF5F6FA);

  static ({Size initial, Size minimum}) fitWindowToWorkArea(
    Size desired,
    Size? workArea,
  ) {
    const Size preferredMinimum = Size(800, 480);
    final bool valid =
        workArea != null &&
        workArea.width.isFinite &&
        workArea.height.isFinite &&
        workArea.width > 0 &&
        workArea.height > 0;
    final Size minimum = valid
        ? Size(
            math.min(preferredMinimum.width, workArea.width),
            math.min(preferredMinimum.height, workArea.height),
          )
        : preferredMinimum;
    double fit(double requested, double min, double? max) =>
        math.max(min, max == null ? requested : math.min(requested, max));
    return (
      initial: Size(
        fit(desired.width, minimum.width, valid ? workArea.width : null),
        fit(desired.height, minimum.height, valid ? workArea.height : null),
      ),
      minimum: minimum,
    );
  }

  Future<void> init({
    Size? size,
    Brightness initialBrightness = Brightness.dark,
    bool startHidden = false,
  }) async {
    if (_initialized) {
      return;
    }
    _sessionChannel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'endSession') {
        await quit();
      }
      return null;
    });
    await windowManager.ensureInitialized();
    _appliedBrightness = initialBrightness;
    final workArea = await _native.primaryWorkArea();
    final fitted = fitWindowToWorkArea(size ?? const Size(1280, 820), workArea);
    final WindowOptions options = WindowOptions(
      size: fitted.initial,
      minimumSize: fitted.minimum,
      center: true,
      backgroundColor: _backgroundFor(initialBrightness),
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.hidden,
    );
    await windowManager.setPreventClose(true);
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setMinimumSize(fitted.minimum);
      try {
        await windowManager.setBrightness(initialBrightness);
      } catch (_) {}
      await windowManager.center();
      if (startHidden) {
        _hiddenToTray = true;
        await windowManager.hide();
      } else {
        _hiddenToTray = false;
        await windowManager.show();
        await windowManager.focus();
      }
      onVisibilityChanged?.call();
    });
    windowManager.addListener(this);
    _initialized = true;
  }

  void syncBrightness(Brightness brightness) {
    if (!_initialized || _appliedBrightness == brightness) {
      return;
    }
    _appliedBrightness = brightness;
    unawaited(() async {
      try {
        await windowManager.setBrightness(brightness);
        await windowManager.setBackgroundColor(_backgroundFor(brightness));
      } catch (_) {}
    }());
  }

  Future<void> minimize() async {
    await windowManager.minimize();
  }

  Future<void> toggleMaximize() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  Future<void> hide() async {
    _hiddenToTray = true;
    onVisibilityChanged?.call();
    await windowManager.hide();
  }

  Future<void> show() async {
    _hiddenToTray = false;
    _minimized = false;
    onVisibilityChanged?.call();
    if (await windowManager.isMinimized()) {
      await windowManager.restore();
    }
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  void onWindowFocus() {
    _hiddenToTray = false;
    _minimized = false;
    onVisibilityChanged?.call();
  }

  @override
  void onWindowBlur() {
    onVisibilityChanged?.call();
  }

  @override
  void onWindowMinimize() {
    _minimized = true;
    onVisibilityChanged?.call();
  }

  @override
  void onWindowRestore() {
    _hiddenToTray = false;
    _minimized = false;
    onVisibilityChanged?.call();
  }

  Future<void> quit() async {
    if (_quitting) {
      return;
    }
    _quitting = true;
    try {
      _hiddenToTray = true;
      await windowManager.hide();
    } catch (_) {}
    try {
      await _native.trayDestroy().timeout(
        const Duration(milliseconds: 250),
        onTimeout: () => false,
      );
    } catch (_) {}
    bool ranCleanup = false;
    try {
      final Future<void> Function()? cleanup = onBeforeQuit;
      if (cleanup != null) {
        await cleanup().timeout(
          const Duration(milliseconds: 1800),
          onTimeout: () {},
        );
        ranCleanup = true;
      }
    } catch (_) {}
    try {
      await _native
          .shutdownCores(skipIfClean: ranCleanup)
          .timeout(const Duration(milliseconds: 600), onTimeout: () => 0);
    } catch (_) {}
    try {
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } catch (_) {
      exit(0);
    }
  }

  Future<void> startDragging() async {
    await windowManager.startDragging();
  }

  @override
  void onWindowClose() async {
    if (_quitting) {
      return;
    }
    if (closeToTray) {
      _hiddenToTray = true;
      onVisibilityChanged?.call();
      await windowManager.hide();
      if (notificationsEnabled) {
        unawaited(
          _native.trayBalloon(
            title: AppConfig.appName,
            body: 'در سینی سیستم فعال است.',
          ),
        );
      }
      return;
    }
    await quit();
  }
}

class TrayService {
  TrayService(this._native);

  final NativeBridge _native;
  bool _initialized = false;
  String? _lastState;
  String? _lastTooltip;
  bool? _lastConnected;
  DateTime? _lastPromoBalloonAt;
  String _lastPromoActionUrl = '';

  static const Map<String, String> _iconFiles = <String, String>{
    'connected': 'state-connected.ico',
    'connecting': 'state-connecting.ico',
    'failed': 'state-failed.ico',
    'disconnected': 'state-disconnected.ico',
    'idle': 'state-idle.ico',
  };

  Future<bool> init() async {
    if (_initialized) {
      return true;
    }
    _initialized = await _native.trayInit();
    await update(
      state: 'disconnected',
      tooltip: '${AppConfig.appName} - قطع',
      connected: false,
    );
    return _initialized;
  }

  String _iconPath(String state) {
    final String file = _iconFiles[state] ?? _iconFiles['idle']!;
    final String exe = Platform.resolvedExecutable;
    final String sep = Platform.pathSeparator;
    final String dir = exe.substring(0, exe.lastIndexOf(sep));
    final String bundled =
        '$dir${sep}data${sep}flutter_assets${sep}assets'
        '${sep}icons${sep}tray$sep$file';
    if (File(bundled).existsSync()) {
      return bundled;
    }
    final String local = 'assets${sep}icons${sep}tray$sep$file';
    if (File(local).existsSync()) {
      return local;
    }
    return '';
  }

  Future<void> update({
    required String state,
    required String tooltip,
    required bool connected,
  }) async {
    if (!_initialized) {
      return;
    }
    if (_lastState == state &&
        _lastTooltip == tooltip &&
        _lastConnected == connected) {
      return;
    }
    if (_lastState != state) {
      _lastState = state;
      await _native.trayIcon(_iconPath(state));
    }
    if (_lastTooltip != tooltip) {
      _lastTooltip = tooltip;
      await _native.trayTooltip(tooltip);
    }
    if (_lastConnected != connected) {
      _lastConnected = connected;
      await _native.trayMenu(
        connectLabel: 'اتصال به فیلترشکن',
        disconnectLabel: 'قطع اتصال',
        connected: connected,
      );
    }
  }

  Future<bool> balloon(
    String title,
    String body, {
    bool warning = false,
  }) async {
    if (!_initialized) {
      return false;
    }
    final String cleanTitle = AppNotification.summarizeTitle(title, body);
    final String cleanBody = AppNotification.summarizeBody(
      body,
      title: title,
      maxChars: 105,
    );
    return _native.trayBalloon(
      title: cleanTitle,
      body: cleanBody,
      warning: warning,
    );
  }

  Future<void> promoBalloon({
    required String title,
    required String body,
    String actionUrl = '',
  }) async {
    if (!_initialized) {
      return;
    }
    _lastPromoBalloonAt = DateTime.now();
    _lastPromoActionUrl = actionUrl.trim();
    final String cleanTitle = Fa.num(
      title.trim().isEmpty ? 'پیشنهاد ویژه آمبرلا' : title.trim(),
    );
    final String cleanBody = Fa.num(
      AppNotification.summarizeBody(body, title: cleanTitle, maxChars: 140),
    );
    await _native.trayBalloon(
      title: cleanTitle,
      body: cleanBody.isEmpty ? cleanTitle : cleanBody,
      warning: false,
    );
  }

  String? consumeRecentPromoActionUrl({
    Duration window = const Duration(minutes: 10),
  }) {
    final DateTime? at = _lastPromoBalloonAt;
    if (at == null || DateTime.now().difference(at) > window) {
      return null;
    }
    _lastPromoBalloonAt = null;
    final String url = _lastPromoActionUrl;
    _lastPromoActionUrl = '';
    return url;
  }

  Future<void> destroy() async {
    if (!_initialized) {
      return;
    }
    await _native.trayDestroy();
    _initialized = false;
    _lastState = null;
    _lastTooltip = null;
    _lastConnected = null;
  }
}

class IpService {
  IpService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  GeoInfo _cache = GeoInfo.empty;
  DateTime _cachedAt = DateTime.fromMillisecondsSinceEpoch(0);

  GeoInfo get last => _cache;

  Future<GeoInfo> fetch({
    bool force = false,
    String proxy = '',
    String proxyUser = '',
    String proxyPassword = '',
  }) async {
    if (!force &&
        proxy.isEmpty &&
        _cache.ip.isNotEmpty &&
        DateTime.now().difference(_cachedAt) < const Duration(minutes: 3)) {
      return _cache;
    }
    final List<String> endpoints = <String>[
      'https://ipwho.is/',
      'https://api.ip.sb/geoip',
      'https://ipinfo.io/json',
      'https://api.myip.com',
      'https://api.ipify.org?format=json',
    ];
    http.Client? temporary;
    http.Client client = _client;
    if (proxy.isNotEmpty) {
      final HttpClient inner = HttpClient();
      inner.findProxy = (Uri _) => 'PROXY $proxy';
      inner.connectionTimeout = const Duration(seconds: 5);
      if (proxyUser.isNotEmpty && proxyPassword.isNotEmpty) {
        final HttpClientBasicCredentials creds = HttpClientBasicCredentials(
          proxyUser,
          proxyPassword,
        );
        final int sep = proxy.lastIndexOf(':');
        if (sep > 0) {
          final String pHost = proxy.substring(0, sep);
          final int? pPort = int.tryParse(proxy.substring(sep + 1));
          if (pPort != null && pPort > 0) {
            inner.addProxyCredentials(pHost, pPort, '', creds);
          }
        }
        inner.authenticateProxy =
            (String host, int port, String scheme, String? realm) async {
              inner.addProxyCredentials(host, port, realm ?? '', creds);
              return true;
            };
      }
      temporary = IOClient(inner);
      client = temporary;
    }
    try {
      for (final String endpoint in endpoints) {
        try {
          final http.Response response = await client
              .get(
                Uri.parse(endpoint),
                headers: <String, String>{
                  'Accept': 'application/json',
                  'User-Agent': 'Umbrella-Windows/${AppConfig.version}',
                },
              )
              .timeout(const Duration(seconds: 5));
          if (response.statusCode >= 300) {
            continue;
          }
          final Map<String, dynamic> json = JsonX.asMap(
            jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true)),
          );
          if (json['success'] == false || json['status'] == 'fail') {
            continue;
          }
          final Map<String, dynamic> connection = JsonX.asMap(
            json['connection'],
          );
          final Object? rawTz = json['timezone'];
          final String timezone = rawTz is Map
              ? JsonX.text(rawTz['id'])
              : JsonX.text(rawTz ?? json['timezone_id']);
          final GeoInfo geo = GeoInfo.fromJson(<String, dynamic>{
            'ip':
                json['ip'] ??
                json['query'] ??
                json['ip_addr'] ??
                json['ip_address'],
            'city': json['city'],
            'country': json['country'] ?? json['country_name'],
            'countryCode':
                json['country_code'] ?? json['countryCode'] ?? json['cc'],
            'region':
                json['region'] ?? json['regionName'] ?? json['region_name'],
            'isp':
                json['isp'] ??
                json['org'] ??
                connection['isp'] ??
                JsonX.asMap(json['asn'])['org'],
            'timezone': timezone,
            'latitude': json['latitude'] ?? json['lat'],
            'longitude': json['longitude'] ?? json['lon'],
          });
          if (geo.ip.isNotEmpty) {
            if (proxy.isEmpty) {
              _cache = geo;
              _cachedAt = DateTime.now();
            }
            return geo;
          }
        } on Exception {
          continue;
        }
      }
    } finally {
      temporary?.close();
    }
    if (proxy.isNotEmpty || force) {
      return GeoInfo.empty;
    }
    return _cache;
  }

  void close() => _client.close();
}

class _DigestCapture implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

class UpdateService {
  UpdateService({http.Client? client, ResilienceConfig? resilienceConfig})
    : _injectedConfig = resilienceConfig,
      _client = client ?? http.Client();

  final http.Client _client;
  final ResilienceConfig? _injectedConfig;

  ResilienceConfig get _config =>
      _injectedConfig ?? ResilientMirrors.loadPersisted();
  bool _releaseListFailed = false;
  bool _latestReleaseFailed = false;

  static bool hasValidSha256(String value) =>
      RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value.trim());

  Future<UpdateInfo?> check({
    UpdateChannel channel = UpdateChannel.stable,
  }) async {
    final ({UpdateInfo? available, List<UpdateInfo> releases}) catalog =
        await fetchCatalog(channel: channel);
    return catalog.available;
  }

  Future<({UpdateInfo? available, List<UpdateInfo> releases})> fetchCatalog({
    UpdateChannel channel = UpdateChannel.stable,
  }) async {
    if (AppConfig.updateManifestUrl.isNotEmpty) {
      final UpdateInfo? manual = await _checkManifest(channel: channel);
      if (manual != null) {
        return (available: manual, releases: <UpdateInfo>[manual]);
      }
    }
    final List<UpdateInfo> list = await _fetchGithubReleases(channel: channel);
    if (list.isNotEmpty) {
      UpdateInfo latest = list.first;
      if (latest.isNewer &&
          !hasValidSha256(latest.sha256) &&
          latest.tagName.isNotEmpty) {
        final String sha = await _shaForRelease(
          tag: latest.tagName,
          version: latest.version,
          assetName: latest.assetName,
        );
        if (hasValidSha256(sha)) {
          latest = UpdateInfo(
            version: latest.version,
            url: latest.url,
            sha256: sha,
            notes: latest.notes,
            mandatory: latest.mandatory,
            sizeBytes: latest.sizeBytes,
            publishedAt: latest.publishedAt,
            preRelease: latest.preRelease,
            tagName: latest.tagName,
            assetName: latest.assetName,
          );
          list[0] = latest;
        }
      }
      return (
        available: latest.isNewer && hasValidSha256(latest.sha256)
            ? latest
            : null,
        releases: list,
      );
    }
    if (channel == UpdateChannel.stable) {
      final UpdateInfo? single = await _checkGithubRelease();
      if (single != null) {
        return (
          available: single.isNewer && hasValidSha256(single.sha256)
              ? single
              : null,
          releases: <UpdateInfo>[single],
        );
      }
    }
    final List<UpdateInfo> fallback = await _fetchFallbackCatalog(
      channel: channel,
    );
    if (fallback.isNotEmpty) {
      UpdateInfo? fallbackBest;
      for (final UpdateInfo item in fallback) {
        if (!item.isNewer || !hasValidSha256(item.sha256)) continue;
        if (fallbackBest == null ||
            UpdateInfo.compareVersions(item.version, fallbackBest.version) >
                0) {
          fallbackBest = item;
        }
      }
      return (available: fallbackBest, releases: fallback);
    }
    if (_releaseListFailed &&
        (channel != UpdateChannel.stable || _latestReleaseFailed)) {
      throw const SocketException('فهرست انتشارها در دسترس نیست');
    }
    return (available: null, releases: const <UpdateInfo>[]);
  }

  Future<List<UpdateInfo>> _fetchFallbackCatalog({
    required UpdateChannel channel,
  }) async {
    final bool includeBeta = channel == UpdateChannel.beta;
    final List<UpdateInfo> atom = await _fetchAtomCatalog(
      includePreReleases: includeBeta,
    );
    if (_hasInstallable(atom)) {
      return atom;
    }
    final List<UpdateInfo> metadata = await _fetchMetadataCatalog(
      includePreReleases: includeBeta,
    );
    if (_hasInstallable(metadata)) {
      return metadata;
    }
    final List<UpdateInfo> gateway = await _fetchGatewayCatalog(
      includePreReleases: includeBeta,
    );
    if (gateway.isNotEmpty) {
      return gateway;
    }
    if (metadata.isNotEmpty) {
      return metadata;
    }
    return atom;
  }

  bool _hasInstallable(List<UpdateInfo> items) {
    return items.any(
      (UpdateInfo item) => item.isNewer && hasValidSha256(item.sha256),
    );
  }

  Future<List<UpdateInfo>> _fillNewestSha(List<UpdateInfo> items) async {
    if (items.isEmpty) {
      return items;
    }
    final List<UpdateInfo> out = List<UpdateInfo>.of(items);
    for (int i = 0; i < out.length; i++) {
      final UpdateInfo item = out[i];
      if (!item.isNewer || hasValidSha256(item.sha256)) {
        continue;
      }
      final String sha = await _shaForRelease(
        tag: item.tagName.isNotEmpty ? item.tagName : item.version,
        version: item.version,
        assetName: item.assetName,
      );
      if (hasValidSha256(sha)) {
        out[i] = UpdateInfo(
          version: item.version,
          url: item.url,
          sha256: sha,
          notes: item.notes,
          mandatory: item.mandatory,
          sizeBytes: item.sizeBytes,
          publishedAt: item.publishedAt,
          preRelease: item.preRelease,
          tagName: item.tagName,
          assetName: item.assetName,
        );
      }
      break;
    }
    return out;
  }

  Future<List<UpdateInfo>> _fetchAtomCatalog({
    required bool includePreReleases,
  }) async {
    try {
      final http.Response res = await _client
          .get(Uri.parse(ResilientMirrors.releasesAtomUrl), headers: _headers)
          .timeout(const Duration(seconds: 12));
      if (res.statusCode >= 300) {
        return const <UpdateInfo>[];
      }
      final List<UpdateInfo> items = ResilientMirrors.parseAtomReleases(
        utf8.decode(res.bodyBytes, allowMalformed: true),
        platform: 'windows',
        includePreReleases: includePreReleases,
      );
      return await _fillNewestSha(items);
    } on Exception {
      return const <UpdateInfo>[];
    }
  }

  Future<List<UpdateInfo>> _fetchMetadataCatalog({
    required bool includePreReleases,
  }) async {
    final ResilienceConfig config = _config;
    final List<String> urls = ResilientMirrors.metadataUrls(
      configured: config.metadataUrls,
    );
    for (final String url in urls) {
      try {
        final http.Response res = await _client
            .get(Uri.parse(url), headers: _headers)
            .timeout(const Duration(seconds: 10));
        if (res.statusCode >= 300) {
          continue;
        }
        final Map<String, dynamic>? map = ResilientMirrors.tryDecodeJsonMap(
          utf8.decode(res.bodyBytes, allowMalformed: true),
        );
        if (map == null || map.isEmpty) {
          continue;
        }
        await ResilientMirrors.applyConfigJson(map);
        final List<UpdateInfo> items = ResilientMirrors.parseMetadataPayload(
          map,
          platform: 'windows',
          includePreReleases: includePreReleases,
        );
        if (items.isNotEmpty) {
          return await _fillNewestSha(items);
        }
      } on Exception {
        continue;
      }
    }
    return const <UpdateInfo>[];
  }

  Future<List<UpdateInfo>> _fetchGatewayCatalog({
    required bool includePreReleases,
  }) async {
    try {
      final http.Response res = await _client
          .get(ResilientMirrors.gatewayResilienceUri(), headers: _headers)
          .timeout(const Duration(seconds: 12));
      if (res.statusCode >= 300) {
        return const <UpdateInfo>[];
      }
      final Map<String, dynamic>? map = ResilientMirrors.tryDecodeJsonMap(
        utf8.decode(res.bodyBytes, allowMalformed: true),
      );
      if (map == null || map.isEmpty) {
        return const <UpdateInfo>[];
      }
      await ResilientMirrors.applyConfigJson(map);
      final List<UpdateInfo> items = ResilientMirrors.parseMetadataPayload(
        map,
        platform: 'windows',
        includePreReleases: includePreReleases,
      );
      return await _fillNewestSha(items);
    } on Exception {
      return const <UpdateInfo>[];
    }
  }

  Future<UpdateInfo?> _checkManifest({
    UpdateChannel channel = UpdateChannel.stable,
  }) async {
    try {
      final http.Response response = await _client
          .get(Uri.parse(AppConfig.updateManifestUrl), headers: _headers)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode >= 300) {
        return null;
      }
      final Map<String, dynamic> json = JsonX.asMap(
        jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true)),
      );
      final UpdateInfo? candidate = _accept(json);
      if (candidate == null) {
        return null;
      }
      if (channel == UpdateChannel.stable && candidate.preRelease) {
        return null;
      }
      return candidate;
    } on Exception {
      return null;
    }
  }

  Future<List<UpdateInfo>> _fetchGithubReleases({
    required UpdateChannel channel,
  }) async {
    _releaseListFailed = false;
    try {
      final http.Response response = await _client
          .get(Uri.parse(AppConfig.releasesListApiUrl), headers: _headers)
          .timeout(const Duration(seconds: 14));
      if (response.statusCode >= 300) {
        _releaseListFailed = true;
        return <UpdateInfo>[];
      }
      final Object? decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      final List<Object?> items = JsonX.asList(decoded);
      final List<UpdateInfo> parsed = <UpdateInfo>[];
      for (final Object? raw in items) {
        final UpdateInfo? info = parseGithubRelease(
          JsonX.asMap(raw),
          includePreReleases: channel == UpdateChannel.beta,
        );
        if (info != null) {
          parsed.add(info);
        }
      }
      parsed.sort(
        (UpdateInfo a, UpdateInfo b) =>
            UpdateInfo.compareVersions(b.version, a.version),
      );
      return parsed;
    } on Exception {
      _releaseListFailed = true;
      return <UpdateInfo>[];
    }
  }

  Future<UpdateInfo?> _checkGithubRelease() async {
    _latestReleaseFailed = false;
    try {
      final http.Response response = await _client
          .get(Uri.parse(AppConfig.releaseApiUrl), headers: _headers)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode >= 300) {
        _latestReleaseFailed = true;
        return null;
      }
      final Map<String, dynamic> json = JsonX.asMap(
        jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true)),
      );
      final UpdateInfo? info = parseGithubRelease(
        json,
        includePreReleases: false,
      );
      if (info == null) {
        return null;
      }
      if (hasValidSha256(info.sha256) || !info.isNewer) {
        return info;
      }
      final String sha = await _shaForRelease(
        tag: info.tagName,
        version: info.version,
        assetName: info.assetName,
      );
      return UpdateInfo(
        version: info.version,
        url: info.url,
        sha256: sha,
        notes: info.notes,
        mandatory: info.mandatory,
        sizeBytes: info.sizeBytes,
        publishedAt: info.publishedAt,
        preRelease: info.preRelease,
        tagName: info.tagName,
        assetName: info.assetName,
      );
    } on Exception {
      _latestReleaseFailed = true;
      return null;
    }
  }

  static UpdateInfo? parseGithubRelease(
    Map<String, dynamic> json, {
    required bool includePreReleases,
  }) {
    if (json.isEmpty || JsonX.boolean(json['draft'])) {
      return null;
    }
    final String tag = JsonX.text(json['tag_name']);
    final String version = UpdateInfo.normalizeVersion(tag);
    if (version.isEmpty || !RegExp(r'^\d+\.\d+\.\d+').hasMatch(version)) {
      return null;
    }
    final List<Map<String, dynamic>> assets = JsonX.asList(json['assets'])
        .map(JsonX.asMap)
        .where((Map<String, dynamic> item) => item.isNotEmpty)
        .toList();
    final Map<String, dynamic>? installerAsset = _pickWindowsInstaller(assets);
    if (installerAsset == null && !_isLegacyWindowsReleaseTag(tag)) {
      return null;
    }
    final bool isPreRelease =
        JsonX.boolean(json['prerelease']) || UpdateInfo.isPreReleaseTag(tag);
    if (isPreRelease && !includePreReleases) {
      return null;
    }

    final String releaseBody = JsonX.text(json['body']);
    String url = '';
    String assetName = '';
    int size = 0;
    String sha = '';
    if (installerAsset != null) {
      url = JsonX.text(installerAsset['browser_download_url']);
      assetName = JsonX.text(installerAsset['name']);
      size = JsonX.integer(installerAsset['size']);
      sha = _extractDigestSha256(JsonX.text(installerAsset['digest']));
    }
    if (sha.isEmpty && releaseBody.isNotEmpty) {
      sha = _extractBodySha256(releaseBody, assetName: assetName);
    }
    if (url.isEmpty) {
      final String coreVersion = _versionOf(tag);
      if (coreVersion.isEmpty) {
        return null;
      }
      assetName = 'UmbrellaVPN-Setup-$coreVersion-x64.exe';
      url = _installerUrl(tag, coreVersion);
    }
    return UpdateInfo(
      version: version,
      url: url,
      sha256: sha,
      notes: releaseBody,
      mandatory: false,
      sizeBytes: size,
      publishedAt: JsonX.dateTime(json['published_at']),
      preRelease: isPreRelease,
      tagName: tag,
      assetName: assetName,
    );
  }

  static Map<String, dynamic>? _pickWindowsInstaller(
    List<Map<String, dynamic>> assets,
  ) {
    Map<String, dynamic>? fallbackExe;
    for (final Map<String, dynamic> asset in assets) {
      final String name = JsonX.text(asset['name']).toLowerCase();
      final String url = JsonX.text(asset['browser_download_url']);
      if (url.isEmpty) continue;
      final bool wrongArch =
          name.contains('arm64') ||
          name.contains('-x86') ||
          name.contains('_x86') ||
          name.contains('win32');
      if (wrongArch) continue;
      if (name.endsWith('.exe') &&
          name.contains('umbrella') &&
          name.contains('setup')) {
        return asset;
      }
      if (fallbackExe == null &&
          name.contains('umbrella') &&
          (name.endsWith('.exe') || name.endsWith('.msi'))) {
        fallbackExe = asset;
      }
    }
    return fallbackExe;
  }

  static String _extractDigestSha256(String digest) {
    final RegExpMatch? match = RegExp(r'^(?:sha256:)?([0-9a-fA-F]{64})$')
        .firstMatch(digest.trim());
    return match?.group(1)?.toLowerCase() ?? '';
  }

  static String _extractBodySha256(String body, {String assetName = ''}) {
    final String fromSums = parseSha256Sums(body, assetName: assetName);
    if (fromSums.isNotEmpty) {
      return fromSums;
    }
    final RegExpMatch? labeled = RegExp(
      r'sha[-_ ]?256\s*[:=]\s*`?([0-9a-fA-F]{64})`?',
      caseSensitive: false,
    ).firstMatch(body);
    return labeled?.group(1)?.toLowerCase() ?? '';
  }

  Map<String, String> get _headers => <String, String>{
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'Umbrella-Windows/${AppConfig.version}',
  };

  static bool _isLegacyWindowsReleaseTag(String tag) {
    final String normalized = tag.trim().toLowerCase();
    return RegExp(
      r'^v?\d+\.\d+\.\d+(?:[-.](?:alpha|beta|rc|pre|preview|dev|nightly|canary)(?:[.-]?\d+)?)?-windows$',
    ).hasMatch(normalized);
  }

  static String _versionOf(String tag) {
    final RegExpMatch? match = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(tag);
    return match?.group(1) ?? '';
  }

  static String _installerUrl(String tag, String version) =>
      'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/'
      '${Uri.encodeComponent(tag)}/UmbrellaVPN-Setup-$version-x64.exe';

  Future<String> _shaForRelease({
    required String tag,
    required String version,
    String assetName = '',
  }) async {
    final ResilienceConfig config = _config;
    final List<String> candidates = ResilientMirrors.sha256SumsUrls(
      tag: tag,
      version: version,
      templates: config.assetMirrorTemplates,
    );
    for (final String url in candidates) {
      try {
        final http.Response response = await _client
            .get(Uri.parse(url), headers: _headers)
            .timeout(const Duration(seconds: 10));
        if (response.statusCode >= 300) {
          continue;
        }
        final String body = utf8.decode(
          response.bodyBytes,
          allowMalformed: true,
        );
        final String parsed = parseSha256Sums(body, assetName: assetName);
        if (parsed.isNotEmpty) {
          return parsed;
        }
      } on Exception {}
    }
    return '';
  }

  static String parseSha256Sums(String body, {String assetName = ''}) {
    final String wanted = assetName.trim().toLowerCase();
    String unnamedHash = '';
    int hashLines = 0;
    for (final String rawLine in body.split(RegExp(r'\r?\n'))) {
      final RegExpMatch? match = RegExp(
        r'^\s*([0-9a-fA-F]{64})(?:\s+[* ]?(.+))?$',
      ).firstMatch(rawLine.trim());
      if (match == null) continue;
      hashLines++;
      final String hash = match.group(1)!.toLowerCase();
      final String file = (match.group(2) ?? '').trim().toLowerCase();
      if (file.isEmpty) {
        unnamedHash = hash;
      }
      if (wanted.isNotEmpty && file.endsWith(wanted)) {
        return hash;
      }
      if (wanted.isEmpty && file.endsWith('.exe')) {
        return hash;
      }
    }
    return hashLines == 1 ? unnamedHash : '';
  }

  UpdateInfo? _accept(Map<String, dynamic> json) {
    if (json.isEmpty) {
      return null;
    }
    final UpdateInfo info = UpdateInfo.fromJson(json);
    if (info.version.isEmpty ||
        info.url.isEmpty ||
        !info.isNewer ||
        !hasValidSha256(info.sha256)) {
      return null;
    }
    return info;
  }

  static String _safeInstallerName(UpdateInfo info) {
    final String raw = info.assetName.isNotEmpty
        ? info.assetName
        : Uri.tryParse(info.url)?.pathSegments.lastOrNull ?? '';
    final String cleaned = raw
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '')
        .trim();
    if (cleaned.toLowerCase().endsWith('.exe') ||
        cleaned.toLowerCase().endsWith('.msi')) {
      return cleaned;
    }
    return 'UmbrellaVPN-Setup-${info.version}-x64.exe';
  }

  Future<bool> _matchesSha256(File file, String expectedHex) async {
    final _DigestCapture capture = _DigestCapture();
    final ByteConversionSink hashSink = sha256.startChunkedConversion(capture);
    await for (final List<int> chunk in file.openRead()) {
      hashSink.add(chunk);
    }
    hashSink.close();
    final String actual = capture.value?.toString().toLowerCase() ?? '';
    return actual == expectedHex.toLowerCase();
  }

  Future<File?> download(
    UpdateInfo info, {
    required void Function(double progress, int received, int total) onProgress,
    bool Function()? isCancelled,
    Directory? targetDir,
  }) async {
    if (!hasValidSha256(info.sha256)) {
      return null;
    }
    final ResilienceConfig config = _config;
    final List<String> urls = ResilientMirrors.assetUrls(
      primaryUrl: info.url,
      tag: info.tagName,
      version: info.version,
      assetName: info.assetName.isNotEmpty
          ? info.assetName
          : _safeInstallerName(info),
      templates: config.assetMirrorTemplates,
    );
    for (final String url in urls) {
      if (isCancelled != null && isCancelled()) {
        return null;
      }
      final File? file = await _downloadFromUrl(
        info,
        url,
        onProgress: onProgress,
        isCancelled: isCancelled,
        targetDir: targetDir,
      );
      if (file != null) {
        return file;
      }
    }
    return null;
  }

  Future<File?> _downloadFromUrl(
    UpdateInfo info,
    String downloadUrl, {
    required void Function(double progress, int received, int total) onProgress,
    bool Function()? isCancelled,
    Directory? targetDir,
  }) async {
    File? partFile;
    IOSink? sink;
    try {
      final String expectedSha256 = info.sha256.trim().toLowerCase();
      if (!hasValidSha256(expectedSha256)) {
        return null;
      }
      final Directory dir;
      if (targetDir != null) {
        dir = targetDir;
      } else {
        final Directory base = await getTemporaryDirectory();
        dir = Directory(
          '${base.path}${Platform.pathSeparator}umbrella-updates',
        );
      }
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final String name = _safeInstallerName(info);
      final File target = File('${dir.path}${Platform.pathSeparator}$name');

      if (await target.exists()) {
        if (await _matchesSha256(target, expectedSha256)) {
          final int len = await target.length();
          onProgress(1.0, len, len);
          return target;
        }
        await target.delete();
      }

      final Uri? downloadUri = Uri.tryParse(downloadUrl.trim());
      if (downloadUri == null ||
          downloadUri.scheme.toLowerCase() != 'https' ||
          downloadUri.host.isEmpty) {
        return null;
      }

      partFile = File('${target.path}.part');
      final int existing = await partFile.exists()
          ? await partFile.length()
          : 0;

      final http.Request request = http.Request('GET', downloadUri);
      request.headers['User-Agent'] = 'Umbrella-Windows/${AppConfig.version}';
      if (existing > 0) {
        request.headers['Range'] = 'bytes=$existing-';
      }
      final http.StreamedResponse response = await _client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (existing > 0 &&
          (response.statusCode == 200 || response.statusCode == 416)) {
        await response.stream.drain<void>();
        await partFile.delete();
        return await _downloadFromUrl(
          info,
          downloadUrl,
          onProgress: onProgress,
          isCancelled: isCancelled,
          targetDir: targetDir,
        );
      }
      if (response.statusCode >= 300) {
        return null;
      }
      final bool resuming = existing > 0 && response.statusCode == 206;
      final int total = resuming
          ? (_rangeTotal(response.headers['content-range']) ??
                existing + (response.contentLength ?? 0))
          : ((response.contentLength ?? 0) > 0
                ? response.contentLength!
                : info.sizeBytes);
      final _DigestCapture capture = _DigestCapture();
      final ByteConversionSink hashSink = sha256.startChunkedConversion(
        capture,
      );
      if (resuming) {
        await for (final List<int> chunk in partFile.openRead()) {
          hashSink.add(chunk);
        }
      }
      final IOSink activeSink = partFile.openWrite(
        mode: resuming ? FileMode.append : FileMode.write,
      );
      sink = activeSink;
      int received = resuming ? existing : 0;

      await for (final List<int> chunk in response.stream.timeout(
        const Duration(seconds: 45),
      )) {
        if (isCancelled?.call() == true) {
          await activeSink.close();
          sink = null;
          hashSink.close();
          if (await partFile.exists()) {
            await partFile.delete();
          }
          return null;
        }
        activeSink.add(chunk);
        hashSink.add(chunk);
        received += chunk.length;
        if (info.sizeBytes > 0 && received > info.sizeBytes) {
          await activeSink.close();
          sink = null;
          hashSink.close();
          if (await partFile.exists()) {
            await partFile.delete();
          }
          return null;
        }
        onProgress(
          total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0,
          received,
          total,
        );
      }
      await activeSink.flush();
      await activeSink.close();
      sink = null;
      hashSink.close();

      if (received <= 0 || (total > 0 && received < total)) {
        return null;
      }

      final String actualSha256 = capture.value?.toString().toLowerCase() ?? '';
      if (actualSha256 != expectedSha256) {
        if (await partFile.exists()) {
          await partFile.delete();
        }
        return null;
      }

      if (await target.exists()) {
        await target.delete();
      }
      final File ready = await partFile.rename(target.path);
      await _pruneOldInstallers(dir, keepName: name);
      return ready;
    } on Object {
      try {
        await sink?.close();
      } on Object catch (_) {}
      return null;
    }
  }

  static int? _rangeTotal(String? header) {
    if (header == null) return null;
    final int slash = header.lastIndexOf('/');
    if (slash < 0) return null;
    return int.tryParse(header.substring(slash + 1).trim());
  }

  Future<bool> install(
    File file,
    NativeBridge native, {
    required String expectedSha256,
    bool silentRelaunch = true,
  }) async {
    final String lower = file.path.toLowerCase();
    final String digest = expectedSha256.trim().toLowerCase();
    if (!hasValidSha256(digest) ||
        (!lower.endsWith('.exe') && !lower.endsWith('.msi'))) {
      return false;
    }
    try {
      if (!await file.exists() || !await _matchesSha256(file, digest)) {
        return false;
      }
    } on Exception {
      return false;
    }

    if (lower.endsWith('.msi')) {
      return native.runElevated(
        'msiexec.exe',
        args: '/i "${file.path}" /passive /norestart',
      );
    }
    final String args = silentRelaunch
        ? '/SILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS '
              '/SP- /RelaunchAfterUpdate=1'
        : '';
    return native.runElevated(file.path, args: args);
  }

  static Future<void> _pruneOldInstallers(
    Directory dir, {
    required String keepName,
  }) async {
    try {
      await for (final FileSystemEntity entity in dir.list()) {
        if (entity is! File) continue;
        final String base = entity.path
            .split(Platform.pathSeparator)
            .last
            .toLowerCase();
        if (base == keepName.toLowerCase()) continue;
        if (base.endsWith('.exe') ||
            base.endsWith('.msi') ||
            base.endsWith('.part')) {
          try {
            await entity.delete();
          } on FileSystemException {}
        }
      }
    } on FileSystemException {}
  }
}

enum OccasionEffect {
  snow,
  rain,
  fish,
  petals,
  leaves,
  sparks,
  trees,
  crescent,
  pomegranate;

  static OccasionEffect fromName(String value) {
    for (final OccasionEffect effect in values) {
      if (effect.name == value) return effect;
    }
    return OccasionEffect.rain;
  }
}

class Occasion {
  const Occasion({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.notice,
    required this.icon,
    required this.tint,
    required this.rule,
    required this.month,
    required this.day,
    this.year = 0,
    this.effect = OccasionEffect.rain,
    this.days = 1,
    this.secondaryTint,
    this.accentTint,
  });

  final String id;
  final String title;
  final String subtitle;
  final String notice;
  final String icon;
  final int tint;
  final int? secondaryTint;
  final int? accentTint;
  final String rule;
  final int month;
  final int day;
  final int year;
  final OccasionEffect effect;
  final int days;

  factory Occasion.fromJson(Map<String, dynamic> json) {
    final String title = JsonX.text(json['title']);
    return Occasion(
      id: JsonX.text(json['id']),
      title: title,
      subtitle: JsonX.text(json['subtitle']),
      notice: JsonX.text(json['notice'], title),
      icon: JsonX.text(json['icon'], 'auto_awesome'),
      tint: _color(JsonX.text(json['tint'])),
      secondaryTint: _optionalColor(json['secondary_tint']),
      accentTint: _optionalColor(json['accent_tint']),
      rule: JsonX.text(json['rule'], 'jalali'),
      month: JsonX.integer(json['month'], 1),
      day: JsonX.integer(json['day'], 1),
      year: JsonX.integer(json['year'], 0),
      days: JsonX.integer(json['days'], 1).clamp(1, 366).toInt(),
      effect: OccasionEffect.fromName(JsonX.text(json['effect'], 'rain')),
    );
  }

  bool isActiveOn(DateTime now) {
    for (int back = 0; back < days; back++) {
      if (occursOn(DateTime(now.year, now.month, now.day - back))) return true;
    }
    return false;
  }

  bool occursOn(DateTime now) {
    final DateTime date = DateTime(now.year, now.month, now.day);
    if (rule == 'exact') {
      return date.year == year && date.month == month && date.day == day;
    }
    if (rule == 'gregorian') {
      return date.month == month && date.day == day;
    }
    if (rule == 'chaharshanbe_suri') {
      return _isChaharshanbeSuriEve(date);
    }
    if (rule == 'hijri') {
      final (int hijriMonth, int hijriDay) = _tabularHijri(date);
      return hijriMonth == month && hijriDay == day;
    }
    final JalaliDate jalali = Fa.jalali(date);
    return jalali.month == month && jalali.day == day;
  }

  static (int, int) _tabularHijri(DateTime date) {
    final int dayNumber =
        DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
            Duration.millisecondsPerDay +
        2440587;
    int year = (30 * (dayNumber - 1948438)) ~/ 10631 + 1;
    while (_hijriDayNumber(year, 1, 1) > dayNumber) {
      year--;
    }
    while (_hijriDayNumber(year + 1, 1, 1) <= dayNumber) {
      year++;
    }
    int month = 1;
    for (int m = 1; m <= 12; m++) {
      if (_hijriDayNumber(year, m, 1) <= dayNumber) month = m;
    }
    return (month, dayNumber - _hijriDayNumber(year, month, 1) + 1);
  }

  static int _hijriDayNumber(int year, int month, int day) =>
      day +
      (59 * (month - 1) + 1) ~/ 2 +
      (year - 1) * 354 +
      (3 + 11 * year) ~/ 30 +
      1948438;

  static bool _isChaharshanbeSuriEve(DateTime date) {
    if (date.weekday != DateTime.tuesday) return false;
    final DateTime wednesday = DateTime(date.year, date.month, date.day + 1);
    final DateTime nextWednesday = DateTime(
      date.year,
      date.month,
      date.day + 8,
    );
    return Fa.jalali(wednesday).month == 12 &&
        Fa.jalali(nextWednesday).month == 1;
  }

  static int _color(String value) {
    final String hex = value.replaceAll('#', '').replaceAll('0x', '');
    final int? parsed = int.tryParse(hex, radix: 16);
    if (parsed == null) return 0xFFE11D2E;
    return 0xFF000000 | parsed;
  }

  static int? _optionalColor(Object? value) {
    final String text = JsonX.text(value).trim();
    if (text.isEmpty) return null;
    final String hex = text.replaceAll('#', '').replaceAll('0x', '');
    final int? parsed = int.tryParse(hex, radix: 16);
    return parsed == null ? null : 0xFF000000 | parsed;
  }
}

class ForceUpdateControl {
  ForceUpdateControl._();

  static final ForceUpdateControl instance = ForceUpdateControl._();
  static const String _storageKey = 'app.force_update.v1';

  bool _enabled = false;
  String _minVersion = '';

  bool get enabled => _enabled;
  String get minVersion => _minVersion;

  bool get requiresUpdate =>
      _enabled &&
      _minVersion.isNotEmpty &&
      UpdateInfo.compareVersions(AppConfig.version, _minVersion) < 0;

  Future<void> load() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) return;
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      _enabled = decoded['enabled'] == true;
      _minVersion = JsonX.text(decoded['min_version']).trim();
    } catch (_) {}
  }

  void apply(Map<String, dynamic> json) {
    if (json.isEmpty) return;
    final bool enabled = json['enabled'] == true;
    final String minVersion = JsonX.text(json['min_version']).trim();
    if (enabled == _enabled && minVersion == _minVersion) return;
    _enabled = enabled;
    _minVersion = minVersion;
    unawaited(_save());
  }

  Future<void> _save() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _storageKey,
        jsonEncode(<String, Object>{
          'enabled': _enabled,
          'min_version': _minVersion,
        }),
      );
    } catch (_) {}
  }
}

class OccasionControl {
  const OccasionControl({required this.enabled, required this.key});

  final bool enabled;
  final String key;

  static OccasionControl? fromJson(Map<String, dynamic> json) {
    if (!json.containsKey('enabled')) return null;
    final String key = (json['key'] ?? '').toString().trim();
    return OccasionControl(
      enabled: json['enabled'] == true,
      key: key.isEmpty ? 'auto' : key,
    );
  }
}

class OccasionService {
  OccasionService._();

  static final OccasionService instance = OccasionService._();
  static const String _shownKey = 'app.occasion.notices.v1';
  static const int _keepShown = 60;
  List<Occasion> _items = <Occasion>[];
  OccasionControl? _control;

  List<Occasion> get items => _items;

  final ValueNotifier<Occasion?> today = ValueNotifier<Occasion?>(null);

  void publishToday(Occasion? occasion) {
    if (today.value?.id != occasion?.id) today.value = occasion;
  }

  Future<void> load() async {
    if (_items.isNotEmpty) return;
    try {
      final String raw = await rootBundle.loadString(
        'assets/data/occasions.json',
      );
      final Map<String, dynamic> json = JsonX.asMap(jsonDecode(raw));
      _items = JsonX.asList(json['items'])
          .map((Object? item) => Occasion.fromJson(JsonX.asMap(item)))
          .toList();
    } on Exception {
      _items = <Occasion>[];
    }
  }

  void applyRemoteControl(Map<String, dynamic> json) {
    _control = OccasionControl.fromJson(json);
    publishToday(activeAt(DateTime.now()));
  }

  Occasion? get active => activeAt(DateTime.now());

  Occasion? activeAt(DateTime now) {
    final OccasionControl? control = _control;
    if (control != null) {
      if (!control.enabled) return null;
      if (control.key != 'auto') {
        for (final Occasion occasion in items) {
          if (occasion.id == control.key) return occasion;
        }
      }
    }
    for (final Occasion occasion in items) {
      if (occasion.occursOn(now)) return occasion;
    }
    for (final Occasion occasion in items) {
      if (occasion.isActiveOn(now)) return occasion;
    }
    return null;
  }

  String connectedTitleBar(String plain) {
    final Occasion? occasion = activeAt(DateTime.now());
    return occasion == null ? plain : 'متصل (${occasion.title})';
  }

  static String noticeKey(Occasion occasion, DateTime now) {
    return '${occasion.id}@${now.year}-${now.month}-${now.day}';
  }

  Occasion? dueNotice(DateTime now, Set<String> shown) {
    final Occasion? today = activeAt(now);
    if (today == null || shown.contains(noticeKey(today, now))) return null;
    final OccasionControl? control = _control;
    final bool pickedByServer =
        control != null && control.enabled && control.key != 'auto';
    if (!today.occursOn(now) && !pickedByServer) return null;
    return today;
  }

  Future<Occasion?> pendingNotice(DateTime now) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final List<String> shown = prefs.getStringList(_shownKey) ?? <String>[];
    return dueNotice(now, shown.toSet());
  }

  Future<void> markNoticeShown(Occasion occasion, DateTime now) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final List<String> shown = prefs.getStringList(_shownKey) ?? <String>[];
    final List<String> next = <String>[...shown, noticeKey(occasion, now)];
    await prefs.setStringList(
      _shownKey,
      next.length > _keepShown ? next.sublist(next.length - _keepShown) : next,
    );
  }
}

class AppLogger extends ChangeNotifier {
  AppLogger._();

  static final AppLogger instance = AppLogger._();

  final List<LogLine> _lines = <LogLine>[];
  final List<String> _previousCrashes = <String>[];
  List<LogLine> get lines =>
      List<LogLine>.unmodifiable(_lines.reversed.toList());

  void attachPreviousCrashes(List<String> reports) {
    _previousCrashes
      ..clear()
      ..addAll(
        reports
            .map((String item) => redact(item).trim())
            .where((String item) => item.isNotEmpty),
      );
  }

  static final RegExp _proxyUriPattern = RegExp(
    r'\b(?:vless|vmess|trojan|ssr?|hysteria2?|hy2|tuic|wireguard|wg|warp|socks5?|anytls|ssh|mieru)://[^\s\)\]>"\x27،؛]+',
    caseSensitive: false,
  );
  static final RegExp _webUriPattern = RegExp(
    r'\b(?:https?|wss?|quic|h3|tls)://[^\s\)\]>"\x27،؛]+',
    caseSensitive: false,
  );
  static final RegExp _subPathPattern = RegExp(
    r'(?:/[A-Za-z0-9_-]{3,})*/sub(?:/[^\s\)\]>"\x27،؛]*|\b)',
    caseSensitive: false,
  );
  static final RegExp _uuidPattern = RegExp(
    r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b',
  );
  static final RegExp _outboundTagPattern = RegExp(
    r'\boutbound/[A-Za-z0-9_-]+(?:\[[^\]]*\])?',
    caseSensitive: false,
  );
  static final RegExp _hostPortPattern = RegExp(
    r'\b(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,24}:[0-9\u06F0-\u06F9\u0660-\u0669]{1,5}(?![0-9\u06F0-\u06F9\u0660-\u0669])',
    caseSensitive: false,
  );
  static final RegExp _domainPattern = RegExp(
    r'\b(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+(?:ir|com|net|org|io|co|me|xyz|top|site|online|cloud|dev|app|pro|info|biz|cc|gg|tv|ru|de|nl|uk|fr|us|ca|tr|ae|fi|se|ch|pl|cz|at|es|it|jp|sg|hk|kr|in|au|br|pw|club|shop|store|tech|space|live|link|click|work|fun|cfd|sbs|cyou|icu|vip|win|one|host|server|network|services|digital|world)\b(?::[0-9\u06F0-\u06F9\u0660-\u0669]{1,5})?(?:/[^\s\)\]>"\x27،؛]*)?',
    caseSensitive: false,
  );
  static final RegExp _ipv4Pattern = RegExp(
    r'(?<![0-9\u06F0-\u06F9\u0660-\u0669.])([0-9\u06F0-\u06F9\u0660-\u0669]{1,3}(?:\.[0-9\u06F0-\u06F9\u0660-\u0669]{1,3}){3})(?::[0-9\u06F0-\u06F9\u0660-\u0669]{1,5})?(?![0-9\u06F0-\u06F9\u0660-\u0669.])',
  );
  static final RegExp _ipv6PortPattern = RegExp(
    r'\[([0-9a-fA-F:]{2,})\]:[0-9\u06F0-\u06F9\u0660-\u0669]{1,5}',
  );
  static final RegExp _protocolTokenPattern = RegExp(
    r'\b(?:vmess|vless|trojan|shadowsocks|hysteria2?|hy2|tuic|httpupgrade|splithttp|xhttp|reality|shadowtls|anytls|mieru|tls|cdn)\b',
    caseSensitive: false,
  );
  static final RegExp _linkFilePattern = RegExp(
    r'[^\s"\x27]*umbrella-core-link\.txt',
    caseSensitive: false,
  );
  static final RegExp _inlineSpacesPattern = RegExp(r'[ \t]{2,}');

  static String redact(String input) {
    if (input.isEmpty) {
      return input;
    }
    String text = input;
    text = text.replaceAll(_proxyUriPattern, '[محافظت شده]');
    text = text.replaceAll(_webUriPattern, '[لینک محافظت شده]');
    text = text.replaceAll(_subPathPattern, '[اشتراک محافظت شده]');
    text = text.replaceAll(_uuidPattern, '[شناسه محافظت شده]');
    text = text.replaceAll(_outboundTagPattern, 'خروجی [محافظت شده]');
    text = text.replaceAll(_linkFilePattern, '[محافظت شده]');
    text = text.replaceAll(_hostPortPattern, '[سرور محافظت شده]');
    text = text.replaceAll(_domainPattern, '[سرور محافظت شده]');
    text = text.replaceAllMapped(_ipv4Pattern, (Match match) {
      final String full = match.group(0)!;
      final String ip = Fa.toEn(match.group(1)!);
      final List<String> parts = ip.split('.');
      if (parts.length != 4) {
        return full;
      }
      for (final String part in parts) {
        final int? octet = int.tryParse(part);
        if (octet == null || octet < 0 || octet > 255) {
          return full;
        }
      }
      if (ip == '127.0.0.1' || ip == '0.0.0.0') {
        return full;
      }
      return '[سرور محافظت شده]';
    });
    text = text.replaceAllMapped(_ipv6PortPattern, (Match match) {
      final String host = match.group(1)!.toLowerCase();
      if (host == '::1' || host == '::') {
        return match.group(0)!;
      }
      return '[سرور محافظت شده]';
    });
    text = text.replaceAll(_protocolTokenPattern, '');
    return text
        .split('\n')
        .map((String line) {
          final int indentEnd = line.length - line.trimLeft().length;
          final String indent = line.substring(0, indentEnd);
          final String body = line
              .substring(indentEnd)
              .replaceAll(_inlineSpacesPattern, ' ')
              .trimRight();
          return '$indent$body';
        })
        .join('\n');
  }

  void add(
    String message, {
    String level = 'info',
    List<LogDetail> details = const <LogDetail>[],
  }) {
    final String clean = redact(message).trim();
    if (clean.isEmpty) {
      return;
    }
    final List<LogDetail> safeDetails = details.isEmpty
        ? const <LogDetail>[]
        : details
              .map(
                (LogDetail detail) => LogDetail(
                  title: redact(detail.title).trim(),
                  text: redact(detail.text).trim(),
                ),
              )
              .where((LogDetail detail) => detail.text.isNotEmpty)
              .toList(growable: false);
    if (_lines.isNotEmpty &&
        _lines.last.message == clean &&
        _lines.last.level == level) {
      _lines.last.repeat++;
      if (kDebugMode) {
        debugPrint('[${level.toUpperCase()}] $clean');
      }
      notifyListeners();
      return;
    }
    _lines.add(LogLine(clean, level: level, details: safeDetails));
    if (_lines.length > 2000) {
      _lines.removeRange(0, _lines.length - 2000);
    }
    if (kDebugMode) {
      debugPrint('[${level.toUpperCase()}] $clean');
    }
    notifyListeners();
  }

  void clear() {
    _lines.clear();
    notifyListeners();
  }

  int countOf(String level) =>
      _lines.where((LogLine line) => line.level == level).length;

  Future<String> environmentText() async {
    String dataDir = '';
    try {
      final Directory dir = await getApplicationSupportDirectory();
      dataDir = dir.path;
    } on Exception {
      dataDir = 'نامشخص';
    }
    return <String>[
      'برنامه: ${AppConfig.appName} ${Fa.num(AppConfig.version)}',
      'سیستم: ${_systemLabel()}',
      'پیوند هسته های پردازنده: ${Fa.num(Platform.numberOfProcessors)}',
      'پوشه داده: $dataDir',
      'پورت کنترل هسته: ${Fa.num(AppConfig.coreGrpcPort)}',
      'پورت رابط هسته: ${Fa.num(AppConfig.coreClashPort)}',
      'زمان گزارش: ${Fa.dateTime(DateTime.now())}',
    ].join('\n');
  }

  static String _systemLabel() {
    final String raw = Platform.operatingSystemVersion;
    final RegExpMatch? build = RegExp(r'\(Build (\d+)\)').firstMatch(raw);
    final String edition = _windowsEdition(raw);
    final String arch = Platform.version.contains('arm64')
        ? 'آرم ۶۴ بیت'
        : '۶۴ بیت';
    if (!Platform.isWindows) {
      return Fa.num('${Platform.operatingSystem} $raw');
    }
    return Fa.num(
      'ویندوز${edition.isEmpty ? '' : ' $edition'} • $arch'
      '${build == null ? '' : ' • ساخت ${build.group(1)}'}',
    );
  }

  static String _windowsEdition(String raw) {
    for (final String edition in <String>[
      'Windows 11 Pro',
      'Windows 11 Home',
      'Windows 11',
      'Windows 10 Pro',
      'Windows 10 Home',
      'Windows 10',
    ]) {
      if (raw.contains(edition)) {
        final String tail = edition.split(' ').last;
        return tail == 'Windows' ? '' : (tail == 'Pro' ? 'حرفه ای' : 'خانگی');
      }
    }
    return '';
  }

  String environmentTextSync() => <String>[
    'برنامه: ${AppConfig.appName} ${Fa.num(AppConfig.version)}',
    'سیستم: ${_systemLabel()}',
    'پیوند هسته های پردازنده: ${Fa.num(Platform.numberOfProcessors)}',
    'پورت کنترل هسته: ${Fa.num(AppConfig.coreGrpcPort)}',
    'پورت رابط هسته: ${Fa.num(AppConfig.coreClashPort)}',
    'زمان گزارش: ${Fa.dateTime(DateTime.now())}',
  ].join('\n');

  String exportText() {
    final StringBuffer buffer = StringBuffer();
    buffer.writeln(
      '${AppConfig.appName} ${Fa.num(AppConfig.version)} | ${Fa.dateTime(DateTime.now())}',
    );
    buffer.writeln(environmentTextSync());
    buffer.writeln('──────────────────────────────');
    for (final LogLine line in _lines) {
      buffer.writeln(
        '${Fa.date(line.time)} ${Fa.clock(line.time)} | ${line.level} | '
        '${line.message}${line.repeat > 1 ? ' (×${Fa.num(line.repeat)})' : ''}',
      );
      for (final LogDetail detail in line.details) {
        final String text = detail.text.trim();
        if (text.isEmpty) {
          continue;
        }
        if (detail.title.isNotEmpty) {
          buffer.writeln('    ── ${detail.title} ──');
        }
        for (final String row in text.split('\n')) {
          buffer.writeln('    $row');
        }
      }
    }
    if (_previousCrashes.isNotEmpty) {
      buffer.writeln('── گزارش خطای نشست قبلی ──');
      for (final String crash in _previousCrashes) {
        buffer.writeln(crash);
        buffer.writeln('---');
      }
    }
    return buffer.toString();
  }

  static String lineDetailText(LogLine line) {
    final StringBuffer buffer = StringBuffer()
      ..writeln('${Fa.date(line.time)} — ${Fa.clock(line.time)}')
      ..writeln('سطح: ${line.level}')
      ..writeln('پیام: ${redact(line.message)}');
    for (final LogDetail detail in line.details) {
      final String detailText = redact(detail.text).trim();
      if (detailText.isEmpty) {
        continue;
      }
      buffer.writeln();
      final String detailTitle = redact(detail.title).trim();
      if (detailTitle.isNotEmpty) {
        buffer.writeln('── $detailTitle ──');
      }
      buffer.writeln(detailText);
    }
    return buffer.toString();
  }

  Future<String> saveToFile() async {
    final Directory dir = await getApplicationSupportDirectory();
    final Directory logs = Directory(
      '${dir.path}${Platform.pathSeparator}logs',
    );
    await logs.create(recursive: true);
    final DateTime now = DateTime.now();
    final String stamp =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}'
        '-${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final File file = File(
      '${logs.path}${Platform.pathSeparator}umbrella-$stamp.log',
    );
    final String env = await environmentText();
    await file.writeAsString('$env\n\n${exportText()}', flush: true);
    return file.path;
  }
}
