import 'dart:async';
import 'dart:math' as math;

import '../models/models.dart';
import '../platform/native.dart';

enum PingKind { tcp, tunnel }

class PingService {
  PingService(this._native, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final NativeBridge _native;
  final DateTime Function() _clock;
  final Map<String, List<int>> _tcpHistory = <String, List<int>>{};
  final Map<String, List<int>> _tunnelHistory = <String, List<int>>{};

  static const int minRealMs = 4;

  static const Duration pingTtl = Duration(minutes: 10);

  static bool plausible(int ms) => ms >= minRealMs;

  static int medianOf(List<int> samples) {
    if (samples.isEmpty) return 0;
    final List<int> sorted = List<int>.of(samples)..sort();
    final int mid = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[mid];
    return ((sorted[mid - 1] + sorted[mid]) / 2).round();
  }

  static int? freshPingMs(
    VpnNode node, {
    DateTime? now,
    Duration ttl = pingTtl,
  }) {
    if (!plausible(node.pingMs)) return null;
    final DateTime? at = node.checkedAt;
    if (at == null) return null;
    final Duration age = (now ?? DateTime.now()).difference(at);
    if (age.isNegative || age > ttl) return null;
    return node.pingMs;
  }

  Map<String, List<int>> _historyFor(PingKind kind) =>
      kind == PingKind.tcp ? _tcpHistory : _tunnelHistory;

  List<int> historyFor(String nodeId, PingKind kind) =>
      List<int>.unmodifiable(_historyFor(kind)[nodeId] ?? const <int>[]);

  Future<VpnNode> measure(VpnNode node, {int attempts = 3}) async {
    if (attempts < 1) attempts = 1;
    final List<int> samples = <int>[];

    for (int attempt = 0; attempt < attempts; attempt++) {
      final int tcp = await _native.tcpPing(node.host, node.port, timeoutMs: 1200);
      final int icmp = tcp >= 0 ? -1 : await _native.ping(node.host, timeoutMs: 1200);
      final int sample = _sample(icmp, tcp);
      if (sample > 0) {
        samples.add(sample);
      }
      if (attempt + 1 < attempts) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }

    if (samples.isEmpty) {
      return node.copyWith(
        pingMs: 0,
        jitterMs: 0,
        stability: 0,
        checkedAt: _clock(),
      );
    }

    final List<int> history = _historyFor(PingKind.tcp)
        .putIfAbsent(node.id, () => <int>[]);
    history.add(medianOf(samples));
    if (history.length > 6) {
      history.removeAt(0);
    }
    return _derive(node, history);
  }

  VpnNode withTunnelDelay(VpnNode node, int delayMs) {
    if (!plausible(delayMs)) {
      return node;
    }
    final List<int> history = _historyFor(PingKind.tunnel)
        .putIfAbsent(node.id, () => <int>[]);
    history.add(delayMs);
    if (history.length > 6) {
      history.removeAt(0);
    }
    return _derive(node, history);
  }

  VpnNode _derive(VpnNode node, List<int> history) {
    final int ping = medianOf(history);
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
            ((jitter / math.max(ping, 40)).clamp(0.0, 0.65)) -
            ((ping / 900).clamp(0.0, 0.3)))
        .clamp(0.0, 1.0);

    return node.copyWith(
      pingMs: ping,
      jitterMs: jitter,
      stability: stability,
      checkedAt: _clock(),
    );
  }

  int _sample(int icmp, int tcp) {
    final int icmpSafe = plausible(icmp) ? icmp : -1;
    final int tcpSafe = plausible(tcp) ? tcp : -1;
    if (tcpSafe >= 0) {
      return tcpSafe;
    }
    if (icmpSafe >= 0) {
      return icmpSafe;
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

    final int workerCount =
        math.min(math.max(concurrency, 1), nodes.length);
    final List<Future<void>> workers = <Future<void>>[
      for (int i = 0; i < workerCount; i++) worker(),
    ];
    await Future.wait(workers);
    return result;
  }

  void forget(String nodeId) {
    _tcpHistory.remove(nodeId);
    _tunnelHistory.remove(nodeId);
  }
}
