import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

import '../core/utils.dart';
import '../models/models.dart';

class ParseReport {
  ParseReport({
    List<VpnNode>? nodes,
    List<String>? problems,
    this.sourceId = '',
  }) : nodes = nodes ?? <VpnNode>[],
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
      case SubscriptionFormat.singbox:
        return parseSingBox(trimmed, source.id);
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
    final String uncommented = const LineSplitter()
        .convert(trimmed)
        .map((String line) => line.trim())
        .where(
          (String line) =>
              line.isNotEmpty &&
              !line.startsWith('#') &&
              !line.startsWith('//'),
        )
        .join('\n');
    if (!uncommented.contains('://') &&
        !uncommented.startsWith('{') &&
        !uncommented.startsWith('[') &&
        !uncommented.contains('proxies:')) {
      final String? decoded = B64.tryDecode(uncommented);
      if (decoded != null &&
          decoded.trim() != uncommented &&
          (decoded.contains('proxies:') ||
              decoded.contains('"outbounds"') ||
              decoded.contains('[Interface]'))) {
        attempts.add(parseAuto(decoded, sourceId));
      }
    }
    final ParseReport merged = ParseReport(sourceId: sourceId);
    for (final ParseReport attempt in attempts) {
      for (final VpnNode node in attempt.nodes) {
        if (merged.nodes.any((VpnNode item) => item.id == node.id)) {
          continue;
        }
        merged.nodes.add(node);
      }
    }
    if (merged.nodes.isEmpty) {
      if (SubscriptionHeaders.looksLikeOpenVpn(trimmed)) {
        merged.problems.add(
          'پیکربندی اوپن وی پی ان خوانده نشد؛ سرور معتبر در آن پیدا نشد.',
        );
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

  static String? decodeZipText(List<int> bytes) {
    if (bytes.length < 22 ||
        bytes[0] != 0x50 ||
        bytes[1] != 0x4B ||
        bytes[2] != 0x03 ||
        bytes[3] != 0x04) {
      return null;
    }
    int u16(int offset) => bytes[offset] | (bytes[offset + 1] << 8);
    int u32(int offset) =>
        bytes[offset] |
        (bytes[offset + 1] << 8) |
        (bytes[offset + 2] << 16) |
        (bytes[offset + 3] << 24);
    String? inflate(int method, List<int> data) {
      try {
        final List<int> plain = switch (method) {
          0 => data,
          8 => ZLibDecoder(raw: true).convert(data),
          _ => const <int>[],
        };
        return plain.isEmpty ? null : utf8.decode(plain, allowMalformed: true);
      } on Object {
        return null;
      }
    }

    final List<String> texts = <String>[];
    int eocd = -1;
    final int searchFrom = bytes.length > 65557 ? bytes.length - 65557 : 0;
    for (int i = bytes.length - 22; i >= searchFrom; i--) {
      if (u32(i) == 0x06054b50) {
        eocd = i;
        break;
      }
    }
    if (eocd >= 0) {
      int offset = u32(eocd + 16);
      final int count = u16(eocd + 10);
      for (
        int entry = 0;
        entry < count && offset + 46 <= bytes.length;
        entry++
      ) {
        if (u32(offset) != 0x02014b50) {
          break;
        }
        final int method = u16(offset + 10);
        final int compressedSize = u32(offset + 20);
        final int nameLength = u16(offset + 28);
        final int extraLength = u16(offset + 30);
        final int commentLength = u16(offset + 32);
        final int localOffset = u32(offset + 42);
        if (localOffset + 30 <= bytes.length &&
            u32(localOffset) == 0x04034b50) {
          final int dataStart =
              localOffset + 30 + u16(localOffset + 26) + u16(localOffset + 28);
          final int dataEnd = dataStart + compressedSize;
          if (dataEnd <= bytes.length) {
            final String? text = inflate(
              method,
              bytes.sublist(dataStart, dataEnd),
            );
            if (text != null) {
              texts.add(text);
            }
          }
        }
        offset += 46 + nameLength + extraLength + commentLength;
      }
    }
    if (texts.isEmpty) {
      int offset = 0;
      while (offset + 30 <= bytes.length && u32(offset) == 0x04034b50) {
        final int method = u16(offset + 8);
        final int compressedSize = u32(offset + 18);
        final int dataStart = offset + 30 + u16(offset + 26) + u16(offset + 28);
        final int dataEnd = dataStart + compressedSize;
        if (dataEnd > bytes.length || compressedSize <= 0) {
          break;
        }
        final String? text = inflate(method, bytes.sublist(dataStart, dataEnd));
        if (text != null) {
          texts.add(text);
        }
        offset = dataEnd;
      }
    }
    return texts.isEmpty ? null : texts.join('\n');
  }

  static ParseReport _parseXray(String body, String sourceId) {
    final ParseReport report = ParseReport(sourceId: sourceId);
    if (looksLikeHtml(body)) {
      report.problems.add('پاسخ اشتراک صفحه وب بود، نه فهرست سرور.');
      return report;
    }
    String text = body.startsWith('\uFEFF') ? body.substring(1) : body;
    if (!text.contains('://')) {
      final String uncommented = const LineSplitter()
          .convert(text)
          .map((String line) => line.trim())
          .where((String line) =>
              line.isNotEmpty &&
              !line.startsWith('#') &&
              !line.startsWith('//'))
          .join();
      final String? decoded = B64.tryDecode(uncommented);
      if (decoded != null && decoded.contains('://')) {
        text = decoded;
      }
    } else {
      final List<String> activeLines = const LineSplitter()
          .convert(text)
          .map((String line) => line.trim())
          .where(
            (String line) =>
                line.isNotEmpty &&
                !line.startsWith('#') &&
                !line.startsWith('//'),
          )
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
      final ParseReport xrayJson = _parseXrayJson(json, sourceId);
      if (xrayJson.nodes.isNotEmpty) {
        return xrayJson;
      }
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
        report.problems.add(
          'پیکربندی اوپن وی پی ان خوانده نشد؛ سرور معتبر در آن پیدا نشد.',
        );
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

  static const Set<String> _proxySchemes = <String>{
    'vless',
    'xvless',
    'svless',
    'vmess',
    'xvmess',
    'svmess',
    'trojan',
    'xtrojan',
    'strojan',
    'ss',
    'hysteria2',
    'hy2',
    'hysteria',
    'tuic',
    'socks',
    'socks5',
    'ssh',
    'naive',
    'naive+https',
    'naive+quic',
    'anytls',
    'wg',
    'wireguard',
    'awg',
    'mieru',
    'mierus',
    'snell',
    'shadowtls',
    'http', 'https', 'phttp', 'phttps',
    'socks4', 'socks4a', 'socks5h',
    'juicity', 'gooserelay', 'ssconf', 'direct', 'xdirect',
    'dnstt', 'masterdns', 'soar', 'slipnet', 'dnst',
    'masque', 'sq', 'shadowquic', 'tor',
    'ovpn', 'sstp', 'openconnect', 'zedsecure', 'vpn',
  };

  static void _collectUris(Object? value, List<String> out) {
    if (value is String) {
      final int sep = value.indexOf('://');
      if (sep > 0 &&
          _proxySchemes.contains(value.substring(0, sep).toLowerCase())) {
        out.add(value);
      }
      return;
    }
    if (value is Map) {
      for (final Object? item in value.values) {
        _collectUris(item, out);
      }
      return;
    }
    if (value is List) {
      for (final Object? item in value) {
        _collectUris(item, out);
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
      final String withoutFragment = hash < 0
          ? payload
          : payload.substring(0, hash);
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
        case 'xvless':
        case 'svless':
        case 'trojan':
        case 'xtrojan':
        case 'strojan':
        case 'hysteria2':
        case 'hy2':
        case 'hysteria':
        case 'tuic':
        case 'socks':
        case 'socks5':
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
        case 'http':
        case 'https':
        case 'phttp':
        case 'phttps':
        case 'snell':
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
        case 'socks4':
        case 'socks4a':
        case 'socks5h':
        case 'shadowtls':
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
    final String decoded = scheme == 'ss'
        ? (_decodeSs(payload) ?? payload)
        : payload;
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
      case 'hysteria':
        protocol = scheme == 'hysteria'
            ? NodeProtocol.hysteria
            : NodeProtocol.hysteria2;
        titlePrefix = scheme == 'hysteria' ? 'هیستریا یک' : 'هیستریا';
        params['password'] = _decode(
          user.isNotEmpty
              ? user
              : (query['auth'] ?? query['auth_str'] ?? query['auth-str'] ?? ''),
        );
        if (scheme == 'hysteria') {
          params['hysteriaVersion'] = '1';
        }
        break;
      case 'tuic':
        protocol = NodeProtocol.tuic;
        titlePrefix = 'توئیک';
        final int split = user.indexOf(':');
        final String uuid = split < 0
            ? _decode(user)
            : _decode(user.substring(0, split));
        final String password = split < 0
            ? ''
            : _decode(user.substring(split + 1));
        params['uuid'] = uuid;
        params['id'] = uuid;
        params['password'] = password;
        break;
      case 'ssh':
        protocol = NodeProtocol.ssh;
        titlePrefix = 'اس اس اچ';
        final int split = user.indexOf(':');
        params['username'] = split < 0
            ? _decode(user)
            : _decode(user.substring(0, split));
        final String inlinePassword = split < 0
            ? ''
            : _decode(user.substring(split + 1));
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
        params['username'] = split < 0
            ? _decode(user)
            : _decode(user.substring(0, split));
        final String inlinePassword = split < 0
            ? ''
            : _decode(user.substring(split + 1));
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
      case 'awg':
        protocol = scheme == 'awg'
            ? NodeProtocol.amnezia
            : NodeProtocol.wireguard;
        titlePrefix = scheme == 'awg' ? 'آمنزیا' : 'وایرگارد';
        final String privateKey =
            query['privatekey'] ??
            query['private_key'] ??
            query['privateKey'] ??
            query['pk'] ??
            _decode(user);
        final String publicKey =
            query['publickey'] ??
            query['public_key'] ??
            query['publicKey'] ??
            query['peer_pk'] ??
            query['peerPublicKey'] ??
            query['pbk'] ??
            '';
        if (privateKey.isNotEmpty) {
          params['privateKey'] = privateKey;
        }
        if (publicKey.isNotEmpty) {
          params['publicKey'] = publicKey;
        }
        final String preshared =
            query['pre_shared_key'] ??
            query['presharedkey'] ??
            query['preshared_key'] ??
            query['psk'] ??
            '';
        if (preshared.isNotEmpty) {
          params['presharedKey'] = preshared;
        }
        final String localAddress =
            query['local_address'] ??
            query['localAddress'] ??
            query['address'] ??
            query['ip'] ??
            '';
        if (localAddress.isNotEmpty) {
          params['address'] = localAddress
              .split(',')
              .map((String item) => item.trim())
              .where((String item) => item.isNotEmpty)
              .toList();
        }
        final String allowedIps =
            query['allowed_ips'] ??
            query['allowedips'] ??
            query['allowedIPs'] ??
            '';
        if (allowedIps.isNotEmpty) {
          params['allowedIps'] = allowedIps;
        }
        if (query['mtu'] != null) {
          params['mtu'] = int.tryParse(query['mtu']!) ?? 1420;
        }
        if (query['dns'] != null) {
          params['dns'] = query['dns']!
              .split(',')
              .map((String item) => item.trim())
              .where((String item) => item.isNotEmpty)
              .toList();
        }
        if (query['keepalive'] != null ||
            query['persistent_keepalive'] != null) {
          params['keepalive'] =
              int.tryParse(
                query['keepalive'] ?? query['persistent_keepalive']!,
              ) ??
              0;
        }
        for (final String key in <String>[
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
        ]) {
          final String? value = query[key] ?? query[key.toUpperCase()];
          if (value != null && value.isNotEmpty) {
            params[key] = value;
            protocol = NodeProtocol.amnezia;
          }
        }
        break;
      case 'mieru':
      case 'mierus':
        protocol = NodeProtocol.mieru;
        titlePrefix = 'میرو';
        final int split = user.indexOf(':');
        params['username'] = split < 0
            ? _decode(user)
            : _decode(user.substring(0, split));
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
        params['username'] = split < 0
            ? _decode(user)
            : _decode(user.substring(0, split));
        params['password'] = split < 0
            ? ''
            : _decode(user.substring(split + 1));
        break;
      case 'http':
      case 'https':
      case 'phttp':
      case 'phttps':
        protocol = NodeProtocol.http;
        titlePrefix = 'اچ تی تی پی';
        final int split = user.indexOf(':');
        params['username'] = split < 0
            ? _decode(user)
            : _decode(user.substring(0, split));
        params['password'] = split < 0
            ? ''
            : _decode(user.substring(split + 1));
        if (scheme == 'https' || scheme == 'phttps') {
          params['security'] ??= 'tls';
        }
        break;
      case 'snell':
        protocol = NodeProtocol.snell;
        titlePrefix = 'اسنل';
        params['password'] = _decode(
          user.isNotEmpty ? user : (query['psk'] ?? query['password'] ?? ''),
        );
        break;
      case 'shadowtls':
        protocol = NodeProtocol.shadowtls;
        titlePrefix = 'شدو تی ال اس';
        params['password'] = _decode(
          user.isNotEmpty ? user : (query['password'] ?? query['psk'] ?? ''),
        );
        params['version'] = query['version'] ?? '3';
        params['security'] ??= 'tls';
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
    final String body = queryStart >= 0
        ? payload.substring(0, queryStart)
        : payload;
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
    if (host.isEmpty || port <= 0) {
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
      'allowInsecure': JsonX.boolean(
        data['allowInsecure'] ?? data['verify_cert'],
      ),
    };
    final String label = name.isNotEmpty
        ? name
        : JsonX.text(data['ps'], 'وی مس $host');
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
        return 1080;
      case 'http':
      case 'phttp':
        return 80;
      case 'snell':
        return 8388;
      case 'wg':
      case 'wireguard':
      case 'awg':
        return 51820;
      case 'trojan':
      case 'strojan':
      case 'hysteria2':
      case 'hy2':
      case 'hysteria':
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
    final String security = JsonX.text(params['security'] ?? params['tls'])
        .toLowerCase();
    if (security.isNotEmpty) {
      params['security'] = security;
    }
    if (params['allowInsecure'] == null) {
      final String insecure = JsonX.text(
        params['insecure'] ?? params['allow_insecure'],
      );
      params['allowInsecure'] =
          insecure == '1' || insecure.toLowerCase() == 'true';
    }
  }

  static ParseReport _parseXrayJson(Object? root, String sourceId) {
    final ParseReport report = ParseReport(sourceId: sourceId);
    if (root is! Map) {
      return report;
    }
    final List<dynamic> outbounds = JsonX.asList(root['outbounds']);
    int index = 0;
    for (final Object? item in outbounds) {
      if (item is! Map) {
        continue;
      }
      final Map<String, dynamic> outbound = JsonX.asMap(item);
      final String protocolName = JsonX.text(outbound['protocol'])
          .toLowerCase();
      final NodeProtocol? protocol = switch (protocolName) {
        'vless' => NodeProtocol.vless,
        'vmess' => NodeProtocol.vmess,
        'trojan' => NodeProtocol.trojan,
        'shadowsocks' => NodeProtocol.shadowsocks,
        'wireguard' => NodeProtocol.wireguard,
        'socks' => NodeProtocol.socks,
        'http' => NodeProtocol.http,
        'hysteria' => NodeProtocol.hysteria,
        'direct' => NodeProtocol.direct,
        _ => null,
      };
      if (protocol == null) {
        continue;
      }
      index++;
      final Map<String, dynamic> settings = JsonX.asMap(outbound['settings']);
      final Map<String, dynamic> stream = JsonX.asMap(
        outbound['streamSettings'],
      );
      final Map<String, dynamic> params = <String, dynamic>{};
      String host = '';
      int port = 0;

      void streamParams() {
        final String network = JsonX.text(
          stream['network'],
          'tcp',
        ).toLowerCase();
        params['network'] = network == 'raw' ? 'tcp' : network;
        final String security = JsonX.text(
          stream['security'],
          'none',
        ).toLowerCase();
        if (security.isNotEmpty && security != 'none') {
          params['security'] = security;
        }
        final Map<String, dynamic> tls = JsonX.asMap(stream['tlsSettings']);
        if (tls.isNotEmpty) {
          void putTls(String key, Object? value) {
            final String text = value is List
                ? value.map((Object? e) => JsonX.text(e)).join(',')
                : JsonX.text(value);
            if (text.isNotEmpty) {
              params[key] = text;
            }
          }

          putTls('sni', tls['serverName']);
          putTls('alpn', tls['alpn']);
          putTls('fp', tls['fingerprint']);
          if (JsonX.boolean(tls['allowInsecure'])) {
            params['allowInsecure'] = true;
          }
        }
        final Map<String, dynamic> reality = JsonX.asMap(
          stream['realitySettings'],
        );
        if (reality.isNotEmpty) {
          params['security'] = 'reality';
          for (final MapEntry<String, String> entry in <String, String>{
            'sni': 'serverName',
            'pbk': 'publicKey',
            'sid': 'shortId',
            'spx': 'spiderX',
            'fp': 'fingerprint',
          }.entries) {
            final String value = JsonX.text(reality[entry.value]);
            if (value.isNotEmpty) {
              params[entry.key] = value;
            }
          }
        }
        final Map<String, dynamic> transportSettings = JsonX.asMap(
          stream['wsSettings'] ??
              stream['grpcSettings'] ??
              stream['xhttpSettings'] ??
              stream['splithttpSettings'] ??
              stream['httpupgradeSettings'] ??
              stream['httpSettings'] ??
              stream['h2Settings'] ??
              stream['tcpSettings'] ??
              stream['kcpSettings'] ??
              stream['quicSettings'],
        );
        if (transportSettings.isNotEmpty) {
          final String path = JsonX.text(transportSettings['path']);
          if (path.isNotEmpty) {
            params['path'] = path;
          }
          final Object? hostValue = transportSettings['host'];
          final String transportHost = hostValue is List
              ? hostValue.map((Object? e) => JsonX.text(e)).join(',')
              : JsonX.text(hostValue);
          if (transportHost.isNotEmpty) {
            params['host'] = transportHost;
          }
          final String service = JsonX.text(
            transportSettings['serviceName'] ??
                transportSettings['service_name'],
          );
          if (service.isNotEmpty) {
            params['serviceName'] = service;
          }
          final String authority = JsonX.text(transportSettings['authority']);
          if (authority.isNotEmpty) {
            params['authority'] = authority;
          }
          final String mode = JsonX.text(transportSettings['mode']);
          if (mode.isNotEmpty) {
            params['mode'] = mode;
          }
          if (transportSettings['extra'] != null) {
            params['extra'] = transportSettings['extra'] is Map
                ? jsonEncode(transportSettings['extra'])
                : JsonX.text(transportSettings['extra']);
          }
          if (transportSettings['headers'] is Map) {
            final Map<String, dynamic> headers = JsonX.asMap(
              transportSettings['headers'],
            );
            params['headers'] = jsonEncode(headers);
            final String headerHost = JsonX.text(
              headers['Host'] ?? headers['host'],
            );
            if (headerHost.isNotEmpty && params['host'] == null) {
              params['host'] = headerHost;
            }
          }
          final Map<String, dynamic> header = JsonX.asMap(
            transportSettings['header'],
          );
          final String headerType = JsonX.text(header['type']);
          if (headerType.isNotEmpty && headerType != 'none') {
            params['headerType'] = headerType;
          }
          final String seed = JsonX.text(transportSettings['seed']);
          if (seed.isNotEmpty) {
            params['seed'] = seed;
          }
        }
      }

      switch (protocol) {
        case NodeProtocol.vless:
        case NodeProtocol.vmess:
          final List<dynamic> vnext = JsonX.asList(settings['vnext']);
          if (vnext.isEmpty || vnext.first is! Map) {
            continue;
          }
          final Map<String, dynamic> server = JsonX.asMap(vnext.first);
          host = JsonX.text(server['address']);
          port = JsonX.integer(server['port']);
          final List<dynamic> users = JsonX.asList(server['users']);
          if (users.isNotEmpty && users.first is Map) {
            final Map<String, dynamic> user = JsonX.asMap(users.first);
            params['id'] = JsonX.text(user['id']);
            final String flow = JsonX.text(user['flow']);
            if (flow.isNotEmpty) {
              params['flow'] = flow;
            }
            final String encryption = JsonX.text(user['encryption']);
            if (encryption.isNotEmpty) {
              params['encryption'] = encryption;
            }
            final String cipher = JsonX.text(user['security']);
            if (cipher.isNotEmpty && protocol == NodeProtocol.vmess) {
              params['method'] = cipher;
            }
            if (user['alterId'] != null) {
              params['alterId'] = JsonX.integer(user['alterId']);
            }
          }
          streamParams();
          break;
        case NodeProtocol.trojan:
        case NodeProtocol.shadowsocks:
        case NodeProtocol.socks:
        case NodeProtocol.http:
          final List<dynamic> servers = JsonX.asList(settings['servers']);
          if (servers.isEmpty || servers.first is! Map) {
            continue;
          }
          final Map<String, dynamic> server = JsonX.asMap(servers.first);
          host = JsonX.text(server['address']);
          port = JsonX.integer(server['port']);
          final String password = JsonX.text(server['password']);
          if (password.isNotEmpty) {
            params['password'] = password;
          }
          final String method = JsonX.text(server['method']);
          if (method.isNotEmpty) {
            params['method'] = method;
          }
          final List<dynamic> users = JsonX.asList(server['users']);
          if (users.isNotEmpty && users.first is Map) {
            final Map<String, dynamic> user = JsonX.asMap(users.first);
            params['username'] = JsonX.text(user['user'] ?? user['username']);
            final String userPassword = JsonX.text(
              user['pass'] ?? user['password'],
            );
            if (userPassword.isNotEmpty) {
              params['password'] = userPassword;
            }
          }
          if (protocol == NodeProtocol.trojan) {
            streamParams();
          }
          break;
        case NodeProtocol.wireguard:
          params['privateKey'] = JsonX.text(settings['secretKey']);
          params['address'] = JsonX.asList(settings['address'])
              .map((Object? e) => JsonX.text(e))
              .where((String e) => e.isNotEmpty)
              .toList();
          if (settings['mtu'] != null) {
            params['mtu'] = JsonX.integer(settings['mtu'], 1420);
          }
          final List<dynamic> peers = JsonX.asList(settings['peers']);
          if (peers.isEmpty || peers.first is! Map) {
            continue;
          }
          final Map<String, dynamic> peer = JsonX.asMap(peers.first);
          params['publicKey'] = JsonX.text(peer['publicKey']);
          final String preshared = JsonX.text(peer['preSharedKey']);
          if (preshared.isNotEmpty) {
            params['presharedKey'] = preshared;
          }
          final String endpoint = JsonX.text(peer['endpoint']);
          final int colon = endpoint.lastIndexOf(':');
          if (colon <= 0) {
            continue;
          }
          host = endpoint
              .substring(0, colon)
              .replaceAll(RegExp(r'^\[|\]$'), '');
          port = int.tryParse(endpoint.substring(colon + 1)) ?? 51820;
          final Object? allowed = peer['allowedIPs'];
          if (allowed is List) {
            params['allowedIps'] = allowed
                .map((Object? e) => JsonX.text(e))
                .join(',');
          }
          if (peer['keepAlive'] != null) {
            params['keepalive'] = JsonX.integer(peer['keepAlive']);
          }
          break;
        case NodeProtocol.hysteria2:
          host = JsonX.text(settings['address'] ?? settings['server']);
          port = JsonX.integer(settings['port'] ?? settings['server_port']);
          params['password'] = JsonX.text(
            settings['auth'] ?? settings['password'],
          );
          params['hysteriaVersion'] = '1';
          streamParams();
          break;
        default:
          continue;
      }
      if (host.isEmpty || port <= 0) {
        continue;
      }
      final String name = JsonX.text(
        outbound['tag'],
        '${protocol.label} ${Fa.num(index)}',
      );
      report.nodes.add(
        VpnNode(
          id: stableId('$sourceId|xray|$name|$host|$port|${protocol.name}'),
          name: name,
          protocol: protocol,
          host: host,
          port: port,
          sourceId: sourceId,
          params: params,
          raw: jsonEncode(outbound),
        ),
      );
    }
    return report;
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
      int port = JsonX.integer(raw['server_port'] ?? raw['port']);
      if (server.isEmpty && (type == 'wireguard' || type == 'awg')) {
        final List<dynamic> peers = JsonX.asList(raw['peers']);
        if (peers.isNotEmpty && peers.first is Map) {
          final Map<String, dynamic> peer = JsonX.asMap(peers.first);
          server = JsonX.text(peer['address'] ?? peer['server']);
          port = JsonX.integer(peer['port'] ?? peer['server_port']);
        }
      }
      if (server.isEmpty || port <= 0) {
        final List<dynamic> fallback = _fallbackHostPort(raw, type);
        if (server.isEmpty) server = fallback[0] as String;
        if (port <= 0) port = fallback[1] as int;
      }
      if (server.isEmpty) {
        continue;
      }
      index++;
      final Map<String, dynamic> proxy = <String, dynamic>{
        ...raw,
        'name': JsonX.text(raw['tag'], 'سینگ باکس ${Fa.num(index)}'),
        'server': server,
        'port': port,
      };
      report.merge(_parseProxyMap(proxy, sourceId, index, singBox: true));
    }
    if (report.nodes.isEmpty && report.problems.isEmpty) {
      report.problems.add('هیچ سروری در فایل سینگ باکس نبود.');
    }
    return report;
  }

  static ParseReport _parseProxyMap(
    Map<String, dynamic> proxy,
    String sourceId,
    int index, {
    bool singBox = false,
  }) {
    final ParseReport report = ParseReport(sourceId: sourceId);
    final String type = JsonX.text(proxy['type']).toLowerCase();
    NodeProtocol? protocol = _protocolFromClash(type);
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
    protocol = _normalizeProxyParams(proxy, protocol, params);
    final String name = JsonX.text(
      proxy['name'] ?? proxy['tag'],
      '${protocol.label} $host',
    );
    report.nodes.add(
      VpnNode(
        id: stableId(
          '$sourceId|${singBox ? 'singbox' : 'clash'}|$name|$host|$port|${protocol.name}',
        ),
        name: name,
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

  static NodeProtocol _normalizeProxyParams(
    Map<String, dynamic> proxy,
    NodeProtocol protocol,
    Map<String, dynamic> params,
  ) {
    String text(List<String> keys) {
      for (final String key in keys) {
        final String value = JsonX.text(proxy[key]);
        if (value.isNotEmpty) {
          return value;
        }
      }
      return '';
    }

    void put(String key, Object? value) {
      if (value == null) {
        return;
      }
      if (value is String && value.isEmpty) {
        return;
      }
      params[key] = value;
    }

    String typeOf(Map<String, dynamic> map) =>
        JsonX.text(map['type']).toLowerCase();

    String joinList(Object? value) {
      if (value is List) {
        return value
            .map((Object? item) => JsonX.text(item))
            .where((String item) => item.isNotEmpty)
            .join(',');
      }
      return JsonX.text(value);
    }

    if (JsonX.text(params['type']).toLowerCase() == typeOf(proxy)) {
      params.remove('type');
    }
    put('id', text(<String>['uuid', 'id']));
    put('method', text(<String>['cipher', 'method']));
    put(
      'sni',
      text(<String>['servername', 'server-name', 'sni', 'server_name']),
    );
    put(
      'password',
      text(<String>['password', 'psk', 'auth-str', 'auth_str', 'auth']),
    );
    put('username', text(<String>['username', 'user']));
    put('flow', text(<String>['flow']));
    put('encryption', text(<String>['encryption']));
    put(
      'fp',
      text(<String>[
        'client-fingerprint',
        'client_fingerprint',
        'fingerprint',
        'fp',
      ]),
    );
    put('alpn', joinList(proxy['alpn']));
    if (proxy['alterId'] != null ||
        proxy['alter-id'] != null ||
        proxy['alter_id'] != null) {
      params['alterId'] = JsonX.integer(
        proxy['alterId'] ?? proxy['alter-id'] ?? proxy['alter_id'],
      );
    }
    if (JsonX.boolean(proxy['tls'])) {
      params['security'] = params['security'] ?? 'tls';
    }
    if (JsonX.boolean(proxy['skip-cert-verify']) ||
        JsonX.boolean(proxy['insecure'])) {
      params['allowInsecure'] = true;
    }
    final String network = text(<String>['network']);
    if (network.isNotEmpty) {
      params['network'] = network.toLowerCase();
    }

    void transportOpts(Object? raw, String transport) {
      if (raw is! Map) {
        return;
      }
      final Map<String, dynamic> opts = JsonX.asMap(raw);
      params['network'] = transport;
      put('path', JsonX.text(opts['path']));
      final Object? hostValue = opts['host'];
      put(
        'host',
        hostValue is List ? joinList(hostValue) : JsonX.text(hostValue),
      );
      put('mode', JsonX.text(opts['mode']));
      put(
        'serviceName',
        JsonX.text(
          opts['grpc-service-name'] ??
              opts['service-name'] ??
              opts['service_name'],
        ),
      );
      if (opts['headers'] is Map) {
        final Map<String, dynamic> headers = JsonX.asMap(opts['headers']);
        final String headerHost = JsonX.text(
          headers['Host'] ?? headers['host'],
        );
        if (headerHost.isNotEmpty) {
          params['host'] = headerHost;
        }
        params['headers'] = jsonEncode(headers);
      }
      if (opts['extra'] != null) {
        params['extra'] = opts['extra'] is Map || opts['extra'] is List
            ? jsonEncode(opts['extra'])
            : JsonX.text(opts['extra']);
      }
      if (opts['download-settings'] != null ||
          opts['downloadSettings'] != null) {
        params['downloadSettings'] = jsonEncode(
          opts['download-settings'] ?? opts['downloadSettings'],
        );
      }
    }

    transportOpts(proxy['ws-opts'], 'ws');
    transportOpts(proxy['grpc-opts'], 'grpc');
    transportOpts(proxy['h2-opts'], 'http');
    transportOpts(proxy['http-opts'], 'http');
    transportOpts(proxy['xhttp-opts'] ?? proxy['splithttp-opts'], 'xhttp');
    transportOpts(proxy['httpupgrade-opts'], 'httpupgrade');

    if (proxy['reality-opts'] is Map) {
      final Map<String, dynamic> reality = JsonX.asMap(proxy['reality-opts']);
      put(
        'pbk',
        JsonX.text(
          reality['public-key'] ??
              reality['public_key'] ??
              reality['publickey'] ??
              reality['pbk'],
        ),
      );
      put(
        'sid',
        JsonX.text(
          reality['short-id'] ??
              reality['short_id'] ??
              reality['shortid'] ??
              reality['sid'],
        ),
      );
      put('spx', JsonX.text(reality['spider-x'] ?? reality['spiderX']));
      params['security'] = 'reality';
    }

    if (proxy['tls'] is Map) {
      final Map<String, dynamic> tls = JsonX.asMap(proxy['tls']);
      if (JsonX.boolean(tls['enabled'])) {
        params['security'] = params['security'] ?? 'tls';
        put('sni', JsonX.text(tls['server_name']));
        put('alpn', joinList(tls['alpn']));
        if (JsonX.boolean(tls['insecure'])) {
          params['allowInsecure'] = true;
        }
        if (JsonX.boolean(tls['disable_sni'])) {
          params['disableSni'] = true;
        }
        put('pcs', JsonX.text(tls['certificate_public_key_sha256']));
        if (tls['utls'] is Map) {
          final Map<String, dynamic> utls = JsonX.asMap(tls['utls']);
          if (JsonX.boolean(utls['enabled'])) {
            put('fp', JsonX.text(utls['fingerprint']));
          }
        }
        if (tls['reality'] is Map) {
          final Map<String, dynamic> reality = JsonX.asMap(tls['reality']);
          if (JsonX.boolean(reality['enabled'])) {
            params['security'] = 'reality';
            put('pbk', JsonX.text(reality['public_key']));
            put('sid', JsonX.text(reality['short_id']));
          }
        }
      }
    }

    if (proxy['transport'] is Map) {
      final Map<String, dynamic> transport = JsonX.asMap(proxy['transport']);
      final String transportType = JsonX.text(transport['type']).toLowerCase();
      if (transportType.isNotEmpty) {
        params['network'] = transportType;
      }
      put('path', JsonX.text(transport['path']));
      put('serviceName', JsonX.text(transport['service_name']));
      final Object? hostValue = transport['host'];
      if (hostValue is List) {
        put('host', joinList(hostValue));
      } else {
        put('host', JsonX.text(hostValue));
      }
      if (transport['headers'] is Map) {
        final Map<String, dynamic> headers = JsonX.asMap(transport['headers']);
        final String headerHost = JsonX.text(
          headers['Host'] ?? headers['host'],
        );
        if (headerHost.isNotEmpty) {
          params['host'] = headerHost;
        }
        params['headers'] = jsonEncode(headers);
      }
      if (transport['max_early_data'] != null) {
        params['maxEarlyData'] = JsonX.integer(transport['max_early_data']);
      }
      put(
        'earlyDataHeaderName',
        JsonX.text(transport['early_data_header_name']),
      );
      put('mode', JsonX.text(transport['mode']));
      if (transport['extra'] != null) {
        params['extra'] = transport['extra'] is Map
            ? jsonEncode(transport['extra'])
            : JsonX.text(transport['extra']);
      }
    }

    switch (protocol) {
      case NodeProtocol.shadowsocks:
        final String plugin = text(<String>['plugin']);
        if (plugin.isNotEmpty) {
          params['plugin'] = plugin;
          final Object? pluginOpts =
              proxy['plugin-opts'] ?? proxy['plugin_opts'];
          if (pluginOpts is Map) {
            final Map<String, dynamic> opts = JsonX.asMap(pluginOpts);
            final List<String> parts = <String>[plugin];
            for (final MapEntry<String, dynamic> entry in opts.entries) {
              if (entry.value is bool) {
                if (entry.value == true) {
                  parts.add(entry.key);
                }
              } else if (JsonX.text(entry.value).isNotEmpty) {
                parts.add('${entry.key}=${JsonX.text(entry.value)}');
              }
            }
            params['plugin'] = parts.join(';');
          } else if (JsonX.text(pluginOpts).isNotEmpty) {
            final String opts = JsonX.text(pluginOpts);
            params['plugin'] = opts.startsWith(plugin) ? opts : '$plugin;$opts';
          }
        }
        final Object? uot = proxy['udp-over-tcp'] ?? proxy['udp_over_tcp'];
        if (uot is bool && uot) {
          params['uot'] = '1';
        } else if (uot is Map && JsonX.boolean(JsonX.asMap(uot)['enabled'])) {
          params['uot'] = '1';
        }
        break;
      case NodeProtocol.hysteria2:
        final Object? obfs = proxy['obfs'];
        if (obfs is Map) {
          final Map<String, dynamic> obfsMap = JsonX.asMap(obfs);
          put('obfs', JsonX.text(obfsMap['type']));
          put('obfs-password', JsonX.text(obfsMap['password']));
        } else {
          put('obfs', JsonX.text(obfs));
          put(
            'obfs-password',
            text(<String>['obfs-password', 'obfs_password']),
          );
        }
        put('mport', text(<String>['ports', 'mport']));
        put('hop-interval', text(<String>['hop-interval', 'hop_interval']));
        put('up', text(<String>['up', 'up_mbps', 'up-mbps']));
        put('down', text(<String>['down', 'down_mbps', 'down-mbps']));
        if (JsonX.text(proxy['type']).toLowerCase() == 'hysteria') {
          params['hysteriaVersion'] = '1';
          put('protocol', text(<String>['protocol']));
        }
        break;
      case NodeProtocol.tuic:
        put(
          'congestion_control',
          text(<String>['congestion-controller', 'congestion_control']),
        );
        put(
          'udp_relay_mode',
          text(<String>['udp-relay-mode', 'udp_relay_mode']),
        );
        if (JsonX.boolean(proxy['reduce-rtt']) ||
            JsonX.boolean(proxy['zero_rtt_handshake'])) {
          params['reduce-rtt'] = 'true';
        }
        put('heartbeat', text(<String>['heartbeat-interval', 'heartbeat']));
        if (JsonX.boolean(proxy['disable-sni'])) {
          params['disableSni'] = true;
        }
        break;
      case NodeProtocol.ssh:
        put(
          'privateKey',
          text(<String>['private-key', 'private_key', 'privateKey']),
        );
        put(
          'privateKeyPassphrase',
          text(<String>['private-key-passphrase', 'private_key_passphrase']),
        );
        final Object? hostKey = proxy['host-key'] ?? proxy['host_key'];
        put(
          'hostKey',
          hostKey is List ? joinList(hostKey) : JsonX.text(hostKey),
        );
        break;
      case NodeProtocol.naive:
        if (JsonX.boolean(proxy['quic'])) {
          params['quic'] = 'true';
        }
        put(
          'quic-congestion-control',
          text(<String>[
            'quic-congestion-controller',
            'quic_congestion_control',
          ]),
        );
        params['security'] = params['security'] ?? 'tls';
        break;
      case NodeProtocol.anytls:
        params['security'] = params['security'] ?? 'tls';
        break;
      case NodeProtocol.mieru:
        put('transport', text(<String>['transport']));
        put('multiplexing', text(<String>['multiplexing']));
        put(
          'handshakeMode',
          text(<String>['handshake-mode', 'handshake_mode', 'handshakeMode']),
        );
        final Object? bindings = proxy['portBindings'];
        if (bindings is List && bindings.isNotEmpty) {
          params['portBindings'] = bindings;
        } else {
          final String portRange = text(<String>['port-range', 'port_range']);
          params['portBindings'] = <Object>[
            <String, dynamic>{
              'port': JsonX.integer(proxy['port'] ?? proxy['server_port']),
              'protocol': JsonX.text(proxy['transport'], 'TCP').toUpperCase(),
              if (portRange.isNotEmpty) 'portRange': portRange,
            },
          ];
        }
        break;
      case NodeProtocol.wireguard:
      case NodeProtocol.amnezia:
        put(
          'privateKey',
          text(<String>['private-key', 'private_key', 'privateKey']),
        );
        put(
          'publicKey',
          text(<String>[
            'public-key',
            'public_key',
            'publicKey',
            'peer_public_key',
          ]),
        );
        put(
          'presharedKey',
          text(<String>[
            'pre-shared-key',
            'pre_shared_key',
            'preshared-key',
            'presharedKey',
          ]),
        );
        final List<String> addresses = <String>[];
        void addAddresses(Object? value) {
          if (value is List) {
            for (final Object? item in value) {
              addAddresses(item);
            }
          } else {
            for (final String part in JsonX.text(value).split(',')) {
              final String trimmed = part.trim();
              if (trimmed.isNotEmpty && !addresses.contains(trimmed)) {
                addresses.add(trimmed);
              }
            }
          }
        }

        addAddresses(proxy['address']);
        addAddresses(proxy['local_address']);
        addAddresses(proxy['ip']);
        addAddresses(proxy['ipv6']);
        final List<dynamic> peers = JsonX.asList(proxy['peers']);
        if (peers.isNotEmpty && peers.first is Map) {
          final Map<String, dynamic> peer = JsonX.asMap(peers.first);
          put(
            'publicKey',
            JsonX.text(peer['public_key'] ?? peer['public-key']),
          );
          put(
            'presharedKey',
            JsonX.text(peer['pre_shared_key'] ?? peer['pre-shared-key']),
          );
          final Object? allowed = peer['allowed_ips'] ?? peer['allowed-ips'];
          if (allowed != null) {
            params['allowedIps'] = joinList(allowed);
          }
          final Object? keepalive =
              peer['persistent_keepalive_interval'] ??
              peer['persistent-keepalive'];
          if (keepalive != null) {
            params['keepalive'] = JsonX.integer(keepalive);
          }
        }
        if (addresses.isNotEmpty) {
          params['address'] = addresses;
        }
        final Object? allowedIps = proxy['allowed-ips'] ?? proxy['allowed_ips'];
        if (allowedIps != null) {
          params['allowedIps'] = joinList(allowedIps);
        }
        if (proxy['mtu'] != null) {
          params['mtu'] = JsonX.integer(proxy['mtu'], 1420);
        }
        if (proxy['dns'] != null) {
          params['dns'] = joinList(proxy['dns'])
              .split(',')
              .where((String item) => item.isNotEmpty)
              .toList();
        }
        final Object? reserved = proxy['reserved'];
        if (reserved != null) {
          params['reserved'] = joinList(reserved);
        }
        final Object? awgOptions = proxy['amnezia-wg-option'] ?? proxy['awg'];
        if (awgOptions is Map) {
          final Map<String, dynamic> awg = JsonX.asMap(awgOptions);
          for (final String key in <String>[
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
          ]) {
            if (awg[key] != null) {
              params[key] = awg[key].toString();
            }
          }
          if (awg.isNotEmpty) {
            protocol = NodeProtocol.amnezia;
          }
        }
        break;
      case NodeProtocol.snell:
        if (proxy['version'] != null) {
          params['version'] = JsonX.text(proxy['version']);
        }
        if (proxy['obfs-opts'] is Map) {
          final Map<String, dynamic> obfs = JsonX.asMap(proxy['obfs-opts']);
          put('obfs', JsonX.text(obfs['mode']));
          put('obfs-host', JsonX.text(obfs['host']));
        }
        break;
      case NodeProtocol.http:
        if (JsonX.boolean(proxy['tls'])) {
          params['security'] = 'tls';
        }
        break;
      default:
        break;
    }
    if (protocol == NodeProtocol.vmess) {
      final String cipher = JsonX.text(params['method']);
      final String security = JsonX.text(params['security']);
      if (cipher.isEmpty &&
          security.isNotEmpty &&
          security != 'tls' &&
          security != 'reality' &&
          security != 'none') {
        params['method'] = security;
        params.remove('security');
      }
      if (JsonX.boolean(proxy['tls']) ||
          (proxy['tls'] is Map &&
              JsonX.boolean(JsonX.asMap(proxy['tls'])['enabled']))) {
        params['security'] = 'tls';
      }
    }
    return protocol;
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
    int index = 0;
    for (final Object? raw in proxies) {
      if (raw is! Map) {
        continue;
      }
      index++;
      report.merge(_parseProxyMap(JsonX.asMap(raw), sourceId, index));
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
        report.problems.add(
          'پیکربندی وایرگارد شماره ${Fa.num(index)} ناقص بود.',
        );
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
      final List<String> parts = text.split(
        RegExp(r'\[Interface\]', caseSensitive: false),
      );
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
    void visit(Object? value) {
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
          visit(item);
        }
        return;
      }
      if (value is List) {
        for (final Object? item in value) {
          visit(item);
        }
      }
    }

    visit(json);
    return configs;
  }

  static String _jsonWireguardToIni(Map<String, dynamic> json) {
    final List<dynamic> addresses = JsonX.asList(
      json['addresses'] ?? json['address'],
    );
    final Object? peer = json['peer'];
    final Map<String, dynamic> peerMap = peer is Map ? JsonX.asMap(peer) : json;
    final String endpoint = JsonX.text(peerMap['endpoint'] ?? json['endpoint']);
    final StringBuffer buffer = StringBuffer('[Interface]\n');
    buffer.writeln('PrivateKey = ${JsonX.text(json['privateKey'])}');
    buffer.writeln(
      'Address = ${addresses.map((Object? item) => item.toString()).join(', ')}',
    );
    if (json['mtu'] != null) {
      buffer.writeln('MTU = ${JsonX.integer(json['mtu'])}');
    }
    buffer.writeln('[Peer]');
    buffer.writeln(
      'PublicKey = ${JsonX.text(peerMap['publicKey'] ?? json['publicKey'])}',
    );
    if (JsonX.text(peerMap['preSharedKey'] ?? json['preSharedKey'])
        .isNotEmpty) {
      buffer.writeln(
        'PresharedKey = ${JsonX.text(peerMap['preSharedKey'] ?? json['preSharedKey'])}',
      );
    }
    buffer.writeln('Endpoint = $endpoint');
    buffer.writeln('AllowedIPs = 0.0.0.0/0, ::/0');
    buffer.writeln(
      'PersistentKeepalive = ${JsonX.integer(json['persistentKeepalive'], 25)}',
    );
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
    final String host = endpoint
        .substring(0, colon)
        .replaceAll(RegExp(r'^\[|\]$'), '');
    final int port = int.tryParse(endpoint.substring(colon + 1)) ?? 51820;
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
      'dns': (ini['interface.dns'] ?? '')
          .split(',')
          .map((String e) => e.trim())
          .where((String e) => e.isNotEmpty)
          .toList(),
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
    void visit(Object? value) {
      if (value is Map) {
        final Map<String, dynamic> map = JsonX.asMap(value);
        if (map.containsKey('portBindings') ||
            map.containsKey('end') ||
            map.containsKey('profiles')) {
          entries.add(map);
          return;
        }
        for (final Object? item in map.values) {
          visit(item);
        }
        return;
      }
      if (value is List) {
        for (final Object? item in value) {
          visit(item);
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
            .where(
              (Map<String, dynamic> item) =>
                  JsonX.text(item['profileName']) == active,
            )
            .toList();
        if (active.isNotEmpty && matches.isEmpty) {
          report.problems.add('پروفایل فعال میرو در فایل پیدا نشد.');
          continue;
        }
        profile = matches.isNotEmpty
            ? matches.first
            : JsonX.asMap(profiles.first);
      }
      final List<dynamic> servers = JsonX.asList(profile['servers']);
      final Map<String, dynamic> endpoint = JsonX.asMap(
        profile['serverEndpoint'] ??
            profile['end'] ??
            profile['endpoint'] ??
            (servers.isNotEmpty ? servers.first : null),
      );
      final String host = JsonX.text(
        endpoint['ipAddress'] ??
            endpoint['domainName'] ??
            endpoint['host'] ??
            entry['host'],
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
      if (host.isEmpty || port <= 0) {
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
                ? JsonX.text(
                    JsonX.asMap(profile['multiplexing'])['level'],
                    'MULTIPLEXING_OFF',
                  )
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

  static final RegExp _ovpnRemote = RegExp(
    r'^\s*remote\s+\S+',
    multiLine: true,
  );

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
      final String value = (basicMatch.group(1) ?? basicMatch.group(2) ?? '')
          .trim();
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
        final String stripped = line
            .replaceFirst(RegExp(r'^(?:#+|//)\s*'), '')
            .trim();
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

    final String userInfoRaw = (lower['subscription-userinfo'] ?? '').isNotEmpty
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
