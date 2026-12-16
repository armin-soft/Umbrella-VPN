import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/core/app_config.dart';
import 'package:umbrella_vpn/models/models.dart';

void main() {
  group('stable update identity', () {
    test('the 1.0.9 beta build identifies itself as 1.0.9-beta.6', () {
      expect(AppConfig.preRelease, 'beta.6');
      expect(AppConfig.installedVersion, '1.0.9-beta.6');
      expect(AppConfig.version, '1.0.9');
    });

    test('the stable 1.0.9 release is offered to every 1.0.9 beta user', () {
      expect(
        UpdateInfo.compareVersions('1.0.9', AppConfig.installedVersion),
        greaterThan(0),
      );
    });

    test('the 1.0.9 beta is offered to users on the stable 1.0.8 build', () {
      expect(UpdateInfo.compareVersions('1.0.9-beta.1', '1.0.8'), greaterThan(0));
    });

    test('the stable 1.0.7 release is newer than every 1.0.7 beta', () {
      for (final String beta in <String>[
        '1.0.7-beta.1',
        '1.0.7-beta.8',
        '1.0.7-beta.9',
      ]) {
        expect(UpdateInfo.compareVersions('1.0.7', beta), greaterThan(0));
      }
    });

    test('a user on any 1.0.7 beta is offered the stable 1.0.7 release', () {
      final UpdateInfo stable = UpdateInfo(
        version: '1.0.7',
        url: 'https://example.invalid/app.apk',
      );
      expect(
        UpdateInfo.compareVersions(stable.version, '1.0.7-beta.8'),
        greaterThan(0),
      );
    });

    test('betas are not offered again to a user on the stable build', () {
      final UpdateInfo beta = UpdateInfo(
        version: '1.0.7-beta.9',
        url: 'https://example.invalid/app.apk',
      );
      expect(beta.isNewer, isFalse);
    });
  });
}
