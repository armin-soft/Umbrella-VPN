import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/core/app_config.dart';
import 'package:umbrella_vpn/models/models.dart';

void main() {
  group('stable update identity', () {
    test('a newer beta of the same base is offered to a beta user', () {
      expect(UpdateInfo.compareVersions('1.0.10-beta.5', '1.0.10-beta.4'), greaterThan(0));
      expect(UpdateInfo.compareVersions('1.0.10-beta.4', '1.0.10-beta.5'), lessThan(0));
      expect(UpdateInfo.compareVersions('1.0.10', '1.0.10-beta.4'), greaterThan(0));
    });

    test('the 1.1.0 beta build identifies itself as 1.1.0-beta.1', () {
      expect(AppConfig.preRelease, 'beta.1');
      expect(AppConfig.installedVersion, '1.1.0-beta.1');
      expect(AppConfig.version, '1.1.0');
    });

    test('the stable 1.0.9 release is offered to every 1.0.9 beta user', () {
      expect(UpdateInfo.compareVersions('1.0.9', '1.0.9-beta.8'), greaterThan(0));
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

  group('update popup shows the full change list', () {
    test('every release note line reaches the popup (no 10-item cap)', () {
      final String notes = List<String>.generate(
        19,
        (int i) => '• change item ${i + 1}',
      ).join('\n');
      final UpdateInfo info = UpdateInfo(
        version: '1.0.10',
        url: 'https://example.invalid/app.apk',
        notes: notes,
      );
      expect(info.changelogItems, hasLength(19));
      expect(info.changelogItems.last, 'change item 19');
    });

    test('popup lists all items and keeps the button in the app font', () {
      final String src = File('lib/ui/pages/connect_page.dart').readAsStringSync();
      expect(src, isNot(contains('changelog.take(3)')));
      expect(src, contains('for (final String item in changelog)'));
      expect(src, contains('fontFamily: AppTheme.fontFamily'));
    });
  });
}
