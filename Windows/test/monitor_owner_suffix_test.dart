import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/vpn/clash_api.dart';

void main() {
  group('owner suffix added by the core is not part of the process name', () {
    test('package with owner label is parsed as the package, so it can be labelled', () {
      final samples = ClashApi.parseConnections(<String, dynamic>{
        'connections': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'app-owner-suffix',
            'download': 4096,
            'metadata': <String, dynamic>{
              'host': 'api.example.org',
              'destinationPort': '443',
              'processPath': 'com.example.reader (com.example.reader)',
            },
          },
        ],
      });
      expect(samples, hasLength(1));
      expect(samples.single.process, 'com.example.reader');
    });

    test('uid suffix is removed and the Android label resolves', () {
      expect(
        ClashApi.exactProcessLabel(
          'com.example.reader (10284)',
          resolvedLabels: <String, String>{'com.example.reader': 'Example Reader'},
        ),
        'Example Reader',
      );
    });

    test('Windows paths keep their own name and parentheses inside the path', () {
      expect(
        ClashApi.exactProcessLabel(
          r'C:\Program Files (x86)\Google\Chrome\chrome.exe (Ali)',
        ),
        'Google Chrome',
      );
    });
  });
}
