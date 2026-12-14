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

    expect(service.activeAt(DateTime(2026, 12, 21))?.id, 'yalda');
    expect(service.activeAt(DateTime(2026, 3, 6))?.id, isNot('yalda'));

    expect(service.activeAt(DateTime(2026, 3, 17))?.id, 'chaharshanbe');
    expect(service.activeAt(DateTime(2026, 6, 5))?.id, isNot('chaharshanbe'));

    expect(service.activeAt(DateTime(2026, 6, 22))?.id, isNot('sizdah'));

    expect(service.activeAt(DateTime(2026, 10, 10))?.id, 'mehregan');
    expect(service.activeAt(DateTime(2026, 12, 30))?.id, isNot('mehregan'));
  });
}
