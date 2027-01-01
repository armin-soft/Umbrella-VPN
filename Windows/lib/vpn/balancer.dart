import 'dart:math' as math;

import '../models/models.dart';

class SelectionResult {
  const SelectionResult({required this.node, required this.reason});

  final VpnNode? node;
  final String reason;
}

class NodeBalancer {
  NodeBalancer({
    int initialRoundRobinCursor = 0,
    this.onRoundRobinCursorChanged,
    DateTime Function()? clock,
  }) : _roundRobinIndex = initialRoundRobinCursor < 0
           ? 0
           : initialRoundRobinCursor,
       _clock = clock ?? DateTime.now;

  final void Function(int cursor)? onRoundRobinCursorChanged;
  final DateTime Function() _clock;

  static const Duration pingTtl = Duration(minutes: 10);

  int _roundRobinIndex;

  int get roundRobinCursor => _roundRobinIndex;

  void restoreRoundRobinCursor(int cursor) {
    if (cursor >= 0) {
      _roundRobinIndex = cursor;
    }
  }

  bool hasFreshPing(VpnNode node) {
    if (!node.hasPing) return false;
    final DateTime? at = node.checkedAt;
    if (at == null) return false;
    return _clock().difference(at) <= pingTtl;
  }

  String _stickyNodeId = '';
  DateTime? _stickySince;
  final Map<String, DateTime> _failures = <String, DateTime>{};

  void markFailed(String nodeId) {
    if (nodeId.isEmpty) {
      return;
    }
    _failures[nodeId] = _clock();
  }

  void markFailedNode(VpnNode node) {
    _failures[stableIdentity(node)] = _clock();
    if (node.id.isNotEmpty) {
      _failures[node.id] = _clock();
    }
  }

  bool recentlyFailed(VpnNode node, {int cooldownSeconds = 120}) {
    final DateTime? at = _failures[stableIdentity(node)] ?? _failures[node.id];
    if (at == null) {
      return false;
    }
    return _clock().difference(at).inSeconds < cooldownSeconds;
  }

  SelectionResult pick({
    required List<VpnNode> nodes,
    required SelectionMode mode,
    required String deviceSeed,
    String preferredNodeId = '',
    int stickyMinutes = 30,
    bool allowFailover = true,
    bool advanceRoundRobin = true,
    ConnectionProfile profile = ConnectionProfile.balanced,
  }) {
    final List<VpnNode> all = nodes
        .where((VpnNode node) => !node.disabled && node.host.isNotEmpty)
        .toList();
    final List<VpnNode> fresh = all
        .where((VpnNode node) => !recentlyFailed(node))
        .toList();
    final List<VpnNode> usable = fresh.isEmpty ? all : fresh;
    if (usable.isEmpty) {
      return const SelectionResult(
        node: null,
        reason: 'سرور قابل استفاده ای وجود ندارد.',
      );
    }

    switch (mode) {
      case SelectionMode.manual:
        final VpnNode? chosen = _byId(usable, preferredNodeId);
        return SelectionResult(
          node: chosen ?? _bestAuto(usable),
          reason: chosen == null
              ? 'سرور انتخابی در دسترس نبود؛ خودکار انتخاب شد.'
              : 'سرور انتخابی شما.',
        );
      case SelectionMode.roundRobin:
        final List<VpnNode> ordered = List<VpnNode>.of(usable)
          ..sort(
            (VpnNode a, VpnNode b) =>
                stableIdentity(a).compareTo(stableIdentity(b)),
          );
        final int index = _roundRobinIndex % ordered.length;
        if (advanceRoundRobin) {
          _roundRobinIndex = index + 1;
          onRoundRobinCursorChanged?.call(_roundRobinIndex);
        }
        final VpnNode node = ordered[index];
        return SelectionResult(
          node: node,
          reason: 'انتخاب گردشی برای پخش بار.',
        );
      case SelectionMode.consistentHash:
        final VpnNode node = _consistentHash(usable, deviceSeed);
        return SelectionResult(
          node: node,
          reason: 'انتخاب پایدار بر اساس هش دستگاه.',
        );
      case SelectionMode.stickySession:
        final bool sameSession =
            _stickySince != null &&
            _clock().difference(_stickySince!) <
                Duration(minutes: stickyMinutes);
        final VpnNode? sticky = _byId(usable, _stickyNodeId);
        if (sameSession && sticky != null) {
          return SelectionResult(
            node: sticky,
            reason: 'همان سرور نشست قبلی برای پایداری بیشتر.',
          );
        }
        if (allowFailover && preferredNodeId.isNotEmpty) {
          final VpnNode? preferred = _byId(usable, preferredNodeId);
          if (preferred != null &&
              hasFreshPing(preferred) &&
              preferred.stability > 0.55) {
            _stickyNodeId = preferred.id;
            _stickySince = _clock();
            return SelectionResult(
              node: preferred,
              reason: 'سرور قبلی شما پایدار بود و نگه داشته شد.',
            );
          }
        }
        final VpnNode? best = _bestAuto(usable);
        if (best != null) {
          _stickyNodeId = best.id;
          _stickySince = _clock();
        }
        return SelectionResult(
          node: best,
          reason: 'شروع نشست چسبنده با پایدارترین سرور.',
        );
      case SelectionMode.defaultProxy:
        return SelectionResult(node: usable.first, reason: 'پروکسی پیش‌فرض اشتراک انتخاب شد.');
      case SelectionMode.firstHealthy:
        final VpnNode healthy = usable.where(hasFreshPing).firstOrNull ?? usable.first;
        return SelectionResult(node: healthy, reason: 'اولین سرور سالم انتخاب شد.');
      case SelectionMode.fastest:
      case SelectionMode.gaming:
      case SelectionMode.mostStable:
      case SelectionMode.streaming:
        final List<VpnNode> measured = usable.where(hasFreshPing).toList();
        if (measured.isEmpty) {
          return SelectionResult(node: usable.first, reason: 'پینگی اندازه‌گیری نشد؛ اولین سرور سالم انتخاب شد.');
        }
        measured.sort((VpnNode a, VpnNode b) => _modeScore(mode, a).compareTo(_modeScore(mode, b)));
        return SelectionResult(node: measured.first, reason: 'سرور مناسب حالت انتخاب‌شده برگزیده شد.');
      case SelectionMode.loadBalance:
        final List<VpnNode> ordered = List<VpnNode>.of(usable)
          ..sort((VpnNode a, VpnNode b) => stableIdentity(a).compareTo(stableIdentity(b)));
        final int index = _roundRobinIndex % ordered.length;
        if (advanceRoundRobin) {
          _roundRobinIndex = index + 1;
          onRoundRobinCursorChanged?.call(_roundRobinIndex);
        }
        return SelectionResult(node: ordered[index], reason: 'پخش بار بین سرورهای سالم.');
      case SelectionMode.auto:
        final VpnNode? current = _byId(usable, preferredNodeId);
        final VpnNode? best = _bestAuto(usable);
        if (best == null) {
          final VpnNode? fallbackPinned = usable
              .where((VpnNode node) => node.favorite)
              .firstOrNull;
          return SelectionResult(
            node: fallbackPinned ?? current ?? usable.first,
            reason: 'پینگی اندازه گیری نشد؛ نزدیک ترین گزینه انتخاب شد.',
          );
        }
        if (current != null &&
            hasFreshPing(current) &&
            current.pingMs <= best.pingMs * 1.2) {
          return SelectionResult(
            node: current,
            reason: 'سرور فعلی همچنان پایدار و نزدیک به بهترین است.',
          );
        }
        return SelectionResult(
          node: best,
          reason: 'پایدارترین سرور با کمترین پینگ انتخاب شد.',
        );
    }
  }

  double _modeScore(SelectionMode mode, VpnNode node) {
    final double stability = node.stability <= 0 ? 0.35 : node.stability;
    final String proto = node.protocol.name;
    final bool udp = proto == 'hysteria2' || proto == 'tuic' || proto == 'wireguard' || proto == 'amneziawg';
    switch (mode) {
      case SelectionMode.fastest:
        return node.pingMs.toDouble();
      case SelectionMode.gaming:
        return node.pingMs + node.jitterMs * 2.0 - (udp ? 15 : 0);
      case SelectionMode.mostStable:
        return (1 - stability) * 1000 + node.jitterMs * 2.0 + node.pingMs * 0.2;
      case SelectionMode.streaming:
        return (1 - stability) * 500 + node.pingMs * 0.5 + node.jitterMs + (udp ? 40 : 0);
      default:
        return _score(node);
    }
  }

  VpnNode? _byId(List<VpnNode> nodes, String id) {
    if (id.isEmpty) {
      return null;
    }
    for (final VpnNode node in nodes) {
      if (node.id == id) {
        return node;
      }
    }
    return null;
  }

  VpnNode? _bestAuto(List<VpnNode> nodes) {
    final List<VpnNode> measured = nodes.where(hasFreshPing).toList();
    if (measured.isEmpty) {
      return null;
    }
    measured.sort((VpnNode a, VpnNode b) => _score(a).compareTo(_score(b)));
    return measured.first;
  }

  double score(VpnNode node) => _score(node);

  static const double favoriteBonusFraction = 0.15;
  static const double favoriteBonusCapMs = 30;

  double _score(VpnNode node) {
    final double stability = node.stability <= 0 ? 0.35 : node.stability;
    final double penalty = 1.6 - stability;
    final double raw = node.pingMs * penalty + node.jitterMs * 0.8;
    if (!node.favorite) return raw;
    final double bonus = math.min(
      raw * favoriteBonusFraction,
      favoriteBonusCapMs,
    );
    return raw - bonus;
  }

  static String stableIdentity(VpnNode node) {
    final Map<String, dynamic> p = node.params;
    String norm(Object? value) => '${value ?? ''}'.trim();
    String lower(Object? value) => norm(value).toLowerCase();
    String transport = lower(p['network']);
    if (transport.isEmpty) {
      final String type = lower(p['type']);
      transport =
          const <String>{
            'tcp',
            'ws',
            'grpc',
            'http',
            'h2',
            'quic',
            'httpupgrade',
            'xhttp',
            'splithttp',
            'kcp',
            'mkcp',
          }.contains(type)
          ? type
          : 'tcp';
    }
    if (transport == 'raw') transport = 'tcp';
    if (transport == 'h2') transport = 'http';
    if (transport == 'splithttp') transport = 'xhttp';
    String security = lower(p['security']);
    if (security.isEmpty && norm(p['pbk']).isNotEmpty) {
      security = 'reality';
    }
    return <String>[
      node.protocol.name,
      node.host.trim().toLowerCase().replaceAll(RegExp(r'\.+$'), ''),
      '${node.port}',
      transport,
      security,
      lower(p['sni'] ?? p['servername']),
      norm(p['path']),
      norm(p['serviceName']),
      lower(p['host']),
      lower(p['flow']),
      norm(p['id'] ?? p['uuid']),
      norm(p['password']),
      norm(p['username']),
      lower(p['method'] ?? p['cipher']),
      lower(p['plugin']),
      lower(p['obfs']),
      norm(p['obfs-password']),
      norm(p['mport']),
      norm(p['publicKey']),
      norm(p['privateKey']),
      norm(p['pbk']),
      norm(p['sid']),
      lower(p['quic']),
      lower(p['hysteriaVersion']),
      lower(p['transport']),
      norm(p['extra']),
    ].join('|');
  }

  static String stableTag(VpnNode node) =>
      'umbrella-${_fnv1aStatic(stableIdentity(node)).toRadixString(16).padLeft(8, '0')}';

  static int _fnv1aStatic(String value) {
    int hash = 0x811C9DC5;
    for (final int byte in value.codeUnits) {
      hash ^= byte & 0xFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
      hash ^= (byte >> 8) & 0xFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    hash ^= hash >> 16;
    hash = (hash * 0x7FEB352D) & 0xFFFFFFFF;
    hash ^= hash >> 15;
    return hash;
  }

  int hashScore(VpnNode node, String seed) =>
      _fnv1a('$seed|${stableIdentity(node)}');

  List<VpnNode> hashOrder(List<VpnNode> nodes, String seed) {
    final List<VpnNode> ordered = dedupeByIdentity(nodes)
      ..sort((VpnNode a, VpnNode b) {
        final int cmp = hashScore(b, seed).compareTo(hashScore(a, seed));
        return cmp != 0
            ? cmp
            : stableIdentity(a).compareTo(stableIdentity(b));
      });
    return ordered;
  }

  static List<VpnNode> dedupeByIdentity(List<VpnNode> nodes) {
    final Set<String> seen = <String>{};
    return nodes.where((VpnNode n) => seen.add(stableIdentity(n))).toList();
  }

  VpnNode _consistentHash(List<VpnNode> rawNodes, String seed) {
    final List<VpnNode> nodes = dedupeByIdentity(rawNodes);
    VpnNode? best;
    int bestScore = -1;
    for (final VpnNode node in nodes) {
      final int score = _fnv1a('$seed|${stableIdentity(node)}');
      if (score > bestScore ||
          (score == bestScore &&
              best != null &&
              stableIdentity(node).compareTo(stableIdentity(best)) < 0)) {
        best = node;
        bestScore = score;
      }
    }
    return best ?? nodes.first;
  }

  int _fnv1a(String value) {
    int hash = 0x811C9DC5;
    for (final int byte in value.codeUnits) {
      hash ^= byte & 0xFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
      hash ^= (byte >> 8) & 0xFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    hash ^= hash >> 16;
    hash = (hash * 0x7FEB352D) & 0xFFFFFFFF;
    hash ^= hash >> 15;
    return hash;
  }

  VpnNode? preview(List<VpnNode> nodes, SelectionMode mode, String seed) {
    final List<VpnNode> usable = nodes
        .where((VpnNode node) => !node.disabled)
        .toList();
    if (usable.isEmpty) {
      return null;
    }
    switch (mode) {
      case SelectionMode.consistentHash:
        return _consistentHash(usable, seed);
      case SelectionMode.roundRobin:
        final List<VpnNode> ordered = List<VpnNode>.of(usable)
          ..sort(
            (VpnNode a, VpnNode b) =>
                stableIdentity(a).compareTo(stableIdentity(b)),
          );
        return ordered[_roundRobinIndex % ordered.length];
      case SelectionMode.defaultProxy:
      case SelectionMode.firstHealthy:
        return usable.where(hasFreshPing).firstOrNull ?? usable.first;
      case SelectionMode.loadBalance:
        final List<VpnNode> ordered = List<VpnNode>.of(usable)
          ..sort((VpnNode a, VpnNode b) => stableIdentity(a).compareTo(stableIdentity(b)));
        return ordered[_roundRobinIndex % ordered.length];
      default:
        return _bestAuto(usable) ?? usable.first;
    }
  }

  void markConnected(String nodeId) {
    _stickyNodeId = nodeId;
    _stickySince = _clock();
  }
}
