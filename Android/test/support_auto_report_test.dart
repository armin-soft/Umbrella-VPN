import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('خطای پیش بینی نشده بدون کلیک کاربر برای ربات مدیریت ارسال می شود', () {
    final String reporter =
        File('lib/platform/support_auto_reporter.dart').readAsStringSync();
    final String crashStore =
        File('lib/platform/app_crash_store.dart').readAsStringSync();
    final String mainSource = File('lib/main.dart').readAsStringSync();

    expect(reporter, contains('auth.gateway.sendSupportReport('));
    expect(reporter, contains('minGapPerKind'));
    expect(reporter, contains('maxQueued'));
    expect(
      crashStore,
      contains('SupportAutoReporter.reportUnexpected(error, source: source);'),
    );
    expect(mainSource, contains('SupportAutoReporter.attach(auth: auth);'));
  });

  test('گزارش خودکار فقط نوع خطا و نسخه را می فرستد، نه اطلاعات دستگاه یا گزارش ها', () {
    final String reporter =
        File('lib/platform/support_auto_reporter.dart').readAsStringSync();

    expect(reporter, isNot(contains('buildSupportPayload')));
    expect(reporter, isNot(contains('LogsPage')));
    expect(reporter, isNot(contains('_short(')));
    expect(reporter, contains(r'${error.runtimeType}'));
    expect(reporter, contains('device: const <String, dynamic>{},'));
    expect(reporter, contains('vpnState: const <String, dynamic>{},'));
    expect(reporter, contains("recentLogs: '',"));
  });
}
