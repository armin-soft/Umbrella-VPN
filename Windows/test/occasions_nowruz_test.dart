import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/platform/services.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Nowruz occasion uses Farvardin 1 through 13', () async {
    final Map<String, dynamic> data = jsonDecode(
      await rootBundle.loadString('assets/data/occasions.json'),
    ) as Map<String, dynamic>;
    final List<dynamic> items = data['items'] as List<dynamic>;
    final Map<String, dynamic> nowruz = items
        .cast<Map<String, dynamic>>()
        .singleWhere((Map<String, dynamic> item) => item['id'] == 'nowruz');

    expect(nowruz['start'], '01-01');
    expect(nowruz['end'], '01-13');
  });

  test('Gregorian-dated Iranian occasions specify calendar=gregorian and match real seasons',
      () async {
    final OccasionService service = OccasionService.instance;
    await service.load();

    // Yalda: Dec 15-22 Gregorian (~Azar 24 - Dey 1), never Esfand 15-22 (March).
    expect(service.activeAt(DateTime(2026, 12, 21))?.id, 'yalda');
    expect(service.activeAt(DateTime(2026, 3, 6))?.id, isNot('yalda'));

    // Chaharshanbe Suri: Mar 11-20 Gregorian (~late Esfand), never Khordad (June).
    expect(service.activeAt(DateTime(2026, 3, 17))?.id, 'chaharshanbe');
    expect(service.activeAt(DateTime(2026, 6, 5))?.id, isNot('chaharshanbe'));

    // Sizdah Bedar: never Tir 1 (June 22).
    expect(service.activeAt(DateTime(2026, 6, 22))?.id, isNot('sizdah'));

    // Mehregan: Oct 8-16 Gregorian (~Mehr), never Dey (late December).
    expect(service.activeAt(DateTime(2026, 10, 10))?.id, 'mehregan');
    expect(service.activeAt(DateTime(2026, 12, 30))?.id, isNot('mehregan'));
  });
}
