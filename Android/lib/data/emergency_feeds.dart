import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../data/parsers.dart';
import '../data/resilient_mirrors.dart';
import '../models/models.dart';

class EmergencyFeeds {
  const EmergencyFeeds._();

  static const List<String> urls = ResilientMirrors.builtinEmergencyUrls;
  static const int maxBytes = 16 * 1024 * 1024;
  static Future<List<VpnNode>> Function()? loadForFailover;
  static const Duration timeout = Duration(seconds: 10);
  static const int maxRedirects = 3;

  static const Set<String> supported = <String>{
    'vless',
    'vmess',
    'trojan',
    'ss',
    'hysteria2',
    'hy2',
    'tuic',
    'anytls',
  };

  static List<String> urlOrder({List<String> configured = const <String>[]}) {
    return ResilientMirrors.emergencyUrls(configured: configured);
  }

  static Future<EmergencyFeedResult> fetchFirst(
    http.Client client, {
    List<String> configured = const <String>[],
    Duration perUrlTimeout = timeout,
  }) async {
    final List<String> order = urlOrder(configured: configured);
    int unavailable = 0;
    for (int index = 0; index < order.length; index++) {
      final EmergencyFeedResult result = await fetchUrl(
        client,
        order[index],
        index: index,
        perUrlTimeout: perUrlTimeout,
      );
      if (result.nodes.isNotEmpty && result.body.isNotEmpty) {
        return EmergencyFeedResult(
          nodes: result.nodes,
          body: result.body,
          sourceUrl: order[index],
          unavailableSources: unavailable,
        );
      }
      unavailable++;
    }
    return EmergencyFeedResult(
      error: 'هیچ مسیر اضطراری سازگاری دریافت نشد.',
      unavailableSources: unavailable,
    );
  }

  static Future<EmergencyFeedResult> fetch(
    http.Client client,
    int index,
  ) async {
    if (index < 0 || index >= urls.length) {
      throw RangeError.index(index, urls);
    }
    return fetchUrl(client, urls[index], index: index);
  }

  static Future<EmergencyFeedResult> fetchUrl(
    http.Client client,
    String rawUrl, {
    int index = 0,
    Duration perUrlTimeout = timeout,
  }) async {
    final Uri? parsed = Uri.tryParse(rawUrl.trim());
    if (parsed == null ||
        parsed.scheme.toLowerCase() != 'https' ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty) {
      return const EmergencyFeedResult(error: 'منبع اضطراری معتبر نیست.');
    }
    Uri uri = parsed;
    try {
      for (int redirect = 0; redirect <= maxRedirects; redirect++) {
        final request = http.Request('GET', uri)
          ..followRedirects = false
          ..headers['Accept'] = 'text/plain, application/json';
        final response = await client.send(request).timeout(perUrlTimeout);
        if (<int>{301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final String location = response.headers['location'] ?? '';
          await response.stream.drain<void>().timeout(perUrlTimeout);
          final Uri next = uri.resolve(location);
          if (location.isEmpty ||
              next.scheme.toLowerCase() != 'https' ||
              next.host.isEmpty ||
              next.userInfo.isNotEmpty) {
            return const EmergencyFeedResult(
              error: 'دریافت منبع اضطراری ناموفق بود.',
            );
          }
          uri = next;
          continue;
        }
        if (response.statusCode != 200 ||
            (response.contentLength != null &&
                response.contentLength! > maxBytes)) {
          await response.stream.drain<void>().timeout(perUrlTimeout);
          return const EmergencyFeedResult(
            error: 'دریافت منبع اضطراری ناموفق بود.',
          );
        }
        final BytesBuilder collected = BytesBuilder(copy: false);
        await for (final List<int> chunk in response.stream.timeout(
          perUrlTimeout,
        )) {
          if (collected.length + chunk.length > maxBytes) {
            return const EmergencyFeedResult(
              error: 'حجم منبع اضطراری بیش از حد مجاز است.',
            );
          }
          collected.add(chunk);
        }
        final Uint8List bytes = collected.takeBytes();
        final String body = utf8.decode(bytes, allowMalformed: true);
        final EmergencyFeedResult parsed = await Isolate.run(
          () => parse(body, index),
        );
        if (parsed.nodes.isEmpty) {
          return parsed;
        }
        return EmergencyFeedResult(
          nodes: parsed.nodes,
          body: body,
          sourceUrl: rawUrl,
        );
      }
      return const EmergencyFeedResult(
        error: 'دریافت منبع اضطراری ناموفق بود.',
      );
    } on Object {
      return const EmergencyFeedResult(error: 'منبع اضطراری در دسترس نیست.');
    }
  }

  static EmergencyFeedResult parse(String body, int index) {
    if (body.length > maxBytes ||
        body.trim().isEmpty ||
        SubscriptionParser.looksLikeHtml(body)) {
      return const EmergencyFeedResult(error: 'پاسخ منبع اضطراری معتبر نیست.');
    }
    final ParseReport report = SubscriptionParser.parseAuto(
      body,
      'emergency-$index',
    );
    final nodes = report.nodes
        .where((VpnNode node) {
          final raw = node.raw.trim();
          final scheme = raw.split('://').first.toLowerCase();
          return supported.contains(scheme) &&
              _publicHost(node.host) &&
              node.port > 0 &&
              node.port <= 65535;
        })
        .take(1000)
        .toList(growable: false);
    return EmergencyFeedResult(
      nodes: nodes,
      body: nodes.isEmpty ? '' : body,
      error: nodes.isEmpty ? 'این منبع مسیر پیوندی سازگار ندارد.' : '',
    );
  }

  static bool _publicHost(String host) {
    final String value = host.trim().toLowerCase();
    if (value.isEmpty ||
        value == 'localhost' ||
        value.endsWith('.localhost') ||
        value.endsWith('.local') ||
        value.endsWith('.internal') ||
        value.endsWith('.lan'))
      return false;
    final InternetAddress? ip = InternetAddress.tryParse(value);
    if (ip == null) return value.contains('.') && !value.contains(' ');
    if (ip.isLoopback || ip.isLinkLocal || ip.isMulticast) return false;
    final List<int> b = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4) {
      return b[0] != 0 &&
          b[0] != 10 &&
          b[0] != 127 &&
          b[0] < 224 &&
          !(b[0] == 192 && b[1] == 168) &&
          !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
          !(b[0] == 100 && b[1] >= 64 && b[1] <= 127) &&
          !(b[0] == 169 && b[1] == 254);
    }
    return value != '::' &&
        (b[0] & 0xfe) != 0xfc &&
        !(b.take(10).every((int x) => x == 0) &&
            b[10] == 0xff &&
            b[11] == 0xff);
  }
}

class EmergencyFeedResult {
  const EmergencyFeedResult({
    this.nodes = const <VpnNode>[],
    this.error = '',
    this.body = '',
    this.sourceUrl = '',
    this.unavailableSources = 0,
    this.fromCache = false,
  });
  final List<VpnNode> nodes;
  final String error;
  final String body;
  final String sourceUrl;
  final int unavailableSources;
  final bool fromCache;
}
