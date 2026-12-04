import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/vpn/clash_api.dart';

void main() {
  group('exact application labels for activity monitoring', () {
    test('uses only the OS label or a known name, never a guess', () {
      expect(
        ClashApi.exactProcessLabel(
          'com.example.reader',
          resolvedLabels: <String, String>{'com.example.reader': 'Example Reader'},
        ),
        'Example Reader',
      );
      expect(ClashApi.exactProcessLabel('com.example.reader'), '');
      expect(
        ClashApi.exactProcessLabel(
          'com.example.reader',
          resolvedLabels: <String, String>{'com.example.reader': 'com.example.reader'},
        ),
        '',
      );
      expect(ClashApi.exactProcessLabel('chrome.exe'), 'Google Chrome');
    });

    test('WebView helpers and VPN core processes are not recorded', () {
      expect(
        ClashApi.exactProcessLabel(
          'msedgewebview2.exe',
          resolvedLabels: <String, String>{'msedgewebview2.exe': 'Microsoft Edge WebView2'},
        ),
        '',
      );
      expect(
        ClashApi.exactProcessLabel(
          'ir.umbrella.vpn',
          resolvedLabels: <String, String>{
            'ir.umbrella.vpn': ClashApi.ignoredProcessSentinel,
          },
        ),
        '',
      );
    });
  });
}
