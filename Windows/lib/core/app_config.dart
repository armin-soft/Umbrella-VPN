import 'dart:math';

import '../models/models.dart';
import 'persian.dart';

class AppConfig {
  const AppConfig._();

  static const String appName = 'فیلترشکن آمبرلا';
  static const String version = '1.1.10';
  static const int buildNumber = 31;
  static const String _preReleaseDefine = String.fromEnvironment(
    'UMBRELLA_PRERELEASE',
    defaultValue: 'beta.2',
  );

  static String get preRelease {
    final String value = _preReleaseDefine.trim().toLowerCase();
    if (value.isEmpty) {
      return '';
    }
    final bool valid = RegExp(
      r'^(alpha|beta|rc|preview|dev|nightly)(\.\d+)?$',
    ).hasMatch(value);
    return valid ? value : 'beta.2';
  }
  static String get installedVersion =>
      preRelease.isEmpty ? version : '$version-$preRelease';
  static String get versionLabel => Fa.version(installedVersion);

  static String get versionPhrase =>
      Fa.num('نسخه ${version.split('.').join('٫')}');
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

  static const List<SubscriptionSource> subscriptionSources =
      <SubscriptionSource>[];

  static const String ipCheckPrimary = 'https://api.ipify.org?format=json';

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

  static String directLinuxDownloadUrl([String targetVersion = version]) {
    final String clean = targetVersion.trim().isEmpty
        ? version
        : targetVersion.trim();
    return 'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/$clean/UmbrellaVPN-$clean-linux-x86_64.tar.gz';
  }

  static String directMacosDownloadUrl([String targetVersion = version]) {
    final String clean = targetVersion.trim().isEmpty
        ? version
        : targetVersion.trim();
    return 'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/$clean/UmbrellaVPN-$clean-macos-arm64.dmg';
  }

  static const String tunAdapterHint = 'hiddify';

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

  static const int coreClashPort = 16756;

  static final String coreClashSecret = _generateCoreClashSecret();

  static String _generateCoreClashSecret() {
    final Random random = Random.secure();
    return List<String>.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static const String coreSettingsFile = 'umbrella-settings.json';

  static const String autostartName = 'UmbrellaVPN';
}
