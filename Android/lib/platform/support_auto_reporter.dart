import 'dart:async';
import 'dart:io';

import '../core/app_config.dart';
import '../models/models.dart';
import '../state/auth_controller.dart';
import '../ui/pages/logs_page.dart';
import '../vpn/vpn_controller.dart';
import 'native.dart';

/// گزارش خودکار خطاهای پیش بینی نشده برای ربات مدیریت، بدون نیاز به کلیک کاربر.
///
/// همان محتوای «ارسال به پشتیبانی» را می فرستد. هر نوع خطا حداکثر هر ۱۰ دقیقه
/// یک بار ارسال می شود و خطاهای خیلی زود (قبل از آماده شدن برنامه) صف می شوند.
class SupportAutoReporter {
  SupportAutoReporter._();

  static const Duration minGapPerKind = Duration(minutes: 10);
  static const int maxQueued = 3;
  static const int maxReasonLength = 300;

  static AuthController? _auth;
  static VpnController? _vpn;
  static NativeBridge? _native;
  static final Map<String, DateTime> _lastSent = <String, DateTime>{};
  static final List<String> _queued = <String>[];

  /// پس از ساخته شدن کنترلرها صدا زده می شود تا خطاهای صف شده هم ارسال شوند.
  static void attach({
    required AuthController auth,
    required VpnController vpn,
    required NativeBridge native,
  }) {
    _auth = auth;
    _vpn = vpn;
    _native = native;
    final List<String> pending = List<String>.of(_queued);
    _queued.clear();
    for (final String reason in pending) {
      unawaited(_send(reason));
    }
  }

  static void reportUnexpected(Object error, {required String source}) {
    final String reason = '$source: ${_short(error)}';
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

  static String _short(Object error) {
    final String text = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.length > maxReasonLength
        ? text.substring(0, maxReasonLength)
        : text;
  }

  static Future<void> _send(String reason) async {
    final AuthController? auth = _auth;
    final VpnController? vpn = _vpn;
    final NativeBridge? native = _native;
    if (auth == null || vpn == null) return;
    try {
      DeviceProfile profile = auth.device;
      if (native != null) {
        try {
          final DeviceProfile live = await native.deviceInfo();
          if (live.hostname.isNotEmpty || live.os.isNotEmpty) profile = live;
        } catch (_) {}
      }
      final payload = LogsPage.buildSupportPayload(profile: profile, vpn: vpn);
      final String deviceId = auth.deviceId.isNotEmpty
          ? auth.deviceId
          : (profile.machineId.isNotEmpty ? profile.machineId : profile.deviceName);
      await auth.gateway.sendSupportReport(
        token: auth.session?.token ?? '',
        deviceId: deviceId,
        phone: auth.phone,
        note: 'گزارش خودکار خطا ($reason)',
        platform: Platform.isAndroid ? 'Android' : 'Windows',
        appVersion: AppConfig.version,
        device: payload.device,
        vpnState: payload.vpnState,
        errors: payload.errors,
        recentLogs: payload.recentLogs,
      );
    } catch (_) {
      // بهترین تلاش است؛ شکست گزارش نباید خطای تازه ای بسازد.
    }
  }
}
