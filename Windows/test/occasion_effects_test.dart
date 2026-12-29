import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/platform/services.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await OccasionService.instance.load();
  });

  test('each occasion uses the effect that matches its tradition', () {
    final Map<String, OccasionEffect> expected = <String, OccasionEffect>{
      'yalda': OccasionEffect.pomegranate,
      'christmas': OccasionEffect.snow,
      'chaharshanbe_suri': OccasionEffect.sparks,
      'nowruz': OccasionEffect.fish,
      'sizdah_bedar': OccasionEffect.trees,
      'mehregan': OccasionEffect.leaves,
      'ramadan': OccasionEffect.crescent,
    };
    final Map<String, OccasionEffect> actual = <String, OccasionEffect>{
      for (final Occasion item in OccasionService.instance.items)
        item.id: item.effect,
    };
    expect(actual, expected);
  });

  test('unknown effect names fall back to rain', () {
    expect(OccasionEffect.fromName('unknown'), OccasionEffect.rain);
    expect(OccasionEffect.fromName('petals'), OccasionEffect.petals);
    expect(OccasionEffect.fromName('trees'), OccasionEffect.trees);
    expect(OccasionEffect.fromName('crescent'), OccasionEffect.crescent);
    expect(OccasionEffect.fromName('pomegranate'), OccasionEffect.pomegranate);
  });
  test('ramadan recurs on 1 Ramadan of every Islamic year', () {
    final Occasion ramadan = OccasionService.instance.items
        .firstWhere((Occasion item) => item.id == 'ramadan');
    expect(ramadan.occursOn(DateTime(2027, 2, 8)), isTrue);
    expect(ramadan.occursOn(DateTime(2027, 2, 7)), isFalse);
    expect(ramadan.occursOn(DateTime(2027, 2, 9)), isFalse);
    expect(ramadan.occursOn(DateTime(2028, 1, 28)), isTrue);
    expect(ramadan.occursOn(DateTime(2029, 1, 16)), isTrue);
  });

  test('each occasion has its own colour family (distinct primary hues)', () {
    final List<dynamic> items = (jsonDecode(
      File('assets/data/occasions.json').readAsStringSync(),
    ) as Map<String, dynamic>)['items'] as List<dynamic>;
    final Map<String, double> hues = <String, double>{};
    for (final dynamic raw in items) {
      final Map<String, dynamic> item = raw as Map<String, dynamic>;
      final String hex = (item['tint'] as String).replaceFirst('#', '');
      final Color color = Color(int.parse('FF$hex', radix: 16));
      hues[item['id'] as String] = HSVColor.fromColor(color).hue;
    }
    expect(hues.length, 7);
    final List<String> ids = hues.keys.toList();
    for (int i = 0; i < ids.length; i++) {
      for (int j = i + 1; j < ids.length; j++) {
        final double raw = (hues[ids[i]]! - hues[ids[j]]!).abs();
        final double distance = raw > 180 ? 360 - raw : raw;
        expect(distance, greaterThanOrEqualTo(25),
            reason: '${ids[i]} and ${ids[j]} look alike');
      }
    }
  });
}
