import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../models/models.dart';

class EntryBenchmark {
  const EntryBenchmark({
    required this.nodeId,
    required this.downloadMbps,
    required this.uploadMbps,
    required this.latencyMs,
    required this.jitterMs,
    required this.lossPercent,
    required this.measuredAt,
    this.samples = const <double>[],
  });

  final String nodeId;
  final double downloadMbps;
  final double uploadMbps;
  final int latencyMs;
  final double jitterMs;

  final double lossPercent;
  final DateTime measuredAt;

  final List<double> samples;

  bool get usable => downloadMbps > 0 && lossPercent < 100;

  bool isFresh(DateTime now, {Duration ttl = const Duration(hours: 6)}) =>
      now.difference(measuredAt) <= ttl;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'nodeId': nodeId,
        'downloadMbps': downloadMbps,
        'uploadMbps': uploadMbps,
        'latencyMs': latencyMs,
        'jitterMs': jitterMs,
        'lossPercent': lossPercent,
        'measuredAt': measuredAt.toIso8601String(),
        'samples': samples,
      };

  factory EntryBenchmark.fromJson(Map<String, dynamic> json) {
    double numOf(Object? value) =>
        value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
    return EntryBenchmark(
      nodeId: '${json['nodeId'] ?? ''}',
      downloadMbps: numOf(json['downloadMbps']),
      uploadMbps: numOf(json['uploadMbps']),
      latencyMs: numOf(json['latencyMs']).round(),
      jitterMs: numOf(json['jitterMs']),
      lossPercent: numOf(json['lossPercent']).clamp(0, 100),
      measuredAt:
          DateTime.tryParse('${json['measuredAt'] ?? ''}') ?? DateTime.now(),
      samples: <double>[
        for (final Object? item in (json['samples'] as List? ?? const []))
          numOf(item),
      ],
    );
  }

  static ({double jitterMs, double lossPercent, int latencyMs}) probeStats(
    List<int> probesMs,
  ) {
    if (probesMs.isEmpty) {
      return (jitterMs: 0, lossPercent: 100, latencyMs: 0);
    }
    final List<int> ok = probesMs.where((int ms) => ms > 0).toList();
    final double loss = (probesMs.length - ok.length) * 100 / probesMs.length;
    if (ok.isEmpty) {
      return (jitterMs: 0, lossPercent: 100, latencyMs: 0);
    }
    final List<int> sorted = List<int>.of(ok)..sort();
    final int median = sorted[sorted.length ~/ 2];
    double jitter = 0;
    if (ok.length > 1) {
      double sum = 0;
      for (int i = 1; i < ok.length; i++) {
        sum += (ok[i] - ok[i - 1]).abs();
      }
      jitter = sum / (ok.length - 1);
    }
    return (jitterMs: jitter, lossPercent: loss, latencyMs: median);
  }
}

class BenchmarkScoring {
  const BenchmarkScoring._();

  static double score(EntryBenchmark bench, ConnectionProfile profile) {
    if (!bench.usable) {
      return -1e9;
    }
    final double down = math.log(1 + bench.downloadMbps);
    final double up = math.log(1 + bench.uploadMbps);
    final double latencyPenalty = bench.latencyMs / 100;
    final double jitterPenalty = bench.jitterMs / 20;
    final double lossPenalty = bench.lossPercent / 2;
    return switch (profile) {
      ConnectionProfile.balanced =>
        down * 3 + up - latencyPenalty - jitterPenalty - lossPenalty,
      ConnectionProfile.gaming =>
        down - latencyPenalty * 3 - jitterPenalty * 3 - lossPenalty * 3,
      ConnectionProfile.streaming =>
        down * 4 + up * 0.5 - latencyPenalty * 0.5 - lossPenalty,
      ConnectionProfile.p2p =>
        down * 2 + up * 2 - latencyPenalty - lossPenalty,
    };
  }

  static List<VpnNode> rank(
    List<VpnNode> nodes,
    Map<String, EntryBenchmark> benchmarks,
    ConnectionProfile profile, {
    DateTime? now,
  }) {
    final DateTime at = now ?? DateTime.now();
    final List<VpnNode> measured = <VpnNode>[];
    final List<VpnNode> rest = <VpnNode>[];
    for (final VpnNode node in nodes) {
      final EntryBenchmark? bench = benchmarks[node.id];
      if (bench != null && bench.usable && bench.isFresh(at)) {
        measured.add(node);
      } else {
        rest.add(node);
      }
    }
    measured.sort((VpnNode a, VpnNode b) => score(benchmarks[b.id]!, profile)
        .compareTo(score(benchmarks[a.id]!, profile)));
    return <VpnNode>[...measured, ...rest];
  }

  static VpnNode? fastest(
    List<VpnNode> nodes,
    Map<String, EntryBenchmark> benchmarks,
    ConnectionProfile profile, {
    DateTime? now,
  }) {
    final List<VpnNode> ranked = rank(nodes, benchmarks, profile, now: now);
    if (ranked.isEmpty) {
      return null;
    }
    final EntryBenchmark? bench = benchmarks[ranked.first.id];
    return bench != null && bench.usable ? ranked.first : null;
  }
}

class SpeedChartData {
  const SpeedChartData({
    required this.points,
    required this.maxMbps,
    required this.averageMbps,
    required this.peakMbps,
  });

  final List<({double x, double y})> points;
  final double maxMbps;
  final double averageMbps;
  final double peakMbps;

  static SpeedChartData fromSamples(List<double> samplesMbps) {
    if (samplesMbps.isEmpty) {
      return const SpeedChartData(
          points: [], maxMbps: 0, averageMbps: 0, peakMbps: 0);
    }
    final double peak = samplesMbps.reduce(math.max);
    final double average =
        samplesMbps.reduce((double a, double b) => a + b) / samplesMbps.length;
    final double scale = peak <= 0 ? 1 : peak;
    return SpeedChartData(
      points: <({double x, double y})>[
        for (int i = 0; i < samplesMbps.length; i++)
          (
            x: samplesMbps.length == 1 ? 0 : i / (samplesMbps.length - 1),
            y: (samplesMbps[i] / scale).clamp(0, 1),
          ),
      ],
      maxMbps: peak,
      averageMbps: average,
      peakMbps: peak,
    );
  }
}

class DualPathPlan {
  const DualPathPlan({required this.primary, required this.standby});

  final VpnNode primary;
  final VpnNode? standby;

  static DualPathPlan? plan(
    List<VpnNode> rankedNodes,
  ) {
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
      final String blockedNames =
          blocked.map((NodeProtocol p) => p.label).join('، ');
      final String workingNames =
          working.map((NodeProtocol p) => p.label).join('، ');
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
        .where((String s) =>
            s.isNotEmpty &&
            !expectedDnsServers
                .map((String e) => e.trim().toLowerCase())
                .contains(s))
        .toSet();
    final bool dnsLeak = unexpectedDns.isNotEmpty;
    if (dnsLeak) {
      details.add(
          'نشت DNS: درخواست ها به سرور ناشناخته ${unexpectedDns.join('، ')} می روند.');
    }
    final bool ipv6Leak =
        ipv6ShouldBeBlocked && (observedIpv6 ?? '').trim().isNotEmpty;
    if (ipv6Leak) {
      details.add('نشت IPv6: نشانی $observedIpv6 بیرون از تونل دیده شد.');
    }
    final bool webrtcLeak = webrtcPublicIps.any((String ip) =>
        ip.trim().isNotEmpty && ip.trim() != (tunnelExitIp ?? '').trim());
    if (webrtcLeak) {
      details.add(
          'نشت WebRTC: مرورگر نشانی عمومی دیگری را آشکار می کند؛ در تنظیمات مرورگر WebRTC را محدود کنید.');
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
    final List<SecurityEvent> week =
        events.where((SecurityEvent e) => !e.at.isBefore(from)).toList();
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
        .where((SecurityEvent e) =>
            e.kind == 'blocked-threat' || e.kind == 'isp-filter')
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
          'همه رویدادهای زیر فقط روی همین دستگاه ثبت شده اند و برای ساخت این گزارش هیچ داده ای ارسال نشده است.')
      ..writeln('تعداد کل رویدادهای ثبت شده: ${events.length}');
    final List<String> kinds = byKind.keys.toList()..sort();
    for (final String kind in kinds) {
      out.writeln('- $kind: ${byKind[kind]}');
    }
    out.writeln(
        'آمبرلا تاریخچه مرور، محتوای ترافیک یا فایل های شما را ثبت نمی کند.');
    return out.toString().trim();
  }
}
