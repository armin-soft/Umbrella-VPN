import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/platform/services.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await OccasionService.instance.load();
  });

  tearDown(() {
    OccasionService.instance.applyRemoteControl(<String, dynamic>{});
  });

  final DateTime yaldaDay = DateTime(2026, 12, 21, 12);
  final DateTime plainDay = DateTime(2026, 7, 10, 12);

  test('without server control the exact-day rule applies', () {
    expect(OccasionService.instance.activeAt(yaldaDay)?.id, 'yalda');
    expect(OccasionService.instance.activeAt(plainDay), isNull);
  });

  test('server switch off hides occasions even on their exact day', () {
    OccasionService.instance.applyRemoteControl(<String, dynamic>{'enabled': false, 'key': 'auto'});
    expect(OccasionService.instance.activeAt(yaldaDay), isNull);
  });

  test('a picked occasion is shown on any day', () {
    OccasionService.instance.applyRemoteControl(<String, dynamic>{'enabled': true, 'key': 'mehregan'});
    expect(OccasionService.instance.activeAt(plainDay)?.id, 'mehregan');
  });

  test('auto key keeps the exact-day rule', () {
    OccasionService.instance.applyRemoteControl(<String, dynamic>{'enabled': true, 'key': 'auto'});
    expect(OccasionService.instance.activeAt(yaldaDay)?.id, 'yalda');
    expect(OccasionService.instance.activeAt(plainDay), isNull);
  });
}
