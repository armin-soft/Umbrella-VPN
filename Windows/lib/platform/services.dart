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
import 'package:window_manager/window_manager.dart';

import '../core/app_config.dart';
import '../core/utils.dart';
import '../models/models.dart';
import 'native.dart';

/// پخش صداهای کوتاه برنامه (اتصال، قطع، خطا و اعلان).
class SoundService {
  SoundService() {
    for (final AudioPlayer player in <AudioPlayer>[
      _clickPlayer,
      _statePlayer,
      _alertPlayer,
    ]) {
      unawaited(player.setReleaseMode(ReleaseMode.stop).catchError((Object _) {}));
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
    if (!enabled || !const <String>{'click', 'connect', 'disconnect', 'error', 'notify'}.contains(name)) return;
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
          now.difference(_lastStateEventAt!) < const Duration(milliseconds: 500)) {
        return;
      }
      _lastStateEvent = name;
      _lastStateEventAt = now;
      player = _statePlayer;
    } else {
      if (_lastAlertEvent == name &&
          _lastAlertEventAt != null &&
          now.difference(_lastAlertEventAt!) < const Duration(milliseconds: 500)) {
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
      await player.play(AssetSource('sounds/$name.wav'), volume: name == 'click' ? 0.55 : 0.85);
      _failureReported = false;
    } catch (_) {
      if (!_failureReported) {
        _failureReported = true;
        AppLogger.instance.add('پخش صدای برنامه ناموفق بود؛ خروجی صدا و تنظیمات ویندوز را بررسی کنید.', level: 'warning');
      }
    }
  }

  Future<void> dispose() async {
    await _clickPlayer.dispose();
    await _statePlayer.dispose();
    await _alertPlayer.dispose();
  }
}

/// مدیریت پنجره بدون قاب پیش فرض ویندوز: کوچک کردن، بزرگ کردن، بستن به سینی.
class WindowService with WindowListener {
  WindowService(this._native);

  static const MethodChannel _sessionChannel =
      MethodChannel('ir.umbrella.app/session');

  final NativeBridge _native;
  bool closeToTray = true;
  bool notificationsEnabled = true;
  bool _initialized = false;
  bool _quitting = false;
  bool _hiddenToTray = false;
  bool _minimized = false;
  bool _focused = true;
  VoidCallback? onVisibilityChanged;

  /// آیا پنجره هم اکنون در سینی سیستم پنهان است (مثلا با اجرای خودکار خاموش).
  bool get isHiddenToTray => _hiddenToTray;
  bool get isFocused => _focused;
  bool get isVisible => !_hiddenToTray && !_minimized;

  /// پیش از بستن کامل برنامه (دکمه بستن، خروج از سینی، نصب به روز رسانی یا
  /// خاموشی ویندوز) صدا زده می شود تا هسته و CLI کامل و بی درنگ متوقف شوند.
  Future<void> Function()? onBeforeQuit;
  Brightness? _appliedBrightness;

  static Color _backgroundFor(Brightness brightness) =>
      brightness == Brightness.dark
          ? const Color(0xFF07080B)
          : const Color(0xFFF5F6FA);

  /// اندازه اولیه و کمینه را در ناحیه کاری نگه می دارد، حتی در DPI بالا.
  static ({Size initial, Size minimum}) fitWindowToWorkArea(Size desired, Size? workArea) {
    const Size preferredMinimum = Size(800, 480);
    final bool valid = workArea != null && workArea.width.isFinite &&
        workArea.height.isFinite && workArea.width > 0 && workArea.height > 0;
    final Size minimum = valid
        ? Size(math.min(preferredMinimum.width, workArea.width),
            math.min(preferredMinimum.height, workArea.height))
        : preferredMinimum;
    double fit(double requested, double min, double? max) =>
        math.max(min, max == null ? requested : math.min(requested, max));
    return (
      initial: Size(fit(desired.width, minimum.width, valid ? workArea.width : null),
          fit(desired.height, minimum.height, valid ? workArea.height : null)),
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
    // پیش از نمایش پنجره باید درخواست بستن غیرفعال شود، وگرنه اولین کلیک روی
    // دکمه بستن، برنامه را کامل می کشد.
    await windowManager.setPreventClose(true);
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setMinimumSize(fitted.minimum);
      try {
        await windowManager.setBrightness(initialBrightness);
      } catch (_) {}
      await windowManager.center();
      if (startHidden) {
        _hiddenToTray = true;
        _focused = false;
        await windowManager.hide();
      } else {
        _hiddenToTray = false;
        _focused = true;
        await windowManager.show();
        await windowManager.focus();
      }
      onVisibilityChanged?.call();
    });
    windowManager.addListener(this);
    _initialized = true;
  }

  /// همگام سازی رنگ پس زمینه و قاب بومی پنجره ویندوز (DWM) با تم روشن و تاریک.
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
    _focused = false;
    onVisibilityChanged?.call();
    await windowManager.hide();
  }

  Future<void> show() async {
    _hiddenToTray = false;
    _minimized = false;
    _focused = true;
    onVisibilityChanged?.call();
    if (await windowManager.isMinimized()) {
      await windowManager.restore();
    }
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  void onWindowFocus() {
    _focused = true;
    _hiddenToTray = false;
    _minimized = false;
    onVisibilityChanged?.call();
  }

  @override
  void onWindowBlur() {
    _focused = false;
    onVisibilityChanged?.call();
  }

  @override
  void onWindowMinimize() {
    _focused = false;
    _minimized = true;
    onVisibilityChanged?.call();
  }

  @override
  void onWindowRestore() {
    _hiddenToTray = false;
    _minimized = false;
    _focused = true;
    onVisibilityChanged?.call();
  }

  Future<void> quit() async {
    if (_quitting) {
      return;
    }
    _quitting = true;
    // اول پنجره و آیکون سینی بی درنگ پنهان و حذف می شوند تا خروج برای کاربر
    // آنی باشد و هیچ پنجره قفل شده ای روی صفحه نماند.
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
    } catch (_) {
      // خطای پاک سازی نباید مانع بسته شدن برنامه و هسته شود.
    }
    try {
      await _native.shutdownCores(skipIfClean: ranCleanup).timeout(
            const Duration(milliseconds: 600),
            onTimeout: () => 0,
          );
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
      _focused = false;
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

/// آیکون سینی سیستم و منوی آن.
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
    // مسیر استاندارد بسته نصب.
    final String bundled = '$dir${sep}data${sep}flutter_assets${sep}assets'
        '${sep}icons${sep}tray$sep$file';
    if (File(bundled).existsSync()) {
      return bundled;
    }
    // حالت توسعه (`flutter run`): فایل ها کنار پروژه هستند.
    final String local = 'assets${sep}icons${sep}tray$sep$file';
    if (File(local).existsSync()) {
      return local;
    }
    // اگر هیچ آیکونی پیدا نشد، مسیر خالی یعنی «آیکون داخلی فایل اجرایی»؛
    // هسته بومی آن وقت آیکون خود برنامه را می گذارد، نه آیکون ویندوز.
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

  Future<void> balloon(String title, String body, {bool warning = false}) async {
    if (!_initialized) {
      return;
    }
    final String cleanTitle = AppNotification.summarizeTitle(title, body);
    final String cleanBody =
        AppNotification.summarizeBody(body, title: title, maxChars: 105);
    await _native.trayBalloon(
      title: cleanTitle,
      body: cleanBody,
      warning: warning,
    );
  }

  Future<void> promoBalloon({
    required String title,
    required String body,
    String actionUrl = '',
    Uint8List? imageBytes,
  }) async {
    if (!_initialized) {
      return;
    }
    _lastPromoBalloonAt = DateTime.now();
    _lastPromoActionUrl = actionUrl.trim();
    final String cleanTitle =
        Fa.num(title.trim().isEmpty ? 'پیشنهاد ویژه آمبرلا' : title.trim());
    final String cleanBody =
        Fa.num(AppNotification.summarizeBody(body, title: cleanTitle, maxChars: 140));
    await _native.trayBalloon(
      title: cleanTitle,
      body: cleanBody.isEmpty ? cleanTitle : cleanBody,
      warning: false,
    );
  }

  /// نشانی اقدام آخرین اعلان تبلیغاتی سینی را اگر به تازگی نمایش داده شده باشد برمی گرداند.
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

/// بررسی آی پی و موقعیت دستگاه (کشور و شهر) پیش از اتصال.
class IpService {
  IpService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  GeoInfo _cache = GeoInfo.empty;
  DateTime _cachedAt = DateTime.fromMillisecondsSinceEpoch(0);

  GeoInfo get last => _cache;

  /// خواندن آی پی و موقعیت؛ اگر تونل فعال است، درخواست از همان پروکسی محلی
  /// می رود تا آی پی واقعی به جای آی پی خروجی گزارش نشود.
  Future<GeoInfo> fetch({
    bool force = false,
    String proxy = '',
    String proxyUser = '',
    String proxyPassword = '',
  }) async {
    if (!force && proxy.isEmpty && _cache.ip.isNotEmpty &&
        DateTime.now().difference(_cachedAt) < const Duration(minutes: 3)) {
      return _cache;
    }
    // چند سرویس مستقل: اگر یکی در دسترس نباشد (فیلتر، دی ان اس یا قطعی خود
    // سرویس)، بعدی امتحان می شود. پیش از این اگر هر سه به دی ان اس ناسالم
    // می خوردند، آی پی خوانده نمی شد و برنامه به آی پی داخلی برمی گشت.
    // `ipapi.co` از این شبکه ۴۰۳ می دهد (در گزارش ۱٫۰٫۱۸ دیدیم)، پس اول
    // `ipwho.is` و `ipify` می آیند: هر دو بدون کلید کار می کنند و از داخل
    // ایران باز هستند.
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
        final HttpClientBasicCredentials creds =
            HttpClientBasicCredentials(proxyUser, proxyPassword);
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
          // ipwho.is هنگام محدودیت نرخ با کد ۲۰۰ و `success: false` جواب می دهد.
          if (json['success'] == false || json['status'] == 'fail') {
            continue;
          }
          final Map<String, dynamic> connection = JsonX.asMap(json['connection']);
          final Object? rawTz = json['timezone'];
          final String timezone = rawTz is Map
              ? JsonX.text(rawTz['id'])
              : JsonX.text(rawTz ?? json['timezone_id']);
          // api.ipify.org پاسخ تخت `{"ip": "..."}` می دهد و بقیه فیلدها را
          // ندارد؛ همان آی پی برای نمایش کافی است.
          final GeoInfo geo = GeoInfo.fromJson(<String, dynamic>{
            'ip': json['ip'] ??
                json['query'] ??
                json['ip_addr'] ??
                json['ip_address'],
            'city': json['city'],
            'country': json['country'] ?? json['country_name'],
            'countryCode': json['country_code'] ??
                json['countryCode'] ??
                json['cc'],
            'region': json['region'] ?? json['regionName'] ?? json['region_name'],
            'isp': json['isp'] ??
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
    // وقتی درخواست اجباری (`force`) یا از مسیر پروکسی/تونل بوده و هیچ سرویسی
    // جواب نداده، هرگز کش قبلی (آی پی واقعی پیش از اتصال) برگردانده نمی شود؛
    // برگرداندن آی پی قبلی در حالت تونل باعث می شد `_verifyTunnel` به اشتباه
    // تصور کند آی پی عوض نشده و اتصال سالم را قطع کند.
    if (proxy.isNotEmpty || force) {
      return GeoInfo.empty;
    }
    return _cache;
  }

  Future<String> fetchIp({bool force = false}) async {
    final GeoInfo geo = await fetch(force: force);
    if (geo.ip.isNotEmpty) {
      return geo.ip;
    }
    try {
      final http.Response response = await _client
          .get(Uri.parse(AppConfig.ipCheckPrimary))
          .timeout(const Duration(seconds: 6));
      final Map<String, dynamic> json = JsonX.asMap(
        jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true)),
      );
      return JsonX.text(json['ip']);
    } on Exception {
      return '';
    }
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

/// بررسی، دانلود درون برنامه ای با تایید SHA-256 و نصب بی وقفه نسخه ویندوز
/// در دو کانال اصلی (پایدار) و بتا (آزمایشی).
class UpdateService {
  UpdateService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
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
    if (_releaseListFailed &&
        (channel != UpdateChannel.stable || _latestReleaseFailed)) {
      throw const SocketException('Release catalog unavailable');
    }
    return (available: null, releases: const <UpdateInfo>[]);
  }

  /// خواندن فهرست JSON دستی (اگر کسی تنظیم کرده باشد).
  Future<UpdateInfo?> _checkManifest({
    UpdateChannel channel = UpdateChannel.stable,
  }) async {
    try {
      final http.Response response = await _client
          .get(
            Uri.parse(AppConfig.updateManifestUrl),
            headers: _headers,
          )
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

  /// خواندن فهرست انتشارها از API گیت هاب برای هر دو کانال پایدار و بتا.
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
      final Object? decoded =
          jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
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

  /// خواندن آخرین انتشار پایدار از API گیت هاب (مسیر پشتیبان کانال اصلی).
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
      final UpdateInfo? info =
          parseGithubRelease(json, includePreReleases: false);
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

  /// تجزیه یک انتشار گیت هاب، تشخیص دقیق بتا / پایدار و استخراج فایل نصبی و SHA-256.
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
      // A plain version tag identifies the shared release; without a Windows
      // installer asset it may only contain Android or macOS packages.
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
      if (name.endsWith('.exe') &&
          (name.contains('setup') || name.contains('umbrella'))) {
        return asset;
      }
      if (fallbackExe == null &&
          (name.endsWith('.exe') || name.endsWith('.msi'))) {
        fallbackExe = asset;
      }
    }
    return fallbackExe;
  }

  static String _extractDigestSha256(String digest) {
    final RegExpMatch? match = RegExp(
      r'^(?:sha256:)?([0-9a-fA-F]{64})$',
    ).firstMatch(digest.trim());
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

  /// تگ های قدیمی ویندوز برای سازگاری پذیرفته می شوند؛ انتشارهای جدید به فایل exe نیاز دارند.
  static bool _isLegacyWindowsReleaseTag(String tag) {
    final String normalized = tag.trim().toLowerCase();
    return RegExp(
      r'^v?\d+\.\d+\.\d+(?:[-.](?:alpha|beta|rc|pre|preview|dev|nightly|canary)(?:[.-]?\d+)?)?-windows$',
    ).hasMatch(normalized);
  }

  /// `v1.0.39-windows` یا `1.0.39` → `1.0.39`.
  static String _versionOf(String tag) {
    final RegExpMatch? match = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(tag);
    return match?.group(1) ?? '';
  }

  /// مسیر مستقیم فایل نصب در مخزن رسمی انتشار (فقط فایل نصبی).
  static String _installerUrl(String tag, String version) =>
      'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/'
      '$tag/UmbrellaVPN-Setup-$version-x64.exe';

  /// اثر انگشت SHA-256 فایل نصب در صورتی که در گیت هاب یا متن انتشار نیامده باشد.
  Future<String> _shaForRelease({
    required String tag,
    required String version,
    String assetName = '',
  }) async {
    final List<String> candidates = <String>[
      'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/'
          '$tag/SHA256SUMS.txt',
    ];
    for (final String url in candidates) {
      try {
        final http.Response response = await _client
            .get(Uri.parse(url), headers: _headers)
            .timeout(const Duration(seconds: 10));
        if (response.statusCode >= 300) {
          continue;
        }
        final String body =
            utf8.decode(response.bodyBytes, allowMalformed: true);
        final String parsed = parseSha256Sums(body, assetName: assetName);
        if (parsed.isNotEmpty) {
          return parsed;
        }
      } on Exception {
        // نشانی بعدی امتحان می شود.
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
      if (wanted.isEmpty && file.endsWith('.exe')) {
        return hash;
      }
    }
    return firstHash;
  }

  /// پذیرش فقط اگر نسخه واقعا تازه تر باشد.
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
    final String cleaned =
        raw.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '').trim();
    if (cleaned.toLowerCase().endsWith('.exe') ||
        cleaned.toLowerCase().endsWith('.msi')) {
      return cleaned;
    }
    return 'UmbrellaVPN-Setup-${info.version}-x64.exe';
  }

  Future<bool> _matchesSha256(File file, String expectedHex) async {
    final _DigestCapture capture = _DigestCapture();
    final ByteConversionSink hashSink =
        sha256.startChunkedConversion(capture);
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

      // اگر فایل معتبر قبلاً کامل دریافت و تایید شده باشد، بی درنگ آماده نصب است.
      if (await target.exists()) {
        if (await _matchesSha256(target, expectedSha256)) {
          final int len = await target.length();
          onProgress(1.0, len, len);
          return target;
        }
        await target.delete();
      }

      final Uri? downloadUri = Uri.tryParse(info.url.trim());
      if (downloadUri == null ||
          downloadUri.scheme.toLowerCase() != 'https' ||
          downloadUri.host.isEmpty) {
        return null;
      }

      partFile = File('${target.path}.part');
      if (await partFile.exists()) {
        await partFile.delete();
      }

      final http.Request request = http.Request('GET', downloadUri);
      request.headers['User-Agent'] = 'Umbrella-Windows/${AppConfig.version}';
      final http.StreamedResponse response =
          await _client.send(request).timeout(const Duration(seconds: 30));
      if (response.statusCode >= 300) {
        return null;
      }
      final int total = (response.contentLength ?? 0) > 0
          ? response.contentLength!
          : info.sizeBytes;
      final IOSink activeSink = partFile.openWrite();
      sink = activeSink;
      final _DigestCapture capture = _DigestCapture();
      final ByteConversionSink hashSink =
          sha256.startChunkedConversion(capture);
      int received = 0;

      await for (final List<int> chunk
          in response.stream.timeout(const Duration(seconds: 45))) {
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
        if (await partFile.exists()) {
          await partFile.delete();
        }
        return null;
      }

      final String actualSha256 =
          capture.value?.toString().toLowerCase() ?? '';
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
      try {
        if (partFile != null && await partFile.exists()) {
          await partFile.delete();
        }
      } on Object catch (_) {}
      return null;
    }
  }

  /// نصب خودکار فقط پس از اعتبارسنجی دوبارهٔ همان SHA-256 مورد انتظار.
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
        final String base =
            entity.path.split(Platform.pathSeparator).last.toLowerCase();
        if (base == keepName.toLowerCase()) continue;
        if (base.endsWith('.exe') ||
            base.endsWith('.msi') ||
            base.endsWith('.part')) {
          try {
            await entity.delete();
          } on FileSystemException {
            // فایل قدیمی قفل شده نادیده گرفته می شود.
          }
        }
      }
    } on FileSystemException {
      // پاک سازی کش موقت اختیاری است.
    }
  }
}

/// مناسبت های تقویم شمسی و میلادی به همراه مناسبت های قمری.
class Occasion {
  const Occasion({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tint,
    required this.startMonth,
    required this.startDay,
    required this.endMonth,
    required this.endDay,
    this.secondaryTint,
    this.accentTint,
    this.gregorian = false,
    this.hijri = false,
  });

  final String id;
  final String title;
  final String subtitle;
  final String icon;
  final int tint;
  final int? secondaryTint;
  final int? accentTint;
  final int startMonth;
  final int startDay;
  final int endMonth;
  final int endDay;
  final bool gregorian;
  final bool hijri;

  factory Occasion.fromJson(Map<String, dynamic> json) {
    final List<int> start = _split(JsonX.text(json['start']));
    final List<int> end = _split(JsonX.text(json['end']));
    return Occasion(
      id: JsonX.text(json['id']),
      title: JsonX.text(json['title']),
      subtitle: JsonX.text(json['subtitle']),
      icon: JsonX.text(json['icon'], 'auto_awesome'),
      tint: _color(JsonX.text(json['tint'])),
      secondaryTint: _optionalColor(json['secondary_tint']),
      accentTint: _optionalColor(json['accent_tint']),
      startMonth: start[0],
      startDay: start[1],
      endMonth: end[0],
      endDay: end[1],
      gregorian: JsonX.text(json['calendar']).toLowerCase() == 'gregorian',
      hijri: JsonX.boolean(json['hijri']),
    );
  }

  static List<int> _split(String value) {
    final List<String> parts = value.split('-');
    if (parts.length != 2) {
      return <int>[1, 1];
    }
    return <int>[int.tryParse(parts[0]) ?? 1, int.tryParse(parts[1]) ?? 1];
  }

  static int _color(String value) {
    final String hex = value.replaceAll('#', '').replaceAll('0x', '');
    final int? parsed = int.tryParse(hex, radix: 16);
    if (parsed == null) {
      return 0xFFE11D2E;
    }
    return 0xFF000000 | parsed;
  }

  static int? _optionalColor(Object? value) {
    final String text = JsonX.text(value).trim();
    if (text.isEmpty) {
      return null;
    }
    final String hex = text.replaceAll('#', '').replaceAll('0x', '');
    final int? parsed = int.tryParse(hex, radix: 16);
    return parsed == null ? null : 0xFF000000 | parsed;
  }
}

class OccasionService {
  OccasionService._();

  static final OccasionService instance = OccasionService._();
  List<Occasion> _items = <Occasion>[];

  List<Occasion> get items => _items;

  Future<void> load() async {
    if (_items.isNotEmpty) {
      return;
    }
    try {
      final String raw =
          await _readAsset('assets/data/occasions.json');
      final Map<String, dynamic> json = JsonX.asMap(jsonDecode(raw));
      _items = JsonX.asList(json['items'])
          .map((Object? item) => Occasion.fromJson(JsonX.asMap(item)))
          .toList();
    } on Exception {
      _items = <Occasion>[];
    }
  }

  Future<String> _readAsset(String path) async {
    try {
      return await rootBundle.loadString(path);
    } on Exception {
      return '{}';
    }
  }

  Occasion? get active => activeAt(DateTime.now());

  /// Resolves an occasion using its declared calendar.
  /// Accepts a date for deterministic checks.
  Occasion? activeAt(DateTime now) {
    if (_items.isEmpty) {
      return null;
    }
    final List<int> jalaliToday = <int>[
      Fa.jalali(now).month,
      Fa.jalali(now).day,
    ];
    final List<int> gregorianToday = <int>[now.month, now.day];
    final int hijriMonth = _hijriMonth(now);
    for (final Occasion occasion in _items) {
      if (occasion.hijri) {
        if (hijriMonth == 9) {
          return occasion;
        }
        continue;
      }
      final List<int> today = occasion.gregorian ? gregorianToday : jalaliToday;
      if (_within(today, occasion.startMonth, occasion.startDay,
          occasion.endMonth, occasion.endDay)) {
        return occasion;
      }
    }
    return null;
  }

  bool _within(List<int> today, int sm, int sd, int em, int ed) {
    final int value = today[0] * 100 + today[1];
    final int start = sm * 100 + sd;
    final int end = em * 100 + ed;
    if (start <= end) {
      return value >= start && value <= end;
    }
    return value >= start || value <= end;
  }

  /// شماره ماه قمری با الگوریتم کویتی (دقت یک روز).
  static int _hijriMonth(DateTime time) {
    int l = _julianDay(time) - 1948440 + 10632;
    final int n = (l - 1) ~/ 10631;
    l = l - 10631 * n + 354;
    final int j = ((10985 - l) ~/ 5316) * ((50 * l) ~/ 17719) +
        (l ~/ 5670) * ((43 * l) ~/ 15238);
    l = l -
        ((30 - j) ~/ 15) * ((17719 * j) ~/ 50) -
        (j ~/ 16) * ((15238 * j) ~/ 43) +
        29;
    final int month = (24 * l) ~/ 709;
    return month.clamp(1, 12);
  }

  static int _julianDay(DateTime time) {
    int year = time.year;
    int month = time.month;
    final int day = time.day;
    if (month < 3) {
      year -= 1;
      month += 12;
    }
    final int a = year ~/ 100;
    final int b = 2 - a + a ~/ 4;
    return (365.25 * (year + 4716)).floor() +
        (30.6001 * (month + 1)).floor() +
        day +
        b -
        1524;
  }
}

/// گزارش های برنامه برای صفحه «گزارش ها».
class AppLogger extends ChangeNotifier {
  AppLogger._();

  static final AppLogger instance = AppLogger._();

  final List<LogLine> _lines = <LogLine>[];
  final List<String> _previousCrashes = <String>[];
  List<LogLine> get lines => List<LogLine>.unmodifiable(_lines.reversed.toList());

  void attachPreviousCrashes(List<String> reports) {
    _previousCrashes
      ..clear()
      ..addAll(reports.map((String item) => redact(item).trim()).where((String item) => item.isNotEmpty));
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

  /// پاک سازی خودکار اطلاعات محرمانه سرور و لینک اشتراک از تمام گزارش ها.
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
          final String body =
              line.substring(indentEnd).replaceAll(_inlineSpacesPattern, ' ').trimRight();
          return '$indent$body';
        })
        .join('\n');
  }

  /// تکرارِ بی وقفه یک پیام، گزارش را ناخوانا می کند و کاربر را به این باور
  /// می برد که برنامه در حال «تلاش بی پایان» است. خط تکراری پشت سر هم فقط
  /// یک بار می ماند و بعد از آن تعدادش کنار همان خط می آید.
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

  /// اطلاعات محیط؛ بدون آن، خروجی خام هسته معلوم نمی کند روی چه سیستمی و با
  /// چه تنظیماتی رخ داده است.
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

  /// نام سیستم عامل به فارسی و خوانا.
  ///
  /// پیش از این رشته خام ویندوز چاپ می شد:
  /// `windows "Windows 10 Pro" 10.0 (Build 26200)` — هم لاتین بود و هم
  /// اعدادش فارسی نمی شد؛ کاربر خواست همه متن ها و اعداد فارسی باشند.
  static String _systemLabel() {
    final String raw = Platform.operatingSystemVersion;
    // نسخه ویندوز از همان رشته خوانده می شود؛ اگر نبود، نام ساده می آید.
    final RegExpMatch? build = RegExp(r'\(Build (\d+)\)').firstMatch(raw);
    final String edition = _windowsEdition(raw);
    final String arch =
        Platform.version.contains('arm64') ? 'آرم ۶۴ بیت' : '۶۴ بیت';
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

  /// همان اطلاعات محیط، به صورت متن آماده؛ برای جایی که await ممکن نیست.
  String environmentTextSync() => <String>[
        'برنامه: ${AppConfig.appName} ${Fa.num(AppConfig.version)}',
        'سیستم: ${_systemLabel()}',
        'پیوند هسته های پردازنده: ${Fa.num(Platform.numberOfProcessors)}',
        'پورت کنترل هسته: ${Fa.num(AppConfig.coreGrpcPort)}',
        'پورت رابط هسته: ${Fa.num(AppConfig.coreClashPort)}',
        'زمان گزارش: ${Fa.dateTime(DateTime.now())}',
      ].join('\n');

  /// متن کامل گزارش ها برای کپی یا ارسال به پشتیبانی.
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
      // جزئیات با تورفتگی زیر همان خط می آید تا در فایل هم معلوم باشد مال
      // کدام خطا است.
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

  /// متن یک خط با همه جزئیات آن.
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

  /// ذخیره گزارش در پوشه داده برنامه و برگرداندن مسیر فایل.
  Future<String> saveToFile() async {
    final Directory dir = await getApplicationSupportDirectory();
    final Directory logs = Directory('${dir.path}${Platform.pathSeparator}logs');
    await logs.create(recursive: true);
    final DateTime now = DateTime.now();
    final String stamp =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}'
        '-${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final File file =
        File('${logs.path}${Platform.pathSeparator}umbrella-$stamp.log');
    // فایل روی دیسک، کامل ترین نسخه است: محیط سیستم هم بالای آن می آید تا
    // کاربر فقط همان یک فایل را بفرستد.
    final String env = await environmentText();
    await file.writeAsString('$env\n\n${exportText()}', flush: true);
    return file.path;
  }
}
