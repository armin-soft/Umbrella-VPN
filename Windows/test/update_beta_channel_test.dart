import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/core/app_config.dart';
import 'package:umbrella_vpn/models/models.dart';

void main() {
  group('beta update identity', () {
    test('installed build identifies itself with its pre-release label', () {
      expect(AppConfig.preRelease, startsWith('beta.'));
      expect(
        AppConfig.installedVersion,
        '${AppConfig.version}-${AppConfig.preRelease}',
      );
    });

    test('the next beta is offered to a user on the installed beta', () {
      final int installedNumber =
          int.parse(AppConfig.preRelease.split('.').last);
      final UpdateInfo next = UpdateInfo(
        version: '${AppConfig.version}-beta.${installedNumber + 1}',
        url: 'https://example.invalid/app.apk',
      );
      expect(next.isNewer, isTrue);
      expect(next.isCurrentVersion, isFalse);
    });

    test('the installed beta and earlier betas are not offered again', () {
      final UpdateInfo same = UpdateInfo(
        version: AppConfig.installedVersion,
        url: 'https://example.invalid/app.apk',
      );
      final UpdateInfo earlier = UpdateInfo(
        version: '${AppConfig.version}-beta.1',
        url: 'https://example.invalid/app.apk',
      );
      expect(same.isNewer, isFalse);
      expect(same.isCurrentVersion, isTrue);
      expect(earlier.isNewer, isFalse);
    });

    test('a stable release of the same version is newer than the beta', () {
      final UpdateInfo stable = UpdateInfo(
        version: AppConfig.version,
        url: 'https://example.invalid/app.apk',
      );
      expect(stable.isNewer, isTrue);
      expect(
        UpdateInfo.compareVersions(AppConfig.version, AppConfig.installedVersion),
        greaterThan(0),
      );
    });
  });
}
