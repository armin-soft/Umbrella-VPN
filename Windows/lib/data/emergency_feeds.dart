import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../data/parsers.dart';
import '../models/models.dart';

class EmergencyFeeds {
  const EmergencyFeeds._();

  static const List<String> urls = <String>[
    'https://raw.githubusercontent.com/armin-soft/Umbrella-Emergency/main/All.txt',
  ];
  static const int maxBytes = 16 * 1024 * 1024;
  static Future<List<VpnNode>> Function()? loadForFailover;
  static const Duration timeout = Duration(seconds: 15);

  static const Set<String> supported = <String>{
    'vless', 'xvless', 'svless', 'vmess', 'xvmess', 'svmess', 'trojan',
    'xtrojan', 'strojan', 'ss', 'ssconf', 'hysteria2', 'hy2', 'hysteria',
    'tuic', 'anytls', 'juicity', 'sq', 'shadowquic', 'openconnect', 'sstp',
    'masque', 'shadowtls', 'snell', 'ssh', 'naive', 'naive+https',
    'naive+quic', 'mieru', 'mierus', 'socks', 'socks5', 'socks4', 'socks4a',
    'http', 'https', 'phttp', 'phttps', 'wg', 'wireguard', 'awg', 'ovpn',
    'zedsecure', 'dnst', 'slipnet', 'masterdns', 'soar', 'gooserelay',
    'tor', 'direct', 'xdirect',
  };

  static Future<EmergencyFeedResult> fetch(http.Client client, int index) async {
    if (index < 0 || index >= urls.length) {
      throw RangeError.index(index, urls);
    }
    try {
      final request = http.Request('GET', Uri.parse(urls[index]))
        ..followRedirects = false
        ..headers['Accept'] = 'text/plain, application/json';
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode != 200 ||
          (response.contentLength != null && response.contentLength! > maxBytes)) {
        return const EmergencyFeedResult(error: 'دریافت منبع اضطراری ناموفق بود.');
      }
      final BytesBuilder collected = BytesBuilder(copy: false);
      await for (final List<int> chunk in response.stream.timeout(timeout)) {
        if (collected.length + chunk.length > maxBytes) {
          return const EmergencyFeedResult(error: 'حجم منبع اضطراری بیش از حد مجاز است.');
        }
        collected.add(chunk);
      }
      final Uint8List bytes = collected.takeBytes();
      return await Isolate.run(() => parse(utf8.decode(bytes, allowMalformed: true), index));
    } on Object {
      return const EmergencyFeedResult(error: 'منبع اضطراری در دسترس نیست.');
    }
  }

  static EmergencyFeedResult parse(String body, int index) {
    if (body.length > maxBytes || body.trim().isEmpty || SubscriptionParser.looksLikeHtml(body)) {
      return const EmergencyFeedResult(error: 'پاسخ منبع اضطراری معتبر نیست.');
    }
    final ParseReport report = SubscriptionParser.parseAuto(body, 'emergency-$index');
    final nodes = report.nodes.where((VpnNode node) {
      final raw = node.raw.trim();
      final scheme = raw.split('://').first.toLowerCase();
      return supported.contains(scheme) && _publicHost(node.host) &&
          node.port > 0 && node.port <= 65535;
    }).toList(growable: false);
    return EmergencyFeedResult(
      nodes: nodes,
      error: nodes.isEmpty ? 'این منبع مسیر پیوندی سازگار ندارد.' : '',
    );
  }

  static bool _publicHost(String host) {
    final String value = host.trim().toLowerCase();
    if (value.isEmpty || value == 'localhost' || value.endsWith('.localhost') ||
        value.endsWith('.local') || value.endsWith('.internal') || value.endsWith('.lan')) return false;
    final InternetAddress? ip = InternetAddress.tryParse(value);
    if (ip == null) return value.contains('.') && !value.contains(' ');
    if (ip.isLoopback || ip.isLinkLocal || ip.isMulticast) return false;
    final List<int> b = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4) {
      return b[0] != 0 && b[0] != 10 && b[0] != 127 && b[0] < 224 &&
          !(b[0] == 192 && b[1] == 168) &&
          !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
          !(b[0] == 100 && b[1] >= 64 && b[1] <= 127) &&
          !(b[0] == 169 && b[1] == 254);
    }
    return value != '::' && (b[0] & 0xfe) != 0xfc &&
        !(b.take(10).every((int x) => x == 0) && b[10] == 0xff && b[11] == 0xff);
  }
}

class EmergencyFeedResult {
  const EmergencyFeedResult({this.nodes = const <VpnNode>[], this.error = ''});
  final List<VpnNode> nodes;
  final String error;
}
