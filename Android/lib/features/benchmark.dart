library;

import 'dart:math' as math;

import '../models/models.dart';
import 'feature_settings.dart';

class NodeBenchmark {
  const NodeBenchmark({
    required this.nodeId,
    required this.downloadMbps,
    required this.uploadMbps,
    required this.pingMs,
    required this.jitterMs,
    required this.lossPercent,
    required this.measuredAt,
  });

  final String nodeId;
  final double downloadMbps;
  final double uploadMbps;
  final int pingMs;
  final int jitterMs;

  final double lossPercent;
  final DateTime measuredAt;

  bool isFresh(DateTime now, {Duration ttl = const Duration(hours: 6)}) =>
      !measuredAt.isAfter(now) && now.difference(measuredAt) <= ttl;

  double score({ConnectionMode mode = ConnectionMode.balanced}) {
    if (downloadMbps <= 0) return double.negativeInfinity;
    final double speedTerm = math.log(1 + downloadMbps) * 100;
    final double uploadTerm = math.log(1 + uploadMbps) * 25;
    final double pingPenalty = switch (mode) {
      ConnectionMode.gaming => pingMs * 0.9,
      ConnectionMode.streaming => pingMs * 0.15,
      ConnectionMode.download => pingMs * 0.05,
      ConnectionMode.balanced => pingMs * 0.35,
    };
    final double jitterPenalty =
        jitterMs * (mode == ConnectionMode.gaming ? 1.2 : 0.4);
    final double lossPenalty = lossPercent * 12;
    return speedTerm + uploadTerm - pingPenalty - jitterPenalty - lossPenalty;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'nodeId': nodeId,
        'downloadMbps': downloadMbps,
        'uploadMbps': uploadMbps,
        'pingMs': pingMs,
        'jitterMs': jitterMs,
        'lossPercent': lossPercent,
        'measuredAt': measuredAt.toIso8601String(),
      };

  static NodeBenchmark? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final DateTime? at = DateTime.tryParse('${raw['measuredAt'] ?? ''}');
    final String id = '${raw['nodeId'] ?? ''}';
    if (at == null || id.isEmpty) return null;
    double d(String k) => (raw[k] as num?)?.toDouble() ?? 0;
    int i(String k) => (raw[k] as num?)?.toInt() ?? 0;
    return NodeBenchmark(
      nodeId: id,
      downloadMbps: d('downloadMbps'),
      uploadMbps: d('uploadMbps'),
      pingMs: i('pingMs'),
      jitterMs: i('jitterMs'),
      lossPercent: d('lossPercent').clamp(0, 100),
      measuredAt: at,
    );
  }
}

({int jitterMs, double lossPercent, int medianPingMs}) probeStats(
    List<int> samplesMs) {
  if (samplesMs.isEmpty) {
    return (jitterMs: 0, lossPercent: 100, medianPingMs: 0);
  }
  final List<int> ok = samplesMs.where((int s) => s > 0).toList()..sort();
  final double loss = (samplesMs.length - ok.length) * 100 / samplesMs.length;
  if (ok.isEmpty) return (jitterMs: 0, lossPercent: 100, medianPingMs: 0);
  double jitter = 0;
  for (int i = 1; i < ok.length; i++) {
    jitter += (ok[i] - ok[i - 1]).abs();
  }
  if (ok.length > 1) jitter /= (ok.length - 1);
  return (
    jitterMs: jitter.round(),
    lossPercent: loss,
    medianPingMs: ok[ok.length ~/ 2],
  );
}

class BenchmarkRegistry {
  BenchmarkRegistry._();
  static final BenchmarkRegistry instance = BenchmarkRegistry._();

  final Map<String, NodeBenchmark> _byNode = <String, NodeBenchmark>{};
  bool speedAwareEnabled = true;
  ConnectionMode mode = ConnectionMode.balanced;
  void Function()? onChanged;

  NodeBenchmark? operator [](String nodeId) => _byNode[nodeId];
  List<NodeBenchmark> get all =>
      _byNode.values.toList()
        ..sort((NodeBenchmark a, NodeBenchmark b) =>
            b.score(mode: mode).compareTo(a.score(mode: mode)));

  void record(NodeBenchmark benchmark) {
    _byNode[benchmark.nodeId] = benchmark;
    onChanged?.call();
  }

  void restore(Iterable<NodeBenchmark> benchmarks) {
    for (final NodeBenchmark b in benchmarks) {
      final NodeBenchmark? existing = _byNode[b.nodeId];
      if (existing == null || b.measuredAt.isAfter(existing.measuredAt)) {
        _byNode[b.nodeId] = b;
      }
    }
  }

  void clear() => _byNode.clear();

  double? freshDownloadMbps(String nodeId, DateTime now) {
    final NodeBenchmark? b = _byNode[nodeId];
    if (b == null || !b.isFresh(now) || b.downloadMbps <= 0) return null;
    return b.downloadMbps;
  }

  List<Map<String, dynamic>> toJsonList() =>
      _byNode.values.map((NodeBenchmark b) => b.toJson()).toList();
}

VpnNode? pickByDownloadSpeed(
  List<VpnNode> nodes, {
  required BenchmarkRegistry registry,
  required DateTime now,
  ConnectionMode mode = ConnectionMode.balanced,
}) {
  VpnNode? best;
  double bestScore = double.negativeInfinity;
  for (final VpnNode node in nodes) {
    final NodeBenchmark? b = registry[node.id];
    if (b == null || !b.isFresh(now)) continue;
    final NodeBenchmark effective = node.hasPing
        ? NodeBenchmark(
            nodeId: b.nodeId,
            downloadMbps: b.downloadMbps,
            uploadMbps: b.uploadMbps,
            pingMs: node.pingMs,
            jitterMs: node.jitterMs > 0 ? node.jitterMs : b.jitterMs,
            lossPercent: b.lossPercent,
            measuredAt: b.measuredAt,
          )
        : b;
    double score = effective.score(mode: mode);
    if (node.favorite) score += 8;
    if (score > bestScore) {
      bestScore = score;
      best = node;
    }
  }
  return best;
}

class DualPathPlan {
  const DualPathPlan({required this.primary, required this.secondary});

  final VpnNode primary;
  final VpnNode secondary;

  static const String groupTag = 'umbrella-dual';

  static DualPathPlan? plan(List<VpnNode> nodes, {String preferredNodeId = ''}) {
    final List<VpnNode> usable = nodes
        .where((VpnNode n) => !n.disabled && n.host.isNotEmpty)
        .toList();
    if (usable.length < 2) return null;
    VpnNode? primary;
    for (final VpnNode n in usable) {
      if (n.id == preferredNodeId) primary = n;
    }
    primary ??= usable.first;
    VpnNode? secondary;
    int bestRank = -1;
    for (final VpnNode n in usable) {
      if (n.id == primary.id || n.host != primary.host) continue;
      int rank = 0;
      if (n.protocol != primary.protocol) rank += 2;
      if (n.port != primary.port) rank += 1;
      if (n.hasPing) rank += 1;
      if (rank > bestRank) {
        bestRank = rank;
        secondary = n;
      }
    }
    if (secondary == null) return null;
    return DualPathPlan(primary: primary, secondary: secondary);
  }

  Map<String, dynamic> groupOutbound(List<String> memberTags) =>
      <String, dynamic>{
        'type': 'urltest',
        'tag': groupTag,
        'outbounds': memberTags,
        'url': 'https://www.gstatic.com/generate_204',
        'interval': '15s',
        'tolerance': 50,
        'idle_timeout': '30m',
        'interrupt_exist_connections': false,
      };
}

class ModePreset {
  const ModePreset({
    required this.mtu,
    required this.blockQuic,
    required this.turboMode,
    required this.pingIntervalSeconds,
    required this.description,
  });

  final int mtu;
  final bool blockQuic;
  final bool turboMode;
  final int pingIntervalSeconds;
  final String description;

  static ModePreset of(ConnectionMode mode) => switch (mode) {
        ConnectionMode.balanced => const ModePreset(
            mtu: 1400,
            blockQuic: false,
            turboMode: false,
            pingIntervalSeconds: 120,
            description: 'تعادل سرعت و پایداری.',
          ),
        ConnectionMode.gaming => const ModePreset(
            mtu: 1280,
            blockQuic: true,
            turboMode: true,
            pingIntervalSeconds: 30,
            description:
                'پینگ و جیتر کمتر: MTU کوچک‌تر، بستن QUIC برای مسیر UDP پایدار و سنجش سریع‌تر سلامت مسیر.',
          ),
        ConnectionMode.streaming => const ModePreset(
            mtu: 1400,
            blockQuic: false,
            turboMode: true,
            pingIntervalSeconds: 60,
            description:
                'پهنای باند پایدار برای ویدیو؛ انتخاب سرور بر اساس سرعت دانلود واقعی.',
          ),
        ConnectionMode.download => const ModePreset(
            mtu: 1500,
            blockQuic: false,
            turboMode: true,
            pingIntervalSeconds: 180,
            description:
                'حداکثر توان دانلود و P2P؛ MTU بزرگ‌تر و انتخاب سریع‌ترین مسیر دانلود.',
          ),
      };
}

enum IspFilterSignal {
  dnsPoisoning,
  sniReset,
  portBlocked,
  udpBlocked,
  throttling,
}

class IspFilterVerdict {
  const IspFilterVerdict({required this.signals, required this.confidence});

  final List<IspFilterSignal> signals;

  final double confidence;

  bool get filtered => signals.isNotEmpty && confidence >= 0.5;
}

class IspFilterDetector {
  const IspFilterDetector._();

  static IspFilterVerdict evaluate({
    List<String> dnsAnswers = const <String>[],
    List<String> expectedIps = const <String>[],
    bool? tcp443Ok,
    bool? tcpAltPortOk,
    bool? udpOk,
    bool tlsHandshakeReset = false,
    double? throughputRatio,
  }) {
    final List<IspFilterSignal> signals = <IspFilterSignal>[];
    double weight = 0;
    if (dnsAnswers.isNotEmpty && expectedIps.isNotEmpty) {
      final bool poisoned =
          dnsAnswers.every((String ip) => !expectedIps.contains(ip)) ||
              dnsAnswers.any(_isSinkholeIp);
      if (poisoned) {
        signals.add(IspFilterSignal.dnsPoisoning);
        weight += 0.45;
      }
    }
    if (tlsHandshakeReset) {
      signals.add(IspFilterSignal.sniReset);
      weight += 0.35;
    }
    if (tcp443Ok == false && tcpAltPortOk == true) {
      signals.add(IspFilterSignal.portBlocked);
      weight += 0.3;
    }
    if (udpOk == false && tcp443Ok == true) {
      signals.add(IspFilterSignal.udpBlocked);
      weight += 0.25;
    }
    if (throughputRatio != null && throughputRatio < 0.25) {
      signals.add(IspFilterSignal.throttling);
      weight += 0.2;
    }
    return IspFilterVerdict(
      signals: signals,
      confidence: weight.clamp(0, 1).toDouble(),
    );
  }

  static bool _isSinkholeIp(String ip) =>
      ip == '10.10.34.34' || // known Iranian filtering sinkhole
      ip.startsWith('10.10.34.') ||
      ip == '0.0.0.0';

  static List<({String protocolHint, int port})> fallbackLadder(
      IspFilterVerdict verdict) {
    final bool udpBlocked = verdict.signals.contains(IspFilterSignal.udpBlocked);
    final List<({String protocolHint, int port})> ladder =
        <({String protocolHint, int port})>[
      (protocolHint: 'vless-reality', port: 443),
      (protocolHint: 'trojan-tls', port: 443),
      (protocolHint: 'vless-ws-tls', port: 443),
      (protocolHint: 'vless-grpc-tls', port: 8443),
      (protocolHint: 'shadowsocks', port: 443),
    ];
    if (!udpBlocked) {
      ladder.addAll(<({String protocolHint, int port})>[
        (protocolHint: 'hysteria2', port: 443),
        (protocolHint: 'tuic', port: 443),
        (protocolHint: 'wireguard', port: 51820),
      ]);
    }
    return ladder;
  }

  static List<VpnNode> rankForFilteredNetwork(
    List<VpnNode> nodes,
    IspFilterVerdict verdict,
  ) {
    final bool udpBlocked = verdict.signals.contains(IspFilterSignal.udpBlocked);
    int rank(VpnNode n) {
      int r = 0;
      if (n.port == 443) r += 4;
      if (n.port == 8443 || n.port == 2053 || n.port == 2083) r += 2;
      final String p = n.protocol.name.toLowerCase();
      if (p.contains('hysteria') || p.contains('tuic') || p.contains('wireguard')) {
        r -= udpBlocked ? 6 : 1;
      }
      if (n.hasPing) r += 1;
      return r;
    }

    return List<VpnNode>.of(nodes)
      ..sort((VpnNode a, VpnNode b) => rank(b).compareTo(rank(a)));
  }
}
