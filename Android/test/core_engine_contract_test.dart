import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/core/network_redaction.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/vpn/umbrella_core.dart';

void main() {
  Map<String, dynamic> core(AppSettings settings, {bool tun = true}) =>
      UmbrellaCore.settingsJson(
        tun: tun,
        systemProxy: !tun,
        port: 12334,
        networkSettings: settings,
      );

  test('default and partial saved settings keep chain and rules clean', () {
    final AppSettings old = AppSettings.fromJson(<String, dynamic>{'mtu': 1400});
    final Map<String, dynamic> defaults = core(old);
    expect(defaults['chain-status'], 'off');
    final List<dynamic> rules =
        ((defaults['route-rule'] as Map<String, dynamic>?)?['rules']
                as List<dynamic>?) ??
            const <dynamic>[];
    expect(defaults['block-ads'], isFalse);
    expect(
      rules.every(
        (dynamic r) => r is Map && r['name'] == 'umbrella-block-security',
      ),
      isTrue,
    );
    expect(defaults['local-proxy-in-vpn'], isTrue);
    expect(defaults['allow-connection-from-lan'], isFalse);
    expect(defaults['enable-tun'], isTrue);
  });

  test('ads rules are enabled only by the synchronized ads category; security rules remain independent', () {
    const FilterSettings noAds = FilterSettings(
      enabled: true,
      categories: <String>['adult', 'gambling'],
    );
    const FilterSettings withAds = FilterSettings(
      enabled: true,
      categories: <String>['ads'],
    );
    final Map<String, dynamic> disabled = UmbrellaCore.settingsJson(
      tun: true,
      systemProxy: false,
      port: 12334,
      contentFilter: noAds,
    );
    final List<dynamic> disabledRules =
        (disabled['route-rule'] as Map<String, dynamic>)['rules'] as List<dynamic>;
    expect(disabled['block-ads'], false);
    expect(disabledRules.any((dynamic r) => r is Map && r['name'] == 'umbrella-block-ads'), false);
    final Map<String, dynamic> security = disabledRules.singleWhere(
      (dynamic r) => r is Map && r['name'] == 'umbrella-block-security',
    ) as Map<String, dynamic>;
    expect(jsonEncode(security), allOf(contains('phishing'), contains('malware'), contains('cryptominers')));

    final Map<String, dynamic> enabled = UmbrellaCore.settingsJson(
      tun: true,
      systemProxy: false,
      port: 12334,
      contentFilter: withAds,
    );
    final List<dynamic> enabledRules =
        (enabled['route-rule'] as Map<String, dynamic>)['rules'] as List<dynamic>;
    expect(enabled['block-ads'], true);
    expect(enabledRules.any((dynamic r) => r is Map && r['name'] == 'umbrella-filter-ads'), true);
    expect(enabledRules.any((dynamic r) => r is Map && r['name'] == 'umbrella-block-ads'), true);
    expect(enabledRules.any((dynamic r) => r is Map && r['name'] == 'umbrella-block-security'), true);
  });

  test('every exposed auxiliary hop maps to pinned-core keys', () {
    for (final ChainPosition position in <ChainPosition>[
      ChainPosition.extraSecurity,
      ChainPosition.unblocker,
    ]) {
      for (final ChainTransport transport in ChainTransport.values) {
        final ChainSettings chain = ChainSettings(
          position: position,
          transport: transport,
        );
        final AppSettings roundTrip = AppSettings.fromJson(
          AppSettings(chain: chain).toJson(),
        );
        final Map<String, dynamic> json = core(roundTrip);
        expect(json['chain-status'], position.coreValue);
        final String key = position == ChainPosition.extraSecurity
            ? 'extra-security'
            : 'unblocker';
        final Map<String, dynamic> hop = json[key] as Map<String, dynamic>;
        expect(hop['mode'], transport.coreValue);
        expect(hop.containsKey('profile'), isFalse);
        expect(
          hop.containsKey(
            transport == ChainTransport.psiphon ? 'psiphon' : 'warp',
          ),
          isTrue,
        );
      }
    }
  });

  test('Android per-app route rules are retired and never compiled into core rules', () {
    const AppSettings settings = AppSettings(
      appRoutes: <AppRouteRule>[
        AppRouteRule(
          process: 'org.telegram.messenger',
          action: AppRouteAction.direct,
        ),
        AppRouteRule(
          process: 'com.example.blocked',
          action: AppRouteAction.block,
        ),
      ],
    );
    final List<dynamic> allRules =
        (core(settings)['route-rule'] as Map<String, dynamic>)['rules']
            as List<dynamic>;
    expect(
      allRules.where((dynamic r) => r is Map && r['package_name'] != null),
      isEmpty,
    );
    expect(
      allRules.any((dynamic r) => r is Map && r['name'] == 'umbrella-block-security'),
      isTrue,
    );
  });

  test('diagnostic redaction hides WARP license, LAN password, and Clash secret', () {
    final String text = jsonEncode(<String, dynamic>{
      'warp': <String, dynamic>{'license-key': 'abc-123'},
      'lan-sharing-password': 'LanPw-7742',
      'web-secret': 'secret',
      'mtu': 1400,
    });
    final String clean = redactNetworkSecrets(text);
    expect(clean, isNot(contains('abc-123')));
    expect(clean, isNot(contains('LanPw-7742')));
    expect(clean, isNot(contains(':"secret"')));
    expect(clean, contains('1400'));
    expect(
      redactNetworkSecrets('core used abc-123', knownSecrets: <String>['abc-123']),
      'core used [redacted]',
    );
  });
}
