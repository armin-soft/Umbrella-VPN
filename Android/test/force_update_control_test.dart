import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:umbrella_vpn/platform/services.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('forced update blocks only when enabled and the installed version is older', () {
    final ForceUpdateControl control = ForceUpdateControl.instance;
    control.apply(<String, dynamic>{'enabled': true, 'min_version': '99.0.0'});
    expect(control.requiresUpdate, isTrue);

    control.apply(<String, dynamic>{'enabled': true, 'min_version': '0.0.1'});
    expect(control.requiresUpdate, isFalse);

    control.apply(<String, dynamic>{'enabled': false, 'min_version': '99.0.0'});
    expect(control.requiresUpdate, isFalse);
  });

  test('a response without the block keeps the previous rule', () {
    final ForceUpdateControl control = ForceUpdateControl.instance;
    control.apply(<String, dynamic>{'enabled': true, 'min_version': '99.0.0'});
    control.apply(<String, dynamic>{});
    expect(control.enabled, isTrue);
    expect(control.minVersion, '99.0.0');
    expect(control.requiresUpdate, isTrue);
  });
}
