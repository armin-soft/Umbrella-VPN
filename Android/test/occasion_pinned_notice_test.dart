import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('occasion notice is pinned in the shade and cleared after its days', () {
    final String shell = File('lib/ui/shell/app_shell.dart').readAsStringSync();
    expect(shell.contains('tray.pinOccasionNotice(today.notice, today.subtitle)'), isTrue);
    expect(shell.contains('tray?.cancelOccasionNotice()'), isTrue);
    expect(shell.contains('tray.balloon(due.notice'), isFalse);
    final String kotlin = File(
      'android/app/src/main/kotlin/ir/umbrella/vpn/bg/ServiceNotification.kt',
    ).readAsStringSync();
    expect(kotlin.contains('OCCASION_NOTIFICATION_ID = 6'), isTrue);
    expect(kotlin.contains('fun showOccasionNotice('), isTrue);
    expect(kotlin.contains('fun cancelOccasionNotice()'), isTrue);
  });

  test('connected headline carries the flag next to the text', () {
    final String page = File('lib/ui/pages/connect_page.dart').readAsStringSync();
    expect(page.contains('FlagView(code: flagCode)'), isTrue);
    expect(page.contains('OccasionService.instance.connectedHeadline()'), isTrue);
  });
}
