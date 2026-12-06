import 'dart:async';
import 'dart:io';

import '../core/app_config.dart';
import '../state/auth_controller.dart';

/// گزارش خودکار خطاهای پیش بینی نشده برای ربات مدیریت، بدون نیاز به کلیک کاربر.
///
/// فقط نوع خطا، نسخه برنامه، پلتفرم و شناسه حساب و دستگاه ارسال می شود.
/// پیام متنی خطا، مشخصات سخت افزاری، IP، وضعیت تونل، شماره تلفن و گزارش های اخیر
/// در گزارش خودکار فرستاده نمی شوند؛ برای ارسال کامل، کاربر باید از «ارسال به پشتیبانی» استفاده کند.
/// هر نوع خطا حداکثر هر ۱۰ دقیقه یک بار ارسال می شود و خطاهای خیلی زود صف می شوند.
class SupportAutoReporter {
  SupportAutoReporter._();

  static const Duration minGapPerKind = Duration(minutes: 10);
  static const int maxQueued = 3;

  static AuthController? _auth;
  static final Map<String, DateTime> _lastSent = <String, DateTime>{};
  static final List<String> _queued = <String>[];

  /// پس از ساخته شدن کنترلرها صدا زده می شود تا خطاهای صف شده هم ارسال شوند.
  static void attach({required AuthController auth}) {
    _auth = auth;
    final List<String> pending = List<String>.of(_queued);
    _queued.clear();
    for (final String reason in pending) {
      unawaited(_send(reason));
    }
  }

  static void reportUnexpected(Object error, {required String source}) {
    final String reason = '$source: ${error.runtimeType}';
    if (_auth == null) {
      if (_queued.length < maxQueued) _queued.add(reason);
      return;
    }
    final String key = '$source|${error.runtimeType}';
    final DateTime now = DateTime.now();
    final DateTime? last = _lastSent[key];
    if (last != null && now.difference(last) < minGapPerKind) return;
    if (_lastSent.length > 64) _lastSent.clear();
    _lastSent[key] = now;
    unawaited(_send(reason));
  }

  static Future<void> _send(String reason) async {
    final AuthController? auth = _auth;
    if (auth == null || auth.deviceId.isEmpty) return;
    try {
      await auth.gateway.sendSupportReport(
        token: auth.session?.token ?? '',
        deviceId: auth.deviceId,
        note: 'گزارش خودکار خطا ($reason)',
        platform: Platform.isAndroid ? 'Android' : 'Windows',
        appVersion: AppConfig.version,
        device: const <String, dynamic>{},
        vpnState: const <String, dynamic>{},
        errors: const <Map<String, dynamic>>[],
        recentLogs: '',
      );
    } catch (_) {
      // بهترین تلاش است؛ شکست گزارش نباید خطای تازه ای بسازد.
    }
  }
}
