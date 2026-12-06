import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('خطای پیش بینی نشده بدون کلیک کاربر برای ربات مدیریت ارسال می شود', () {
    final String reporter =
        File('lib/platform/support_auto_reporter.dart').readAsStringSync();
    final String crashStore =
        File('lib/platform/app_crash_store.dart').readAsStringSync();
    final String mainSource = File('lib/main.dart').readAsStringSync();

    // ارسال از همان مسیر «ارسال به پشتیبانی» و با محدودیت تکرار.
    expect(reporter, contains('auth.gateway.sendSupportReport('));
    expect(reporter, contains('LogsPage.buildSupportPayload('));
    expect(reporter, contains('minGapPerKind'));
    expect(reporter, contains('maxQueued'));

    // هر خطای ثبت شده، از جمله خطاهای خیلی زود، به گزارش خودکار می رسد.
    expect(
      crashStore,
      contains('SupportAutoReporter.reportUnexpected(error, source: source);'),
    );
    expect(
      mainSource,
      contains('SupportAutoReporter.attach(auth: auth, vpn: vpn, native: native);'),
    );
  });
}
