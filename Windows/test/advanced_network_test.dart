import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/core/network_redaction.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/vpn/umbrella_core.dart';

void main() {
  Map<String, dynamic> core(
    AppSettings settings, {
    bool tun = true,
    FilterSettings? contentFilter,
  }) => UmbrellaCore.settingsJson(
    tun: tun,
    systemProxy: !tun,
    port: 12334,
    networkSettings: settings,
    contentFilter: contentFilter,
  );

  test('default and old saved settings keep chain and process rules off', () {
    final AppSettings old = AppSettings.fromJson(<String, dynamic>{'mtu': 1400});
    final Map<String, dynamic> defaults = core(old);
    expect(defaults['chain-status'], 'off');
    final List<dynamic> rules =
        ((defaults['route-rule'] as Map<String, dynamic>?)?['rules']
                as List<dynamic>?) ??
            const <dynamic>[];
    expect(
      rules.every(
        (dynamic r) => r is Map && r['name'] == 'umbrella-block-security',
      ),
      true,
    );
    expect(defaults['local-proxy-in-vpn'], true);
    expect(defaults['allow-connection-from-lan'], false);
  });
  test('ads are opt-in without removing permanent security blocklists', () {
    final Map<String, dynamic> noAds = core(
      const AppSettings(),
      contentFilter: const FilterSettings(
        enabled: true,
        categories: <String>['adult'],
      ),
    );
    expect(noAds['block-ads'], isFalse);
    final List<dynamic> noAdsRules =
        (noAds['route-rule'] as Map<String, dynamic>)['rules'] as List<dynamic>;
    expect(noAdsRules.any((dynamic r) => r is Map && r['name'] == 'umbrella-block-ads'), isFalse);
    expect(noAdsRules.any((dynamic r) => r is Map && r['name'] == 'umbrella-block-security'), isTrue);

    final Map<String, dynamic> withAds = core(
      const AppSettings(),
      contentFilter: const FilterSettings(
        enabled: true,
        categories: <String>['ads'],
      ),
    );
    expect(withAds['block-ads'], isTrue);
    final List<dynamic> adsRules =
        (withAds['route-rule'] as Map<String, dynamic>)['rules'] as List<dynamic>;
    expect(adsRules.any((dynamic r) => r is Map && r['name'] == 'umbrella-block-ads'), isTrue);
    expect(adsRules.any((dynamic r) => r is Map && r['name'] == 'umbrella-block-security'), isTrue);
  });

  test('every exposed hop maps to real pinned-core keys in both directions', () {
    for (final ChainPosition position in <ChainPosition>[ChainPosition.extraSecurity, ChainPosition.unblocker]) {
      for (final ChainTransport transport in ChainTransport.values) {
        final ChainSettings chain = ChainSettings(position: position, transport: transport);
        final AppSettings roundTrip = AppSettings.fromJson(AppSettings(chain: chain).toJson());
        final Map<String, dynamic> json = core(roundTrip);
        expect(json['chain-status'], position.coreValue);
        final String key = position == ChainPosition.extraSecurity ? 'extra-security' : 'unblocker';
        final Map<String, dynamic> hop = json[key] as Map<String, dynamic>;
        expect(hop['mode'], transport.coreValue);
        expect(hop.containsKey('profile'), false);
        expect(hop.containsKey(transport == ChainTransport.psiphon ? 'psiphon' : 'warp'), true);
      }
    }
  });
  test('scanner limits and MASQUE options reach core without disabling TLS', () {
    const ChainSettings chain = ChainSettings(position: ChainPosition.unblocker,
      endpoint: WarpEndpoint.scan, scanCount: 32, scanConcurrency: 4, scanTimeout: 3000,
      scanMaxRtt: 1500, searchNoise: false, mtu: 1280, masqueProtocol: 'h3');
    final Map<String, dynamic> hop = chain.toCoreOptions()['unblocker'] as Map<String, dynamic>;
    final Map<String, dynamic> warp = hop['warp'] as Map<String, dynamic>;
    expect(warp['scanner'], <String, dynamic>{'count': 32, 'concurrency': 4, 'timeout': 3000, 'max-rtt': 1500, 'search-noise': false});
    expect(warp['mtu'], 1280);
    expect(warp['masque'], <String, dynamic>{'vhttp': 'h3', 'tls-insecure': false});
    expect(warp.containsKey('clean-ip'), false);
  });
  test('custom endpoint is an IP, not a subscription or imported configuration', () {
    const ChainSettings valid = ChainSettings(position: ChainPosition.unblocker,
      transport: ChainTransport.wireguard, endpoint: WarpEndpoint.custom, address: '162.159.192.1', port: 2408);
    expect(valid.validationError, isNull);
    final Map<String, dynamic> warp = (valid.toCoreOptions()['unblocker'] as Map<String, dynamic>)['warp'] as Map<String, dynamic>;
    expect(warp['clean-ip'], '162.159.192.1');
    expect(warp['clean-port'], 2408);
    for (final String address in <String>['https://external.invalid/sub', '127.0.0.1', '::1', '0.0.0.0', '192.0.2.1\n--flag']) {
      expect(ChainSettings(position: ChainPosition.unblocker, endpoint: WarpEndpoint.custom, address: address).validationError, isNotNull);
    }
  });
  test('invalid enabled chain fails instead of silently connecting without it', () {
    for (final ChainSettings invalid in <ChainSettings>[
      const ChainSettings(position: ChainPosition.unblocker, port: 0),
      const ChainSettings(position: ChainPosition.unblocker, mtu: 99999),
      const ChainSettings(position: ChainPosition.unblocker, scanConcurrency: 99),
      const ChainSettings(position: ChainPosition.extraSecurity, endpoint: WarpEndpoint.scan),
      const ChainSettings(position: ChainPosition.unblocker, endpoint: WarpEndpoint.custom, address: '162.159.192.1', transport: ChainTransport.masque),
    ]) {
      expect(invalid.toCoreOptions, throwsFormatException);
    }
  });
  test('unknown saved chain mode is not silently downgraded to off', () {
    final ChainSettings invalid = ChainSettings.fromJson(<String, dynamic>{'position': 'unknown'});
    expect(invalid.enabled, true);
    expect(invalid.toCoreOptions, throwsFormatException);
    expect(ChainSettings.fromJson(invalid.toJson()).toCoreOptions, throwsFormatException);
  });
  test('ordered process rules use protobuf JSON names in both TUN and proxy modes and omit disabled entries', () {
    const AppSettings settings = AppSettings(appRoutes: <AppRouteRule>[
      AppRouteRule(process: 'browser.exe', action: AppRouteAction.direct),
      AppRouteRule(process: r'C:\Apps\blocked.exe', action: AppRouteAction.block),
      AppRouteRule(process: 'other.exe', enabled: false),
    ]);
    final AppSettings reloaded = AppSettings.fromJson(jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>);
    expect(reloaded.appRoutes, hasLength(3));
    expect(reloaded.appRoutes[2].enabled, false);
    final List<dynamic> allRules = (core(reloaded)['route-rule'] as Map<String, dynamic>)['rules'] as List<dynamic>;
    final List<dynamic> rules = allRules
        .where((dynamic r) => r is Map && (r['process_name'] != null || r['process_path'] != null))
        .toList(growable: false);
    expect(rules, hasLength(2));
    expect(allRules.any((dynamic r) => r is Map && r['name'] == 'umbrella-block-security'), isTrue);
    expect(rules[0]['process_name'], <String>['browser.exe']);
    expect(rules[1]['process_path'], <String>[r'C:\Apps\blocked.exe']);
    expect(rules[0]['outbound'], 'direct');
    expect(rules[1]['outbound'], 'block');
    expect(rules[0]['list_order'], 0);
    expect(rules[1]['list_order'], 1);
    final List<dynamic> allProxyRules = (core(reloaded, tun: false)['route-rule'] as Map<String, dynamic>)['rules'] as List<dynamic>;
    final List<dynamic> proxyRules = allProxyRules
        .where((dynamic r) => r is Map && (r['process_name'] != null || r['process_path'] != null))
        .toList(growable: false);
    expect(proxyRules, hasLength(2));
  });
  test('rules never become unconditional and diagnostic processes cannot bypass', () {
    for (final String process in <String>['', '*', 'x', 'app.exe\n', r'..\app.exe', r'\\server\app.exe', 'UmbrellaVPN.exe', 'UmbrellaCli.exe', 'app?.exe']) {
      expect(AppRouteRule(process: process).validationError, isNotNull, reason: process);
    }
    expect(const AppRouteRule(process: 'app.exe').validationError, isNull);
    expect(const AppRouteRule(process: r'C:\Program Files\App\app.exe').validationError, isNull);
    expect(() => core(const AppSettings(appRoutes: <AppRouteRule>[AppRouteRule(process: '')])), throwsFormatException);
  });
  test('diagnostic redaction hides WARP license, LAN password and local API secret', () {
    final String text = jsonEncode(<String, dynamic>{'warp': <String, dynamic>{'license-key': 'abc-123'}, 'lan-sharing-password': 'LanPw-7742', 'web-secret': 'secret', 'mtu': 1400});
    final String clean = redactNetworkSecrets(text);
    expect(clean, isNot(contains('abc-123')));
    expect(clean, isNot(contains('LanPw-7742')));
    expect(clean, isNot(contains(':"secret"')));
    expect(clean, contains('1400'));
    expect(redactNetworkSecrets('core used abc-123', knownSecrets: <String>['abc-123']), 'core used [redacted]');
  });
  test('auxiliary hop cannot replace account gating or authorized input', () {
    final String controller = File('lib/vpn/vpn_controller.dart').readAsStringSync();
    final int start = controller.indexOf('Future<ConnectOutcome> _connectInner');
    final String connect = controller.substring(start, controller.indexOf('final List<VpnNode> autoStages', start));
    expect(connect.indexOf('accessGuard?.call()'), lessThan(connect.indexOf('_settings.chain')));
    expect(connect, contains('final bool hasAnyPool =\n        _sessionNodes.isNotEmpty'));
    expect(connect, contains('if (!hasAnyPool)'));
    expect(controller, contains('networkSettings: _settings'));
    expect(controller, contains('if (!_device.elevated)'));
    expect(controller, contains('if (shouldAbort() || !_device.elevated) return;'));
    expect(controller, contains('systemProxy: false'));
    final int planStart = controller.indexOf('Future<List<LaunchPlan>> _buildPlans');
    final int planEnd = controller.indexOf('static const String umbrellaCoreId', planStart);
    final String connectionPlan = controller.substring(planStart, planEnd);
    expect(connectionPlan, contains('tun: true'));
    expect(connectionPlan, contains('systemProxy: false'));
    expect(connectionPlan, contains('proxyPort: 0'));
    expect(connectionPlan, contains('readinessPort: 0'));
    expect(
      controller,
      contains('if (!plan.tun ||\n        plan.systemProxy ||\n        plan.proxyPort != 0 ||\n        plan.readinessPort != 0) {'),
    );
    expect(controller, isNot(contains('setSystemProxy(')));
    final String nativeBridge = File('lib/platform/native.dart').readAsStringSync();
    expect(nativeBridge, isNot(contains('setSystemProxy')));
    final String nativePlugin = File(
      'packages/umbrella_native/windows/umbrella_native_plugin.cpp',
    ).readAsStringSync();
    expect(nativePlugin, isNot(contains('setSystemProxy')));
    final String systemOps = File(
      'packages/umbrella_native/windows/system_ops.cpp',
    ).readAsStringSync();
    expect(systemOps, isNot(contains('SetSystemProxy')));
    expect(controller, isNot(contains('allowProxyFallbackNow')));
    expect(controller, isNot(contains('_enableProxy(')));
    expect(controller, contains('if (_healthInFlight || _status != VpnStatus.connected) return;'));
    expect(controller, contains('epoch != _connectionEpoch'));
    expect(controller, contains('cancelSpeedTest();'));
    expect(controller, contains('proxyPort: _probeProxyPort'));
    expect(controller, isNot(contains('return _coreReportsWorkingTunnel')));
    final String source = File('lib/state/subscription_controller.dart').readAsStringSync();
    expect(source, contains('AppConfig.allowedSubscriptionHosts.contains(host)'));
    expect(source, contains('if (!personal)'));
  });
}
