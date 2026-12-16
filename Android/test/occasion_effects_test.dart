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
      'nowruz': OccasionEffect.petals,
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
}
