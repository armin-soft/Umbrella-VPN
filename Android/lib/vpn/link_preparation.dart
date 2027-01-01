import 'dart:async';
import 'dart:convert';
import 'dart:io';

class LinkPreparation {
  const LinkPreparation._();

  static String _key(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'[_-]'), '');

  static const Set<String> _muxKeys = <String>{
    'muxtype',
    'muxmaxc',
    'muxsmax',
    'mux',
    'muxpad',
    'muxup',
    'muxdown',
  };

  static const Set<String> _naiveRejectedTlsKeys = <String>{
    'alpn',
    'fp',
    'fingerprint',
    'insecure',
    'allowinsecure',
    'nosni',
    'pcs',
    'cs',
    'ciphersuites',
    'fragment',
    'fgsize',
    'fgsleep',
  };

  static String normalizeLink(String link) {
    final _EndpointLink? parsed = _EndpointLink.parse(link);
    if (parsed == null) {
      return link;
    }
    return parsed.render(null);
  }

  static String canonicalTarget(String link) {
    final String trimmed = link.trim();
    if (trimmed.startsWith('vmess://') || trimmed.startsWith('svmess://')) {
      final int sep = trimmed.indexOf('://');
      final String scheme = trimmed.substring(0, sep).toLowerCase();
      final String rest = trimmed.substring(sep + 3);
      final int hash = rest.indexOf('#');
      final String payload = hash < 0 ? rest : rest.substring(0, hash);
      try {
        final Object? decoded =
            jsonDecode(utf8.decode(base64.decode(base64.normalize(payload))));
        if (decoded is Map<String, dynamic>) {
          final Map<String, dynamic> copy = Map<String, dynamic>.of(decoded)
            ..remove('ps');
          if (copy['add'] is String) {
            copy['add'] = (copy['add'] as String).toLowerCase();
          }
          final List<String> keys = copy.keys.toList()..sort();
          return '$scheme:${jsonEncode(<String, dynamic>{
            for (final String k in keys) k: copy[k],
          })}';
        }
      } on Object {
      }
      return '$scheme://$payload';
    }
    final int hash = trimmed.indexOf('#');
    return hash < 0 ? trimmed : trimmed.substring(0, hash);
  }

  static Future<PreparedLinks> prepare(
    List<String> links, {
    Future<List<InternetAddress>> Function(String)? lookup,
    Duration budget = const Duration(seconds: 8),
    Duration perHostTimeout = const Duration(milliseconds: 1500),
    bool resolveEndpoints = true,
    bool expandEndpoints = false,
    Future<List<String>> Function(String host)? dohLookup,
  }) async {
    final List<_EndpointLink?> parsed = links.map(_EndpointLink.parse).toList();
    final List<String> hosts = parsed
        .whereType<_EndpointLink>()
        .where((_EndpointLink link) => link.canBootstrap)
        .map((_EndpointLink link) => link.host.toLowerCase())
        .where((String host) =>
            host.isNotEmpty && InternetAddress.tryParse(host) == null)
        .toSet()
        .toList();
    final List<_JsonEndpointLink?> jsonParsed =
        links.map(_JsonEndpointLink.parse).toList();
    if (expandEndpoints) {
      for (final _JsonEndpointLink? jsonLink in jsonParsed) {
        final String host = jsonLink?.host.toLowerCase() ?? '';
        if (host.isNotEmpty &&
            InternetAddress.tryParse(host) == null &&
            !hosts.contains(host)) {
          hosts.add(host);
        }
      }
    }
    final Map<String, List<String>> addresses = <String, List<String>>{};
    final Stopwatch clock = Stopwatch()..start();
    int next = 0;
    bool finished = false;
    final Future<List<InternetAddress>> Function(String) resolve =
        lookup ?? InternetAddress.lookup;

    bool usableAddress(String address) {
      final InternetAddress? ip = InternetAddress.tryParse(address);
      return ip != null &&
          !ip.isLoopback &&
          !ip.isLinkLocal &&
          !ip.isMulticast &&
          address != '0.0.0.0' &&
          address != '::' &&
          !address.startsWith('10.10.34.') &&
          !address.toLowerCase().startsWith('2001:4188:2:600:10:10:34:');
    }

    void addAddresses(String host, Iterable<String> values) {
      if (finished) return;
      final List<String> list = addresses.putIfAbsent(host, () => <String>[]);
      for (final String value in values) {
        if (usableAddress(value) && !list.contains(value)) {
          list.add(value);
        }
      }
      list.sort((String a, String b) {
        final bool aV4 =
            InternetAddress.tryParse(a)?.type == InternetAddressType.IPv4;
        final bool bV4 =
            InternetAddress.tryParse(b)?.type == InternetAddressType.IPv4;
        if (aV4 != bV4) return aV4 ? -1 : 1;
        return a.compareTo(b);
      });
      if (list.length > 4) {
        list.removeRange(4, list.length);
      }
      if (list.isEmpty) {
        addresses.remove(host);
      }
    }

    Future<void> worker() async {
      while (!finished && next < hosts.length && clock.elapsed < budget) {
        final String host = hosts[next++];
        final Duration remaining = budget - clock.elapsed;
        if (remaining <= Duration.zero) break;
        final Duration lookupLimit =
            perHostTimeout > Duration.zero && perHostTimeout < remaining
                ? perHostTimeout
                : remaining;
        try {
          final List<InternetAddress> result =
              await resolve(host).timeout(lookupLimit);
          addAddresses(
            host,
            result.map((InternetAddress ip) => ip.address),
          );
        } on Exception {
        }
        if (expandEndpoints && dohLookup != null && !finished) {
          final Duration dohRemaining = budget - clock.elapsed;
          if (dohRemaining > Duration.zero) {
            try {
              final List<String> viaDoh = await dohLookup(host).timeout(
                dohRemaining < const Duration(seconds: 3)
                    ? dohRemaining
                    : const Duration(seconds: 3),
              );
              addAddresses(host, viaDoh);
            } on Object {
            }
          }
        }
      }
    }

    if (resolveEndpoints && budget > Duration.zero) {
      await Future.wait(<Future<void>>[for (int i = 0; i < 4; i++) worker()])
          .timeout(budget, onTimeout: () => <void>[]);
    }
    finished = true;
    if (!expandEndpoints) {
      return PreparedLinks(
        <String>[
          for (int i = 0; i < links.length; i++)
            parsed[i]?.render(
                  (addresses[parsed[i]!.host.toLowerCase()]?.isNotEmpty ??
                          false)
                      ? addresses[parsed[i]!.host.toLowerCase()]!.first
                      : null,
                ) ??
                links[i],
        ],
        resolvedHosts: addresses.length,
        unresolvedHosts: resolveEndpoints ? hosts.length - addresses.length : 0,
      );
    }
    final List<String> expanded = <String>[];
    final Set<String> seen = <String>{};
    void addLink(String link) {
      final String clean = link.trim();
      if (clean.isEmpty || expanded.length >= 60) return;
      if (seen.add(canonicalTarget(clean))) {
        expanded.add(clean);
      }
    }

    for (int i = 0; i < links.length; i++) {
      final _EndpointLink? endpoint = parsed[i];
      if (endpoint == null) {
        final _JsonEndpointLink? jsonLink = jsonParsed[i];
        if (jsonLink == null) {
          addLink(links[i]);
          continue;
        }
        final List<String> jsonVariants =
            addresses[jsonLink.host.toLowerCase()] ?? const <String>[];
        for (final String address in jsonVariants) {
          addLink(jsonLink.render(address));
        }
        addLink(jsonLink.render(null));
        continue;
      }
      final List<String> variants =
          addresses[endpoint.host.toLowerCase()] ?? const <String>[];
      for (final String address in variants) {
        addLink(endpoint.render(address));
      }
      addLink(endpoint.render(null));
      if (expanded.length >= 60) break;
    }
    return PreparedLinks(
      expanded,
      resolvedHosts: addresses.length,
      unresolvedHosts: resolveEndpoints ? hosts.length - addresses.length : 0,
    );
  }
}

class PreparedLinks {
  const PreparedLinks(
    this.links, {
    required this.resolvedHosts,
    required this.unresolvedHosts,
  });

  final List<String> links;
  final int resolvedHosts;
  final int unresolvedHosts;
}

class _EndpointLink {
  _EndpointLink(this.uri, this.data, this.host, {this.fragment = ''});

  final Uri uri;
  final Map<String, dynamic>? data;
  final String host;
  final String fragment;

  static const Set<String> _v2raySchemes = <String>{
    'vless',
    'svless',
    'vmess',
    'svmess',
    'trojan',
    'strojan',
  };

  static const Set<String> _naiveSchemes = <String>{
    'naive',
    'naive+https',
    'naive+quic',
  };

  static const Set<String> _tlsOnlySchemes = <String>{
    'naive',
    'naive+https',
    'naive+quic',
    'anytls',
    'tuic',
    'hysteria2',
    'hy2',
    'hysteria',
    'juicity', 'sq', 'shadowquic', 'openconnect', 'sstp', 'masque', 'shadowtls',
  };

  static const Set<String> _supportedUriSchemes = <String>{
    'vless',
    'svless',
    'trojan',
    'strojan',
    'ss',
    'ssh',
    'tuic',
    'hysteria2',
    'hy2',
    'hysteria',
    'naive',
    'naive+https',
    'naive+quic',
    'anytls',
    'xvless', 'xtrojan', 'juicity', 'sq', 'shadowquic',
    'openconnect', 'sstp', 'masque', 'shadowtls', 'snell',
  };

  String get _scheme => uri.scheme.toLowerCase();

  bool get canBootstrap {
    if (!_v2raySchemes.contains(_scheme)) {
      return true;
    }
    final Map<String, dynamic> values = data ??
        <String, dynamic>{
          for (final MapEntry<String, String> entry
              in uri.queryParameters.entries)
            LinkPreparation._key(entry.key): entry.value,
        };
    final String transport = '${values['net'] ?? values['type'] ?? ''}';
    return transport != 'grpc' || _hasTls(values);
  }

  bool _hasTls(Map<String, dynamic> values) =>
      values['tls'] == 'tls' ||
      values['security'] == 'tls' ||
      values['security'] == 'reality' ||
      ((_scheme == 'trojan' || _scheme == 'strojan') &&
          !values.containsKey('security') &&
          '${values['tls'] ?? ''}'.isEmpty);

  static _EndpointLink? parse(String link) {
    try {
      final String trimmed = link.trim();
      if (trimmed.startsWith('vmess://') || trimmed.startsWith('svmess://')) {
        final int sep = trimmed.indexOf('://');
        final String scheme = trimmed.substring(0, sep).toLowerCase();
        final String rest = trimmed.substring(sep + 3);
        final int hash = rest.indexOf('#');
        final String payload = hash < 0 ? rest : rest.substring(0, hash);
        final String frag = hash < 0 ? '' : rest.substring(hash + 1);
        final Object? decoded =
            jsonDecode(utf8.decode(base64.decode(base64.normalize(payload))));
        if (decoded is! Map<String, dynamic> || decoded['add'] is! String) {
          return null;
        }
        return _EndpointLink(
          Uri(scheme: scheme),
          decoded,
          decoded['add'] as String,
          fragment: frag,
        );
      }
      final Uri uri = Uri.parse(trimmed.replaceAll('&amp;', '&'));
      if (!_supportedUriSchemes.contains(uri.scheme.toLowerCase())) {
        return null;
      }
      if (!uri.hasAuthority || uri.host.isEmpty) return null;
      uri.queryParameters;
      return _EndpointLink(uri, null, uri.host);
    } on Exception {
      return null;
    }
  }

  static String _partKey(String part) =>
      LinkPreparation._key(Uri.decodeQueryComponent(part.split('=').first));

  String render(String? address) {
    if (!canBootstrap) address = null;
    if (data != null) {
      final Map<String, dynamic> result = Map<String, dynamic>.of(data!);
      result.removeWhere((String key, dynamic _) =>
          LinkPreparation._muxKeys.contains(LinkPreparation._key(key)));
      if (result['extra'] is Map || result['extra'] is List) {
        result['extra'] = jsonEncode(result['extra']);
      }
      if (address != null) {
        _preserveV2RayNames(result);
        result['add'] = address;
      }
      final String encoded =
          '$_scheme://${base64Encode(utf8.encode(jsonEncode(result)))}';
      return fragment.isEmpty ? encoded : '$encoded#$fragment';
    }

    final List<String> query =
        uri.query.isEmpty ? <String>[] : uri.query.split('&');
    query.removeWhere(
      (String part) => LinkPreparation._muxKeys.contains(_partKey(part)),
    );

    if (_naiveSchemes.contains(_scheme)) {
      query.removeWhere((String part) =>
          LinkPreparation._naiveRejectedTlsKeys.contains(_partKey(part)));
    } else if (_scheme == 'ss') {
      _normalizeShadowsocksPlugin(query);
    }

    if (address != null) {
      final Map<String, dynamic> originalNames = <String, dynamic>{
        for (final MapEntry<String, List<String>> entry
            in uri.queryParametersAll.entries)
          LinkPreparation._key(entry.key): entry.value.join(','),
      };
      if (_v2raySchemes.contains(_scheme)) {
        final Map<String, dynamic> names =
            Map<String, dynamic>.of(originalNames);
        _preserveV2RayNames(names);
        for (final String key in <String>['sni', 'host']) {
          if ('${originalNames[key] ?? ''}'.trim().isEmpty &&
              names.containsKey(key)) {
            query.removeWhere((String part) => _partKey(part) == key);
            query.add('$key=${Uri.encodeQueryComponent('${names[key]}')}');
          }
        }
      } else if (_tlsOnlySchemes.contains(_scheme)) {
        final String explicitSni =
            '${originalNames['sni'] ?? originalNames['servername'] ?? originalNames['peer'] ?? ''}'
                .trim();
        if (explicitSni.isEmpty) {
          query.removeWhere((String part) => _partKey(part) == 'sni');
          query.add('sni=${Uri.encodeQueryComponent(host)}');
        }
      }
    }

    String rendered =
        uri.replace(host: address, query: query.join('&')).toString();
    if (query.isEmpty) {
      rendered = rendered.replaceFirst('?#', '#');
      if (rendered.endsWith('?')) {
        rendered = rendered.substring(0, rendered.length - 1);
      }
    }
    return rendered;
  }

  void _normalizeShadowsocksPlugin(List<String> query) {
    final Map<String, String> params = <String, String>{
      for (final MapEntry<String, String> entry in uri.queryParameters.entries)
        LinkPreparation._key(entry.key): entry.value,
    };
    final String plugin = (params['plugin'] ?? '').trim();
    final String pluginOpts = (params['pluginopts'] ?? '').trim();
    if (plugin.isNotEmpty && !plugin.contains(';') && pluginOpts.isEmpty) {
      final List<String> opts = <String>[];
      final String obfs = (params['obfs'] ?? '').trim();
      final String obfsHost = (params['obfshost'] ?? '').trim();
      final String mode = (params['mode'] ?? '').trim();
      final String path = (params['path'] ?? '').trim();
      if (obfs.isNotEmpty) {
        opts.add('obfs=$obfs');
      }
      if (obfsHost.isNotEmpty) {
        opts.add('obfs-host=$obfsHost');
      }
      if (mode.isNotEmpty && plugin.contains('v2ray')) {
        opts.add('mode=$mode');
      }
      if (path.isNotEmpty && plugin.contains('v2ray')) {
        opts.add('path=$path');
      }
      if (opts.isNotEmpty) {
        final String merged = '$plugin;${opts.join(';')}';
        query.removeWhere((String part) {
          final String k = _partKey(part);
          return k == 'plugin' || k == 'obfs' || k == 'obfshost';
        });
        query.insert(0, 'plugin=${Uri.encodeQueryComponent(merged)}');
      }
    } else if (plugin.isEmpty && !params.containsKey('uot')) {
      final String uot = (params['udpovertcp'] ?? '').trim().toLowerCase();
      if (uot == 'true' || uot == '1') {
        query.add('uot=1');
      }
    }
  }

  void _preserveV2RayNames(Map<String, dynamic> values) {
    if ('${values['sni'] ?? ''}'.trim().isEmpty) {
      final String transportHost =
          '${values['host'] ?? ''}'.split(',').first.trim();
      final Uri? authority = Uri.tryParse('https://$transportHost');
      values['sni'] =
          transportHost.isEmpty ? host : (authority?.host ?? transportHost);
    }
    String transport = '${values['net'] ?? values['type'] ?? ''}'.toLowerCase();
    if ((transport == 'tcp' || transport == 'raw') &&
        (values['headertype'] == 'http' || values['type'] == 'http')) {
      transport = 'http';
    }
    final bool tls = _hasTls(values);
    final int port = data == null
        ? (uri.hasPort ? uri.port : 443)
        : int.tryParse('${values['port']}') ?? 443;
    final String authority =
        host.contains(':') ? '[$host]:$port' : '$host:$port';
    if ('${values['host'] ?? ''}'.isEmpty) {
      if (<String>['ws', 'http', 'h2'].contains(transport) ||
          (transport == 'httpupgrade' && !tls)) {
        values['host'] = authority;
      } else if (<String>['xhttp', 'splithttp'].contains(transport) && !tls) {
        values['host'] = host;
      }
    }
  }
}

class _JsonEndpointLink {
  _JsonEndpointLink(this.data, this.host);

  final Map<String, dynamic> data;
  final String host;

  static _JsonEndpointLink? parse(String link) {
    final String trimmed = link.trim();
    if (!trimmed.startsWith('{')) return null;
    try {
      final Object? decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, dynamic>) return null;
      String host = '';
      final Object? endpoints = decoded['endpoints'];
      if (endpoints is List) {
        for (final Object? endpoint in endpoints) {
          if (endpoint is! Map) continue;
          final Object? peers = endpoint['peers'];
          if (peers is List) {
            for (final Object? peer in peers) {
              if (peer is Map && peer['address'] is String) {
                host = peer['address'] as String;
              }
            }
          }
        }
      }
      final Object? outbounds = decoded['outbounds'];
      if (host.isEmpty && outbounds is List) {
        for (final Object? outbound in outbounds) {
          if (outbound is Map && outbound['server'] is String) {
            host = outbound['server'] as String;
          }
        }
      }
      if (host.isEmpty) return null;
      return _JsonEndpointLink(decoded, host);
    } on Object {
      return null;
    }
  }

  String render(String? address) {
    if (address == null) return jsonEncode(data);
    final Map<String, dynamic> copy =
        jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
    final Object? endpoints = copy['endpoints'];
    if (endpoints is List) {
      for (final Object? endpoint in endpoints) {
        if (endpoint is! Map) continue;
        final Object? peers = endpoint['peers'];
        if (peers is List) {
          for (final Object? peer in peers) {
            if (peer is Map && peer['address'] == host) {
              peer['address'] = address;
            }
          }
        }
      }
    }
    final Object? outbounds = copy['outbounds'];
    if (outbounds is List) {
      for (final Object? outbound in outbounds) {
        if (outbound is Map && outbound['server'] == host) {
          outbound['server'] = address;
        }
      }
    }
    return jsonEncode(copy);
  }
}
