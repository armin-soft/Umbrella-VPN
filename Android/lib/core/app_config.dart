import 'dart:io';
import 'dart:math' as math;

import '../models/models.dart';
import 'persian.dart';

class AppConfig {
  const AppConfig._();

  static const String appName = 'فیلترشکن آمبرلا';
  static const String shortName = 'آمبرلا';
  static const String version = '1.1.10';
  static const int buildNumber = 29;
  static const String preRelease = String.fromEnvironment(
    'UMBRELLA_PRERELEASE',
    defaultValue: 'beta.1',
  );
  static String get installedVersion =>
      preRelease.isEmpty ? version : '$version-$preRelease';

  static String get versionLabel => Fa.version(installedVersion);
  static String get versionPhrase =>
      Fa.num('نسخه ${version.split('.').join('٫')}');

  static const String company = 'آرمین سافت';
  static const String developer = 'آرمین سافت';
  static const String developerSite = 'https://armin-soft.ir';
  static const String supportUrl = 'https://t.me/UmbrellaSupport';
  static const String channelUsername = String.fromEnvironment(
    'UMBRELLA_CHANNEL',
    defaultValue: 'UmbrellaVPN_Channel',
  );
  static const String channelHandle = '@$channelUsername';
  static const String channelUrl = 'https://t.me/$channelUsername';
  static const String channelAppUrl = 'tg://resolve?domain=$channelUsername';
  static const String botUsername = String.fromEnvironment(
    'UMBRELLA_BOT',
    defaultValue: 'UmbrellaVPN_BOT',
  );

  static const String gatewayBase = String.fromEnvironment(
    'UMBRELLA_GATEWAY',
    defaultValue: 'https://armin-soft.ir/Tools/Telegram-BOT/Umbrella-VPN/index.php?AppApi=',
  );

  static const String gatewayStoreKey = 'gateway.base';

  static const String subscriptionBaseUrl = String.fromEnvironment(
    'UMBRELLA_SUB_BASE',
    defaultValue: 'https://user.umbrella-server.ir/D6qnVQXRwa/',
  );

  static const List<String> allowedSubscriptionHosts = <String>[
    'user.umbrella-server.ir',
  ];

  static const String personalSourceId = 'user';

  static const List<SubscriptionSource> subscriptionSources =
      <SubscriptionSource>[];

  static const String ipCheckPrimary = 'https://api.ipify.org?format=json';
  static const String ipCheckFallback = 'https://ifconfig.co/json';
  static const String ipCheckCloudflare =
      'https://www.cloudflare.com/cdn-cgi/trace';

  static const String updateManifestUrl = String.fromEnvironment(
    'UMBRELLA_UPDATE_MANIFEST',
    defaultValue: '',
  );

  static const String releaseApiUrl =
      'https://api.github.com/repos/armin-soft/Umbrella-VPN-Releases/releases/latest';

  static const String releasesListApiUrl =
      'https://api.github.com/repos/armin-soft/Umbrella-VPN-Releases/releases?per_page=20';

  static const String releasesPageUrl =
      'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/latest';

  static const String allReleasesPageUrl =
      'https://github.com/armin-soft/Umbrella-VPN-Releases/releases';

  static String directAndroidDownloadUrl([String targetVersion = version]) {
    final String clean = targetVersion.trim().isEmpty
        ? version
        : targetVersion.trim();
    return 'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/$clean/UmbrellaVPN-$clean-universal.apk';
  }

  static String directWindowsDownloadUrl([String targetVersion = version]) {
    final String clean = targetVersion.trim().isEmpty
        ? version
        : targetVersion.trim();
    return 'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/$clean/UmbrellaVPN-Setup-$clean-x64.exe';
  }

  static String get platformName => switch (Platform.operatingSystem) {
        'android' => 'Android',
        'ios' => 'iOS',
        'windows' => 'Windows',
        'macos' => 'macOS',
        'linux' => 'Linux',
        _ => Platform.operatingSystem,
      };

  static bool get isIos => Platform.isIOS;
  static bool get isAndroid => Platform.isAndroid;

  static String directIosDownloadUrl([String targetVersion = version]) {
    final String clean = targetVersion.trim().isEmpty
        ? version
        : targetVersion.trim();
    return 'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/$clean/UmbrellaVPN-iOS-unsigned.ipa';
  }

  static const String tunAdapterHint = 'tun0';
  static const String tunAddress = '172.19.0.1/28';
  static const String tunAddress6 = 'fdfe:dcba:9876::1/126';
  static const int defaultMtu = 1400;

  static const String speedTestUrl =
      'https://speed.cloudflare.com/__down?bytes=1000000';

  static const List<String> connectionTestUrls = <String>[
    'http://connectivitycheck.gstatic.com/generate_204',
    'http://captive.apple.com/hotspot-detect.html',
    'http://captive.apple.com/generate_204',
  ];

  static const int httpPortUmbrella = 12334;
  static const int coreGrpcPort = 17078;
  static const int coreUtilityGrpcPort = 17079;
  static const int coreClashPort = 16756;
  static String? _coreClashSecret;

  static String get coreClashSecret {
    final String? existing = _coreClashSecret;
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final math.Random rng = math.Random.secure();
    final String generated = List<int>.generate(
      32,
      (_) => rng.nextInt(256),
    ).map((int b) => b.toRadixString(16).padLeft(2, '0')).join();
    _coreClashSecret = generated;
    return generated;
  }

  static void restoreCoreClashSecret(String? stored) {
    final String clean = (stored ?? '').trim();
    if (clean.length >= 32) {
      _coreClashSecret = clean;
    }
  }

  static const String coreSettingsFile = 'umbrella-settings.json';
  static const String androidPackageId = 'ir.umbrella.vpn';

  static List<String> get routes => const <String>[
    'auth/start',
    'auth/verify',
    'auth/status',
    'auth/session',
    'auth/resend',
    'auth/signout',
    'auth/device',
    'account/refresh',
    'app/notifications',
    'app/announcement',
    'app/security-alert',
    'app/ping',
    'filter/get',
    'filter/save',
    'subscription/offers',
    'subscription/claim',
  ];
}
