import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/platform/services.dart';

String? _occasionOn(DateTime day) =>
    OccasionService.instance.activeAt(day)?.id;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await OccasionService.instance.load();
  });

  test('every occasion has a day count and no fixed start or end dates', () async {
    final Map<String, dynamic> data = jsonDecode(
      await rootBundle.loadString('assets/data/occasions.json'),
    ) as Map<String, dynamic>;
    final List<Map<String, dynamic>> items = (data['items'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    expect(items, isNotEmpty);
    for (final Map<String, dynamic> item in items) {
      expect(item['days'], isA<int>(), reason: '${item['id']}');
      expect(item['days'] as int, greaterThanOrEqualTo(1), reason: '${item['id']}');
      expect(item.containsKey('start'), isFalse, reason: '${item['id']}');
      expect(item.containsKey('end'), isFalse, reason: '${item['id']}');
      expect(item.containsKey('hijri'), isFalse, reason: '${item['id']}');
    }
  });

  test('Yalda lasts the night of 30 Azar 1405 into 1 Dey (21-22 December 2026)', () {
    expect(_occasionOn(DateTime(2026, 12, 20)), isNot('yalda'));
    expect(_occasionOn(DateTime(2026, 12, 21, 19)), 'yalda');
    expect(_occasionOn(DateTime(2026, 12, 22, 8)), 'yalda');
    expect(_occasionOn(DateTime(2026, 12, 23)), isNot('yalda'));
  });

  test('Christmas runs the Twelve Days, 25 December to 5 January', () {
    expect(_occasionOn(DateTime(2026, 12, 24)), isNot('christmas'));
    expect(_occasionOn(DateTime(2026, 12, 25)), 'christmas');
    expect(_occasionOn(DateTime(2026, 12, 31)), 'christmas');
    expect(_occasionOn(DateTime(2027, 1, 5)), 'christmas');
    expect(_occasionOn(DateTime(2027, 1, 6)), isNot('christmas'));
  });

  test('Nowruz runs 1 to 12 Farvardin 1405 (21 March to 1 April 2026)', () {
    expect(_occasionOn(DateTime(2026, 3, 20)), isNot('nowruz'));
    expect(_occasionOn(DateTime(2026, 3, 21)), 'nowruz');
    expect(_occasionOn(DateTime(2026, 3, 31)), 'nowruz');
    expect(_occasionOn(DateTime(2026, 4, 1)), 'nowruz');
    expect(_occasionOn(DateTime(2026, 4, 2)), isNot('nowruz'));
  });

  test('Sizdah Bedar is only 13 Farvardin 1405 (2 April 2026)', () {
    expect(_occasionOn(DateTime(2026, 4, 2)), 'sizdah_bedar');
    expect(_occasionOn(DateTime(2026, 4, 3)), isNot('sizdah_bedar'));
  });

  test('Chaharshanbe Suri is the Tuesday night before the last Wednesday of Esfand 1405', () {
    expect(_occasionOn(DateTime(2027, 3, 15)), isNot('chaharshanbe_suri'));
    expect(_occasionOn(DateTime(2027, 3, 16)), 'chaharshanbe_suri');
    expect(_occasionOn(DateTime(2027, 3, 17)), isNot('chaharshanbe_suri'));
  });

  test('Mehregan runs six days from 10 Mehr 1405 (2 to 7 October 2026)', () {
    expect(_occasionOn(DateTime(2026, 10, 1)), isNot('mehregan'));
    expect(_occasionOn(DateTime(2026, 10, 2)), 'mehregan');
    expect(_occasionOn(DateTime(2026, 10, 7)), 'mehregan');
    expect(_occasionOn(DateTime(2026, 10, 8)), isNot('mehregan'));
  });

  test('Nowruz runs to 12 Farvardin; 13 Farvardin belongs to Sizdah Bedar', () {
    expect(_occasionOn(DateTime(2027, 3, 21)), 'nowruz');
    expect(_occasionOn(DateTime(2027, 4, 1)), 'nowruz');
    expect(_occasionOn(DateTime(2027, 4, 2)), 'sizdah_bedar');
    expect(_occasionOn(DateTime(2027, 4, 3)), isNot('nowruz'));
    expect(_occasionOn(DateTime(2027, 4, 3)), isNot('sizdah_bedar'));
  });

  test('Christmas theme runs from 25 December to 5 January', () {
    expect(_occasionOn(DateTime(2026, 12, 24)), isNot('christmas'));
    expect(_occasionOn(DateTime(2026, 12, 25)), 'christmas');
    expect(_occasionOn(DateTime(2027, 1, 1)), 'christmas');
    expect(_occasionOn(DateTime(2027, 1, 5)), 'christmas');
    expect(_occasionOn(DateTime(2027, 1, 6)), isNot('christmas'));
  });

  test('the same occasions land on the next Persian year correctly', () {
    expect(_occasionOn(DateTime(2027, 12, 21)), 'yalda');
    expect(_occasionOn(DateTime(2027, 3, 21)), 'nowruz');
    expect(_occasionOn(DateTime(2027, 4, 2)), 'sizdah_bedar');
  });

  test('a notice is due once per occasion per exact day', () {
    final OccasionService service = OccasionService.instance;
    final DateTime morning = DateTime(2026, 12, 21, 9);
    final Occasion? first = service.dueNotice(morning, <String>{});
    expect(first?.id, 'yalda');
    expect(
      service.dueNotice(
        DateTime(2026, 12, 21, 20),
        <String>{OccasionService.noticeKey(first!, morning)},
      ),
      isNull,
    );
  });

  test('a multi-day occasion is announced only on its start day', () {
    final OccasionService service = OccasionService.instance;
    expect(service.dueNotice(DateTime(2026, 3, 21, 9), <String>{})?.id, 'nowruz');
    expect(service.dueNotice(DateTime(2026, 3, 25, 9), <String>{}), isNull);
    expect(service.dueNotice(DateTime(2026, 12, 22, 9), <String>{}), isNull);
  });

  test('Ramadan starts on 8 February 2027 and lasts 30 days (1 Ramadan 1448, may shift by sighting)', () {
    expect(_occasionOn(DateTime(2027, 2, 7)), isNot('ramadan'));
    expect(_occasionOn(DateTime(2027, 2, 8, 9)), 'ramadan');
    expect(_occasionOn(DateTime(2027, 3, 9)), 'ramadan');
    expect(_occasionOn(DateTime(2027, 3, 10)), isNot('ramadan'));
  });

  test('connect page headline shows the occasion name on its days', () {
    final String page = File('lib/ui/pages/connect_page.dart').readAsStringSync();
    expect(page.contains("'به سرور آمبرلا متصل شد'"), isTrue);
    final String shell = File('lib/ui/widgets/shell_widgets.dart').readAsStringSync();
    expect(shell.contains('connectedTitleBar('), isTrue);
    expect(shell.contains("'متصل'"), isTrue);
    final String services = File('lib/platform/services.dart').readAsStringSync();
    expect(services.contains("'متصل (\${occasion.title})'"), isTrue);
  });
}
