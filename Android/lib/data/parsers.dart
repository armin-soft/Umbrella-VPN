import 'dart:convert';

import 'package:yaml/yaml.dart';

import '../core/utils.dart';
import '../models/models.dart';

class ParseReport {
  ParseReport({
    List<VpnNode>? nodes,
    List<String>? problems,
    this.sourceId = '',
  })  : nodes = nodes ?? <VpnNode>[],
        problems = problems ?? <String>[];

  final String sourceId;
  final List<VpnNode> nodes;
  final List<String> problems;

  int get count => nodes.length;

  void merge(ParseReport other) {
    nodes.addAll(other.nodes);
    problems.addAll(other.problems);
  }
}

class SubscriptionParser {
  const SubscriptionParser._();

  static ParseReport parse(String body, SubscriptionSource source) {
    final String trimmed = body.trim();
    if (trimmed.isEmpty) {
      return ParseReport(
        sourceId: source.id,
        problems: <String>['پاسخ خالی بود.'],
      );
    }
    switch (source.format) {
      case SubscriptionFormat.xray:
        return _parseXray(trimmed, source.id);
      case SubscriptionFormat.clash:
        if (trimmed.startsWith('{')) {
          final ParseReport singbox = parseSingBox(trimmed, source.id);
          if (singbox.nodes.isNotEmpty) {
            return singbox;
          }
        }
        return _parseClash(trimmed, source.id);
      case SubscriptionFormat.wireguard:
        return _parseWireguard(trimmed, source.id);
      case SubscriptionFormat.amnezia:
        return _parseAmnezia(trimmed, source.id);
      case SubscriptionFormat.mieru:
        return _parseMieru(trimmed, source.id);
    }
  }

  static ParseReport parseAuto(String body, String sourceId) {
    final String trimmed = body.trim();
    if (trimmed.isEmpty) {
      return ParseReport(
        sourceId: sourceId,
        problems: <String>['پاسخ سرور خالی بود.'],
      );
    }
    final List<ParseReport> attempts = <ParseReport>[
      _parseXray(trimmed, sourceId),
      parseSingBox(trimmed, sourceId),
      _parseClash(trimmed, sourceId),
      _parseWireguard(trimmed, sourceId),
      _parseMieru(trimmed, sourceId),
      _parseOpenVpnProfile(trimmed, sourceId),
    ];
    final ParseReport merged = ParseReport(sourceId: sourceId);
    final Set<String> seenIds = <String>{};
    for (final ParseReport attempt in attempts) {
      for (final VpnNode node in attempt.nodes) {
        if (!seenIds.add(node.id)) {
          continue;
        }
        merged.nodes.add(node);
      }
    }
    if (merged.nodes.isEmpty) {
      if (SubscriptionHeaders.looksLikeOpenVpn(trimmed)) {
        merged.problems
            .add('پیکربندی اوپن وی پی ان خوانده نشد؛ سرور معتبر در آن پیدا نشد.');
        return merged;
      }
      for (final ParseReport attempt in attempts) {
        for (final String problem in attempt.problems) {
          if (!merged.problems.contains(problem)) {
            merged.problems.add(problem);
          }
        }
        if (merged.problems.length >= 3) {
          break;
        }
      }
      if (merged.problems.isEmpty) {
        merged.problems.add('هیچ سروری در اشتراک پیدا نشد.');
      }
    }
    return merged;
  }

  static bool looksLikeHtml(String raw) {
    final String head = raw.trimLeft().toLowerCase();
    return head.startsWith('<!doctype html') || head.startsWith('<html');
  }

  static ParseReport _parseXray(String body, String sourceId) {
    final ParseReport report = ParseReport(sourceId: sourceId);
    if (looksLikeHtml(body)) {
      report.problems.add('پاسخ اشتراک صفحه وب بود، نه فهرست سرور.');
      return report;
    }
    String text = body.startsWith('\uFEFF') ? body.substring(1) : body;
    if (!text.contains('://')) {
      final String? decoded = B64.tryDecode(text);
      if (decoded != null && decoded.contains('://')) {
        text = decoded;
      }
    } else {
      final List<String> activeLines = const LineSplitter()
          .convert(text)
          .map((String line) => line.trim())
          .where((String line) =>
              line.isNotEmpty &&
              !line.startsWith('#') &&
              !line.startsWith('//'))
          .toList();
      if (activeLines.isNotEmpty &&
          activeLines.every((String line) => !line.contains('://'))) {
        final String? decoded = B64.tryDecode(activeLines.join());
        if (decoded != null && decoded.contains('://')) {
          text = decoded;
        }
      }
    }

    if (text.trimLeft().startsWith('{') || text.trimLeft().startsWith('[')) {
      final Object? json = _tryJson(text);
      final List<String> uris = <String>[];
      _collectUris(json, uris);
      if (uris.isNotEmpty) {
        text = uris.join('\n');
      }
    }

    int index = 0;
    for (final String line in const LineSplitter().convert(text)) {
      final String uri = line.trim();
      if (uri.isEmpty ||
          uri.startsWith('#') ||
          uri.startsWith('//') ||
          !uri.contains('://')) {
        continue;
      }
      if (_isInfoPlaceholderUri(uri)) {
        continue;
      }
      index++;
      final VpnNode? node = parseUri(uri, sourceId, index);
      if (node == null) {
        report.problems.add('لینک شماره ${Fa.num(index)} خوانده نشد.');
        continue;
      }
      report.nodes.add(node);
    }
    if (report.nodes.isEmpty) {
      if (SubscriptionHeaders.looksLikeOpenVpn(body)) {
        report.problems.add('پیکربندی اوپن وی پی ان خوانده نشد؛ سرور معتبر در آن پیدا نشد.');
        return report;
      }
      if (report.problems.isEmpty) {
        report.problems.add('هیچ سروری در این اشتراک پیدا نشد.');
      }
    }
    return report;
  }

  static bool _isInfoPlaceholderUri(String uri) =>
      uri.toLowerCase().contains('fake_ip_for_sub_link');

  static void _collectUris(Object? value, List<String> out, [int depth = 0]) {
    if (depth > 24 || out.length >= 4096) {
      return;
    }
    if (value is String) {
      if (value.contains('://')) {
        out.add(value);
      }
      return;
    }
    if (value is Map) {
      for (final Object? item in value.values) {
        _collectUris(item, out, depth + 1);
      }
      return;
    }
    if (value is List) {
      for (final Object? item in value) {
        _collectUris(item, out, depth + 1);
      }
    }
  }

  static VpnNode? parseUri(String uri, String sourceId, [int index = 0]) {
    try {
      final String trimmed = uri.trim();
      final int sep = trimmed.indexOf('://');
      if (sep <= 0 || _isInfoPlaceholderUri(trimmed)) {
        return null;
      }
      final String scheme = trimmed.substring(0, sep).toLowerCase();
      final String payload = trimmed.substring(sep + 3);
      final int hash = payload.indexOf('#');
      final String fragment = hash < 0 ? '' : payload.substring(hash + 1);
      final String withoutFragment =
          hash < 0 ? payload : payload.substring(0, hash);
      final String name = fragment.isEmpty ? '' : _decode(fragment).trim();
      final String rawLink = fragment.isEmpty
          ? '$scheme://$withoutFragment'
          : '$scheme://$withoutFragment#$fragment';

      switch (scheme) {
        case 'ovpn':
        case 'zedsecure':
        case 'vpn':
        case 'tor':
        case 'slipnet':
        case 'slipnet-enc':
          return _parseCoreBlobLink(
            scheme,
            withoutFragment,
            name,
            sourceId,
            index,
            rawLink: rawLink,
          );
        case 'dnst':
        case 'masterdns':
        case 'soar':
          return _parseCoreBlobLink(
                scheme,
                withoutFragment,
                name,
                sourceId,
                index,
                rawLink: rawLink,
              ) ??
              _parseStandard(
                scheme,
                withoutFragment,
                name,
                sourceId,
                index,
                rawLink: rawLink,
              );
        case 'vless':
        case 'svless':
        case 'trojan':
        case 'strojan':
        case 'hysteria2':
        case 'hy2':
        case 'hysteria':
        case 'tuic':
        case 'socks':
        case 'socks5':
        case 'socks4':
        case 'socks4a':
        case 'http':
        case 'https':
        case 'shadowtls':
        case 'snell':
        case 'ss':
        case 'ssh':
        case 'naive':
        case 'naive+https':
        case 'naive+quic':
        case 'anytls':
        case 'wg':
        case 'wireguard':
        case 'awg':
        case 'mieru':
        case 'mierus':
        case 'juicity':
        case 'gooserelay':
        case 'ssconf':
        case 'direct':
        case 'xdirect':
        case 'dnstt':
        case 'masque':
        case 'sq':
        case 'shadowquic':
        case 'sstp':
        case 'openconnect':
        case 'xvless':
        case 'xtrojan':
        case 'phttp':
        case 'phttps':
        case 'socks5h':
          return _parseStandard(
            scheme,
            withoutFragment,
            name,
            sourceId,
            index,
            rawLink: rawLink,
          );
        case 'vmess':
        case 'xvmess':
        case 'svmess':
          return _parseVmess(
            withoutFragment,
            name,
            sourceId,
            index,
            scheme: scheme,
            rawLink: rawLink,
          );
        default:
          return null;
      }
    } on Object {
      return null;
    }
  }

  static ParseReport _parseOpenVpnProfile(String body, String sourceId) {
    final ParseReport report = ParseReport(sourceId: sourceId);
    String profile = body.trim();
    if (!SubscriptionHeaders.looksLikeOpenVpn(profile)) {
      final String? decoded = B64.tryDecode(profile);
      if (decoded == null || !SubscriptionHeaders.looksLikeOpenVpn(decoded)) {
        return report;
      }
      profile = decoded.trim();
    }
    final RegExpMatch? remote = RegExp(
      r'^\s*remote\s+(\[[^\]]+\]|\S+)(?:\s+(\d+))?',
      multiLine: true,
    ).firstMatch(profile);
    if (remote == null) {
      report.problems.add('پیکربندی اوپن وی پی ان سرور معتبر ندارد.');
      return report;
    }
    final String host = remote.group(1)!.replaceAll(RegExp(r'^\[|\]$'), '');
    final int port = int.tryParse(remote.group(2) ?? '') ?? 1194;
    report.nodes.add(
      VpnNode(
        id: stableId('$sourceId|ovpn-profile|$host|$port|${profile.length}'),
        name: 'اوپن وی پی ان $host',
        protocol: NodeProtocol.openvpn,
        host: host,
        port: port,
        sourceId: sourceId,
        params: <String, dynamic>{'profile': 'ovpn'},
        raw: 'ovpn://${B64.encode(profile)}',
      ),
    );
    return report;
  }

  static List<dynamic> _hostPortParts(String value, int defaultPort) {
    String text = value.trim();
    if (text.isEmpty) return <dynamic>['', defaultPort];
    final Uri? uri = Uri.tryParse(text.contains('://') ? text : '//$text');
    if (uri != null && uri.host.isNotEmpty) {
      return <dynamic>[uri.host, uri.hasPort ? uri.port : defaultPort];
    }
    text = text.split('/').first.split('?').first;
    if (text.startsWith('[')) {
      final int end = text.indexOf(']');
      if (end > 0) {
        final String host = text.substring(1, end);
        final int port = text.length > end + 2
            ? int.tryParse(text.substring(end + 2)) ?? defaultPort
            : defaultPort;
        return <dynamic>[host, port];
      }
    }
    final int colon = text.lastIndexOf(':');
    if (colon > 0 && text.indexOf(':') == colon) {
      return <dynamic>[
        text.substring(0, colon),
        int.tryParse(text.substring(colon + 1)) ?? defaultPort,
      ];
    }
    return <dynamic>[text, defaultPort];
  }

  static int _defaultPortForType(String type) {
    switch (type) {
      case 'ssh':
        return 22;
      case 'socks':
      case 'socks4':
      case 'socks4a':
      case 'socks5':
      case 'socks5h':
        return 1080;
      case 'http':
      case 'phttp':
        return 80;
      case 'wireguard':
      case 'awg':
      case 'amnezia':
        return 51820;
      case 'openvpn':
      case 'openvpn-client':
        return 1194;
      case 'ikev2':
      case 'ikev2-client':
        return 500;
      case 'dnstt':
      case 'masterdns':
      case 'soar':
      case 'slipnet':
      case 'dnst':
        return 53;
      case 'tor':
        return 9050;
      case 'snell':
        return 8388;
      case 'ovpn':
        return 1194;
      case 'zedsecure':
        return 500;
      case 'dnstt':
      case 'dnst':
      case 'masterdns':
      case 'soar':
      case 'slipnet':
        return 53;
      case 'tor':
        return 9050;
      case 'socks5h':
        return 1080;
      case 'phttp':
        return 80;
      case 'phttps':
      case 'juicity':
      case 'sq':
      case 'shadowquic':
      case 'openconnect':
      case 'sstp':
      case 'masque':
      case 'ssconf':
      case 'direct':
      case 'xdirect':
      case 'gooserelay':
        return 443;
      default:
        return 443;
    }
  }

  static List<dynamic> _fallbackHostPort(
    Map<String, dynamic> proxy,
    String type,
  ) {
    String host = JsonX.text(
      proxy['server'] ??
          proxy['address'] ??
          proxy['domain'] ??
          proxy['endpoint'] ??
          proxy['remote'] ??
          proxy['hostname'] ??
          proxy['control_url'] ??
          proxy['url'] ??
          proxy['server_name'] ??
          proxy['sni'],
    );
    int port = JsonX.integer(
      proxy['server_port'] ?? proxy['port'] ?? proxy['endpoint_port'],
    );
    for (final String key in <String>['remotes', 'peers', 'endpoints']) {
      if (host.isNotEmpty && port > 0) break;
      final List<dynamic> values = JsonX.asList(proxy[key]);
      if (values.isEmpty) continue;
      final Object? first = values.first;
      if (first is Map) {
        final Map<String, dynamic> map = JsonX.asMap(first);
        if (host.isEmpty) {
          host = JsonX.text(map['address'] ?? map['server'] ?? map['endpoint']);
        }
        if (port <= 0) {
          port = JsonX.integer(map['port'] ?? map['server_port']);
        }
      } else if (host.isEmpty) {
        final List<dynamic> parts = _hostPortParts(
          JsonX.text(first),
          _defaultPortForType(type),
        );
        host = parts[0] as String;
        port = parts[1] as int;
      }
    }
    if (host.contains('://')) {
      final List<dynamic> parts = _hostPortParts(
        host,
        port > 0 ? port : _defaultPortForType(type),
      );
      host = parts[0] as String;
      if (port <= 0) port = parts[1] as int;
    }
    const Set<String> placeholderTypes = <String>{
      'tor', 'tailscale', 'direct', 'openvpn', 'openvpn-client',
      'openconnect', 'sstp', 'sstp-client', 'ikev2', 'ikev2-client',
      'masque', 'masque-client', 'dnstt', 'masterdns', 'soar', 'slipnet',
      'dnst', 'gooserelay', 'ssconf', 'trusttunnel', 'juicity',
      'shadowquic', 'sq',
    };
    if (host.isEmpty && placeholderTypes.contains(type)) {
      host = '${type.replaceAll('-client', '')}.local';
    }
    if (port <= 0 || port > 65535) port = _defaultPortForType(type);
    return <dynamic>[host, port];
  }

  static VpnNode? _parseCoreBlobLink(
    String scheme,
    String payload,
    String name,
    String sourceId,
    int index, {
    required String rawLink,
  }) {
    final int queryStart = payload.indexOf('?');
    final String body = queryStart < 0 ? payload : payload.substring(0, queryStart);
    final Map<String, String> query = queryStart < 0
        ? <String, String>{}
        : Uri.splitQueryString(payload.substring(queryStart + 1));
    final Map<String, dynamic> params = <String, dynamic>{...query};

    VpnNode node(
      NodeProtocol protocol,
      String host,
      int port,
      String title,
    ) {
      return VpnNode(
        id: stableId('$sourceId|$scheme|$payload|$name'),
        name: name.isNotEmpty ? name : '$title $host',
        protocol: protocol,
        host: host,
        port: port,
        sourceId: sourceId,
        params: params,
        raw: rawLink,
      );
    }

    if (scheme == 'tor') {
      return node(NodeProtocol.tor, 'tor.local', 9050, 'تور');
    }
    if (scheme == 'slipnet-enc') {
      return null;
    }
    if (scheme == 'ovpn') {
      final String? profile = B64.tryDecode(_decode(body));
      if (profile == null) return null;
      final RegExpMatch? remote = RegExp(
        r'^\s*remote\s+(\[[^\]]+\]|\S+)(?:\s+(\d+))?',
        multiLine: true,
      ).firstMatch(profile);
      if (remote == null) return null;
      params['username'] = query['user'] ?? query['username'] ?? '';
      params['password'] = query['pass'] ?? query['password'] ?? '';
      return node(
        NodeProtocol.openvpn,
        remote.group(1)!.replaceAll(RegExp(r'^\[|\]$'), ''),
        int.tryParse(remote.group(2) ?? '') ?? 1194,
        'اوپن وی پی ان',
      );
    }
    if (scheme == 'zedsecure') {
      final String? decoded = B64.tryDecode(_decode(body));
      final Object? json = decoded == null ? null : _tryJson(decoded);
      if (json is! Map) return null;
      final Map<String, dynamic> data = JsonX.asMap(json);
      final Map<String, dynamic> source = JsonX.asMap(data['s']);
      if (JsonX.text(source['kind']).toLowerCase() != 'ikev2') return null;
      final Map<String, dynamic> settings = JsonX.asMap(source['settings']);
      final String server = JsonX.text(settings['server'])
          .replaceAll(RegExp(r'^\[|\]$'), '');
      if (server.isEmpty) return null;
      params['username'] = JsonX.text(settings['username']);
      params['password'] = JsonX.text(settings['password']);
      params['psk'] = JsonX.text(settings['psk']);
      params['authType'] = JsonX.text(settings['authType']);
      final String payloadName = JsonX.text(data['n']);
      return VpnNode(
        id: stableId('$sourceId|$scheme|$payload'),
        name: name.isNotEmpty
            ? name
            : (payloadName.isNotEmpty ? payloadName : 'آی کی ای وی دو $server'),
        protocol: NodeProtocol.ikev2,
        host: server,
        port: 500,
        sourceId: sourceId,
        params: params,
        raw: rawLink,
      );
    }
    if (scheme == 'vpn') {
      final String? decoded = B64.tryDecode(_decode(body));
      String host = 'amnezia.local';
      int port = 51820;
      String label = name;
      if (decoded != null) {
        final RegExpMatch? endpoint = RegExp(
          r'Endpoint\s*=\s*(\[[^\]]+\]|[^\s:]+)(?::(\d+))?',
          caseSensitive: false,
        ).firstMatch(decoded);
        if (endpoint != null) {
          host = endpoint.group(1)!.replaceAll(RegExp(r'^\[|\]$'), '');
          port = int.tryParse(endpoint.group(2) ?? '') ?? port;
        }
        final Object? json = _tryJson(decoded);
        if (json is Map) {
          final Map<String, dynamic> data = JsonX.asMap(json);
          final String hostName = JsonX.text(data['hostName'] ?? data['hostname']);
          if (host == 'amnezia.local' && hostName.isNotEmpty) host = hostName;
          if (label.isEmpty) label = JsonX.text(data['name'] ?? data['description']);
        }
      }
      return VpnNode(
        id: stableId('$sourceId|$scheme|$payload'),
        name: label.isNotEmpty ? label : 'آمنزیا $host',
        protocol: NodeProtocol.amnezia,
        host: host,
        port: port,
        sourceId: sourceId,
        params: params,
        raw: rawLink,
      );
    }
    if (scheme == 'slipnet') {
      final String? decoded = B64.tryDecode(_decode(body));
      if (decoded == null) return null;
      String host = 'slipnet.local';
      for (final String field in decoded.split('|')) {
        final String value = field.trim();
        if (RegExp(r'^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$').hasMatch(value)) {
          host = value;
          break;
        }
      }
      return node(NodeProtocol.dnsTunnel, host, 53, 'تونل دی ان اس');
    }
    if (scheme == 'dnst' || scheme == 'masterdns' || scheme == 'soar') {
      if (body.contains('@') || body.contains('.')) return null;
      final String? decoded = B64.tryDecode(_decode(body));
      if (decoded == null) return null;
      String host = '$scheme.local';
      String label = name;
      final Object? json = _tryJson(decoded);
      if (json is Map) {
        final Map<String, dynamic> data = JsonX.asMap(json);
        final Map<String, dynamic> profile = JsonX.asMap(data['profile']);
        final Map<String, dynamic> server = JsonX.asMap(profile['server']);
        final Map<String, dynamic> transport = JsonX.asMap(data['transport']);
        host = JsonX.text(
          data['domain'] ??
              transport['domain'] ??
              server['domain'] ??
              profile['domain'],
          host,
        );
        if (label.isEmpty) {
          label = JsonX.text(data['tag'] ?? data['name'] ?? profile['name']);
        }
      }
      return VpnNode(
        id: stableId('$sourceId|$scheme|$payload'),
        name: label.isNotEmpty ? label : 'تونل دی ان اس $host',
        protocol: NodeProtocol.dnsTunnel,
        host: host,
        port: 53,
        sourceId: sourceId,
        params: params,
        raw: rawLink,
      );
    }
    return null;
  }

  static String _decode(String value) {
    try {
      return Uri.decodeComponent(value);
    } on ArgumentError {
      return value;
    } on FormatException {
      return value;
    }
  }

  static Uri? _tryParseShareUri(String scheme, String decoded) {
    final Uri? direct = Uri.tryParse('$scheme://$decoded');
    if (direct != null) {
      return direct;
    }
    final RegExpMatch? hopped = RegExp(
      r'^([^/?#]*@)?(\[[^\]]+\]|[^:/?#]+):(\d+),([0-9,-]+)(.*)$',
    ).firstMatch(decoded);
    if (hopped != null) {
      final String userPrefix = hopped.group(1) ?? '';
      final String hostPart = hopped.group(2)!;
      final String primaryPort = hopped.group(3)!;
      final String extraPorts = hopped.group(4)!;
      final String rest = hopped.group(5) ?? '';
      final String sep = rest.contains('?') ? '&' : '?';
      final String normalized = rest.contains('mport=')
          ? '$userPrefix$hostPart:$primaryPort$rest'
          : '$userPrefix$hostPart:$primaryPort$rest${sep}mport=${Uri.encodeQueryComponent(extraPorts)}';
      return Uri.tryParse('$scheme://$normalized');
    }
    return null;
  }

  static VpnNode? _parseStandard(
    String scheme,
    String payload,
    String name,
    String sourceId,
    int index, {
    required String rawLink,
  }) {
    final String decoded =
        scheme == 'ss' ? (_decodeSs(payload) ?? payload) : payload;
    final Uri? parsed = _tryParseShareUri(scheme, decoded);
    if (parsed == null) {
      return null;
    }
    String host = parsed.host;
    int port = parsed.hasPort ? parsed.port : _defaultPort(scheme);
    final Map<String, String> query = parsed.queryParameters;
    String deviceId = '';
    final String endpoint = query['endpoint'] ?? query['endpoint6'] ?? '';
    if (endpoint.isNotEmpty &&
        (host.isEmpty ||
            (scheme == 'masque' && !host.contains('.') && !host.contains(':')))) {
      deviceId = host;
      final List<dynamic> parts = _hostPortParts(endpoint, _defaultPort(scheme));
      host = parts[0] as String;
      port = parts[1] as int;
    }
    if (host.isEmpty && scheme == 'gooserelay') {
      final String script = (query['script'] ?? '').split(',').first.trim();
      host = script.contains('://')
          ? (Uri.tryParse(script)?.host ?? 'script.google.com')
          : 'script.google.com';
      port = 443;
    }
    if (host.isEmpty) {
      host = query['domain'] ?? query['server'] ?? query['host'] ?? '';
    }
    if (host.isEmpty && (scheme == 'direct' || scheme == 'xdirect')) {
      host = 'direct.local';
      port = 443;
    }
    if (host.isEmpty || port <= 0 || port > 65535) {
      return null;
    }
    if ((query['sni'] ?? '').toLowerCase() == 'fake_ip_for_sub_link') {
      return null;
    }
    final String user = parsed.userInfo;
    final Map<String, dynamic> params = <String, dynamic>{...query};
    if (deviceId.isNotEmpty) params['deviceId'] = deviceId;

    NodeProtocol protocol;
    String titlePrefix;
    switch (scheme) {
      case 'vless':
      case 'xvless':
      case 'svless':
        protocol = NodeProtocol.vless;
        titlePrefix = 'وی لس';
        params['id'] = _decode(user);
        break;
      case 'trojan':
      case 'xtrojan':
      case 'strojan':
        protocol = NodeProtocol.trojan;
        titlePrefix = 'تروجان';
        params['password'] = _decode(user);
        break;
      case 'hysteria2':
      case 'hy2':
        protocol = NodeProtocol.hysteria2;
        titlePrefix = 'هیستریا';
        params['password'] = _decode(user.isNotEmpty
            ? user
            : (query['auth'] ?? query['auth_str'] ?? ''));
        break;
      case 'hysteria':
        protocol = NodeProtocol.hysteria;
        titlePrefix = 'هیستریا یک';
        params['password'] = _decode(user.isNotEmpty
            ? user
            : (query['auth'] ?? query['auth_str'] ?? ''));
        params['security'] ??= 'tls';
        break;
      case 'http':
      case 'https':
      case 'phttp':
      case 'phttps':
        protocol = NodeProtocol.http;
        titlePrefix = 'پروکسی اچ تی تی پی';
        final int splitHttp = user.indexOf(':');
        params['username'] = splitHttp < 0
            ? _decode(user)
            : _decode(user.substring(0, splitHttp));
        params['password'] =
            splitHttp < 0 ? '' : _decode(user.substring(splitHttp + 1));
        if (scheme == 'https' || scheme == 'phttps') {
          params['security'] = 'tls';
        }
        break;
      case 'shadowtls':
        protocol = NodeProtocol.shadowtls;
        titlePrefix = 'شدو تی ال اس';
        params['password'] = _decode(user.isNotEmpty
            ? user
            : (query['password'] ?? query['psk'] ?? ''));
        params['version'] = query['version'] ?? '3';
        params['security'] ??= 'tls';
        break;
      case 'snell':
        protocol = NodeProtocol.snell;
        titlePrefix = 'اسنل';
        params['psk'] = _decode(user.isNotEmpty
            ? user
            : (query['psk'] ?? query['password'] ?? ''));
        params['password'] = params['psk'];
        params['version'] = query['version'] ?? '4';
        break;
      case 'tuic':
        protocol = NodeProtocol.tuic;
        titlePrefix = 'توئیک';
        final int split = user.indexOf(':');
        final String uuid =
            split < 0 ? _decode(user) : _decode(user.substring(0, split));
        final String password =
            split < 0 ? '' : _decode(user.substring(split + 1));
        params['uuid'] = uuid;
        params['id'] = uuid;
        params['password'] = password;
        break;
      case 'ssh':
        protocol = NodeProtocol.ssh;
        titlePrefix = 'اس اس اچ';
        final int split = user.indexOf(':');
        params['username'] =
            split < 0 ? _decode(user) : _decode(user.substring(0, split));
        final String inlinePassword =
            split < 0 ? '' : _decode(user.substring(split + 1));
        params['password'] = inlinePassword.isNotEmpty
            ? inlinePassword
            : (query['password'] ?? '');
        final String privateKey =
            query['pk'] ?? query['private_key'] ?? query['privateKey'] ?? '';
        if (privateKey.isNotEmpty) {
          params['privateKey'] = privateKey;
        }
        final String hostKey =
            query['hk'] ?? query['host_key'] ?? query['hostKey'] ?? '';
        if (hostKey.isNotEmpty) {
          params['hostKey'] = hostKey;
        }
        break;
      case 'naive':
      case 'naive+https':
      case 'naive+quic':
        protocol = NodeProtocol.naive;
        titlePrefix = 'نایو پروکسی';
        final int split = user.indexOf(':');
        params['username'] =
            split < 0 ? _decode(user) : _decode(user.substring(0, split));
        final String inlinePassword =
            split < 0 ? '' : _decode(user.substring(split + 1));
        params['password'] = inlinePassword.isNotEmpty
            ? inlinePassword
            : (query['password'] ?? '');
        params['security'] ??= 'tls';
        if (scheme == 'naive+quic') {
          params['quic'] = 'true';
        }
        break;
      case 'anytls':
        protocol = NodeProtocol.anytls;
        titlePrefix = 'انی تی ال اس';
        final int split = user.indexOf(':');
        if (split >= 0) {
          final String first = _decode(user.substring(0, split));
          final String rest = _decode(user.substring(split + 1));
          params['password'] = rest.isNotEmpty ? rest : first;
        } else {
          params['password'] = _decode(user);
        }
        params['security'] ??= 'tls';
        break;
      case 'wg':
      case 'wireguard':
        protocol = NodeProtocol.wireguard;
        titlePrefix = 'وایرگارد';
        final String privateKey = query['privatekey'] ??
            query['private_key'] ??
            query['privateKey'] ??
            query['pk'] ??
            _decode(user);
        final String publicKey = query['publickey'] ??
            query['public_key'] ??
            query['publicKey'] ??
            query['pbk'] ??
            '';
        if (privateKey.isNotEmpty) {
          params['privateKey'] = privateKey;
        }
        if (publicKey.isNotEmpty) {
          params['publicKey'] = publicKey;
        }
        break;
      case 'awg':
        protocol = NodeProtocol.amnezia;
        titlePrefix = 'آمنزیا';
        final String privateKey = query['privatekey'] ??
            query['private_key'] ??
            query['privateKey'] ??
            query['pk'] ??
            _decode(user);
        final String publicKey = query['publickey'] ??
            query['public_key'] ??
            query['publicKey'] ??
            query['pbk'] ??
            '';
        if (privateKey.isNotEmpty) {
          params['privateKey'] = privateKey;
        }
        if (publicKey.isNotEmpty) {
          params['publicKey'] = publicKey;
        }
        break;
      case 'mieru':
      case 'mierus':
        protocol = NodeProtocol.mieru;
        titlePrefix = 'میرو';
        final int split = user.indexOf(':');
        params['username'] =
            split < 0 ? _decode(user) : _decode(user.substring(0, split));
        params['password'] = split < 0
            ? (query['password'] ?? '')
            : _decode(user.substring(split + 1));
        break;
      case 'socks':
      case 'socks5':
      case 'socks4':
      case 'socks4a':
      case 'socks5h':
        protocol = NodeProtocol.socks;
        params['version'] =
            scheme == 'socks4' ? '4' : (scheme == 'socks4a' ? '4a' : '5');
        titlePrefix = 'سوکس';
        final int split = user.indexOf(':');
        params['username'] =
            split < 0 ? _decode(user) : _decode(user.substring(0, split));
        params['password'] =
            split < 0 ? '' : _decode(user.substring(split + 1));
        break;
      case 'juicity':
        protocol = NodeProtocol.juicity;
        titlePrefix = 'جویسیتی';
        final int juicitySplit = user.indexOf(':');
        params['uuid'] = juicitySplit < 0
            ? _decode(user)
            : _decode(user.substring(0, juicitySplit));
        params['id'] = params['uuid'];
        params['password'] = juicitySplit < 0
            ? (query['password'] ?? '')
            : _decode(user.substring(juicitySplit + 1));
        params['security'] ??= 'tls';
        break;
      case 'sq':
      case 'shadowquic':
        protocol = NodeProtocol.shadowquic;
        titlePrefix = 'شدو کوئیک';
        final int shadowSplit = user.indexOf(':');
        params['username'] = shadowSplit < 0
            ? _decode(user)
            : _decode(user.substring(0, shadowSplit));
        params['password'] = shadowSplit < 0
            ? (query['password'] ?? '')
            : _decode(user.substring(shadowSplit + 1));
        params['security'] ??= 'tls';
        break;
      case 'openconnect':
      case 'sstp':
        protocol = scheme == 'sstp'
            ? NodeProtocol.sstp
            : NodeProtocol.openconnect;
        titlePrefix = scheme == 'sstp' ? 'اس اس تی پی' : 'اوپن کانکت';
        final int vpnSplit = user.indexOf(':');
        params['username'] = vpnSplit < 0
            ? _decode(user)
            : _decode(user.substring(0, vpnSplit));
        params['password'] = vpnSplit < 0
            ? (query['password'] ?? '')
            : _decode(user.substring(vpnSplit + 1));
        params['security'] ??= 'tls';
        break;
      case 'masque':
        protocol = NodeProtocol.masque;
        titlePrefix = 'ماسک';
        if (user.isNotEmpty) params['privateKey'] = _decode(user);
        params['privateKey'] ??=
            query['privateKey'] ?? query['private_key'] ?? query['key'];
        params['security'] ??= 'tls';
        break;
      case 'dnstt':
      case 'dnst':
      case 'masterdns':
      case 'soar':
        protocol = NodeProtocol.dnsTunnel;
        titlePrefix = 'تونل دی ان اس';
        if (user.isNotEmpty) params['key'] = _decode(user);
        break;
      case 'gooserelay':
        protocol = NodeProtocol.gooseRelay;
        titlePrefix = 'گوس ریلی';
        if (user.isNotEmpty) params['key'] = _decode(user);
        params['key'] ??= query['key'];
        break;
      case 'ssconf':
        protocol = NodeProtocol.shadowsocksConfig;
        titlePrefix = 'پیکربندی شادوساکس';
        params['configUrl'] = rawLink;
        break;
      case 'direct':
      case 'xdirect':
        protocol = NodeProtocol.direct;
        titlePrefix = 'مستقیم';
        break;
      case 'ss':
      default:
        protocol = NodeProtocol.shadowsocks;
        titlePrefix = 'شادوساکس';
        if (user.contains(':')) {
          final int split = user.indexOf(':');
          params['method'] = _decode(user.substring(0, split));
          params['password'] = _decode(user.substring(split + 1));
        } else if (user.isNotEmpty) {
          final String? basic = B64.tryDecode(_decode(user));
          if (basic != null && basic.contains(':')) {
            final int split = basic.indexOf(':');
            params['method'] = basic.substring(0, split);
            params['password'] = basic.substring(split + 1);
          }
        }
        break;
    }

    if (params['sni'] == null && query['serverName'] != null) {
      params['sni'] = query['serverName'];
    }
    if (params['sni'] == null && query['peer'] != null) {
      params['sni'] = query['peer'];
    }
    _normalizeSecurity(params);

    final String label = name.isNotEmpty ? name : '$titlePrefix $host';
    final String idSeed = name.isNotEmpty
        ? '$sourceId|$scheme|$payload|$name'
        : '$sourceId|$scheme|$payload';
    return VpnNode(
      id: stableId(idSeed),
      name: label,
      protocol: protocol,
      host: host,
      port: port,
      sourceId: sourceId,
      params: params,
      raw: rawLink,
    );
  }

  static String _encodeSsUserInfo(String userInfo) {
    final int split = userInfo.indexOf(':');
    if (split < 0) {
      return Uri.encodeComponent(userInfo);
    }
    final String method = userInfo.substring(0, split);
    final String password = userInfo.substring(split + 1);
    return '${Uri.encodeComponent(method)}:${Uri.encodeComponent(password)}';
  }

  static String? _decodeSs(String payload) {
    final int at = payload.indexOf('@');
    if (at > 0) {
      final String head = payload.substring(0, at);
      final String tail = payload.substring(at);
      if (head.contains(':')) {
        final String rawUser = _decode(head);
        return '${_encodeSsUserInfo(rawUser)}$tail';
      }
      final String? decoded = B64.tryDecode(_decode(head));
      if (decoded != null && decoded.contains(':')) {
        return '${_encodeSsUserInfo(decoded)}$tail';
      }
      return payload;
    }
    final int queryStart = payload.indexOf('?');
    final String body =
        queryStart >= 0 ? payload.substring(0, queryStart) : payload;
    final String query = queryStart >= 0 ? payload.substring(queryStart) : '';
    final String? decoded = B64.tryDecode(_decode(body));
    if (decoded == null || !decoded.contains('@')) {
      return null;
    }
    final int lastAt = decoded.lastIndexOf('@');
    final String userPart = decoded.substring(0, lastAt);
    final String hostPart = decoded.substring(lastAt);
    return '${_encodeSsUserInfo(userPart)}$hostPart$query';
  }

  static VpnNode? _parseVmess(
    String payload,
    String name,
    String sourceId,
    int index, {
    String scheme = 'vmess',
    String? rawLink,
  }) {
    final String? decoded = B64.tryDecode(payload);
    if (decoded == null) {
      return null;
    }
    final Object? json = _tryJson(decoded);
    if (json is! Map) {
      return null;
    }
    final Map<String, dynamic> data = JsonX.asMap(json);
    final String host = JsonX.text(data['add'] ?? data['address']);
    final int port = JsonX.integer(data['port']);
    if (host.isEmpty || port <= 0 || port > 65535) {
      return null;
    }
    if (JsonX.text(data['sni']).toLowerCase() == 'fake_ip_for_sub_link') {
      return null;
    }
    final Object? rawExtra = data['extra'];
    final String extraText = rawExtra is Map || rawExtra is List
        ? jsonEncode(rawExtra)
        : JsonX.text(rawExtra);
    final Map<String, dynamic> params = <String, dynamic>{
      'id': JsonX.text(data['id']),
      'alterId': JsonX.integer(data['aid'] ?? data['alterId']),
      'security': JsonX.text(data['scy'] ?? data['security'], 'auto'),
      'network': JsonX.text(data['net'] ?? data['network'], 'tcp'),
      'type': JsonX.text(data['type']),
      'tls': JsonX.text(data['tls']),
      'sni': JsonX.text(data['sni'] ?? data['host']),
      'host': JsonX.text(data['host']),
      'path': JsonX.text(data['path']),
      'serviceName': JsonX.text(data['path']),
      'alpn': JsonX.text(data['alpn']),
      'fp': JsonX.text(data['fp']),
      if (extraText.isNotEmpty) 'extra': extraText,
      if (JsonX.text(data['fragment']).isNotEmpty)
        'fragment': JsonX.text(data['fragment']),
      'allowInsecure': data['allowInsecure'] != null
          ? JsonX.boolean(data['allowInsecure'])
          : (data['verify_cert'] != null
              ? !JsonX.boolean(data['verify_cert'])
              : false),
    };
    final String label = name.isNotEmpty ? name : JsonX.text(data['ps'], 'وی مس $host');
    return VpnNode(
      id: stableId('$sourceId|$scheme|$payload'),
      name: label,
      protocol: NodeProtocol.vmess,
      host: host,
      port: port,
      sourceId: sourceId,
      params: params,
      raw: rawLink ?? '$scheme://$payload',
    );
  }

  static int _defaultPort(String scheme) {
    switch (scheme) {
      case 'ssh':
        return 22;
      case 'socks':
      case 'socks5':
      case 'socks4':
      case 'socks4a':
        return 1080;
      case 'http':
        return 8080;
      case 'https':
        return 8443;
      case 'wg':
      case 'wireguard':
      case 'awg':
        return 51820;
      case 'trojan':
      case 'strojan':
      case 'hysteria2':
      case 'hy2':
      case 'hysteria':
      case 'shadowtls':
      case 'snell':
      case 'tuic':
      case 'naive':
      case 'naive+https':
      case 'naive+quic':
      case 'anytls':
      default:
        return 443;
    }
  }

  static void _normalizeSecurity(Map<String, dynamic> params) {
    final String security = JsonX.text(params['security'] ?? params['tls']).toLowerCase();
    if (security.isNotEmpty) {
      params['security'] = security;
    }
    if (params['allowInsecure'] == null) {
      final String insecure = JsonX.text(params['insecure'] ?? params['allow_insecure']);
      params['allowInsecure'] = insecure == '1' || insecure.toLowerCase() == 'true';
    }
  }

  static ParseReport parseSingBox(String body, String sourceId) {
    final ParseReport report = ParseReport(sourceId: sourceId);
    final Object? root = _tryJson(body.trim());
    if (root is! Map) {
      report.problems.add('فایل سینگ باکس خوانا نبود.');
      return report;
    }
    final List<Object?> entries = <Object?>[
      ...JsonX.asList(root['outbounds']),
      ...JsonX.asList(root['endpoints']),
      ...JsonX.asList(root['proxies']),
    ];
    int index = 0;
    for (final Object? item in entries) {
      if (item is! Map) {
        continue;
      }
      final Map<String, dynamic> raw = JsonX.asMap(item);
      final String type = JsonX.text(raw['type']).toLowerCase();
      if (type == 'block' ||
          type == 'warp' ||
          type == 'psiphon' ||
          type == 'aether' ||
          type == 'dns' ||
          type == 'selector' ||
          type == 'urltest') {
        continue;
      }
      String server = JsonX.text(raw['server']);
      int serverPort = JsonX.integer(raw['server_port'] ?? raw['port']);
      final Map<String, dynamic> extra = <String, dynamic>{};
      if ((type == 'wireguard' || type == 'awg' || type == 'amnezia') &&
          JsonX.asList(raw['peers']).isNotEmpty) {
        final Map<String, dynamic> peer =
            JsonX.asMap(JsonX.asList(raw['peers']).first);
        server = JsonX.text(peer['address'] ?? peer['server']);
        serverPort = JsonX.integer(peer['port'] ?? peer['server_port']);
        extra['publicKey'] = JsonX.text(peer['public_key']);
        extra['presharedKey'] = JsonX.text(peer['pre_shared_key'] ??
            peer['preshared_key'] ??
            peer['pre-shared-key']);
        extra['allowed_ips'] = peer['allowed_ips'];
        extra['persistent_keepalive_interval'] =
            peer['persistent_keepalive_interval'];
        extra['address'] = raw['address'];
        extra['privateKey'] = JsonX.text(raw['private_key']);
        extra['mtu'] = raw['mtu'];
      }
      if (server.isEmpty || serverPort <= 0) {
        final List<dynamic> fallback = _fallbackHostPort(raw, type);
        if (server.isEmpty) server = fallback[0] as String;
        if (serverPort <= 0) serverPort = fallback[1] as int;
      }
      if (server.isEmpty) {
        continue;
      }
      index++;
      final Map<String, dynamic> proxy = <String, dynamic>{
        ...raw,
        ...extra,
        'name': JsonX.text(raw['tag'], 'سینگ باکس ${Fa.num(index)}'),
        'server': server,
        'port': serverPort,
        'uuid': JsonX.text(raw['uuid']),
        'password': JsonX.text(raw['password']),
      };
      final ParseReport one =
          _parseProxyMap(proxy, sourceId, index);
      report.merge(one);
    }
    if (report.nodes.isEmpty && report.problems.isEmpty) {
      report.problems.add('هیچ سروری در فایل سینگ باکس نبود.');
    }
    return report;
  }

  static void _normalizeProxyParams(
    Map<String, dynamic> proxy,
    Map<String, dynamic> params,
    NodeProtocol protocol,
  ) {
    String textOf(List<String> keys) {
      for (final String key in keys) {
        final String value = JsonX.text(proxy[key]).trim();
        if (value.isNotEmpty) return value;
      }
      return '';
    }

    void putText(String key, List<String> keys) {
      final String value = textOf(keys);
      if (value.isNotEmpty) params[key] = value;
    }

    putText('username', <String>['username', 'user']);
    if (JsonX.text(params['password']).isEmpty) {
      putText('password', <String>['auth-str', 'auth_str', 'auth']);
    }
    putText('privateKey', <String>['private-key', 'private_key', 'privateKey']);
    putText('publicKey', <String>[
      'public-key', 'public_key', 'publicKey', 'peer_public_key',
      'peer-public-key',
    ]);
    putText('hostKey', <String>['host-key', 'host_key', 'hostKey']);
    putText('presharedKey', <String>[
      'preshared-key', 'preshared_key', 'pre-shared-key', 'pre_shared_key',
    ]);
    putText('psk', <String>['psk']);
    putText('version', <String>['version']);
    putText('flow', <String>['flow']);
    putText('encryption', <String>['encryption']);
    putText('congestion-controller', <String>[
      'congestion-controller', 'congestion_control',
    ]);
    putText('udp-relay-mode', <String>['udp-relay-mode', 'udp_relay_mode']);
    putText('plugin', <String>['plugin']);
    if (proxy['plugin-opts'] != null) {
      params['plugin-opts'] = proxy['plugin-opts'] is Map
          ? jsonEncode(proxy['plugin-opts'])
          : JsonX.text(proxy['plugin-opts']);
    }
    putText('plugin-opts', <String>['plugin_opts']);
    if (proxy['alter-id'] != null || proxy['alter_id'] != null) {
      params['alterId'] =
          JsonX.integer(proxy['alter-id'] ?? proxy['alter_id']);
    }
    final String network = textOf(<String>['network']);
    if (network.isNotEmpty && JsonX.text(params['network']).isEmpty) {
      params['network'] = network;
    }
    if (proxy['grpc-opts'] is Map) {
      final Map<String, dynamic> grpc = JsonX.asMap(proxy['grpc-opts']);
      params['network'] = 'grpc';
      final String service =
          JsonX.text(grpc['grpc-service-name'] ?? grpc['service_name']);
      if (service.isNotEmpty) params['serviceName'] = service;
    }
    if (proxy['h2-opts'] is Map) {
      final Map<String, dynamic> h2 = JsonX.asMap(proxy['h2-opts']);
      params['network'] = 'http';
      final List<dynamic> hosts = JsonX.asList(h2['host']);
      if (hosts.isNotEmpty) params['host'] = JsonX.text(hosts.first);
      final String path = JsonX.text(h2['path']);
      if (path.isNotEmpty) params['path'] = path;
    }
    if (proxy['http-opts'] is Map) {
      final Map<String, dynamic> http = JsonX.asMap(proxy['http-opts']);
      params['network'] = 'http';
      final List<dynamic> paths = JsonX.asList(http['path']);
      if (paths.isNotEmpty) params['path'] = JsonX.text(paths.first);
      final Map<String, dynamic> headers = JsonX.asMap(http['headers']);
      final List<dynamic> hosts = JsonX.asList(headers['Host'] ?? headers['host']);
      if (hosts.isNotEmpty) params['host'] = JsonX.text(hosts.first);
    }
    if (proxy['obfs'] is Map) {
      final Map<String, dynamic> obfs = JsonX.asMap(proxy['obfs']);
      final String obfsType = JsonX.text(obfs['type']);
      if (obfsType.isNotEmpty) params['obfs'] = obfsType;
      final String obfsPassword = JsonX.text(obfs['password']);
      if (obfsPassword.isNotEmpty) params['obfs-password'] = obfsPassword;
    } else {
      putText('obfs', <String>['obfs']);
    }
    putText('obfs-password', <String>['obfs-password', 'obfs_password']);
    putText('obfs-host', <String>['obfs-host', 'obfs_host']);
    if (proxy['obfs-opts'] is Map) {
      final Map<String, dynamic> obfsOpts = JsonX.asMap(proxy['obfs-opts']);
      final String mode = JsonX.text(obfsOpts['mode']);
      if (mode.isNotEmpty) params['obfs'] = mode;
      final String host = JsonX.text(obfsOpts['host']);
      if (host.isNotEmpty) params['obfs-host'] = host;
    }
    final String up = textOf(<String>['up', 'up_mbps', 'up-mbps']);
    if (up.isNotEmpty) params['up'] = up;
    final String down = textOf(<String>['down', 'down_mbps', 'down-mbps']);
    if (down.isNotEmpty) params['down'] = down;
    if (JsonX.boolean(proxy['skip-cert-verify']) ||
        JsonX.boolean(proxy['skip_cert_verify']) ||
        JsonX.boolean(proxy['insecure'])) {
      params['allowInsecure'] = true;
    }
    if (proxy['alpn'] is List) {
      final String alpn = JsonX.asList(proxy['alpn'])
          .map((Object? item) => JsonX.text(item))
          .where((String item) => item.isNotEmpty)
          .join(',');
      if (alpn.isNotEmpty) params['alpn'] = alpn;
    } else {
      putText('alpn', <String>['alpn']);
    }
    if (proxy['tls'] is Map) {
      final Map<String, dynamic> tls = JsonX.asMap(proxy['tls']);
      if (JsonX.boolean(tls['enabled'])) {
        params['security'] = params['security'] ?? 'tls';
        final String serverName = JsonX.text(tls['server_name']);
        if (serverName.isNotEmpty) params['sni'] = serverName;
        if (JsonX.boolean(tls['insecure'])) {
          params['allowInsecure'] = true;
        }
        if (tls['alpn'] is List) {
          final String alpn = JsonX.asList(tls['alpn'])
              .map((Object? item) => JsonX.text(item))
              .where((String item) => item.isNotEmpty)
              .join(',');
          if (alpn.isNotEmpty) params['alpn'] = alpn;
        }
        if (tls['utls'] is Map) {
          final String fp =
              JsonX.text(JsonX.asMap(tls['utls'])['fingerprint']);
          if (fp.isNotEmpty) params['fp'] = fp;
        }
        if (tls['reality'] is Map) {
          final Map<String, dynamic> reality = JsonX.asMap(tls['reality']);
          if (JsonX.boolean(reality['enabled'])) {
            params['security'] = 'reality';
            final String pbk = JsonX.text(reality['public_key']);
            if (pbk.isNotEmpty) params['pbk'] = pbk;
            final String sid = JsonX.text(reality['short_id']);
            if (sid.isNotEmpty) params['sid'] = sid;
          }
        }
      }
    } else if (JsonX.boolean(proxy['tls'])) {
      params['security'] = params['security'] ?? 'tls';
    }
    if (protocol == NodeProtocol.vmess) {
      final String cipher = textOf(<String>['cipher', 'security']);
      const Set<String> ciphers = <String>{
        'auto', 'aes-128-gcm', 'chacha20-poly1305', 'none', 'zero',
      };
      if (ciphers.contains(cipher.toLowerCase())) {
        params['method'] = cipher;
        if (JsonX.text(params['security']).toLowerCase() ==
            cipher.toLowerCase()) {
          params.remove('security');
          if (JsonX.boolean(proxy['tls'])) params['security'] = 'tls';
        }
      }
    }
    if (protocol == NodeProtocol.wireguard ||
        protocol == NodeProtocol.amnezia) {
      final List<String> addresses = <String>[];
      for (final String key in <String>['address', 'local_address']) {
        for (final dynamic item in JsonX.asList(proxy[key])) {
          final String value = JsonX.text(item).trim();
          if (value.isNotEmpty) addresses.add(value);
        }
        final String single = JsonX.text(proxy[key]).trim();
        if (single.isNotEmpty && !single.startsWith('[')) {
          addresses.add(single);
        }
      }
      final String ip = textOf(<String>['ip']);
      if (ip.isNotEmpty) {
        addresses.add(ip.contains('/') ? ip : '$ip/32');
      }
      final String ipv6 = textOf(<String>['ipv6']);
      if (ipv6.isNotEmpty) {
        addresses.add(ipv6.contains('/') ? ipv6 : '$ipv6/128');
      }
      if (addresses.isNotEmpty) {
        params['address'] = addresses.toSet().toList();
      }
      final List<String> dns = <String>[];
      for (final dynamic item in JsonX.asList(proxy['dns'])) {
        final String value = JsonX.text(item).trim();
        if (value.isNotEmpty) dns.add(value);
      }
      final String dnsSingle = JsonX.text(proxy['dns']).trim();
      if (dnsSingle.isNotEmpty && !dnsSingle.startsWith('[')) {
        dns.add(dnsSingle);
      }
      if (dns.isNotEmpty) params['dns'] = dns.toSet().toList();
      if (proxy['mtu'] != null) params['mtu'] = JsonX.integer(proxy['mtu']);
      final String allowed = textOf(<String>['allowed-ips', 'allowed_ips']);
      if (allowed.isNotEmpty) params['allowedIps'] = allowed;
      if (proxy['allowed_ips'] is List) {
        params['allowedIps'] = JsonX.asList(proxy['allowed_ips'])
            .map((Object? item) => JsonX.text(item))
            .where((String item) => item.isNotEmpty)
            .join(', ');
      }
      final int keepalive = JsonX.integer(
        proxy['persistent-keepalive'] ??
            proxy['persistent_keepalive_interval'] ??
            proxy['keepalive'],
      );
      if (keepalive > 0) params['keepalive'] = keepalive;
    }
    if (protocol == NodeProtocol.mieru &&
        JsonX.asList(params['portBindings']).isEmpty) {
      final int mieruPort = JsonX.integer(proxy['port']);
      if (mieruPort > 0) {
        params['portBindings'] = <Map<String, dynamic>>[
          <String, dynamic>{
            'port': mieruPort,
            'protocol': JsonX.text(proxy['transport'], 'TCP').toUpperCase(),
          },
        ];
      }
      putText('transport', <String>['transport']);
    }
    if (protocol == NodeProtocol.shadowtls &&
        JsonX.text(params['version']).isEmpty) {
      params['version'] = '3';
    }
    if (protocol == NodeProtocol.snell &&
        JsonX.text(params['version']).isEmpty) {
      params['version'] = '4';
    }
    if (protocol == NodeProtocol.snell &&
        JsonX.text(params['psk']).isEmpty &&
        JsonX.text(params['password']).isNotEmpty) {
      params['psk'] = params['password'];
    }
  }

  static ParseReport _parseProxyMap(
    Map<String, dynamic> proxy,
    String sourceId,
    int index,
  ) {
    final ParseReport report = ParseReport(sourceId: sourceId);
    final String type = JsonX.text(proxy['type']).toLowerCase();
    final NodeProtocol? protocol = _protocolFromClash(type);
    if (protocol == null) {
      report.problems.add('نوع ${Fa.num(type)} پشتیبانی نمی شود.');
      return report;
    }
    String host = JsonX.text(proxy['server']);
    int port = JsonX.integer(proxy['port'] ?? proxy['server_port']);
    if (host.isEmpty || port <= 0 || port > 65535) {
      final List<dynamic> fallback = _fallbackHostPort(proxy, type);
      if (host.isEmpty) host = fallback[0] as String;
      if (port <= 0 || port > 65535) port = fallback[1] as int;
    }
    if (host.isEmpty || port <= 0 || port > 65535) {
      return report;
    }
    final Map<String, dynamic> params = <String, dynamic>{
      for (final MapEntry<String, dynamic> entry in proxy.entries)
        entry.key: entry.value is Map || entry.value is List
            ? jsonEncode(entry.value)
            : entry.value,
    };
    final String id = JsonX.text(proxy['uuid'] ?? proxy['id']);
    if (id.isNotEmpty) {
      params['id'] = id;
    }
    final String cipher = JsonX.text(proxy['cipher'] ?? proxy['method']);
    if (cipher.isNotEmpty) {
      params['method'] = cipher;
    }
    final String sni =
        JsonX.text(proxy['servername'] ?? proxy['sni'] ?? proxy['server_name']);
    if (sni.isNotEmpty) {
      params['sni'] = sni;
    }
    final String password = JsonX.text(proxy['password']);
    if (password.isNotEmpty) {
      params['password'] = password;
    }
    final String security = JsonX.text(proxy['security']);
    if (security.isNotEmpty) {
      params['security'] = security;
    }
    if (proxy['tls'] is Map) {
      final Map<String, dynamic> tls = JsonX.asMap(proxy['tls']);
      if (JsonX.boolean(tls['enabled'])) {
        params['security'] = params['security'] ?? 'tls';
        final String name = JsonX.text(tls['server_name']);
        if (name.isNotEmpty) {
          params['sni'] = name;
        }
        if (JsonX.boolean(tls['insecure'])) {
          params['allowInsecure'] = true;
        }
      }
    }
    if (proxy['transport'] is Map) {
      final Map<String, dynamic> transport = JsonX.asMap(proxy['transport']);
      params['network'] = JsonX.text(transport['type']);
      final String path = JsonX.text(transport['path']);
      if (path.isNotEmpty) {
        params['path'] = path;
      }
      final String service = JsonX.text(transport['service_name']);
      if (service.isNotEmpty) {
        params['serviceName'] = service;
      }
      if (transport['headers'] is Map) {
        params['host'] =
            JsonX.text(JsonX.asMap(transport['headers'])['Host']);
      }
    }
    _normalizeProxyParams(proxy, params, protocol);
    report.nodes.add(
      VpnNode(
        id: stableId('$sourceId|singbox|${JsonX.text(proxy['tag'])}|$host|$port'),
        name: JsonX.text(
          proxy['tag'] ?? proxy['name'],
          '${protocol.label} ${Fa.num(index)}',
        ),
        protocol: protocol,
        host: host,
        port: port,
        sourceId: sourceId,
        params: params,
        raw: jsonEncode(proxy),
      ),
    );
    return report;
  }

  static ParseReport _parseClash(String body, String sourceId) {
    final ParseReport report = ParseReport(sourceId: sourceId);
    Object? document;
    try {
      document = loadYaml(body);
    } on YamlException catch (error) {
      report.problems.add('فایل کلش خوانده نشد: ${error.message}');
      return report;
    }
    if (document is! Map) {
      report.problems.add('ساختار فایل کلش نامعتبر است.');
      return report;
    }
    final Object? proxies = document['proxies'];
    if (proxies is! List) {
      report.problems.add('فهرست سرورها در فایل کلش نبود.');
      return report;
    }
    for (final Object? raw in proxies) {
      if (raw is! Map) {
        continue;
      }
      final Map<String, dynamic> proxy = JsonX.asMap(raw);
      final String type = JsonX.text(proxy['type']).toLowerCase();
      final NodeProtocol? protocol = _protocolFromClash(type);
      if (protocol == null) {
        report.problems.add('نوع ${Fa.num(type)} پشتیبانی نمی شود.');
        continue;
      }
      String host = JsonX.text(proxy['server']);
      int port = JsonX.integer(proxy['port'] ?? proxy['server_port']);
      if (host.isEmpty || port <= 0 || port > 65535) {
        final List<dynamic> fallback = _fallbackHostPort(proxy, type);
        if (host.isEmpty) host = fallback[0] as String;
        if (port <= 0 || port > 65535) port = fallback[1] as int;
      }
      if (host.isEmpty || port <= 0 || port > 65535) {
        continue;
      }
      final Map<String, dynamic> params = <String, dynamic>{
        for (final MapEntry<String, dynamic> entry in proxy.entries)
          entry.key: entry.value is Map || entry.value is List
              ? jsonEncode(entry.value)
              : entry.value,
      };
      final String clashUuid = JsonX.text(proxy['uuid'] ?? proxy['id']);
      if (clashUuid.isNotEmpty) {
        params['id'] = clashUuid;
      }
      final String cipher = JsonX.text(proxy['cipher'] ?? proxy['method']);
      if (cipher.isNotEmpty) {
        params['method'] = cipher;
      }
      final String servername =
          JsonX.text(proxy['servername'] ?? proxy['sni'] ?? proxy['server-name']);
      if (servername.isNotEmpty) {
        params['sni'] = servername;
      }
      if (proxy['alterId'] != null || proxy['alter-id'] != null) {
        params['alterId'] =
            JsonX.integer(proxy['alterId'] ?? proxy['alter-id']);
      }
      if (proxy['ws-opts'] is Map) {
        final Map<String, dynamic> ws = JsonX.asMap(proxy['ws-opts']);
        params['path'] = JsonX.text(ws['path'], '/');
        params['host'] = JsonX.text(JsonX.asMap(ws['headers'])['Host']);
        params['network'] = 'ws';
      }
      final dynamic xhttpOptions = proxy['xhttp-opts'] ?? proxy['splithttp-opts'];
      if (xhttpOptions is Map) {
        final Map<String, dynamic> xhttp = JsonX.asMap(xhttpOptions);
        params['network'] = 'xhttp';
        for (final String key in <String>['path', 'host', 'mode']) {
          if (xhttp[key] != null) params[key] = JsonX.text(xhttp[key]);
        }
        if (xhttp['extra'] != null) {
          params['extra'] = xhttp['extra'] is Map
              ? jsonEncode(xhttp['extra']) : JsonX.text(xhttp['extra']);
        }
      }
      if (proxy['reality-opts'] is Map) {
        final Map<String, dynamic> reality = JsonX.asMap(proxy['reality-opts']);
        params['pbk'] = JsonX.text(
          reality['public-key'] ??
              reality['public_key'] ??
              reality['publickey'] ??
              reality['pbk'],
        );
        params['sid'] = JsonX.text(
          reality['short-id'] ??
              reality['short_id'] ??
              reality['shortid'] ??
              reality['sid'],
        );
        params['security'] = 'reality';
      }
      final String fingerprint = JsonX.text(
        proxy['client-fingerprint'] ??
            proxy['client_fingerprint'] ??
            proxy['fingerprint'] ??
            proxy['fp'],
      );
      if (fingerprint.isNotEmpty) {
        params['fp'] = fingerprint;
      }
      if (proxy['alpn'] is List) {
        final String alpn = JsonX.asList(proxy['alpn'])
            .map((Object? item) => JsonX.text(item))
            .where((String item) => item.isNotEmpty)
            .join(',');
        if (alpn.isNotEmpty) {
          params['alpn'] = alpn;
        }
      } else if (JsonX.text(proxy['alpn']).isNotEmpty) {
        params['alpn'] = JsonX.text(proxy['alpn']);
      }
      if (JsonX.boolean(proxy['tls'])) {
        params['security'] = params['security'] ?? 'tls';
      }
      if (JsonX.boolean(proxy['skip-cert-verify'])) {
        params['allowInsecure'] = true;
      }
      _normalizeProxyParams(proxy, params, protocol);
      final String name = JsonX.text(proxy['name'], '${protocol.label} $host');
      report.nodes.add(
        VpnNode(
          id: stableId('$sourceId|clash|${JsonX.text(proxy['name'])}|$host|$port'),
          name: name,
          protocol: protocol,
          host: host,
          port: port,
          sourceId: sourceId,
          params: params,
          raw: jsonEncode(proxy),
        ),
      );
    }
    if (report.nodes.isEmpty && report.problems.isEmpty) {
      report.problems.add('هیچ سرور پشتیبانی شده ای در فایل کلش نبود.');
    }
    return report;
  }

  static NodeProtocol? _protocolFromClash(String type) {
    switch (type) {
      case 'vless':
        return NodeProtocol.vless;
      case 'vmess':
        return NodeProtocol.vmess;
      case 'trojan':
        return NodeProtocol.trojan;
      case 'ss':
      case 'shadowsocks':
        return NodeProtocol.shadowsocks;
      case 'ssconf':
        return NodeProtocol.shadowsocksConfig;
      case 'ssh':
        return NodeProtocol.ssh;
      case 'naive':
      case 'naive+https':
      case 'naive+quic':
        return NodeProtocol.naive;
      case 'anytls':
        return NodeProtocol.anytls;
      case 'wireguard':
      case 'wg':
        return NodeProtocol.wireguard;
      case 'amnezia':
      case 'awg':
        return NodeProtocol.amnezia;
      case 'mieru':
      case 'mierus':
        return NodeProtocol.mieru;
      case 'hysteria2':
      case 'hy2':
        return NodeProtocol.hysteria2;
      case 'hysteria':
        return NodeProtocol.hysteria;
      case 'tuic':
        return NodeProtocol.tuic;
      case 'socks':
      case 'socks4':
      case 'socks4a':
      case 'socks5':
      case 'socks5h':
        return NodeProtocol.socks;
      case 'http':
      case 'https':
      case 'phttp':
      case 'phttps':
        return NodeProtocol.http;
      case 'shadowtls':
        return NodeProtocol.shadowtls;
      case 'snell':
        return NodeProtocol.snell;
      case 'openvpn':
      case 'openvpn-client':
      case 'ovpn':
        return NodeProtocol.openvpn;
      case 'openconnect':
        return NodeProtocol.openconnect;
      case 'sstp':
      case 'sstp-client':
        return NodeProtocol.sstp;
      case 'ikev2':
      case 'ikev2-client':
      case 'zedsecure':
        return NodeProtocol.ikev2;
      case 'masque':
      case 'masque-client':
        return NodeProtocol.masque;
      case 'juicity':
        return NodeProtocol.juicity;
      case 'shadowquic':
      case 'sq':
        return NodeProtocol.shadowquic;
      case 'trusttunnel':
        return NodeProtocol.trusttunnel;
      case 'tailscale':
        return NodeProtocol.tailscale;
      case 'tor':
        return NodeProtocol.tor;
      case 'dnstt':
      case 'masterdns':
      case 'soar':
      case 'slipnet':
      case 'dnst':
        return NodeProtocol.dnsTunnel;
      case 'direct':
      case 'xdirect':
        return NodeProtocol.direct;
      case 'gooserelay':
        return NodeProtocol.gooseRelay;
      default:
        return null;
    }
  }

  static ParseReport _parseWireguard(String body, String sourceId) {
    final ParseReport report = ParseReport(sourceId: sourceId);
    final List<String> configs = _extractConfigs(body);
    int index = 0;
    for (final String config in configs) {
      index++;
      final Map<String, String> ini = _parseIni(config);
      if (ini.isEmpty) {
        continue;
      }
      final VpnNode? node = _nodeFromWireguard(ini, sourceId, index);
      if (node == null) {
        report.problems.add('پیکربندی وایرگارد شماره ${Fa.num(index)} ناقص بود.');
        continue;
      }
      report.nodes.add(node);
    }
    if (report.nodes.isEmpty && report.problems.isEmpty) {
      report.problems.add('هیچ پیکربندی وایرگاردی پیدا نشد.');
    }
    return report;
  }

  static List<String> _extractConfigs(String body) {
    final List<String> configs = <String>[];
    final String trimmed = body.trim();
    final bool looksIni = trimmed.toLowerCase().startsWith('[interface]');
    if (!looksIni && (trimmed.startsWith('{') || trimmed.startsWith('['))) {
      final Object? json = _tryJson(trimmed);
      if (json is List) {
        for (final Object? item in json) {
          if (item is String) {
            configs.add(item);
          } else if (item is Map) {
            configs.addAll(_configsFromJsonMap(JsonX.asMap(item)));
          }
        }
      } else if (json is Map) {
        configs.addAll(_configsFromJsonMap(JsonX.asMap(json)));
      }
    } else {
      final String? decoded = B64.tryDecode(trimmed);
      final String text = (decoded != null && decoded.contains('[Interface]'))
          ? decoded
          : trimmed;
      final List<String> parts = text.split(RegExp(r'\[Interface\]', caseSensitive: false));
      for (int i = 1; i < parts.length; i++) {
        configs.add('[Interface]${parts[i]}');
      }
      if (configs.isEmpty && text.contains('[Peer]')) {
        configs.add(text);
      }
    }
    return configs;
  }

  static List<String> _configsFromJsonMap(Map<String, dynamic> json) {
    final List<String> configs = <String>[];
    void visit(Object? value, [int depth = 0]) {
      if (depth > 24 || configs.length >= 512) {
        return;
      }
      if (value is String) {
        if (value.contains('[Interface]') || value.contains('PrivateKey')) {
          configs.add(value);
        } else if (value.length > 40 && B64.looksLikeBase64(value)) {
          final String? decoded = B64.tryDecode(value);
          if (decoded != null && decoded.contains('[Interface]')) {
            configs.add(decoded);
          }
        }
        return;
      }
      if (value is Map) {
        final Map<String, dynamic> map = JsonX.asMap(value);
        if (map.containsKey('privateKey') && map.containsKey('peerPublicKey')) {
          configs.add(_jsonWireguardToIni(map));
          return;
        }
        for (final Object? item in map.values) {
          visit(item, depth + 1);
        }
        return;
      }
      if (value is List) {
        for (final Object? item in value) {
          visit(item, depth + 1);
        }
      }
    }

    visit(json);
    return configs;
  }

  static String _jsonWireguardToIni(Map<String, dynamic> json) {
    final List<dynamic> addresses = JsonX.asList(json['addresses'] ?? json['address']);
    final Object? peer = json['peer'];
    final Map<String, dynamic> peerMap = peer is Map ? JsonX.asMap(peer) : json;
    final String endpoint = JsonX.text(peerMap['endpoint'] ?? json['endpoint']);
    final StringBuffer buffer = StringBuffer('[Interface]\n');
    buffer.writeln('PrivateKey = ${JsonX.text(json['privateKey'])}');
    buffer.writeln('Address = ${addresses.map((Object? item) => item.toString()).join(', ')}');
    if (json['mtu'] != null) {
      buffer.writeln('MTU = ${JsonX.integer(json['mtu'])}');
    }
    buffer.writeln('[Peer]');
    buffer.writeln('PublicKey = ${JsonX.text(peerMap['publicKey'] ?? json['publicKey'])}');
    if (JsonX.text(peerMap['preSharedKey'] ?? json['preSharedKey']).isNotEmpty) {
      buffer.writeln('PresharedKey = ${JsonX.text(peerMap['preSharedKey'] ?? json['preSharedKey'])}');
    }
    buffer.writeln('Endpoint = $endpoint');
    buffer.writeln('AllowedIPs = 0.0.0.0/0, ::/0');
    buffer.writeln('PersistentKeepalive = ${JsonX.integer(json['persistentKeepalive'], 25)}');
    return buffer.toString();
  }

  static Map<String, String> _parseIni(String config) {
    final Map<String, String> values = <String, String>{};
    String section = '';
    for (final String rawLine in const LineSplitter().convert(config)) {
      final String line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) {
        continue;
      }
      if (line.startsWith('[') && line.endsWith(']')) {
        section = line.substring(1, line.length - 1).toLowerCase();
        continue;
      }
      final int equals = line.indexOf('=');
      if (equals <= 0) {
        continue;
      }
      final String key = line.substring(0, equals).trim();
      final String value = line.substring(equals + 1).trim();
      if (key.toLowerCase() == 'address' && section == 'peer') {
        continue;
      }
      values['$section.${key.toLowerCase()}'] = value;
    }
    return values;
  }

  static VpnNode? _nodeFromWireguard(
    Map<String, String> ini,
    String sourceId,
    int index,
  ) {
    final String privateKey = ini['interface.privatekey'] ?? '';
    final String publicKey = ini['peer.publickey'] ?? '';
    final String endpoint = ini['peer.endpoint'] ?? '';
    if (privateKey.isEmpty || publicKey.isEmpty || !endpoint.contains(':')) {
      return null;
    }
    final int colon = endpoint.lastIndexOf(':');
    final String host = endpoint.substring(0, colon).replaceAll(RegExp(r'^\[|\]$'), '').trim();
    final int? parsedPort = int.tryParse(endpoint.substring(colon + 1).trim());
    if (host.isEmpty || parsedPort == null || parsedPort <= 0 || parsedPort > 65535) {
      return null;
    }
    final int port = parsedPort;
    final List<String> addresses = (ini['interface.address'] ?? '')
        .split(',')
        .map((String item) => item.trim())
        .where((String item) => item.isNotEmpty)
        .toList();

    final Map<String, dynamic> params = <String, dynamic>{
      'privateKey': privateKey,
      'publicKey': publicKey,
      'presharedKey': ini['peer.presharedkey'] ?? '',
      'address': addresses,
      'mtu': int.tryParse(ini['interface.mtu'] ?? '') ?? 1420,
      'dns': (ini['interface.dns'] ?? '').split(',').map((String e) => e.trim()).where((String e) => e.isNotEmpty).toList(),
      'keepalive': int.tryParse(ini['peer.persistentkeepalive'] ?? '') ?? 0,
      'allowedIps': ini['peer.allowedips'] ?? '0.0.0.0/0, ::/0',
    };

    const List<String> obfuscation = <String>[
      'jc',
      'jmin',
      'jmax',
      's1',
      's2',
      's3',
      's4',
      'h1',
      'h2',
      'h3',
      'h4',
      'i1',
      'i2',
      'i3',
      'i4',
      'i5',
    ];
    bool isAmnezia = false;
    for (final String key in obfuscation) {
      final String value = ini['interface.$key'] ?? '';
      if (value.isNotEmpty) {
        params[key] = value;
        isAmnezia = true;
      }
    }

    return VpnNode(
      id: stableId('$sourceId|wg|$endpoint|$publicKey'),
      name: '${isAmnezia ? 'آمنزیا' : 'وایرگارد'} ${Fa.num(index)}',
      protocol: isAmnezia ? NodeProtocol.amnezia : NodeProtocol.wireguard,
      host: host,
      port: port,
      sourceId: sourceId,
      params: params,
      raw: ini.toString(),
    );
  }

  static ParseReport _parseAmnezia(String body, String sourceId) {
    final ParseReport report = ParseReport(sourceId: sourceId);
    final List<String> configs = _extractConfigs(body);
    int index = 0;
    for (final String config in configs) {
      index++;
      final Map<String, String> ini = _parseIni(config);
      final VpnNode? node = _nodeFromWireguard(ini, sourceId, index);
      if (node == null) {
        continue;
      }
      report.nodes.add(
        VpnNode(
          id: node.id,
          name: node.name.replaceFirst('وایرگارد', 'آمنزیا'),
          protocol: NodeProtocol.amnezia,
          host: node.host,
          port: node.port,
          sourceId: sourceId,
          params: node.params,
          raw: node.raw,
        ),
      );
    }
    if (report.nodes.isEmpty) {
      final ParseReport fallback = _parseWireguard(body, sourceId);
      report.merge(fallback);
    }
    if (report.nodes.isEmpty && report.problems.isEmpty) {
      report.problems.add('پیکربندی آمنزیا خوانده نشد.');
    }
    return report;
  }

  static ParseReport _parseMieru(String body, String sourceId) {
    final ParseReport report = ParseReport(sourceId: sourceId);
    String text = body.trim();
    final Object? root = _tryJson(text);
    if (root == null) {
      final String? decoded = B64.tryDecode(text);
      if (decoded != null) {
        text = decoded;
      }
    }
    final Object? json = root ?? _tryJson(text);
    if (json == null) {
      report.problems.add('پاسخ میرو خوانا نبود.');
      return report;
    }

    final List<Map<String, dynamic>> entries = <Map<String, dynamic>>[];
    void visit(Object? value, [int depth = 0]) {
      if (depth > 24 || entries.length >= 512) {
        return;
      }
      if (value is Map) {
        final Map<String, dynamic> map = JsonX.asMap(value);
        if (map.containsKey('portBindings') || map.containsKey('end') || map.containsKey('profiles')) {
          entries.add(map);
          return;
        }
        for (final Object? item in map.values) {
          visit(item, depth + 1);
        }
        return;
      }
      if (value is List) {
        for (final Object? item in value) {
          visit(item, depth + 1);
        }
      }
    }

    visit(json);

    int index = 0;
    for (final Map<String, dynamic> entry in entries) {
      index++;
      Map<String, dynamic> profile = entry;
      final List<dynamic> profiles = JsonX.asList(entry['profiles']);
      if (profiles.isNotEmpty) {
        final String active = JsonX.text(entry['activeProfile']);
        final List<Map<String, dynamic>> matches = profiles
            .map(JsonX.asMap)
            .where((Map<String, dynamic> item) =>
                JsonX.text(item['profileName']) == active)
            .toList();
        if (active.isNotEmpty && matches.isEmpty) {
          report.problems.add('پروفایل فعال میرو در فایل پیدا نشد.');
          continue;
        }
        profile = matches.isNotEmpty ? matches.first : JsonX.asMap(profiles.first);
      }
      final List<dynamic> servers = JsonX.asList(profile['servers']);
      final Map<String, dynamic> endpoint = JsonX.asMap(
        profile['serverEndpoint'] ?? profile['end'] ?? profile['endpoint'] ??
            (servers.isNotEmpty ? servers.first : null),
      );
      final String host = JsonX.text(
        endpoint['ipAddress'] ?? endpoint['domainName'] ?? endpoint['host'] ?? entry['host'],
      );
      final List<dynamic> bindings = JsonX.asList(
        endpoint['portBindings'] ?? profile['portBindings'],
      );
      int port = 0;
      String transport = 'TCP';
      if (bindings.isNotEmpty) {
        final Map<String, dynamic> binding = JsonX.asMap(bindings.first);
        port = JsonX.integer(binding['port']);
        transport = JsonX.text(binding['protocol'], 'TCP');
      }
      port = port > 0 ? port : JsonX.integer(endpoint['port'] ?? entry['port']);
      if (host.isEmpty || port <= 0 || port > 65535) {
        continue;
      }
      final Map<String, dynamic> user = JsonX.asMap(
        profile['user'] ?? entry['user'],
      );
      final String username = JsonX.text(user['name'] ?? entry['username']);
      final String password = JsonX.text(user['password'] ?? entry['password']);
      report.nodes.add(
        VpnNode(
          id: stableId('$sourceId|mieru|$host|$port|$username'),
          name: JsonX.text(
            profile['profileName'] ?? entry['name'],
            'میرو ${Fa.num(index)}',
          ),
          protocol: NodeProtocol.mieru,
          host: host,
          port: port,
          sourceId: sourceId,
          params: <String, dynamic>{
            'username': username,
            'password': password,
            'transport': transport.toUpperCase(),
            'mtu': JsonX.integer(profile['mtu'], 1400),
            'multiplexing': profile['multiplexing'] is Map
                ? JsonX.text(JsonX.asMap(profile['multiplexing'])['level'], 'MULTIPLEXING_OFF')
                : JsonX.text(profile['multiplexing'], 'MULTIPLEXING_OFF'),
            'handshakeMode': JsonX.text(profile['handshakeMode']),
            'portBindings': bindings,
          },
          raw: jsonEncode(profile),
        ),
      );
    }

    if (report.nodes.isEmpty && report.problems.isEmpty) {
      report.problems.add('هیچ سرور میرویی در پاسخ نبود.');
    }
    return report;
  }

  static Object? _tryJson(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }
}

class B64 {
  const B64._();

  static String? tryDecode(String input) {
    String data = input.trim().replaceAll(RegExp(r'\s'), '');
    if (data.isEmpty) {
      return null;
    }
    data = data.replaceAll('-', '+').replaceAll('_', '/');
    final int remainder = data.length % 4;
    if (remainder == 1) {
      return null;
    }
    if (remainder > 0) {
      data = data.padRight(data.length + (4 - remainder), '=');
    }
    try {
      final List<int> bytes = base64.decode(data);
      final String decoded = utf8.decode(bytes, allowMalformed: true);
      return decoded.isEmpty ? null : decoded;
    } on FormatException {
      return null;
    }
  }

  static bool looksLikeBase64(String value) {
    final String trimmed = value.trim();
    if (trimmed.length < 16) {
      return false;
    }
    return RegExp(r'^[A-Za-z0-9+/=_\-\s]+$').hasMatch(trimmed);
  }

  static String encode(String value) => base64Encode(utf8.encode(value));
}

class SubscriptionMetadata {
  const SubscriptionMetadata({
    this.title = '',
    this.uploadBytes,
    this.downloadBytes,
    this.totalBytes,
    this.expireAt,
  });

  final String title;
  final int? uploadBytes;
  final int? downloadBytes;
  final int? totalBytes;
  final DateTime? expireAt;
}

class SubscriptionHeaders {
  const SubscriptionHeaders._();

  static final RegExp _ovpnRemote =
      RegExp(r'^\s*remote\s+\S+', multiLine: true);

  static bool looksLikeOpenVpn(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final String lower = trimmed.toLowerCase();
    if (lower.startsWith('ovpn://')) return true;
    return _ovpnRemote.hasMatch(trimmed) &&
        (lower.contains('<ca>') ||
            lower.contains('<cert>') ||
            lower.contains('dev ') ||
            lower.contains('proto '));
  }

  static String decodeProfileTitle(String? raw) {
    final String clean = (raw ?? '').trim();
    if (clean.isEmpty) return '';
    if (clean.toLowerCase().startsWith('base64:')) {
      final String encoded = clean.substring(7).trim();
      final String? decoded = B64.tryDecode(encoded);
      if (decoded != null && decoded.trim().isNotEmpty) {
        return decoded.trim();
      }
    }
    return clean;
  }

  static String parseContentDispositionTitle(String? header) {
    final String clean = (header ?? '').trim();
    if (clean.isEmpty) return '';
    final RegExpMatch? extMatch = RegExp(
      r'''filename\*\s*=\s*(?:utf-8|UTF-8)?''([^;]+)''',
    ).firstMatch(clean);
    if (extMatch != null) {
      final String value = extMatch.group(1)!.trim().replaceAll('"', '');
      try {
        final String decoded = Uri.decodeComponent(value).trim();
        if (decoded.isNotEmpty) return decoded;
      } on ArgumentError {
        if (value.isNotEmpty) return value;
      }
    }
    final RegExpMatch? basicMatch = RegExp(
      r'''filename\s*=\s*(?:"([^"]+)"|([^;]+))''',
      caseSensitive: false,
    ).firstMatch(clean);
    if (basicMatch != null) {
      final String value =
          (basicMatch.group(1) ?? basicMatch.group(2) ?? '').trim();
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static SubscriptionMetadata parse(
    Map<String, String> headers, [
    String body = '',
  ]) {
    final Map<String, String> lower = <String, String>{
      for (final MapEntry<String, String> entry in headers.entries)
        entry.key.toLowerCase().trim(): entry.value.trim(),
    };
    String bodyTitle = '';
    String bodyUserInfo = '';
    if (body.isNotEmpty) {
      for (final String rawLine in const LineSplitter().convert(body)) {
        final String line = rawLine.trim();
        if (line.isEmpty) continue;
        if (!line.startsWith('#') && !line.startsWith('//')) break;
        final String stripped =
            line.replaceFirst(RegExp(r'^(?:#+|//)\s*'), '').trim();
        final int colon = stripped.indexOf(':');
        if (colon <= 0) continue;
        final String key = stripped.substring(0, colon).trim().toLowerCase();
        final String val = stripped.substring(colon + 1).trim();
        if (key == 'profile-title' && bodyTitle.isEmpty) {
          bodyTitle = val;
        } else if (key == 'subscription-userinfo' && bodyUserInfo.isEmpty) {
          bodyUserInfo = val;
        }
      }
    }

    String title = decodeProfileTitle(lower['profile-title']);
    if (title.isEmpty) {
      title = decodeProfileTitle(bodyTitle);
    }
    if (title.isEmpty) {
      title = parseContentDispositionTitle(lower['content-disposition']);
    }

    final String userInfoRaw =
        (lower['subscription-userinfo'] ?? '').isNotEmpty
            ? lower['subscription-userinfo']!
            : bodyUserInfo;

    int? upload;
    int? download;
    int? total;
    DateTime? expire;
    if (userInfoRaw.isNotEmpty) {
      for (final String token in userInfoRaw.split(';')) {
        final String pair = token.trim();
        if (pair.isEmpty) continue;
        final int eq = pair.indexOf('=');
        if (eq <= 0) continue;
        final String key = pair.substring(0, eq).trim().toLowerCase();
        final String rawVal = pair.substring(eq + 1).trim();
        final num? numeric = num.tryParse(rawVal);
        if (numeric == null || !numeric.isFinite || numeric < 0) continue;
        final int value = numeric.round();
        switch (key) {
          case 'upload':
            upload = value;
            break;
          case 'download':
            download = value;
            break;
          case 'total':
            total = value > 0 ? value : null;
            break;
          case 'expire':
            if (value > 0 && value < 32503680000) {
              expire = DateTime.fromMillisecondsSinceEpoch(
                value * 1000,
                isUtc: true,
              );
            }
            break;
        }
      }
    }

    return SubscriptionMetadata(
      title: title,
      uploadBytes: upload,
      downloadBytes: download,
      totalBytes: total,
      expireAt: expire,
    );
  }
}
