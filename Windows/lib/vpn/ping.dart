import 'dart:async';
import 'dart:math' as math;

import '../models/models.dart';
import '../platform/native.dart';

class PingService {
  PingService(this._native);

  final NativeBridge _native;
  final Map<String, List<int>> _history = <String, List<int>>{};

  static const int minRealMs = 4;

  static bool plausible(int ms) => ms >= minRealMs;

  Future<VpnNode> measure(VpnNode node, {int attempts = 2}) async {
    final List<int> samples = <int>[];
    int icmpBest = -1;
    int tcpBest = -1;

    for (int attempt = 0; attempt < attempts; attempt++) {
      final int tcp = await _native.tcpPing(node.host, node.port, timeoutMs: 1200);
      final int icmp = tcp >= 0 ? -1 : await _native.ping(node.host, timeoutMs: 1200);
      if (icmp >= 0) {
        icmpBest = icmpBest < 0 ? icmp : math.min(icmpBest, icmp);
      }
      if (tcp >= 0) {
        tcpBest = tcpBest < 0 ? tcp : math.min(tcpBest, tcp);
      }
      final int best = _best(icmp, tcp);
      if (best > 0) {
        samples.add(best);
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }

    if (samples.isEmpty) {
      return node.copyWith(
        pingMs: 0,
        jitterMs: 0,
        stability: 0,
        checkedAt: DateTime.now(),
      );
    }

    return _derive(node, samples.reduce(math.min));
  }

  VpnNode withTunnelDelay(VpnNode node, int delayMs) {
    if (delayMs <= 0) {
      return node;
    }
    final List<int> history = _history.putIfAbsent(node.id, () => <int>[]);
    history.add(delayMs);
    if (history.length > 6) {
      history.removeAt(0);
    }
    return _derive(node, history.reduce(math.min));
  }

  VpnNode _derive(VpnNode node, int bestPing) {
    final List<int> history = _history[node.id] ?? <int>[bestPing];
    final double average =
        history.reduce((int a, int b) => a + b) / history.length;
    final double variance = history.length < 2
        ? 0
        : history
                .map((int value) => math.pow(value - average, 2).toDouble())
                .reduce((double a, double b) => a + b) /
            history.length;
    final int jitter = math.sqrt(variance).round();

    final double stability = (1 -
            ((jitter / math.max(bestPing, 40)).clamp(0.0, 0.65)) -
            ((bestPing / 900).clamp(0.0, 0.3)))
        .clamp(0.0, 1.0);

    return node.copyWith(
      pingMs: bestPing,
      jitterMs: jitter,
      stability: stability,
      checkedAt: DateTime.now(),
    );
  }

  int _best(int icmp, int tcp) {
    final int icmpSafe = plausible(icmp) ? icmp : -1;
    final int tcpSafe = plausible(tcp) ? tcp : -1;
    if (icmpSafe >= 0 && tcpSafe >= 0) {
      return math.min(icmpSafe, tcpSafe);
    }
    if (icmpSafe >= 0) {
      return icmpSafe;
    }
    if (tcpSafe >= 0) {
      return tcpSafe;
    }
    return -1;
  }

  Future<List<VpnNode>> measureAll(
    List<VpnNode> nodes, {
    int concurrency = 8,
    void Function(int done, int total)? onProgress,
  }) async {
    if (nodes.isEmpty) {
      return nodes;
    }
    final List<VpnNode> result = List<VpnNode>.of(nodes);
    int cursor = 0;
    int done = 0;

    Future<void> worker() async {
      while (true) {
        final int index = cursor;
        cursor++;
        if (index >= nodes.length) {
          return;
        }
        result[index] = await measure(nodes[index]);
        done++;
        onProgress?.call(done, nodes.length);
      }
    }

    final List<Future<void>> workers = <Future<void>>[
      for (int i = 0; i < math.min(concurrency, nodes.length); i++) worker(),
    ];
    await Future.wait(workers);
    return result;
  }

  void forget(String nodeId) => _history.remove(nodeId);
}
