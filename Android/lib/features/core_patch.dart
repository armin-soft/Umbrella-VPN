library;

import 'benchmark.dart';
import 'family.dart';
import 'feature_settings.dart';

class CoreFeaturePatch {
  const CoreFeaturePatch._();

  static const String marker = 'umbrella-feature';

  static const List<String> trackerSuffixes = <String>[
    'doubleclick.net', 'googlesyndication.com', 'googleadservices.com',
    'google-analytics.com', 'googletagmanager.com', 'facebook.net',
    'connect.facebook.net', 'analytics.twitter.com', 'ads.twitter.com',
    'amazon-adsystem.com', 'adnxs.com', 'criteo.com', 'taboola.com',
    'outbrain.com', 'scorecardresearch.com', 'hotjar.com', 'mixpanel.com',
    'segment.io', 'amplitude.com', 'appsflyer.com', 'adjust.com',
    'branch.io', 'onesignal.com', 'yandex.ru', 'mc.yandex.ru',
    'clarity.ms', 'fullstory.com', 'mouseflow.com', 'bugsnag.com',
    'sentry.io', 'crashlytics.com', 'app-measurement.com',
  ];

  static const List<String> malwareSuffixes = <String>[
    'malware-traffic-analysis.net', 'urlhaus.abuse.ch', 'phishtank.com',
    'openphish.com', 'malwarebytes.com', 'coinimp.com', 'coinhive.com',
    'minero.cc', 'cryptoloot.pro', 'webminepool.com', 'authedmine.com',
    'jsecoin.com', 'mineralt.io', 'load.jsecoin.com',
  ];

  static const List<int> stunPorts = <int>[3478, 3479, 5349, 19302, 19303];

  static void apply(
    Map<String, dynamic> config, {
    required FeatureSettings settings,
    FamilyProfile? profile,
    List<String> exhaustedApps = const <String>[],
    DualPathPlan? dualPlan,
    List<String> dualMemberTags = const <String>[],
  }) {
    final List<dynamic>? outbounds = config['outbounds'] as List<dynamic>?;
    if (outbounds == null) return;
    _stripPrevious(config);

    final String proxyTag = _proxyTag(config, outbounds);
    final String directTag = _directTag(outbounds);

    _applyDns(config, settings);
    _applyIpv6(config, settings);
    _applyObfuscation(outbounds, settings);
    if (settings.dualConnection &&
        dualPlan != null &&
        dualMemberTags.length >= 2) {
      _applyDual(config, outbounds, dualPlan, dualMemberTags);
    }
    _applyRouteRules(
      config,
      settings: settings,
      profile: profile,
      exhaustedApps: exhaustedApps,
      proxyTag: settings.dualConnection && dualMemberTags.length >= 2
          ? DualPathPlan.groupTag
          : proxyTag,
      directTag: directTag,
    );
    if (settings.killSwitch) {
      final Map<String, dynamic> route =
          (config['route'] as Map<String, dynamic>?) ?? <String, dynamic>{};
      config['route'] = route;
      route['auto_detect_interface'] = false;
      final List<dynamic> inbounds =
          (config['inbounds'] as List<dynamic>?) ?? const <dynamic>[];
      for (final dynamic inbound in inbounds) {
        if (inbound is Map<String, dynamic> && inbound['type'] == 'tun') {
          inbound['strict_route'] = true;
        }
      }
    }
  }

  static void _stripPrevious(Map<String, dynamic> config) {
    void stripRules(Object? holder) {
      if (holder is Map<String, dynamic> && holder['rules'] is List) {
        (holder['rules'] as List<dynamic>).removeWhere(
          (dynamic r) => r is Map && r['umbrella_feature'] == marker,
        );
      }
    }

    stripRules(config['route']);
    stripRules(config['dns']);
    final List<dynamic>? outbounds = config['outbounds'] as List<dynamic>?;
    outbounds?.removeWhere(
      (dynamic o) => o is Map && o['tag'] == DualPathPlan.groupTag,
    );
    final Object? dns = config['dns'];
    if (dns is Map<String, dynamic> && dns['servers'] is List) {
      (dns['servers'] as List<dynamic>).removeWhere(
        (dynamic s) =>
            s is Map && '${s['tag'] ?? ''}'.startsWith('umbrella-feature-'),
      );
    }
  }

  static String _proxyTag(
      Map<String, dynamic> config, List<dynamic> outbounds) {
    final Object? route = config['route'];
    if (route is Map && '${route['final'] ?? ''}'.isNotEmpty) {
      return '${route['final']}';
    }
    for (final dynamic o in outbounds) {
      if (o is Map && (o['type'] == 'selector' || o['type'] == 'urltest')) {
        return '${o['tag']}';
      }
    }
    for (final dynamic o in outbounds) {
      if (o is Map && o['type'] != 'direct' && o['type'] != 'block') {
        return '${o['tag']}';
      }
    }
    return 'proxy';
  }

  static String _directTag(List<dynamic> outbounds) {
    for (final dynamic o in outbounds) {
      if (o is Map && o['type'] == 'direct') return '${o['tag']}';
    }
    return 'direct';
  }

  static Map<String, dynamic> _dnsSection(Map<String, dynamic> config) {
    final Object? dns = config['dns'];
    if (dns is Map<String, dynamic>) return dns;
    final Map<String, dynamic> created = <String, dynamic>{
      'servers': <dynamic>[],
      'rules': <dynamic>[],
    };
    config['dns'] = created;
    return created;
  }

  static void _applyDns(
      Map<String, dynamic> config, FeatureSettings settings) {
    final Map<String, dynamic> dns = _dnsSection(config);
    final List<dynamic> servers =
        (dns['servers'] as List<dynamic>?) ?? <dynamic>[];
    dns['servers'] = servers;
    final List<dynamic> rules = (dns['rules'] as List<dynamic>?) ?? <dynamic>[];
    dns['rules'] = rules;

    String? secureTag;
    if (settings.dnsTransport != DnsTransport.system) {
      secureTag = 'umbrella-feature-dns';
      final String server = settings.dnsServer.trim().isEmpty
          ? '1.1.1.1'
          : settings.dnsServer.trim();
      servers.insert(
        0,
        settings.dnsTransport == DnsTransport.doh
            ? <String, dynamic>{
                'type': 'https',
                'tag': secureTag,
                'server': server,
                'path': '/dns-query',
                'tls': <String, dynamic>{'enabled': true},
              }
            : <String, dynamic>{
                'type': 'tls',
                'tag': secureTag,
                'server': server,
                'server_port': 853,
                'tls': <String, dynamic>{'enabled': true},
              },
      );
      dns['final'] = secureTag;
    }

    final List<Map<String, dynamic>> blockRules = <Map<String, dynamic>>[];
    void addBlock(List<String> suffixes) {
      final List<String> clean = _cleanSuffixes(suffixes);
      if (clean.isEmpty) return;
      blockRules.add(<String, dynamic>{
        'domain_suffix': clean,
        'action': 'reject',
        'umbrella_feature': marker,
      });
    }

    if (settings.dnsTrackerBlocking) addBlock(trackerSuffixes);
    if (settings.dnsMalwareBlocking) addBlock(malwareSuffixes);
    addBlock(settings.blacklistSites);
    final List<String> whitelist = _cleanSuffixes(settings.whitelistSites);
    if (whitelist.isNotEmpty && secureTag != null) {
      rules.insert(
        0,
        <String, dynamic>{
          'domain_suffix': whitelist,
          'server': secureTag,
          'umbrella_feature': marker,
        },
      );
    }
    rules.insertAll(whitelist.isNotEmpty && secureTag != null ? 1 : 0,
        blockRules);

    if (settings.leakProtection) {
      dns['independent_cache'] = true;
    }
  }

  static void _applyIpv6(
      Map<String, dynamic> config, FeatureSettings settings) {
    final Map<String, dynamic> dns = _dnsSection(config);
    dns['strategy'] = settings.ipv6Enabled ? 'prefer_ipv6' : 'ipv4_only';
    final Object? route = config['route'];
    if (route is Map<String, dynamic> && !settings.ipv6Enabled) {
      final List<dynamic> rules =
          (route['rules'] as List<dynamic>?) ?? <dynamic>[];
      route['rules'] = rules;
      rules.insert(
        0,
        <String, dynamic>{
          'ip_version': 6,
          'action': 'reject',
          'umbrella_feature': marker,
        },
      );
    }
  }

  static void _applyObfuscation(
      List<dynamic> outbounds, FeatureSettings settings) {
    if (settings.obfuscation == ObfuscationLevel.off) return;
    for (final dynamic raw in outbounds) {
      if (raw is! Map<String, dynamic>) continue;
      final String type = '${raw['type'] ?? ''}';
      if (!const <String>{'vless', 'vmess', 'trojan', 'anytls'}
          .contains(type)) {
        continue;
      }
      final Object? tlsRaw = raw['tls'];
      final Map<String, dynamic> tls = tlsRaw is Map<String, dynamic>
          ? tlsRaw
          : <String, dynamic>{'enabled': true};
      raw['tls'] = tls;
      tls['enabled'] = true;
      final Object? utlsRaw = tls['utls'];
      final Map<String, dynamic> utls = utlsRaw is Map<String, dynamic>
          ? utlsRaw
          : <String, dynamic>{};
      utls['enabled'] = true;
      utls['fingerprint'] = utls['fingerprint'] ?? 'chrome';
      tls['utls'] = utls;
      if (settings.obfuscation == ObfuscationLevel.strong) {
        tls['fragment'] = true;
        tls['fragment_fallback_delay'] = '500ms';
        tls['record_fragment'] = true;
      }
    }
  }

  static void _applyDual(
    Map<String, dynamic> config,
    List<dynamic> outbounds,
    DualPathPlan plan,
    List<String> memberTags,
  ) {
    outbounds.insert(0, plan.groupOutbound(memberTags));
    final Object? route = config['route'];
    if (route is Map<String, dynamic>) {
      route['final'] = DualPathPlan.groupTag;
    }
  }

  static List<String> _cleanSuffixes(List<String> input) {
    final Set<String> out = <String>{};
    for (final String raw in input) {
      String value = raw.trim().toLowerCase();
      value = value.replaceFirst(RegExp(r'^https?://'), '');
      value = value.split('/').first.split(':').first;
      if (value.startsWith('*.')) value = value.substring(2);
      if (value.startsWith('.')) value = value.substring(1);
      if (value.isNotEmpty && value.contains('.')) out.add(value);
    }
    return out.toList()..sort();
  }

  static bool _isCidr(String value) {
    final String v = value.trim();
    return RegExp(r'^\d{1,3}(\.\d{1,3}){3}(/\d{1,2})?$').hasMatch(v) ||
        (v.contains(':') && RegExp(r'^[0-9a-fA-F:]+(/\d{1,3})?$').hasMatch(v));
  }

  static void _applyRouteRules(
    Map<String, dynamic> config, {
    required FeatureSettings settings,
    required FamilyProfile? profile,
    required List<String> exhaustedApps,
    required String proxyTag,
    required String directTag,
  }) {
    final Map<String, dynamic> route =
        (config['route'] as Map<String, dynamic>?) ?? <String, dynamic>{};
    config['route'] = route;
    final List<dynamic> rules = (route['rules'] as List<dynamic>?) ?? <dynamic>[];
    route['rules'] = rules;

    final List<Map<String, dynamic>> mine = <Map<String, dynamic>>[];
    Map<String, dynamic> rule(Map<String, dynamic> body) =>
        <String, dynamic>{...body, 'umbrella_feature': marker};

    if (settings.leakProtection) {
      mine.add(rule(<String, dynamic>{
        'protocol': 'dns',
        'action': 'hijack-dns',
      }));
      mine.add(rule(<String, dynamic>{
        'port': 53,
        'action': 'hijack-dns',
      }));
      mine.add(rule(<String, dynamic>{
        'network': 'udp',
        'port': stunPorts,
        'action': 'route',
        'outbound': proxyTag,
      }));
    }

    final List<String> whiteSites = _cleanSuffixes(<String>[
      ...settings.whitelistSites,
      if (profile != null) ...profile.allowedSites,
    ]);
    if (whiteSites.isNotEmpty) {
      mine.add(rule(<String, dynamic>{
        'domain_suffix': whiteSites,
        'action': 'route',
        'outbound': directTag,
      }));
    }
    if (settings.whitelistApps.isNotEmpty) {
      mine.add(rule(<String, dynamic>{
        'package_name': settings.whitelistApps,
        'action': 'route',
        'outbound': directTag,
      }));
    }

    if (settings.schoolWorkMode && profile != null) {
      final List<String> allowedSites =
          _cleanSuffixes(profile.schoolWorkAllowedSites);
      if (allowedSites.isNotEmpty) {
        mine.add(rule(<String, dynamic>{
          'domain_suffix': allowedSites,
          'action': 'route',
          'outbound': proxyTag,
        }));
      }
      if (profile.schoolWorkAllowedApps.isNotEmpty) {
        mine.add(rule(<String, dynamic>{
          'package_name': profile.schoolWorkAllowedApps,
          'action': 'route',
          'outbound': proxyTag,
        }));
      }
      mine.add(rule(<String, dynamic>{
        'action': 'reject',
        'method': 'default',
      }));
      rules.insertAll(0, mine);
      return;
    }

    final List<String> blackSites = _cleanSuffixes(<String>[
      ...settings.blacklistSites,
      if (profile != null) ...profile.blockedSites,
      if (profile != null)
        for (final ContentCategory c in profile.blockedCategories)
          ...c.domainSuffixes,
    ]);
    if (blackSites.isNotEmpty) {
      mine.add(rule(<String, dynamic>{
        'domain_suffix': blackSites,
        'action': 'reject',
      }));
    }
    final List<String> blackApps = <String>{
      ...settings.blacklistApps,
      if (profile != null) ...profile.blockedApps,
      ...exhaustedApps,
    }.toList();
    if (blackApps.isNotEmpty) {
      mine.add(rule(<String, dynamic>{
        'package_name': blackApps,
        'action': 'reject',
      }));
    }

    for (final SplitRule split in settings.splitRules) {
      final Map<String, dynamic> body = switch (split.action) {
        SplitAction.proxy => <String, dynamic>{
            'action': 'route',
            'outbound': proxyTag,
          },
        SplitAction.direct => <String, dynamic>{
            'action': 'route',
            'outbound': directTag,
          },
        SplitAction.block => <String, dynamic>{'action': 'reject'},
      };
      switch (split.kind) {
        case 'app':
          body['package_name'] = <String>[split.value];
        case 'site':
          final List<String> suffix = _cleanSuffixes(<String>[split.value]);
          if (suffix.isEmpty) continue;
          body['domain_suffix'] = suffix;
        case 'ip':
          if (!_isCidr(split.value)) continue;
          body['ip_cidr'] = <String>[
            split.value.contains('/') ? split.value : '${split.value}/32',
          ];
        default:
          continue;
      }
      mine.add(rule(body));
    }

    if (settings.mode == ConnectionMode.gaming) {
      mine.add(rule(<String, dynamic>{
        'network': 'udp',
        'action': 'route',
        'outbound': proxyTag,
      }));
    }

    rules.insertAll(0, mine);
  }
}
