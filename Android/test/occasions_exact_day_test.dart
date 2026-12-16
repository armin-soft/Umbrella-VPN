import 'dart:convert';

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

  test('every occasion is one exact day, not a start and end range', () async {
    final Map<String, dynamic> data = jsonDecode(
      await rootBundle.loadString('assets/data/occasions.json'),
    ) as Map<String, dynamic>;
    final List<Map<String, dynamic>> items = (data['items'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    expect(items, isNotEmpty);
    for (final Map<String, dynamic> item in items) {
      expect(item.containsKey('start'), isFalse, reason: '${item['id']}');
      expect(item.containsKey('end'), isFalse, reason: '${item['id']}');
      expect(item.containsKey('hijri'), isFalse, reason: '${item['id']}');
    }
  });

  test('Yalda is only the night of 30 Azar 1405 (21 December 2026)', () {
    expect(_occasionOn(DateTime(2026, 12, 15)), isNot('yalda'));
    expect(_occasionOn(DateTime(2026, 12, 20)), isNot('yalda'));
    expect(_occasionOn(DateTime(2026, 12, 21, 19)), 'yalda');
    expect(_occasionOn(DateTime(2026, 12, 22)), isNot('yalda'));
  });

  test('Christmas is only 25 December', () {
    expect(_occasionOn(DateTime(2026, 12, 24)), isNot('christmas'));
    expect(_occasionOn(DateTime(2026, 12, 25)), 'christmas');
    expect(_occasionOn(DateTime(2026, 12, 26)), isNot('christmas'));
  });

  test('Nowruz is only 1 Farvardin 1405 (21 March 2026)', () {
    expect(_occasionOn(DateTime(2026, 3, 20)), isNot('nowruz'));
    expect(_occasionOn(DateTime(2026, 3, 21)), 'nowruz');
    expect(_occasionOn(DateTime(2026, 3, 22)), isNot('nowruz'));
  });

  test('Sizdah Bedar is only 13 Farvardin 1405 (2 April 2026)', () {
    expect(_occasionOn(DateTime(2026, 4, 1)), isNot('sizdah_bedar'));
    expect(_occasionOn(DateTime(2026, 4, 2)), 'sizdah_bedar');
    expect(_occasionOn(DateTime(2026, 4, 3)), isNot('sizdah_bedar'));
  });

  test('Chaharshanbe Suri is the Tuesday night before the last Wednesday of Esfand 1405', () {
    expect(_occasionOn(DateTime(2027, 3, 15)), isNot('chaharshanbe_suri'));
    expect(_occasionOn(DateTime(2027, 3, 16)), 'chaharshanbe_suri');
    expect(_occasionOn(DateTime(2027, 3, 17)), isNot('chaharshanbe_suri'));
  });

  test('Mehregan is 10 Mehr 1405 (2 October 2026)', () {
    expect(_occasionOn(DateTime(2026, 10, 1)), isNot('mehregan'));
    expect(_occasionOn(DateTime(2026, 10, 2)), 'mehregan');
    expect(_occasionOn(DateTime(2026, 10, 3)), isNot('mehregan'));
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
    expect(service.dueNotice(DateTime(2026, 12, 22, 9), <String>{}), isNull);
  });

  test('Ramadan starts on 8 February 2027 only (1 Ramadan 1448, may shift by sighting)', () {
    expect(_occasionOn(DateTime(2027, 2, 7)), isNot('ramadan'));
    expect(_occasionOn(DateTime(2027, 2, 8, 9)), 'ramadan');
    expect(_occasionOn(DateTime(2027, 2, 9)), isNot('ramadan'));
  });
}
