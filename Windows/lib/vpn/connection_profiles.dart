import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/models.dart';

class DualPathPlan {
  const DualPathPlan({required this.primary, required this.standby});

  final VpnNode primary;
  final VpnNode? standby;

  static DualPathPlan? plan(List<VpnNode> rankedNodes) {
    if (rankedNodes.isEmpty) {
      return null;
    }
    final VpnNode primary = rankedNodes.first;
    VpnNode? standby;
    int bestDiversity = -1;
    for (final VpnNode node in rankedNodes.skip(1)) {
      if (node.host.toLowerCase() != primary.host.toLowerCase()) {
        continue;
      }
      int diversity = 0;
      if (node.protocol != primary.protocol) diversity += 4;
      if (node.port != primary.port) diversity += 2;
      final String transport =
          '${node.params['network'] ?? node.params['type'] ?? ''}';
      final String primaryTransport =
          '${primary.params['network'] ?? primary.params['type'] ?? ''}';
      if (transport != primaryTransport) diversity += 1;
      if (diversity > bestDiversity) {
        bestDiversity = diversity;
        standby = node;
      }
    }
    standby ??= rankedNodes.length > 1 ? rankedNodes[1] : null;
    return DualPathPlan(primary: primary, standby: standby);
  }

  static bool shouldSwitch({
    required bool primaryAlive,
    required double primaryLossPercent,
    required int primaryLatencyMs,
    required int standbyLatencyMs,
  }) {
    if (!primaryAlive || primaryLossPercent >= 50) {
      return true;
    }
    if (standbyLatencyMs > 0 &&
        primaryLatencyMs > standbyLatencyMs * 3 &&
        primaryLatencyMs - standbyLatencyMs > 200) {
      return true;
    }
    return false;
  }
}

class IspFilterReport {
  const IspFilterReport({
    required this.blockedProtocols,
    required this.workingProtocols,
    required this.blockedPorts,
    required this.recommendation,
  });

  final Set<NodeProtocol> blockedProtocols;
  final Set<NodeProtocol> workingProtocols;
  final Set<int> blockedPorts;
  final String recommendation;

  bool get filteringDetected =>
      blockedProtocols.isNotEmpty && workingProtocols.isNotEmpty;

  static IspFilterReport analyze(
    List<VpnNode> nodes,
    Map<String, bool> probeOk,
  ) {
    final Map<NodeProtocol, List<bool>> byProtocol =
        <NodeProtocol, List<bool>>{};
    final Map<int, List<bool>> byPort = <int, List<bool>>{};
    for (final VpnNode node in nodes) {
      final bool? ok = probeOk[node.id];
      if (ok == null) {
        continue;
      }
      byProtocol.putIfAbsent(node.protocol, () => <bool>[]).add(ok);
      byPort.putIfAbsent(node.port, () => <bool>[]).add(ok);
    }
    final Set<NodeProtocol> working = <NodeProtocol>{
      for (final MapEntry<NodeProtocol, List<bool>> entry in byProtocol.entries)
        if (entry.value.any((bool ok) => ok)) entry.key,
    };
    final Set<NodeProtocol> blocked = <NodeProtocol>{
      for (final MapEntry<NodeProtocol, List<bool>> entry in byProtocol.entries)
        if (entry.value.every((bool ok) => !ok) && working.isNotEmpty)
          entry.key,
    };
    final Set<int> blockedPorts = <int>{
      for (final MapEntry<int, List<bool>> entry in byPort.entries)
        if (entry.value.every((bool ok) => !ok) && working.isNotEmpty)
          entry.key,
    };
    final String recommendation;
    if (blocked.isEmpty) {
      recommendation = working.isEmpty
          ? 'هیچ مسیری پاسخ نداد؛ احتمال قطع بودن سرور یا اینترنت است.'
          : 'نشانه ای از فیلترینگ پروتکل یا پورت دیده نشد.';
    } else {
      final String blockedNames = blocked
          .map((NodeProtocol p) => p.label)
          .join('، ');
      final String workingNames = working
          .map((NodeProtocol p) => p.label)
          .join('، ');
      recommendation =
          'به نظر می رسد ارائه دهنده اینترنت $blockedNames را مسدود کرده است؛ '
          'اتصال به صورت خودکار به $workingNames منتقل می شود.';
    }
    return IspFilterReport(
      blockedProtocols: blocked,
      workingProtocols: working,
      blockedPorts: blockedPorts,
      recommendation: recommendation,
    );
  }

  List<VpnNode> reorder(List<VpnNode> nodes) {
    final List<VpnNode> good = <VpnNode>[];
    final List<VpnNode> bad = <VpnNode>[];
    for (final VpnNode node in nodes) {
      if (blockedProtocols.contains(node.protocol) ||
          blockedPorts.contains(node.port)) {
        bad.add(node);
      } else {
        good.add(node);
      }
    }
    return <VpnNode>[...good, ...bad];
  }
}

class LeakReport {
  const LeakReport({
    required this.dnsLeak,
    required this.ipv6Leak,
    required this.webrtcLeak,
    required this.detailsFa,
  });

  final bool dnsLeak;
  final bool ipv6Leak;
  final bool webrtcLeak;
  final List<String> detailsFa;

  bool get clean => !dnsLeak && !ipv6Leak && !webrtcLeak;

  static LeakReport evaluate({
    required Set<String> observedDnsServers,
    required Set<String> expectedDnsServers,
    required String? observedIpv6,
    required bool ipv6ShouldBeBlocked,
    required Set<String> webrtcLocalIps,
    required Set<String> webrtcPublicIps,
    required String? tunnelExitIp,
  }) {
    final List<String> details = <String>[];
    final Set<String> unexpectedDns = observedDnsServers
        .map((String s) => s.trim().toLowerCase())
        .where(
          (String s) =>
              s.isNotEmpty &&
              !expectedDnsServers
                  .map((String e) => e.trim().toLowerCase())
                  .contains(s),
        )
        .toSet();
    final bool dnsLeak = unexpectedDns.isNotEmpty;
    if (dnsLeak) {
      details.add(
        'نشت DNS: درخواست ها به سرور ناشناخته ${unexpectedDns.join('، ')} می روند.',
      );
    }
    final bool ipv6Leak =
        ipv6ShouldBeBlocked && (observedIpv6 ?? '').trim().isNotEmpty;
    if (ipv6Leak) {
      details.add('نشت IPv6: نشانی $observedIpv6 بیرون از تونل دیده شد.');
    }
    final bool webrtcLeak = webrtcPublicIps.any(
      (String ip) =>
          ip.trim().isNotEmpty && ip.trim() != (tunnelExitIp ?? '').trim(),
    );
    if (webrtcLeak) {
      details.add(
        'نشت WebRTC: مرورگر نشانی عمومی دیگری را آشکار می کند؛ در تنظیمات مرورگر WebRTC را محدود کنید.',
      );
    }
    if (details.isEmpty) {
      details.add('نشت DNS، IPv6 یا WebRTC دیده نشد.');
    }
    return LeakReport(
      dnsLeak: dnsLeak,
      ipv6Leak: ipv6Leak,
      webrtcLeak: webrtcLeak,
      detailsFa: details,
    );
  }
}

class AppLock {
  const AppLock._();

  static const int iterations = 60000;

  static String hashPin(String pin, String salt) {
    List<int> digest = utf8.encode('$salt:$pin');
    for (int i = 0; i < iterations; i++) {
      digest = sha256.convert(digest).bytes;
    }
    return base64Encode(digest);
  }

  static bool verify(String pin, String salt, String expectedHash) {
    if (pin.isEmpty || expectedHash.isEmpty) {
      return false;
    }
    final String actual = hashPin(pin, salt);
    if (actual.length != expectedHash.length) {
      return false;
    }
    int diff = 0;
    for (int i = 0; i < actual.length; i++) {
      diff |= actual.codeUnitAt(i) ^ expectedHash.codeUnitAt(i);
    }
    return diff == 0;
  }

  static bool shouldLock({
    required bool enabled,
    required DateTime? lastUnlockedAt,
    required DateTime now,
    required Duration timeout,
  }) {
    if (!enabled) {
      return false;
    }
    if (lastUnlockedAt == null) {
      return true;
    }
    return now.difference(lastUnlockedAt) >= timeout;
  }
}

class SecurityEvent {
  const SecurityEvent({
    required this.at,
    required this.kind,
    required this.detail,
  });

  final DateTime at;

  final String kind;
  final String detail;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'at': at.toIso8601String(),
    'kind': kind,
    'detail': detail,
  };

  factory SecurityEvent.fromJson(Map<String, dynamic> json) => SecurityEvent(
    at: DateTime.tryParse('${json['at'] ?? ''}') ?? DateTime.now(),
    kind: '${json['kind'] ?? ''}',
    detail: '${json['detail'] ?? ''}',
  );
}

class SecurityReports {
  const SecurityReports._();

  static bool weeklyDue(DateTime? lastReportAt, DateTime now) =>
      lastReportAt == null ||
      now.difference(lastReportAt) >= const Duration(days: 7);

  static String weeklyReportFa(
    List<SecurityEvent> events, {
    required DateTime now,
  }) {
    final DateTime from = now.subtract(const Duration(days: 7));
    final List<SecurityEvent> week = events
        .where((SecurityEvent e) => !e.at.isBefore(from))
        .toList();
    int count(String kind) =>
        week.where((SecurityEvent e) => e.kind == kind).length;
    final StringBuffer out = StringBuffer()
      ..writeln('گزارش امنیتی هفتگی آمبرلا')
      ..writeln('اتصال ها: ${count('connect')}')
      ..writeln('تهدیدهای مسدود شده: ${count('blocked-threat')}')
      ..writeln('فعال سازی کلید قطع اضطراری: ${count('kill-switch')}')
      ..writeln('بررسی نشت: ${count('leak-check')}')
      ..writeln('تشخیص فیلترینگ ارائه دهنده: ${count('isp-filter')}')
      ..writeln('اسکن پیوند و دانلود: ${count('link-scan')}')
      ..writeln('تعویض مسیر دوگانه: ${count('dual-switch')}');
    final List<SecurityEvent> notable = week
        .where(
          (SecurityEvent e) =>
              e.kind == 'blocked-threat' || e.kind == 'isp-filter',
        )
        .toList();
    if (notable.isNotEmpty) {
      out.writeln('رویدادهای مهم:');
      for (final SecurityEvent event in notable.take(20)) {
        out.writeln('- ${event.detail}');
      }
    }
    return out.toString().trim();
  }

  static String transparencyReportFa(List<SecurityEvent> events) {
    final Map<String, int> byKind = <String, int>{};
    for (final SecurityEvent event in events) {
      byKind[event.kind] = (byKind[event.kind] ?? 0) + 1;
    }
    final StringBuffer out = StringBuffer()
      ..writeln('گزارش شفافیت آمبرلا')
      ..writeln(
        'همه رویدادهای زیر فقط روی همین دستگاه ثبت شده اند و برای ساخت این گزارش هیچ داده ای ارسال نشده است.',
      )
      ..writeln('تعداد کل رویدادهای ثبت شده: ${events.length}');
    final List<String> kinds = byKind.keys.toList()..sort();
    for (final String kind in kinds) {
      out.writeln('- $kind: ${byKind[kind]}');
    }
    out.writeln(
      'آمبرلا تاریخچه مرور، محتوای ترافیک یا فایل های شما را ثبت نمی کند.',
    );
    return out.toString().trim();
  }
}
