import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/utils.dart';
import '../models/models.dart';

enum ShutdownKind { none, filtering, whitelist, fullCut, unknown }

class ShutdownDiagnosis {
  const ShutdownDiagnosis({
    required this.kind,
    required this.messageFa,
    this.domesticOk = false,
    this.foreignOk = false,
    this.dnsOk = false,
    this.serverOk = false,
  });

  final ShutdownKind kind;
  final String messageFa;
  final bool domesticOk;
  final bool foreignOk;
  final bool dnsOk;
  final bool serverOk;
}

class LastGoodCache {
  const LastGoodCache({
    required this.owner,
    required this.savedAt,
    required this.nodes,
    this.lastGoodNodeId = '',
  });

  final String owner;
  final DateTime savedAt;
  final List<VpnNode> nodes;
  final String lastGoodNodeId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'version': 1,
        'owner': owner,
        'savedAt': savedAt.toUtc().toIso8601String(),
        'lastGoodNodeId': lastGoodNodeId,
        'nodes': nodes.map((VpnNode node) => node.toJson()).toList(),
      };

  static LastGoodCache? decode(String? raw, {required String owner}) {
    if (raw == null || raw.trim().isEmpty || owner.isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is List) {
        final List<VpnNode> nodes = decoded
            .map((Object? item) => VpnNode.fromJson(JsonX.asMap(item)))
            .where((VpnNode node) => node.host.isNotEmpty && node.port > 0)
            .toList();
        if (nodes.isEmpty) return null;
        return LastGoodCache(
          owner: owner,
          savedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          nodes: nodes,
        );
      }
      if (decoded is! Map) return null;
      final Map<String, dynamic> map = JsonX.asMap(decoded);
      if (JsonX.text(map['owner']) != owner) return null;
      final List<VpnNode> nodes = JsonX.asList(map['nodes'])
          .map((Object? item) => VpnNode.fromJson(JsonX.asMap(item)))
          .where((VpnNode node) => node.host.isNotEmpty && node.port > 0)
          .toList();
      if (nodes.isEmpty) return null;
      return LastGoodCache(
        owner: owner,
        savedAt: DateTime.tryParse(JsonX.text(map['savedAt'])) ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        nodes: nodes,
        lastGoodNodeId: JsonX.text(map['lastGoodNodeId']),
      );
    } on Object {
      return null;
    }
  }
}

class AntiShutdown {
  const AntiShutdown._();

  static const String remoteDoh = 'https://1.1.1.1/dns-query';
  static const String directDoh = 'https://1.0.0.1/dns-query';
  static const List<String> dohResolvers = <String>[
    'https://1.1.1.1/dns-query',
    'https://1.0.0.1/dns-query',
    'https://9.9.9.9/dns-query',
  ];
  static const Duration connectBudget = Duration(minutes: 3);
  static const Duration emergencyBudget = Duration(seconds: 90);
  static const Duration poolAttemptBudget = Duration(seconds: 15);
  static const Duration directAttemptBudget = Duration(seconds: 15);

  static String ownerHash(String identity) {
    final String clean = identity.trim();
    if (clean.isEmpty) return '';
    int hash = 0x811c9dc5;
    for (final int byte in utf8.encode(clean)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    int second = 0x01000193;
    for (final int byte in utf8.encode(clean).reversed) {
      second ^= byte + 0x9e3779b9 + ((second << 6) & 0xffffffff) + (second >> 2);
      second &= 0xffffffff;
    }
    return '${hash.toRadixString(16).padLeft(8, '0')}'
        '${second.toRadixString(16).padLeft(8, '0')}';
  }

  static String _param(VpnNode node, List<String> keys) {
    for (final String key in keys) {
      final String value = '${node.params[key] ?? ''}'.trim().toLowerCase();
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static String transportOf(VpnNode node) {
    String transport = _param(node, <String>['network', 'type', 'transport']);
    if (transport == 'splithttp') transport = 'xhttp';
    if (transport == 'h2') transport = 'http';
    if (transport.isEmpty || transport == 'raw') transport = 'tcp';
    return transport;
  }

  static bool isReality(VpnNode node) =>
      _param(node, <String>['security', 'tls']) == 'reality' ||
      node.raw.toLowerCase().contains('security=reality');

  static bool hasTls(VpnNode node) {
    final String security = _param(node, <String>['security', 'tls']);
    if (security == 'tls' || security == 'reality') return true;
    return node.protocol == NodeProtocol.trojan ||
        node.protocol == NodeProtocol.hysteria2 ||
        node.protocol == NodeProtocol.tuic ||
        node.protocol == NodeProtocol.anytls ||
        node.protocol == NodeProtocol.naive ||
        node.protocol.name == 'shadowtls';
  }

  static int tier(VpnNode node) {
    if (node.protocol.name == 'shadowtls') return 4;
    if (node.protocol.name == 'hysteria') return 9;
    final String transport = transportOf(node);
    final bool reality = isReality(node);
    final bool xhttp = transport == 'xhttp';
    if (reality && xhttp) return 0;
    if (reality) return 1;
    if (xhttp && hasTls(node)) return 2;
    switch (node.protocol.name) {
      case 'hysteria2':
        return 3;
      case 'tuic':
      case 'anytls':
      case 'naive':
        return 4;
      case 'vless':
      case 'vmess':
      case 'trojan':
        if (hasTls(node) &&
            <String>['ws', 'grpc', 'http', 'httpupgrade'].contains(transport)) {
          return 5;
        }
        return hasTls(node) ? 6 : 9;
      case 'amnezia':
        return 7;
      case 'wireguard':
      case 'mieru':
        return 8;
      case 'shadowsocks':
      case 'ssh':
      case 'snell':
        return 9;
      case 'socks':
      case 'http':
      case 'clash':
        return 10;
      default:
        return 9;
    }
  }

  static String familyLabelFa(VpnNode node) {
    final String transport = transportOf(node);
    if (isReality(node) && transport == 'xhttp') {
      return 'ریالیتی با ایکس اچ تی تی پی';
    }
    if (isReality(node)) return 'ریالیتی';
    if (transport == 'xhttp') return 'ایکس اچ تی تی پی';
    return node.protocol.label;
  }

  static List<VpnNode> orderNodes(
    List<VpnNode> nodes, {
    String lastGoodNodeId = '',
    Set<String> failedIds = const <String>{},
  }) {
    final Map<String, int> original = <String, int>{
      for (int i = 0; i < nodes.length; i++) nodes[i].id: i,
    };
    final List<VpnNode> ordered = List<VpnNode>.of(nodes);
    ordered.sort((VpnNode a, VpnNode b) {
      final bool aEmergency = a.sourceId.startsWith('emergency-');
      final bool bEmergency = b.sourceId.startsWith('emergency-');
      if (aEmergency != bEmergency) return aEmergency ? 1 : -1;
      final bool aFailed = failedIds.contains(a.id);
      final bool bFailed = failedIds.contains(b.id);
      if (aFailed != bFailed) return aFailed ? 1 : -1;
      final bool aGood = a.id == lastGoodNodeId;
      final bool bGood = b.id == lastGoodNodeId;
      if (aGood != bGood) return aGood ? -1 : 1;
      final int tierCmp = tier(a).compareTo(tier(b));
      if (tierCmp != 0) return tierCmp;
      final bool a443 = a.port == 443;
      final bool b443 = b.port == 443;
      if (a443 != b443) return a443 ? -1 : 1;
      final bool aIp = InternetAddress.tryParse(a.host) != null;
      final bool bIp = InternetAddress.tryParse(b.host) != null;
      if (aIp != bIp) return aIp ? -1 : 1;
      if (a.hasPing != b.hasPing) return a.hasPing ? -1 : 1;
      if (a.hasPing && b.hasPing && a.pingMs != b.pingMs) {
        return a.pingMs.compareTo(b.pingMs);
      }
      return (original[a.id] ?? 0).compareTo(original[b.id] ?? 0);
    });
    return ordered;
  }

  static List<String> endpointKeys(List<VpnNode> nodes) {
    final Set<String> keys = <String>{};
    for (final VpnNode node in nodes) {
      final String sni = _param(node, <String>['sni', 'servername', 'peer']);
      keys.add(
        '${node.protocol.name}|${node.host.toLowerCase()}|${node.port}|'
        '${transportOf(node)}|$sni',
      );
    }
    return keys.toList()..sort();
  }

  static List<String> parseDohAnswers(Object? decoded) {
    final Set<String> addresses = <String>{};
    if (decoded is! Map) return const <String>[];
    final Object? answers = decoded['Answer'];
    if (answers is! List) return const <String>[];
    for (final Object? item in answers) {
      if (item is! Map) continue;
      final int type = item['type'] is num ? (item['type'] as num).toInt() : 0;
      if (type != 1 && type != 28) continue;
      final String data = '${item['data'] ?? ''}'.trim();
      final InternetAddress? ip = InternetAddress.tryParse(data);
      if (ip == null || ip.isLoopback || ip.isLinkLocal || ip.isMulticast) {
        continue;
      }
      if (data == '0.0.0.0' || data == '::') continue;
      if (data.startsWith('10.10.34.')) continue;
      if (data.toLowerCase().startsWith('2001:4188:2:600:10:10:34:')) {
        continue;
      }
      addresses.add(ip.address);
    }
    final List<String> sorted = addresses.toList()
      ..sort((String a, String b) {
        final bool aV4 = InternetAddress.tryParse(a)?.type ==
            InternetAddressType.IPv4;
        final bool bV4 = InternetAddress.tryParse(b)?.type ==
            InternetAddressType.IPv4;
        if (aV4 != bV4) return aV4 ? -1 : 1;
        return a.compareTo(b);
      });
    return sorted;
  }

  static Future<List<String>> resolveViaDoh(
    String host, {
    Duration timeout = const Duration(milliseconds: 2500),
    Future<Object?> Function(Uri uri)? fetchJson,
  }) async {
    final String clean = host.trim().toLowerCase();
    if (clean.isEmpty || InternetAddress.tryParse(clean) != null) {
      return const <String>[];
    }
    final Set<String> found = <String>{};
    for (final String resolver in dohResolvers) {
      if (found.length >= 4) break;
      for (final String type in <String>['A', 'AAAA']) {
        try {
          final Uri uri = Uri.parse(
            '$resolver?name=${Uri.encodeQueryComponent(clean)}&type=$type',
          );
          final Object? decoded = fetchJson != null
              ? await fetchJson(uri).timeout(timeout)
              : await _fetchDohJson(uri, timeout);
          found.addAll(parseDohAnswers(decoded));
        } on Object {
          continue;
        }
      }
    }
    return parseDohAnswers(<String, dynamic>{
      'Answer': <Map<String, dynamic>>[
        for (final String address in found)
          <String, dynamic>{
            'type': address.contains(':') ? 28 : 1,
            'data': address,
          },
      ],
    });
  }

  static Future<Object?> _fetchDohJson(Uri uri, Duration timeout) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = (Uri _) => 'DIRECT';
    try {
      final HttpClientRequest request =
          await client.getUrl(uri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
      request.headers.set(HttpHeaders.userAgentHeader, 'UmbrellaVPN');
      final HttpClientResponse response =
          await request.close().timeout(timeout);
      if (response.statusCode != 200) return null;
      final String body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);
      if (body.length > 65536) return null;
      return jsonDecode(body);
    } finally {
      client.close(force: true);
    }
  }

  static ShutdownDiagnosis classify({
    required bool interfaceOnline,
    required bool domesticOk,
    required bool foreignOk,
    required bool dnsOk,
    required bool serverOk,
    required int attempted,
  }) {
    final String tried = attempted > 0
        ? 'هر ${Fa.num(attempted)} مسیر اشتراک با تست واقعی داده آزمایش شد و هیچ کدام پاسخ نداد. '
        : '';
    if (!interfaceOnline || (!domesticOk && !foreignOk && !dnsOk && !serverOk)) {
      return ShutdownDiagnosis(
        kind: ShutdownKind.fullCut,
        domesticOk: domesticOk,
        foreignOk: foreignOk,
        dnsOk: dnsOk,
        serverOk: serverOk,
        messageFa:
            '$tried' 'به نظر می رسد اینترنت به طور کامل قطع است؛ نه سایت داخلی پاسخ می دهد، نه خارجی و نه سرور آمبرلا. '
            'با یک سرور خارجی در قطع کامل اتصال ممکن نیست. تلاش متوقف شد تا در حالت «در حال اتصال» نماند؛ '
            'به محض برگشتن اینترنت دوباره وصل شوید.',
      );
    }
    if (domesticOk && !foreignOk && !serverOk) {
      return ShutdownDiagnosis(
        kind: ShutdownKind.whitelist,
        domesticOk: domesticOk,
        foreignOk: foreignOk,
        dnsOk: dnsOk,
        serverOk: serverOk,
        messageFa:
            '$tried' 'به نظر می رسد اینترنت به فهرست سفید محدود شده است؛ سایت داخلی باز می شود ولی مسیر خارجی و سرور آمبرلا در دسترس نیست. '
            'با یک سرور خارجی در این حالت اتصال ممکن نیست. تلاش متوقف شد؛ به محض باز شدن مسیر خارجی دوباره وصل شوید.',
      );
    }
    if (!dnsOk && (domesticOk || foreignOk || serverOk)) {
      return ShutdownDiagnosis(
        kind: ShutdownKind.filtering,
        domesticOk: domesticOk,
        foreignOk: foreignOk,
        dnsOk: dnsOk,
        serverOk: serverOk,
        messageFa:
            '$tried' 'دی ان اس در این شبکه پاسخ سالم نمی دهد و احتمال فیلترینگ دی ان اس هست؛ '
            'نشانی های ذخیره شده و دی ان اس امن هم آزمایش شدند ولی تونل ساخته نشد. چند دقیقه بعد یا با شبکه دیگر دوباره تلاش کنید.',
      );
    }
    if (serverOk || foreignOk) {
      return ShutdownDiagnosis(
        kind: ShutdownKind.filtering,
        domesticOk: domesticOk,
        foreignOk: foreignOk,
        dnsOk: dnsOk,
        serverOk: serverOk,
        messageFa:
            '$tried' 'سرور یا مسیر خارجی از این شبکه دیده می شود ولی داده از تونل رد نشد؛ '
            'احتمال فیلترینگ پروتکل یا اختلال سرور هست. تلاش متوقف شد؛ چند دقیقه بعد دوباره وصل شوید.',
      );
    }
    return ShutdownDiagnosis(
      kind: ShutdownKind.unknown,
      domesticOk: domesticOk,
      foreignOk: foreignOk,
      dnsOk: dnsOk,
      serverOk: serverOk,
      messageFa:
          '$tried' 'علت دقیق مشخص نشد؛ تلاش متوقف شد تا در حالت «در حال اتصال» نماند. '
          'شبکه را عوض کنید یا چند دقیقه بعد دوباره تلاش کنید.',
    );
  }

  static String statusFa({
    required bool enabled,
    required int nodeCount,
    required int endpointCount,
    DateTime? cacheSavedAt,
    ShutdownKind lastKind = ShutdownKind.none,
  }) {
    if (!enabled) return 'حالت اینترنت ملی خاموش است.';
    final List<String> parts = <String>[
      'حالت اینترنت ملی روشن است',
      '${Fa.num(nodeCount)} مسیر و ${Fa.num(endpointCount)} ورودی از اشتراک آماده است',
      'ترتیب آزمایش: ریالیتی، ایکس اچ تی تی پی، هیستریا و بقیه پروتکل ها با تست واقعی داده',
      'دی ان اس امن داخل تونل فعال است',
    ];
    if (cacheSavedAt != null &&
        cacheSavedAt.millisecondsSinceEpoch > 0) {
      parts.add(
        'آخرین پیکربندی سالم ذخیره شده: ${Fa.relative(cacheSavedAt)}',
      );
    }
    if (lastKind == ShutdownKind.whitelist) {
      parts.add('آخرین تشخیص: محدودیت فهرست سفید');
    } else if (lastKind == ShutdownKind.fullCut) {
      parts.add('آخرین تشخیص: قطع کامل اینترنت');
    } else if (lastKind == ShutdownKind.filtering) {
      parts.add('آخرین تشخیص: فیلترینگ یا اختلال مسیر');
    }
    return '${parts.join('؛ ')}.';
  }
}

class RelayVariants {
  const RelayVariants._();

  static const String relayHost = '87.107.104.102';
  static const Map<int, int> mappedPorts = <int, int>{
    443: 20443,
    80: 20080,
  };
  static const Set<int> samePorts = <int>{
    18080,
    20997,
    28738,
    32376,
    42885,
    55240,
  };

  static const Set<String> relayHosts = <String>{
    '87.107.104.102',
    '87.107.104.94',
    '194.60.231.214',
  };

  static bool isRelay(VpnNode node) => node.sourceId.startsWith('relay-');

  static bool isSubscriptionRelay(VpnNode node) =>
      isRelay(node) ||
      relayHosts.contains(node.host.trim()) ||
      node.name.contains('رله ایران') ||
      node.name.contains('(رله');

  static bool allowed(VpnNode node, bool nationalInternetMode) =>
      nationalInternetMode || !isSubscriptionRelay(node);

  static int? relayPort(int port) =>
      mappedPorts[port] ?? (samePorts.contains(port) ? port : null);

  static VpnNode? of(VpnNode node) {
    if (isRelay(node) || node.disabled) return null;
    final int? port = relayPort(node.port);
    if (port == null) return null;
    final String raw = rewriteLink(node.raw, port);
    if (raw.isEmpty) return null;
    return VpnNode(
      id: '${node.id}§relay',
      name: '${node.name} (رله ایران)',
      protocol: node.protocol,
      host: relayHost,
      port: port,
      sourceId: 'relay-${node.sourceId}',
      params: node.params,
      favorite: node.favorite,
      raw: raw,
    );
  }

  static String rewriteLink(String raw, int port) {
    final String link = raw.trim();
    if (link.isEmpty) return '';
    if (link.startsWith('{')) {
      try {
        final Object? decoded = jsonDecode(link);
        if (decoded is Map<String, dynamic>) {
          final Map<String, dynamic> copy = Map<String, dynamic>.of(decoded);
          bool changed = false;
          for (final String key in <String>['server', 'address', 'add']) {
            if (copy[key] is String) {
              copy[key] = relayHost;
              changed = true;
            }
          }
          for (final String key in <String>['server_port', 'port']) {
            if (copy[key] != null) {
              copy[key] = port;
              changed = true;
            }
          }
          return changed ? jsonEncode(copy) : '';
        }
      } on Object {
        return '';
      }
      return '';
    }
    final int sep = link.indexOf('://');
    if (sep < 0) return '';
    final String scheme = link.substring(0, sep).toLowerCase();
    if (scheme == 'vmess' || scheme == 'svmess') {
      String payload = link.substring(sep + 3);
      String fragment = '';
      final int hash = payload.indexOf('#');
      if (hash >= 0) {
        fragment = payload.substring(hash);
        payload = payload.substring(0, hash);
      }
      try {
        final Object? decoded =
            jsonDecode(utf8.decode(base64.decode(base64.normalize(payload))));
        if (decoded is! Map<String, dynamic>) return '';
        final Map<String, dynamic> copy = Map<String, dynamic>.of(decoded)
          ..['add'] = relayHost
          ..['port'] = '$port';
        return '$scheme://${base64.encode(utf8.encode(jsonEncode(copy)))}$fragment';
      } on Object {
        return '';
      }
    }
    final Uri? uri = Uri.tryParse(link);
    if (uri == null || uri.host.isEmpty) return '';
    return uri.replace(host: relayHost, port: port).toString();
  }
}
