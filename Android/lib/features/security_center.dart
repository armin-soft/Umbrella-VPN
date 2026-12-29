library;

import '../core/malicious_link_guard.dart';

enum SecurityEventKind {
  blockedLink,
  bankPhishingWarning,
  dnsHijackSuspected,
  evilTwinSuspected,
  unknownWifi,
  killSwitchEngaged,
  ispFilterDetected,
  trackerBlocked,
  childBlocked,
  appLockFailed,
  leakCheckFailed,
}

extension SecurityEventKindX on SecurityEventKind {
  String get label => switch (this) {
        SecurityEventKind.blockedLink => 'پیوند خطرناک مسدود شد',
        SecurityEventKind.bankPhishingWarning => 'هشدار فیشینگ بانکی',
        SecurityEventKind.dnsHijackSuspected => 'احتمال ربودن DNS',
        SecurityEventKind.evilTwinSuspected => 'احتمال وای‌فای جعلی (Evil Twin)',
        SecurityEventKind.unknownWifi => 'وای‌فای ناشناس',
        SecurityEventKind.killSwitchEngaged => 'کیل‌سوییچ فعال شد',
        SecurityEventKind.ispFilterDetected => 'فیلترینگ اپراتور شناسایی شد',
        SecurityEventKind.trackerBlocked => 'ردیاب مسدود شد',
        SecurityEventKind.childBlocked => 'دسترسی کودک مسدود شد',
        SecurityEventKind.appLockFailed => 'تلاش ناموفق باز کردن قفل برنامه',
        SecurityEventKind.leakCheckFailed => 'نشتی اتصال شناسایی شد',
      };
}

class SecurityEvent {
  const SecurityEvent({
    required this.kind,
    required this.at,
    this.detail = '',
  });

  final SecurityEventKind kind;
  final DateTime at;
  final String detail;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'kind': kind.name,
        'at': at.toIso8601String(),
        'detail': detail,
      };

  static SecurityEvent? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final DateTime? at = DateTime.tryParse('${raw['at'] ?? ''}');
    if (at == null) return null;
    return SecurityEvent(
      kind: SecurityEventKind.values.firstWhere(
        (SecurityEventKind k) => k.name == '${raw['kind'] ?? ''}',
        orElse: () => SecurityEventKind.blockedLink,
      ),
      at: at,
      detail: '${raw['detail'] ?? ''}',
    );
  }
}

class WeeklySecurityReport {
  const WeeklySecurityReport({
    required this.from,
    required this.to,
    required this.totalEvents,
    required this.byKind,
    required this.score,
    required this.highlights,
  });

  final DateTime from;
  final DateTime to;
  final int totalEvents;
  final Map<SecurityEventKind, int> byKind;

  final int score;
  final List<String> highlights;

  String toPersianText() {
    final StringBuffer out = StringBuffer()
      ..writeln('گزارش امنیتی هفتگی آمبرلا')
      ..writeln('امتیاز حفاظت: $score از ۱۰۰')
      ..writeln('رویدادهای امنیتی: $totalEvents');
    byKind.forEach((SecurityEventKind kind, int count) {
      out.writeln('- ${kind.label}: $count');
    });
    for (final String highlight in highlights) {
      out.writeln('• $highlight');
    }
    return out.toString().trim();
  }
}

WeeklySecurityReport buildWeeklySecurityReport(
  List<SecurityEvent> events, {
  required DateTime now,
  required bool killSwitchOn,
  required bool leakProtectionOn,
  required bool appLockOn,
  required bool dnsBlockingOn,
}) {
  final DateTime from = now.subtract(const Duration(days: 7));
  final List<SecurityEvent> week = events
      .where((SecurityEvent e) => !e.at.isBefore(from) && !e.at.isAfter(now))
      .toList();
  final Map<SecurityEventKind, int> byKind = <SecurityEventKind, int>{};
  for (final SecurityEvent e in week) {
    byKind[e.kind] = (byKind[e.kind] ?? 0) + 1;
  }
  int score = 40;
  if (killSwitchOn) score += 20;
  if (leakProtectionOn) score += 20;
  if (appLockOn) score += 10;
  if (dnsBlockingOn) score += 10;
  final List<String> highlights = <String>[];
  if (!killSwitchOn) {
    highlights.add('کیل‌سوییچ خاموش است؛ با قطع تونل، ترافیک ممکن است بیرون برود.');
  }
  if (!leakProtectionOn) {
    highlights.add('محافظت از نشتی DNS/WebRTC خاموش است.');
  }
  if ((byKind[SecurityEventKind.evilTwinSuspected] ?? 0) > 0) {
    highlights.add('وای‌فای مشکوک دیده شد؛ به شبکه‌های هم‌نام ناشناس وصل نشوید.');
  }
  if ((byKind[SecurityEventKind.bankPhishingWarning] ?? 0) > 0) {
    highlights.add('تلاش فیشینگ بانکی مسدود شد؛ رمز بانکی را فقط در سایت رسمی وارد کنید.');
  }
  if (week.isEmpty) {
    highlights.add('این هفته رویداد امنیتی ثبت نشد.');
  }
  return WeeklySecurityReport(
    from: from,
    to: now,
    totalEvents: week.length,
    byKind: byKind,
    score: score.clamp(0, 100),
    highlights: highlights,
  );
}

class TransparencyReport {
  const TransparencyReport({
    required this.appVersion,
    required this.gatewayHost,
    required this.generatedAt,
  });

  final String appVersion;
  final String gatewayHost;
  final DateTime generatedAt;

  static const List<String> collected = <String>[
    'شماره موبایل و مشخصات حساب برای ورود و اشتراک',
    'شناسه دستگاه برای مدیریت نشست‌ها',
    'وضعیت اتصال و سرور انتخاب‌شده برای پشتیبانی و عیب‌یابی',
  ];

  static const List<String> neverCollected = <String>[
    'محتوای ترافیک و سایت‌های بازدیدشده (لاگ فعالیت)',
    'رمزهای بانکی یا اطلاعات پرداخت خارج از درگاه رسمی',
    'مخاطبان، پیام‌ها و فایل‌های شخصی',
    'موقعیت مکانی دقیق',
  ];

  static const List<String> localOnly = <String>[
    'تنظیمات برنامه و پروفایل‌های خانواده (رمزنگاری‌شده با Keystore)',
    'گزارش‌های امنیتی هفتگی و گزارش کودک',
    'نتایج سنجش سرعت و بنچمارک سرورها',
    'فهرست وای‌فای‌های شناخته‌شده',
  ];

  String toPersianText() {
    final StringBuffer out = StringBuffer()
      ..writeln('گزارش شفافیت آمبرلا — نسخه $appVersion')
      ..writeln('سرور ارتباطی برنامه: $gatewayHost')
      ..writeln()
      ..writeln('داده‌هایی که جمع‌آوری می‌شود:');
    for (final String item in collected) {
      out.writeln('- $item');
    }
    out
      ..writeln()
      ..writeln('داده‌هایی که هرگز جمع‌آوری نمی‌شود:');
    for (final String item in neverCollected) {
      out.writeln('- $item');
    }
    out
      ..writeln()
      ..writeln('داده‌هایی که فقط روی همین دستگاه می‌ماند:');
    for (final String item in localOnly) {
      out.writeln('- $item');
    }
    out
      ..writeln()
      ..writeln(
          'اشتراک فقط از راه پیوند اشتراک (Subscription Link) دریافت می‌شود و '
          'پیکربندی سرور دیگری در برنامه وجود ندارد.');
    return out.toString().trim();
  }
}

class BankPhishingGuard {
  const BankPhishingGuard._();

  static const Map<String, String> officialBanks = <String, String>{
    'bmi.ir': 'بانک ملی',
    'bankmellat.ir': 'بانک ملت',
    'bsi.ir': 'بانک صادرات',
    'tejaratbank.ir': 'بانک تجارت',
    'banksepah.ir': 'بانک سپه',
    'parsian-bank.ir': 'بانک پارسیان',
    'pasargad.ir': 'بانک پاسارگاد',
    'saman.ir': 'بانک سامان',
    'enbank.ir': 'بانک اقتصاد نوین',
    'refah-bank.ir': 'بانک رفاه',
    'postbank.ir': 'پست بانک',
    'keshavarzi.ir': 'بانک کشاورزی',
    'maskan-bank.ir': 'بانک مسکن',
    'ayandehbank.ir': 'بانک آینده',
    'shahr-bank.ir': 'بانک شهر',
    'bank-day.ir': 'بانک دی',
    'sinabank.ir': 'بانک سینا',
    'karafarinbank.ir': 'بانک کارآفرین',
    'tourismbank.ir': 'بانک گردشگری',
    'ivbb.ir': 'بانک ایران ونزوئلا',
    'cbi.ir': 'بانک مرکزی',
    'shaparak.ir': 'شاپرک',
  };

  static const List<String> _bankTokens = <String>[
    'bank', 'bmi', 'mellat', 'saderat', 'tejarat', 'sepah', 'parsian',
    'pasargad', 'saman', 'refah', 'shaparak', 'payment', 'pardakht',
    'درگاه', 'بانک',
  ];

  static String? warningFor(Uri url) {
    final String host = url.host.toLowerCase();
    if (host.isEmpty) return null;
    for (final String official in officialBanks.keys) {
      if (host == official || host.endsWith('.$official')) return null;
    }
    final String text = '${url.host}${url.path}'.toLowerCase();
    final bool bankLike = _bankTokens.any(text.contains);
    if (!bankLike) return null;
    final bool suspiciousTld = !host.endsWith('.ir');
    final bool plainHttp = url.scheme == 'http';
    if (!suspiciousTld && !plainHttp) {
    }
    return 'این نشانی شبیه درگاه بانکی است ولی دامنه رسمی بانک نیست '
        '(${url.host}). رمز بانکی و رمز دوم را وارد نکنید.';
  }
}

enum LinkScanVerdict { safe, suspicious, dangerous }

class LinkScanResult {
  const LinkScanResult({
    required this.verdict,
    required this.reasons,
    this.bankWarning,
  });

  final LinkScanVerdict verdict;
  final List<String> reasons;
  final String? bankWarning;

  bool get blocked => verdict == LinkScanVerdict.dangerous;
}

class LinkScanner {
  const LinkScanner._();

  static const Set<String> executableExtensions = <String>{
    'apk', 'exe', 'msi', 'bat', 'cmd', 'scr', 'jar', 'dex', 'sh', 'ps1',
    'vbs', 'js', 'hta', 'com', 'pif', 'gadget', 'wsf',
  };

  static LinkScanResult scan(String rawUrl, {bool isDownload = false}) {
    final List<String> reasons = <String>[];
    LinkScanVerdict verdict = LinkScanVerdict.safe;
    final Uri? uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.host.isEmpty) {
      return const LinkScanResult(
        verdict: LinkScanVerdict.suspicious,
        reasons: <String>['نشانی قابل خواندن نیست.'],
      );
    }
    final MaliciousLinkMatch? match = MaliciousLinkGuard.inspectUrl(rawUrl);
    if (match != null) {
      verdict = LinkScanVerdict.dangerous;
      reasons.add('${match.title}: ${match.detail}');
    }
    final String? bankWarning = BankPhishingGuard.warningFor(uri);
    if (bankWarning != null) {
      if (verdict == LinkScanVerdict.safe) {
        verdict = LinkScanVerdict.suspicious;
      }
      reasons.add(bankWarning);
    }
    final String path = uri.path.toLowerCase();
    final List<String> segments = path.split('.');
    final String ext = segments.length > 1 ? segments.last : '';
    if (executableExtensions.contains(ext)) {
      if (verdict == LinkScanVerdict.safe) {
        verdict = LinkScanVerdict.suspicious;
      }
      reasons.add('فایل اجرایی (.$ext) است؛ فقط از منبع رسمی نصب کنید.');
    }
    if (segments.length > 2 &&
        executableExtensions.contains(segments.last) &&
        const <String>{'pdf', 'jpg', 'png', 'doc', 'docx', 'zip'}
            .contains(segments[segments.length - 2])) {
      verdict = LinkScanVerdict.dangerous;
      reasons.add('پسوند دوگانه فریبنده دارد.');
    }
    if ((isDownload || executableExtensions.contains(ext)) &&
        uri.scheme == 'http') {
      if (verdict == LinkScanVerdict.safe) {
        verdict = LinkScanVerdict.suspicious;
      }
      reasons.add('دانلود بدون رمزنگاری (HTTP) است و می‌تواند دستکاری شود.');
    }
    if (uri.userInfo.isNotEmpty) {
      verdict = LinkScanVerdict.dangerous;
      reasons.add('نشانی دارای بخش فریبنده قبل از @ است.');
    }
    return LinkScanResult(
      verdict: verdict,
      reasons: reasons,
      bankWarning: bankWarning,
    );
  }
}

class WifiSnapshot {
  const WifiSnapshot({
    required this.ssid,
    required this.bssid,
    required this.gatewayIp,
    required this.dnsServers,
    this.isWifi = true,
  });

  final String ssid;
  final String bssid;
  final String gatewayIp;
  final List<String> dnsServers;
  final bool isWifi;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ssid': ssid,
        'bssid': bssid,
        'gatewayIp': gatewayIp,
        'dnsServers': dnsServers,
        'isWifi': isWifi,
      };

  static WifiSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return WifiSnapshot(
      ssid: '${raw['ssid'] ?? ''}',
      bssid: '${raw['bssid'] ?? ''}',
      gatewayIp: '${raw['gatewayIp'] ?? ''}',
      dnsServers: <String>[
        for (final Object? v in (raw['dnsServers'] as List<dynamic>? ?? const []))
          '$v',
      ],
      isWifi: raw['isWifi'] != false,
    );
  }
}

class EvilTwinVerdict {
  const EvilTwinVerdict({
    required this.suspected,
    required this.reasons,
    required this.dnsHijackSuspected,
  });

  final bool suspected;
  final List<String> reasons;
  final bool dnsHijackSuspected;
}

class EvilTwinDetector {
  const EvilTwinDetector._();

  static EvilTwinVerdict evaluate({
    required WifiSnapshot current,
    required WifiSnapshot? remembered,
    List<String> trustedDns = const <String>[
      '1.1.1.1', '1.0.0.1', '8.8.8.8', '8.8.4.4', '9.9.9.9',
    ],
  }) {
    final List<String> reasons = <String>[];
    bool dnsHijack = false;
    if (!current.isWifi || current.ssid.isEmpty) {
      return const EvilTwinVerdict(
          suspected: false, reasons: <String>[], dnsHijackSuspected: false);
    }
    if (remembered != null && remembered.ssid == current.ssid) {
      final bool bssidChanged = remembered.bssid.isNotEmpty &&
          current.bssid.isNotEmpty &&
          remembered.bssid.toLowerCase() != current.bssid.toLowerCase();
      final bool gatewayChanged = remembered.gatewayIp.isNotEmpty &&
          current.gatewayIp.isNotEmpty &&
          remembered.gatewayIp != current.gatewayIp;
      final bool dnsChanged = remembered.dnsServers.isNotEmpty &&
          current.dnsServers.isNotEmpty &&
          !current.dnsServers.any(remembered.dnsServers.contains);
      if (bssidChanged && (gatewayChanged || dnsChanged)) {
        reasons.add(
            'شبکه هم‌نام «${current.ssid}» با سخت‌افزار و دروازه متفاوت دیده شد.');
      }
      if (dnsChanged && !bssidChanged) {
        dnsHijack = true;
        reasons.add('سرور DNS این شبکه نسبت به قبل عوض شده است.');
      }
    }
    for (final String dns in current.dnsServers) {
      if (_isPrivateIp(dns) &&
          dns != current.gatewayIp &&
          !trustedDns.contains(dns)) {
        dnsHijack = true;
        reasons.add('DNS شبکه به نشانی ناشناس $dns اشاره می‌کند.');
        break;
      }
    }
    return EvilTwinVerdict(
      suspected: reasons.isNotEmpty && !dnsHijack || reasons.length > 1,
      reasons: reasons,
      dnsHijackSuspected: dnsHijack,
    );
  }

  static bool _isPrivateIp(String ip) {
    final List<String> parts = ip.split('.');
    if (parts.length != 4) return false;
    final int? a = int.tryParse(parts[0]);
    final int? b = int.tryParse(parts[1]);
    if (a == null || b == null) return false;
    return a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168);
  }
}
