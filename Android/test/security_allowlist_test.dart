import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/state/security_allowlist.dart';

SecurityThreat _threat({String path = '', String target = ''}) => SecurityThreat(
      key: 'k-$path$target',
      name: 'sample',
      category: 'malware',
      severity: 'critical',
      detail: '',
      path: path,
      target: target,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('security allowlist matching', () {
    test('a folder covers its contents but not a sibling with the same prefix', () async {
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      expect(await list.add('/storage/emulated/0/Download/Safe'), isTrue);

      expect(list.allowsPath('/storage/emulated/0/Download/Safe'), isTrue);
      expect(
        list.allowsPath('/storage/emulated/0/Download/Safe/tool/setup.apk'),
        isTrue,
      );
      expect(list.allowsPath('/storage/emulated/0/Download/Safe2/x.apk'), isFalse);
      expect(list.allowsPath('/storage/emulated/0/Download'), isFalse);
    });

    test('a single selected file is allowed and its neighbours are not', () async {
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      await list.add('/storage/emulated/0/Download/a.apk');

      expect(list.allowsPath('/storage/emulated/0/Download/a.apk'), isTrue);
      expect(list.allowsPath('/storage/emulated/0/Download/b.apk'), isFalse);
    });

    test('several files can be allowed one by one', () async {
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      await list.add('/storage/emulated/0/Download/a.apk');
      await list.add('/storage/emulated/0/Download/c.apk');

      expect(list.paths, hasLength(2));
      expect(list.allowsPath('/storage/emulated/0/Download/c.apk'), isTrue);
    });

    test('adding a child of an allowed folder changes nothing, adding a parent absorbs children', () async {
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      await list.add('/storage/emulated/0/Download/Safe/child');
      expect(await list.add('/storage/emulated/0/Download/Safe'), isTrue);
      expect(list.paths, <String>['/storage/emulated/0/Download/Safe']);

      expect(await list.add('/storage/emulated/0/Download/Safe/deep'), isFalse);
      expect(list.paths, hasLength(1));
    });

    test('trailing separators and backslashes are normalised', () async {
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: true);
      await list.add(r'C:\Users\Ali\Tools\');

      expect(list.allowsPath(r'c:\users\ali\tools\x.exe'), isTrue);
      expect(list.allowsPath('C:/Users/Ali/Tools/sub/y.exe'), isTrue);
      expect(list.allowsPath(r'C:\Users\Ali\Tools2\z.exe'), isFalse);
    });

    test('Android paths keep case-sensitive matching', () {
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      expect(list.allowsPath('/storage/emulated/0/Download/a.apk'), isFalse);
      expect(list.allowsPath(''), isFalse);
    });

    test('a threat is exempt when its file path or target is allowed', () async {
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      await list.add('/storage/emulated/0/Download/Safe');

      expect(
        list.allows(_threat(path: '/storage/emulated/0/Download/Safe/x.apk')),
        isTrue,
      );
      expect(
        list.allows(_threat(target: '/storage/emulated/0/Download/Safe/y.apk')),
        isTrue,
      );
      expect(
        list.allows(_threat(path: '/storage/emulated/0/Download/evil.apk')),
        isFalse,
      );
      expect(list.allows(_threat(target: 'https://evil.example/x')), isFalse);
    });
  });

  group('security allowlist persistence', () {
    test('entries survive a restart and can be removed', () async {
      final SecurityAllowlist first = SecurityAllowlist(caseInsensitive: false);
      await first.add('/storage/emulated/0/Download/Safe');
      await first.add('/storage/emulated/0/Download/a.apk');

      final SecurityAllowlist second = SecurityAllowlist(caseInsensitive: false);
      await second.ready;
      expect(second.paths, containsAll(<String>[
        '/storage/emulated/0/Download/Safe',
        '/storage/emulated/0/Download/a.apk',
      ]));

      await second.remove('/storage/emulated/0/Download/a.apk');
      final SecurityAllowlist third = SecurityAllowlist(caseInsensitive: false);
      await third.ready;
      expect(third.paths, <String>['/storage/emulated/0/Download/Safe']);
    });

    test('a broken preference store leaves an empty list instead of crashing', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        SecurityAllowlist.prefsKey: 'not-a-list',
      });
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      await list.ready;
      expect(list.isEmpty, isTrue);
    });
  });

  group('wiring into the scanner', () {
    test('scan results drop allowed threats before any removal happens', () {
      final String source = File('lib/state/security_controller.dart')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      final int evaluate = source.indexOf('_evaluateScanResult(\n');
      expect(evaluate, greaterThan(0));
      final String body = source.substring(evaluate);
      final int filter = body.indexOf('_allowlist.allows(t)');
      final int removal = body.indexOf('remediateSecurityThreat');
      expect(filter, greaterThan(0));
      expect(body.indexOf('await _allowlist.ready;'), lessThan(filter));
      expect(removal, greaterThan(filter));
    });

    test('the shield dialog offers file and folder pickers', () {
      final String dialog =
          File('lib/ui/widgets/security_shield_dialog.dart')
              .readAsStringSync()
              .replaceAll('\r\n', '\n');
      expect(dialog, contains('FilePicker.pickFiles('));
      expect(dialog, contains('picked.map((PlatformFile file) => file.path)'));
      expect(dialog, contains('FilePicker.getDirectoryPath('));
      expect(dialog, contains("'security-allow-file-button'"));
      expect(dialog, contains("'security-allow-folder-button'"));
      expect(dialog, contains("'security-allowlist-button'"));
      expect(dialog, contains('_showAllowlist('));
    });
  });
}
