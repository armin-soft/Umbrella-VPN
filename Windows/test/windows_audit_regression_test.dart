import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/platform/native.dart';
import 'package:umbrella_vpn/platform/services.dart';
import 'package:umbrella_vpn/state/auth_controller.dart';
import 'package:umbrella_vpn/vpn/umbrella_core.dart';

void main() {
  group('ممیزی ویندوز', () {
    test('درگاه فقط https می پذیرد', () {
      expect(AuthController.isValidGatewayBase('https://example.ir/api'), isTrue);
      expect(AuthController.isValidGatewayBase('http://example.ir/api'), isFalse);
      expect(AuthController.isValidGatewayBase('ftp://example.ir'), isFalse);
      expect(
        AuthController.isValidGatewayBase('https://user:pass@example.ir'),
        isFalse,
      );
      expect(AuthController.isValidGatewayBase(''), isFalse);
    });

    test('اعتبارسنجی ورودی پل بومی', () {
      expect(NativeBridge.isSafePingHost('example.com'), isTrue);
      expect(NativeBridge.isSafePingHost('-t'), isFalse);
      expect(NativeBridge.isSafePingHost('a b'), isFalse);
      expect(NativeBridge.isSafeImageName('UmbrellaCli.exe'), isTrue);
      expect(NativeBridge.isSafeImageName('sing-box'), isTrue);
      expect(NativeBridge.isSafeImageName('*.exe'), isFalse);
      expect(NativeBridge.isSafeImageName(r'C:\Windows\explorer.exe'), isFalse);
      expect(NativeBridge.isValidSha1Hex('a' * 40), isTrue);
      expect(NativeBridge.isValidSha1Hex('-addstore${'a' * 31}'), isFalse);
      expect(NativeBridge.isLoopbackProxyServer('127.0.0.1:12334'), isTrue);
      expect(NativeBridge.isLoopbackProxyServer('http=LocalHost:8080'), isTrue);
      expect(NativeBridge.isLoopbackProxyServer('proxy.corp.local:8080'), isFalse);
    });

    test('هش فایل دیگر برای نصب کننده استفاده نمی شود', () {
      final String apkHash = 'a' * 64;
      final String exeHash = 'b' * 64;
      final String sums =
          '$apkHash  UmbrellaVPN-1.2.3-universal.apk\n'
          '$exeHash  UmbrellaVPN-Setup-1.2.3-x64.exe\n';
      expect(
        UpdateService.parseSha256Sums(
          sums,
          assetName: 'UmbrellaVPN-Setup-1.2.3-x64.exe',
        ),
        exeHash,
      );
      expect(
        UpdateService.parseSha256Sums(
          '$apkHash  UmbrellaVPN-1.2.3-universal.apk\n',
          assetName: 'UmbrellaVPN-Setup-1.2.3-x64.exe',
        ),
        '',
      );
      expect(UpdateService.parseSha256Sums('$exeHash\n'), exeHash);
    });

    test('نصب کننده ویندوز از میان دارایی ها درست انتخاب می شود', () {
      final UpdateInfo? info = UpdateService.parseGithubRelease(
        <String, dynamic>{
          'tag_name': '1.2.3',
          'prerelease': false,
          'body': '',
          'assets': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'VC_redist.x64.exe',
              'browser_download_url': 'https://example.ir/vc.exe',
              'size': 10,
            },
            <String, dynamic>{
              'name': 'UmbrellaVPN-Setup-1.2.3-arm64.exe',
              'browser_download_url': 'https://example.ir/arm.exe',
              'size': 10,
            },
            <String, dynamic>{
              'name': 'UmbrellaVPN-Setup-1.2.3-x64.exe',
              'browser_download_url': 'https://example.ir/setup.exe',
              'size': 10,
              'digest': 'sha256:${'c' * 64}',
            },
          ],
        },
        includePreReleases: false,
      );
      expect(info, isNotNull);
      expect(info!.assetName, 'UmbrellaVPN-Setup-1.2.3-x64.exe');
      expect(info.sha256, 'c' * 64);
    });

    test('بدون مجموعه قوانین راه دور، دور زدن ایران هم راه دور نمی شود', () {
      final Map<String, dynamic> settings = UmbrellaCore.settingsJson(
        tun: true,
        systemProxy: false,
        port: 12334,
        contentFilter: const FilterSettings(enabled: true, bypassIran: true),
        includeFilterRuleSets: false,
      );
      final String encoded = jsonEncode(settings);
      expect(encoded.contains('umbrella-bypass-iran'), isTrue);
      expect(encoded.contains('raw.githubusercontent.com'), isFalse);
    });
  });
}
