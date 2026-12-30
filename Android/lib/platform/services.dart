import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    if (!kIsWeb && Platform.isAndroid) {
      unawaited(
        _clickPlayer
            .setPlayerMode(PlayerMode.lowLatency)
            .catchError((Object _) {}),
      );
      final AudioContext sfxContext = AudioContext(
        android: const AudioContextAndroid(
          contentType: AndroidContentType.sonification,
          usageType: AndroidUsageType.assistanceSonification,
          audioFocus: AndroidAudioFocus.none,
        ),
      );
      for (final AudioPlayer player in <AudioPlayer>[
        _clickPlayer,
        _statePlayer,
        _alertPlayer,
      ]) {
        unawaited(player.setAudioContext(sfxContext).catchError((Object _) {}));
      }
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
        }.contains(name)) {
      return;
    }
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
      if (!enabled) return;
      await player.play(
        name == 'occasion'
            ? BytesSource(_occasionChime())
            : AssetSource('sounds/$name.wav'),
        volume: name == 'click' ? 0.55 : (name == 'occasion' ? 0.5 : 0.85),
      );
      _failureReported = false;
    } catch (_) {
      if (!_failureReported) {
        _failureReported = true;
        AppLogger.instance.add(
          'پخش صدای برنامه ناموفق بود؛ وضعیت صدای دستگاه را بررسی کنید.',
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

class WindowService {
  bool _visible = true;
  VoidCallback? onVisibilityChanged;
  Brightness? _appliedBrightness;

  bool get isVisible => _visible;
  bool get isHiddenToTray => !_visible;

  Future<void> init({Brightness initialBrightness = Brightness.dark}) async {
    syncBrightness(initialBrightness);
    onVisibilityChanged?.call();
  }

  void setLifecycleVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    onVisibilityChanged?.call();
  }

  void syncBrightness(Brightness brightness) {
    if (_appliedBrightness == brightness) return;
    _appliedBrightness = brightness;
    final bool isDark = brightness == Brightness.dark;
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: isDark
            ? const Color(0xFF0A0C10)
            : const Color(0xFFF5F6FA),
        systemNavigationBarIconBrightness: isDark
            ? Brightness.light
            : Brightness.dark,
      ),
    );
  }
}

class TrayService {
  TrayService(this._native);

  final NativeBridge _native;
  bool notificationsEnabled = true;
  bool showSpeedInTray = true;

  Future<void> init() async {
    await _native.setNotificationsEnabled(notificationsEnabled);
  }

  Future<void> update({
    required String state,
    required String tooltip,
    required bool connected,
  }) async {
    if (!connected) return;
    final String body = tooltip
        .replaceFirst('${AppConfig.appName} - ', '')
        .trim();
    await _native.updateConnectedNotification(
      title: 'به سرور آمبرلا متصل شد',
      body: Fa.num(body.isEmpty ? tooltip : body),
      alert: false,
    );
  }

  Future<void> syncConnectedNotification({required String body}) async {
    final String cleanBody = Fa.num(body);
    await _native.updateConnectedNotification(
      title: 'به سرور آمبرلا متصل شد',
      body: cleanBody,
      alert: false,
    );
  }

  Future<bool> pinOccasionNotice(String title, String body) async {
    if (!notificationsEnabled) return false;
    await _native.showOccasionNotice(title: Fa.num(title), body: Fa.num(body));
    return true;
  }

  Future<void> cancelOccasionNotice() => _native.cancelOccasionNotice();

  Future<bool> balloon(
    String title,
    String body, {
    bool warning = false,
  }) async {
    final String cleanTitle = Fa.num(
      AppNotification.summarizeTitle(title, body),
    );
    final String cleanBody = Fa.num(
      AppNotification.summarizeBody(body, title: title, maxChars: 105),
    );
    if (!notificationsEnabled) return false;
    AppLogger.instance.add(
      cleanBody.isEmpty ? cleanTitle : '$cleanTitle: $cleanBody',
      level: warning ? 'warning' : 'info',
    );
    await _native.showTrayBalloon(
      title: cleanTitle,
      body: cleanBody,
      warning: warning,
    );
    return true;
  }

  Future<void> promoBalloon({
    required String title,
    required String body,
    String actionUrl = '',
    Uint8List? imageBytes,
  }) async {
    final String cleanTitle = Fa.num(
      title.trim().isEmpty ? 'پیشنهاد ویژه آمبرلا' : title.trim(),
    );
    final String cleanBody = Fa.num(body.trim());
    if (!notificationsEnabled) return;
    AppLogger.instance.add(
      cleanBody.isEmpty ? cleanTitle : '$cleanTitle: $cleanBody',
      level: 'info',
    );
    try {
      await _native.showPromoBalloon(
        title: cleanTitle,
        body: cleanBody,
        actionUrl: actionUrl,
        imageBytes: imageBytes,
      );
    } catch (_) {
      await _native.showTrayBalloon(
        title: cleanTitle,
        body: cleanBody,
        warning: false,
      );
    }
  }
}

class IpService {
  IpService({http.Client? client})
    : _injectedClient = client != null,
      _client = client ?? _createClient(direct: true);

  final bool _injectedClient;
  final http.Client _client;
  GeoInfo _cache = GeoInfo.empty;
  DateTime _cachedAt = DateTime.fromMillisecondsSinceEpoch(0);

  GeoInfo get last => _cache;

  static http.Client _createClient({required bool direct}) {
    final HttpClient inner = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 10);
    inner.findProxy = direct
        ? (Uri _) => 'DIRECT'
        : HttpClient.findProxyFromEnvironment;
    return IOClient(inner);
  }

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
                  'User-Agent': 'Umbrella-Android/${AppConfig.version}',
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

  void close() {
    if (!_injectedClient) {
      _client.close();
    }
  }

  void dispose() => close();
}

class UpdateService {
  UpdateService({
    http.Client? client,
    String? preferredAbi,
    ResilienceConfig? resilienceConfig,
  }) : _injectedClient = client != null,
       _preferredAbi = preferredAbi ?? 'arm64-v8a',
       _injectedConfig = resilienceConfig,
       _client = client ?? _createClient();

  final bool _injectedClient;
  final String _preferredAbi;
  final ResilienceConfig? _injectedConfig;

  ResilienceConfig get _config =>
      _injectedConfig ?? ResilientMirrors.loadPersisted();
  final http.Client _client;
  bool _releaseListFailed = false;
  bool _latestReleaseFailed = false;

  static http.Client _createClient() {
    final HttpClient inner = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 15);
    return IOClient(inner);
  }

  static bool hasValidSha256(String value) =>
      RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value.trim());

  Map<String, String> get _headers => <String, String>{
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'Umbrella-Android/${AppConfig.version}',
  };

  Future<({UpdateInfo? available, List<UpdateInfo> releases})> fetchCatalog({
    required UpdateChannel channel,
  }) async {
    final bool includeBeta = channel == UpdateChannel.beta;
    if (AppConfig.updateManifestUrl.isNotEmpty) {
      final UpdateInfo? direct = await _fetchManifest(
        AppConfig.updateManifestUrl,
        channel: channel,
      );
      if (direct != null) {
        return (
          available: direct.isNewer && hasValidSha256(direct.sha256)
              ? direct
              : null,
          releases: <UpdateInfo>[direct],
        );
      }
    }

    final List<UpdateInfo> all = await _fetchReleases(
      includePreReleases: includeBeta,
    );
    if (all.isEmpty && channel == UpdateChannel.stable) {
      final UpdateInfo? single = await _checkLatestRelease();
      if (single != null) {
        return (
          available: single.isNewer && hasValidSha256(single.sha256)
              ? single
              : null,
          releases: <UpdateInfo>[single],
        );
      }
    }
    if (all.isEmpty) {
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
    }
    UpdateInfo? best;
    for (final UpdateInfo item in all) {
      if (!item.isNewer || !hasValidSha256(item.sha256)) continue;
      if (best == null ||
          UpdateInfo.compareVersions(item.version, best.version) > 0) {
        best = item;
      }
    }
    return (available: best, releases: all);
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
        platform: 'android',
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
          platform: 'android',
          includePreReleases: includePreReleases,
          preferredAbi: _preferredAbi,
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
        platform: 'android',
        includePreReleases: includePreReleases,
        preferredAbi: _preferredAbi,
      );
      return await _fillNewestSha(items);
    } on Exception {
      return const <UpdateInfo>[];
    }
  }

  Future<UpdateInfo?> _fetchManifest(
    String url, {
    UpdateChannel channel = UpdateChannel.stable,
  }) async {
    try {
      final http.Response res = await _client
          .get(Uri.parse(url), headers: _headers)
          .timeout(const Duration(seconds: 12));
      if (res.statusCode >= 300) return null;
      final Map<String, dynamic> map = JsonX.asMap(
        jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true)),
      );
      final UpdateInfo? candidate = _accept(map);
      if (candidate == null) return null;
      if (channel == UpdateChannel.stable && candidate.preRelease) {
        return null;
      }
      return candidate;
    } on Exception {
      return null;
    }
  }

  Future<List<UpdateInfo>> _fetchReleases({
    required bool includePreReleases,
  }) async {
    _releaseListFailed = false;
    try {
      final http.Response res = await _client
          .get(Uri.parse(AppConfig.releasesListApiUrl), headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (res.statusCode >= 300) {
        _releaseListFailed = true;
        return const <UpdateInfo>[];
      }
      final List<dynamic> list = JsonX.asList(
        jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true)),
      );
      final List<UpdateInfo> items = <UpdateInfo>[];
      for (final Object? entry in list) {
        final Map<String, dynamic> map = JsonX.asMap(entry);
        final UpdateInfo? parsed = await _parseGithubRelease(
          map,
          includePreReleases: includePreReleases,
        );
        if (parsed != null) items.add(parsed);
      }
      items.sort(
        (UpdateInfo a, UpdateInfo b) =>
            UpdateInfo.compareVersions(b.version, a.version),
      );
      return items;
    } on Exception {
      _releaseListFailed = true;
      return const <UpdateInfo>[];
    }
  }

  Future<UpdateInfo?> _checkLatestRelease() async {
    _latestReleaseFailed = false;
    try {
      final http.Response res = await _client
          .get(Uri.parse(AppConfig.releaseApiUrl), headers: _headers)
          .timeout(const Duration(seconds: 12));
      if (res.statusCode >= 300) {
        _latestReleaseFailed = true;
        return null;
      }
      final Map<String, dynamic> map = JsonX.asMap(
        jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true)),
      );
      return await _parseGithubRelease(map, includePreReleases: false);
    } on Exception {
      _latestReleaseFailed = true;
      return null;
    }
  }

  Future<UpdateInfo?> _parseGithubRelease(
    Map<String, dynamic> json, {
    required bool includePreReleases,
  }) async {
    if (json.isEmpty || JsonX.boolean(json['draft'])) {
      return null;
    }
    final String tag = JsonX.text(json['tag_name']);
    final String version = UpdateInfo.normalizeVersion(tag);
    if (version.isEmpty || !RegExp(r'^\d+\.\d+\.\d+').hasMatch(version)) {
      return null;
    }
    final bool isPreRelease =
        JsonX.boolean(json['prerelease']) || UpdateInfo.isPreReleaseTag(tag);
    if (isPreRelease && !includePreReleases) {
      return null;
    }
    final List<Map<String, dynamic>> assets = JsonX.asList(json['assets'])
        .map(JsonX.asMap)
        .where((Map<String, dynamic> item) => item.isNotEmpty)
        .toList();
    final Map<String, dynamic>? apkAsset = _pickAndroidApk(assets);
    if (apkAsset == null) {
      return null;
    }
    final String releaseBody = JsonX.text(json['body']);
    final String url = JsonX.text(apkAsset['browser_download_url']);
    final String assetName = JsonX.text(apkAsset['name']);
    final int size = JsonX.integer(apkAsset['size']);
    String sha = _extractDigestSha256(JsonX.text(apkAsset['digest']));
    if (sha.isEmpty && releaseBody.isNotEmpty) {
      sha = _extractBodySha256(releaseBody, assetName: assetName);
    }
    if (sha.isEmpty &&
        UpdateInfo.compareVersions(version, AppConfig.installedVersion) > 0) {
      sha = await _shaForRelease(tag: tag, assetName: assetName);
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

  Map<String, dynamic>? _pickAndroidApk(List<Map<String, dynamic>> assets) {
    final String abi = _preferredAbi.toLowerCase();
    final RegExp? exactAbiPattern = abi.isNotEmpty
        ? RegExp('(^|[-_])${RegExp.escape(abi)}([-_.]|\$)')
        : null;
    final RegExp universalApkPattern = RegExp(r'(^|[-_])universal([-_.]|$)');
    Map<String, dynamic>? universalApk;
    for (final Map<String, dynamic> asset in assets) {
      final String name = JsonX.text(asset['name']).toLowerCase();
      final String url = JsonX.text(asset['browser_download_url']);
      if (url.isEmpty || !name.endsWith('.apk')) continue;
      final bool isExactAbi =
          exactAbiPattern != null &&
          !(abi == 'x86' && name.contains('x86_64')) &&
          exactAbiPattern.hasMatch(name);
      if (isExactAbi) {
        return asset;
      }
      if (universalApkPattern.hasMatch(name)) {
        universalApk ??= asset;
      }
    }
    return universalApk;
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
    final RegExpMatch? androidMatch = RegExp(
      r'sha[-_ ]?256\s*\(\s*android[^)]*\)\s*[:=]\s*`?([0-9a-fA-F]{64})`?',
      caseSensitive: false,
    ).firstMatch(body);
    if (androidMatch != null) {
      return androidMatch.group(1)!.toLowerCase();
    }
    final RegExpMatch? labeled = RegExp(
      r'sha[-_ ]?256\s*[:=]\s*`?([0-9a-fA-F]{64})`?',
      caseSensitive: false,
    ).firstMatch(body);
    return labeled?.group(1)?.toLowerCase() ?? '';
  }

  Future<String> _shaForRelease({
    required String tag,
    String assetName = '',
  }) async {
    final ResilienceConfig config = _config;
    final List<String> urls = ResilientMirrors.sha256SumsUrls(
      tag: tag,
      version: UpdateInfo.normalizeVersion(tag),
      templates: config.assetMirrorTemplates,
    );
    for (final String url in urls) {
      try {
        final http.Response response = await _client
            .get(Uri.parse(url), headers: _headers)
            .timeout(const Duration(seconds: 10));
        if (response.statusCode >= 300) continue;
        final String body = utf8.decode(
          response.bodyBytes,
          allowMalformed: true,
        );
        final String parsed = parseSha256Sums(body, assetName: assetName);
        if (parsed.isNotEmpty) {
          return parsed;
        }
      } on Exception {
        continue;
      }
    }
    return '';
  }

  static String parseSha256Sums(String body, {String assetName = ''}) {
    final String wanted = assetName.trim().toLowerCase();
    String firstHash = '';
    for (final String rawLine in body.split(RegExp(r'\r?\n'))) {
      final RegExpMatch? match = RegExp(
        r'^\s*([0-9a-fA-F]{64})(?:\s+[* ]?(.+))?$',
      ).firstMatch(rawLine.trim());
      if (match == null) continue;
      final String hash = match.group(1)!.toLowerCase();
      final String file = (match.group(2) ?? '').trim().toLowerCase();
      firstHash = firstHash.isEmpty ? hash : firstHash;
      if (wanted.isNotEmpty && file.endsWith(wanted)) {
        return hash;
      }
      if (wanted.isEmpty && file.endsWith('.apk')) {
        return hash;
      }
    }
    return firstHash;
  }

  UpdateInfo? _accept(Map<String, dynamic> json) {
    if (json.isEmpty) return null;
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
    if (cleaned.toLowerCase().endsWith('.apk')) {
      return cleaned;
    }
    return 'UmbrellaVPN-${info.version}.apk';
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
        Directory? base;
        try {
          base = await getApplicationSupportDirectory();
        } on Exception {
          base = await getTemporaryDirectory();
        }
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

      final http.Request req = http.Request('GET', downloadUri)
        ..headers.addAll(<String, String>{
          'Accept': 'application/octet-stream',
          'User-Agent': 'Umbrella-Android/${AppConfig.version}',
          if (existing > 0) 'Range': 'bytes=$existing-',
        });
      final http.StreamedResponse streamed = await _client
          .send(req)
          .timeout(const Duration(seconds: 30));
      if (existing > 0 &&
          (streamed.statusCode == 200 || streamed.statusCode == 416)) {
        await streamed.stream.drain<void>();
        await partFile.delete();
        return await _downloadFromUrl(
          info,
          downloadUrl,
          onProgress: onProgress,
          isCancelled: isCancelled,
          targetDir: targetDir,
        );
      }
      if (streamed.statusCode >= 300) {
        return null;
      }
      final bool resuming = existing > 0 && streamed.statusCode == 206;
      final int total = resuming
          ? (_rangeTotal(streamed.headers['content-range']) ??
                existing + (streamed.contentLength ?? 0))
          : ((streamed.contentLength ?? 0) > 0
                ? streamed.contentLength!
                : info.sizeBytes);
      int received = resuming ? existing : 0;
      final IOSink activeSink = partFile.openWrite(
        mode: resuming ? FileMode.append : FileMode.write,
      );
      sink = activeSink;
      await for (final List<int> chunk in streamed.stream.timeout(
        const Duration(seconds: 45),
      )) {
        if (isCancelled != null && isCancelled()) {
          await activeSink.close();
          sink = null;
          if (await partFile.exists()) await partFile.delete();
          return null;
        }
        activeSink.add(chunk);
        received += chunk.length;
        final double progress = total > 0
            ? (received / total).clamp(0.0, 0.99)
            : 0.0;
        onProgress(progress, received, total);
      }
      await activeSink.flush();
      await activeSink.close();
      sink = null;

      if (received <= 0 || (total > 0 && received < total)) {
        return null;
      }

      onProgress(1.0, received, received);
      if (!await _matchesSha256(partFile, expectedSha256)) {
        await partFile.delete();
        return null;
      }
      if (await target.exists()) {
        await target.delete();
      }
      await partFile.rename(target.path);
      await _pruneOldInstallers(dir, keepName: name);
      return target;
    } on Object {
      try {
        await sink?.close();
      } on Object {}
      return null;
    }
  }

  static int? _rangeTotal(String? header) {
    if (header == null) return null;
    final int slash = header.lastIndexOf('/');
    if (slash < 0) return null;
    return int.tryParse(header.substring(slash + 1).trim());
  }

  Future<({bool ok, String reason})> installDetailed(
    File file,
    NativeBridge native, {
    required String expectedSha256,
  }) async {
    final String lower = file.path.toLowerCase();
    final String digest = expectedSha256.trim().toLowerCase();
    if (!hasValidSha256(digest) || !lower.endsWith('.apk')) {
      return (ok: false, reason: 'invalid_apk_archive');
    }
    try {
      if (!await file.exists()) {
        return (ok: false, reason: 'file_not_found');
      }
      if (!await _matchesSha256(file, digest)) {
        return (ok: false, reason: 'sha256_mismatch');
      }
    } on Exception {
      return (ok: false, reason: 'file_not_found');
    }
    return native.installApk(file.path);
  }

  Future<bool> install(
    File file,
    NativeBridge native, {
    required String expectedSha256,
    bool silentRelaunch = true,
  }) async {
    final ({bool ok, String reason}) result = await installDetailed(
      file,
      native,
      expectedSha256: expectedSha256,
    );
    return result.ok;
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
        if (base.endsWith('.apk') || base.endsWith('.part')) {
          try {
            await entity.delete();
          } on FileSystemException {}
        }
      }
    } on FileSystemException {}
  }

  void dispose() {
    if (!_injectedClient) {
      _client.close();
    }
  }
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
    if (input.isEmpty) return input;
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
      if (parts.length != 4) return full;
      for (final String part in parts) {
        final int? octet = int.tryParse(part);
        if (octet == null || octet < 0 || octet > 255) return full;
      }
      if (ip == '127.0.0.1' || ip == '0.0.0.0') return full;
      return '[سرور محافظت شده]';
    });
    text = text.replaceAllMapped(_ipv6PortPattern, (Match match) {
      final String host = match.group(1)!.toLowerCase();
      if (host == '::1' || host == '::') return match.group(0)!;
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
    if (clean.isEmpty) return;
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
      if (kDebugMode) debugPrint('[${level.toUpperCase()}] $clean');
      notifyListeners();
      return;
    }
    _lines.add(LogLine(clean, level: level, details: safeDetails));
    if (_lines.length > 2000) {
      _lines.removeRange(0, _lines.length - 2000);
    }
    if (kDebugMode) debugPrint('[${level.toUpperCase()}] $clean');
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
      'تعداد هسته پردازنده: ${Fa.num(Platform.numberOfProcessors)}',
      'پوشه داده: $dataDir',
      'پورت کنترل هسته: ${Fa.num(AppConfig.coreGrpcPort)}',
      'پورت رابط هسته: ${Fa.num(AppConfig.coreClashPort)}',
      'زمان گزارش: ${Fa.dateTime(DateTime.now())}',
    ].join('\n');
  }

  static String _systemLabel() {
    final String raw = Platform.operatingSystemVersion;
    return Fa.num('اندروید • $raw');
  }

  String environmentTextSync() => <String>[
    'برنامه: ${AppConfig.appName} ${Fa.num(AppConfig.version)}',
    'سیستم: ${_systemLabel()}',
    'تعداد هسته پردازنده: ${Fa.num(Platform.numberOfProcessors)}',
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
        if (text.isEmpty) continue;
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
      if (detailText.isEmpty) continue;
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
