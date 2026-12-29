import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/state/security_allowlist.dart';

SecurityThreat _threat({String path = '', String target = '', String sha256 = ''}) =>
    SecurityThreat(
      key: 'k-$path$target',
      name: 'sample',
      category: 'malware',
      severity: 'critical',
      detail: '',
      path: path,
      target: target,
      sha256: sha256,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    dir = await Directory.systemTemp.createTemp('allowlist-test-');
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<File> makeFile(String rel, String content) async {
    final File f = File('${dir.path}/$rel');
    await f.parent.create(recursive: true);
    await f.writeAsString(content);
    return f;
  }

  group('security allowlist matching (SHA-256 bound)', () {
    test('a folder allowlists its current files by hash, not future files', () async {
      final File a = await makeFile('Safe/tool/setup.apk', 'setup-v1');
      final File sibling = await makeFile('Safe2/x.apk', 'x');
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      expect(await list.add('${dir.path}/Safe'), isTrue);

      expect(list.allowsPath(a.path), isTrue);
      expect(list.allowsPath(sibling.path), isFalse);
      expect(list.allowsPath('${dir.path}/Safe'), isFalse);
      final File dropped = await makeFile('Safe/dropped.apk', 'evil');
      expect(list.allowsPath(dropped.path), isFalse);
      await a.writeAsString('setup-v2-replaced');
      expect(list.allowsPath(a.path), isFalse);
    });

    test('a single selected file is allowed and its neighbours are not', () async {
      final File a = await makeFile('a.apk', 'a');
      final File b = await makeFile('b.apk', 'b');
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      expect(await list.add(a.path), isTrue);
      expect(list.allowsPath(a.path), isTrue);
      expect(list.allowsPath(b.path), isFalse);
    });

    test('missing paths cannot be allowlisted (no path-only trust)', () async {
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      expect(await list.add('${dir.path}/nope.apk'), isFalse);
      expect(list.isEmpty, isTrue);
    });

    test('several files can be allowed one by one', () async {
      final File a = await makeFile('a.apk', 'a');
      final File c = await makeFile('c.apk', 'c');
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      await list.add(a.path);
      await list.add(c.path);
      expect(list.paths, hasLength(2));
      expect(list.allowsPath(c.path), isTrue);
    });

    test('threat exemption requires the bound hash', () async {
      final File a = await makeFile('Safe/x.apk', 'x-v1');
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      await list.add(a.path);
      final String bound = list.entries.single.sha256;
      expect(list.allows(_threat(path: a.path, sha256: bound)), isTrue);
      expect(
        list.allows(_threat(path: a.path, sha256: '0' * 64)),
        isFalse,
      );
      expect(list.allows(_threat(target: 'https://evil.example/x')), isFalse);
    });

    test('legacy path-only entries are not trusted', () async {
      final File a = await makeFile('a.apk', 'a');
      SharedPreferences.setMockInitialValues(<String, Object>{
        SecurityAllowlist.legacyPrefsKey: <String>[a.path],
      });
      final SecurityAllowlist list = SecurityAllowlist(caseInsensitive: false);
      await list.ready;
      expect(list.isEmpty, isTrue);
      expect(list.allowsPath(a.path), isFalse);
    });
  });

  group('security allowlist persistence', () {
    test('entries survive a restart and can be removed', () async {
      final File a = await makeFile('a.apk', 'a');
      final File b = await makeFile('Safe/b.apk', 'b');
      final SecurityAllowlist first = SecurityAllowlist(caseInsensitive: false);
      await first.add(a.path);
      await first.add(b.path);

      final SecurityAllowlist second = SecurityAllowlist(caseInsensitive: false);
      await second.ready;
      expect(second.paths, containsAll(<String>[a.path, b.path]));
      expect(second.allowsPath(a.path), isTrue);

      await second.remove(a.path);
      final SecurityAllowlist third = SecurityAllowlist(caseInsensitive: false);
      await third.ready;
      expect(third.paths, <String>[b.path]);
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
