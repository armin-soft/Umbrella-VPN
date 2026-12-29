import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/vpn/balancer.dart';
import 'package:umbrella_vpn/vpn/connection_profiles.dart';
import 'package:umbrella_vpn/vpn/umbrella_core.dart';

VpnNode node(
  String id,
  NodeProtocol protocol, {
  int port = 443,
  String host = 'srv.example.com',
  Map<String, dynamic> params = const <String, dynamic>{},
}) {
  return VpnNode(
    id: id,
    name: id,
    protocol: protocol,
    host: host,
    port: port,
    sourceId: 'test',
    params: params,
  );
}

EntryBenchmark bench(
  String id, {
  double down = 50,
  double up = 20,
  int latency = 80,
  double jitter = 5,
  double loss = 0,
}) {
  return EntryBenchmark(
    nodeId: id,
    downloadMbps: down,
    uploadMbps: up,
    latencyMs: latency,
    jitterMs: jitter,
    lossPercent: loss,
    measuredAt: DateTime.now(),
  );
}

void main() {
  group('benchmark scoring and fastest selection', () {
    test('probe stats compute jitter, loss and median latency', () {
      final stats = EntryBenchmark.probeStats(<int>[100, 110, 0, 90, 100]);
      expect(stats.latencyMs, 100);
      expect(stats.lossPercent, 20);
      expect(stats.jitterMs, closeTo(13.33, 0.1));
    });

    test('balanced profile prefers real download speed', () {
      final List<VpnNode> nodes = <VpnNode>[
        node('a', NodeProtocol.vless),
        node('b', NodeProtocol.hysteria2, port: 8443),
      ];
      final Map<String, EntryBenchmark> benches = <String, EntryBenchmark>{
        'a': bench('a', down: 20),
        'b': bench('b', down: 120),
      };
      expect(
        BenchmarkScoring.fastest(nodes, benches, ConnectionProfile.balanced)
            ?.id,
        'b',
      );
    });

    test('gaming profile prefers latency/jitter over raw speed', () {
      final List<VpnNode> nodes = <VpnNode>[
        node('fast-laggy', NodeProtocol.vless),
        node('steady', NodeProtocol.tuic, port: 8443),
      ];
      final Map<String, EntryBenchmark> benches = <String, EntryBenchmark>{
        'fast-laggy': bench('fast-laggy',
            down: 200, latency: 300, jitter: 80, loss: 10),
        'steady': bench('steady', down: 40, latency: 40, jitter: 2),
      };
      expect(
        BenchmarkScoring.fastest(nodes, benches, ConnectionProfile.gaming)?.id,
        'steady',
      );
      expect(
        BenchmarkScoring.fastest(
                nodes, benches, ConnectionProfile.streaming)
            ?.id,
        'fast-laggy',
      );
    });

    test('balancer fastest mode uses benchmarks, falls back to ping', () {
      final NodeBalancer balancer = NodeBalancer();
      final List<VpnNode> nodes = <VpnNode>[
        node('a', NodeProtocol.vless),
        node('b', NodeProtocol.wireguard, port: 51820),
      ];
      final SelectionResult picked = balancer.pick(
        nodes: nodes,
        mode: SelectionMode.fastest,
        deviceSeed: 'seed',
        benchmarks: <String, EntryBenchmark>{
          'a': bench('a', down: 10),
          'b': bench('b', down: 90),
        },
      );
      expect(picked.node?.id, 'b');
      final SelectionResult fallback = balancer.pick(
        nodes: nodes,
        mode: SelectionMode.fastest,
        deviceSeed: 'seed',
      );
      expect(fallback.node, isNotNull);
    });

    test('chart data normalizes samples', () {
      final SpeedChartData chart =
          SpeedChartData.fromSamples(<double>[10, 50, 100, 50]);
      expect(chart.points, hasLength(4));
      expect(chart.points[2].y, 1);
      expect(chart.peakMbps, 100);
      expect(chart.averageMbps, 52.5);
    });
  });

  group('dual connection', () {
    test('standby is a different protocol/port on the same server', () {
      final DualPathPlan? plan = DualPathPlan.plan(<VpnNode>[
        node('vless', NodeProtocol.vless),
        node('vless2', NodeProtocol.vless, port: 8443),
        node('hy2', NodeProtocol.hysteria2, port: 8443),
        node('other', NodeProtocol.trojan, host: 'else.example.com'),
      ]);
      expect(plan?.primary.id, 'vless');
      expect(plan?.standby?.id, 'hy2');
    });

    test('switch decision on death, loss or extreme latency', () {
      expect(
        DualPathPlan.shouldSwitch(
          primaryAlive: false,
          primaryLossPercent: 0,
          primaryLatencyMs: 50,
          standbyLatencyMs: 50,
        ),
        isTrue,
      );
      expect(
        DualPathPlan.shouldSwitch(
          primaryAlive: true,
          primaryLossPercent: 60,
          primaryLatencyMs: 50,
          standbyLatencyMs: 50,
        ),
        isTrue,
      );
      expect(
        DualPathPlan.shouldSwitch(
          primaryAlive: true,
          primaryLossPercent: 0,
          primaryLatencyMs: 900,
          standbyLatencyMs: 100,
        ),
        isTrue,
      );
      expect(
        DualPathPlan.shouldSwitch(
          primaryAlive: true,
          primaryLossPercent: 0,
          primaryLatencyMs: 120,
          standbyLatencyMs: 100,
        ),
        isFalse,
      );
    });
  });

  group('ISP filter detection', () {
    test('blocked protocol detected only when another works', () {
      final List<VpnNode> nodes = <VpnNode>[
        node('wg', NodeProtocol.wireguard, port: 51820),
        node('hy2', NodeProtocol.hysteria2, port: 8443),
        node('vless', NodeProtocol.vless),
      ];
      final IspFilterReport report = IspFilterReport.analyze(
        nodes,
        <String, bool>{'wg': false, 'hy2': false, 'vless': true},
      );
      expect(report.filteringDetected, isTrue);
      expect(report.blockedProtocols,
          containsAll(<NodeProtocol>[NodeProtocol.wireguard, NodeProtocol.hysteria2]));
      expect(report.reorder(nodes).first.id, 'vless');
    });

    test('all dead means no filtering claim', () {
      final IspFilterReport report = IspFilterReport.analyze(
        <VpnNode>[node('a', NodeProtocol.vless)],
        <String, bool>{'a': false},
      );
      expect(report.filteringDetected, isFalse);
    });
  });

  group('leak, hijack and evil twin', () {
    test('leak report flags dns, ipv6 and webrtc', () {
      final LeakReport report = LeakReport.evaluate(
        observedDnsServers: <String>{'192.168.1.1'},
        expectedDnsServers: <String>{'https://1.1.1.1/dns-query'},
        observedIpv6: '2001:db8::1',
        ipv6ShouldBeBlocked: true,
        webrtcLocalIps: const <String>{},
        webrtcPublicIps: <String>{'203.0.113.9'},
        tunnelExitIp: '198.51.100.2',
      );
      expect(report.dnsLeak, isTrue);
      expect(report.ipv6Leak, isTrue);
      expect(report.webrtcLeak, isTrue);
      expect(report.clean, isFalse);
    });

    test('clean leak report', () {
      final LeakReport report = LeakReport.evaluate(
        observedDnsServers: <String>{'https://1.1.1.1/dns-query'},
        expectedDnsServers: <String>{'https://1.1.1.1/dns-query'},
        observedIpv6: null,
        ipv6ShouldBeBlocked: true,
        webrtcLocalIps: const <String>{},
        webrtcPublicIps: <String>{'198.51.100.2'},
        tunnelExitIp: '198.51.100.2',
      );
      expect(report.clean, isTrue);
    });

    test('evil twin and dns hijack warnings', () {
      final NetworkTrustReport report = NetworkTrustReport.evaluate(
        expectedDnsServer: '1.1.1.1',
        observedDnsServer: '192.168.1.1',
        knownSsid: 'Home',
        observedSsid: 'Home',
        knownBssid: 'aa:bb:cc:dd:ee:ff',
        observedBssid: '11:22:33:44:55:66',
      );
      expect(report.warningsFa, hasLength(2));
      expect(report.trusted, isFalse);
    });
  });

  group('split tunneling whitelist/blacklist', () {
    const SplitTunnelRules rules = SplitTunnelRules(
      directApps: <String>['bank.exe'],
      blockedApps: <String>['miner.exe'],
      directSites: <String>['example.ir'],
      blockedSites: <String>['ads.example.com'],
      directCidrs: <String>['10.0.0.0/8'],
      blockedCidrs: <String>['203.0.113.0/24'],
    );

    test('app, site and IP decisions with block winning', () {
      expect(rules.decide(app: r'C:\Apps\bank.exe'), SplitAction.direct);
      expect(rules.decide(app: 'miner.exe'), SplitAction.block);
      expect(rules.decide(host: 'www.example.ir'), SplitAction.direct);
      expect(rules.decide(host: 'ads.example.com'), SplitAction.block);
      expect(rules.decide(ip: '10.1.2.3'), SplitAction.direct);
      expect(rules.decide(ip: '203.0.113.7'), SplitAction.block);
      expect(rules.decide(host: 'other.com'), SplitAction.proxy);
      expect(
        rules.decide(app: 'bank.exe', host: 'ads.example.com'),
        SplitAction.block,
      );
    });
  });

  group('link and download scan / anti-phishing', () {
    test('phishing and executable findings', () {
      expect(LinkScanner.scan('https://paypal.com.evil.example/login'),
          isNotEmpty);
      expect(LinkScanner.scan('https://example.com/file.pdf.exe'),
          isNotEmpty);
      expect(LinkScanner.scan('http://203.0.113.5/setup.msi'), isNotEmpty);
      expect(LinkScanner.isSafe('https://www.paypal.com/account'), isTrue);
    });
  });

  group('app lock and reports', () {
    test('pin hash verifies and rejects wrong pin', () {
      final String hash = AppLock.hashPin('1234', 'salt-value');
      expect(AppLock.verify('1234', 'salt-value', hash), isTrue);
      expect(AppLock.verify('9999', 'salt-value', hash), isFalse);
      expect(
        AppLock.shouldLock(
          enabled: true,
          lastUnlockedAt: DateTime.now().subtract(const Duration(minutes: 10)),
          now: DateTime.now(),
          timeout: const Duration(minutes: 5),
        ),
        isTrue,
      );
    });

    test('weekly and transparency reports count real events', () {
      final DateTime now = DateTime.now();
      final List<SecurityEvent> events = <SecurityEvent>[
        SecurityEvent(at: now, kind: 'connect', detail: 'x'),
        SecurityEvent(at: now, kind: 'blocked-threat', detail: 'evil.example'),
        SecurityEvent(
          at: now.subtract(const Duration(days: 30)),
          kind: 'connect',
          detail: 'old',
        ),
      ];
      final String weekly = SecurityReports.weeklyReportFa(events, now: now);
      expect(weekly, contains('اتصال ها: 1'));
      expect(weekly, contains('evil.example'));
      final String transparency =
          SecurityReports.transparencyReportFa(events);
      expect(transparency, contains('connect: 2'));
      expect(SecurityReports.weeklyDue(null, now), isTrue);
    });
  });

  group('settings and core wiring', () {
    test('new settings round-trip through JSON', () {
      const AppSettings settings = AppSettings(
        connectionProfile: ConnectionProfile.gaming,
        dualConnection: true,
        killSwitch: true,
        dnsBlockTrackers: true,
        webrtcBlock: true,
        appLockEnabled: true,
        appLockSalt: 's',
        appLockHash: 'h',
        splitDirectSites: <String>['example.ir'],
        splitBlockedCidrs: <String>['203.0.113.0/24'],
      );
      final AppSettings restored = AppSettings.fromJson(settings.toJson());
      expect(restored.connectionProfile, ConnectionProfile.gaming);
      expect(restored.dualConnection, isTrue);
      expect(restored.killSwitch, isTrue);
      expect(restored.dnsBlockTrackers, isTrue);
      expect(restored.webrtcBlock, isTrue);
      expect(restored.appLockEnabled, isTrue);
      expect(restored.splitDirectSites, <String>['example.ir']);
      expect(restored.splitBlockedCidrs, <String>['203.0.113.0/24']);
    });

    test('DoT presets are accepted DNS values', () {
      expect(NetworkDns.presets.containsKey('tls://1.1.1.1'), isTrue);
      expect(NetworkDns.normalizeRemote('tls://1.1.1.1'), 'tls://1.1.1.1');
    });

    test('core settings carry split, tracker, webrtc and leak rules', () {
      final Map<String, dynamic> json = UmbrellaCore.settingsJson(
        tun: true,
        systemProxy: false,
        port: 2080,
        networkSettings: const AppSettings(
          dnsBlockTrackers: true,
          webrtcBlock: true,
          leakProtection: true,
          blockIpv6: true,
          splitDirectSites: <String>['example.ir'],
          splitBlockedSites: <String>['ads.example.com'],
          splitDirectCidrs: <String>['10.0.0.0/8'],
        ),
      );
      expect(json['strict-route'], isTrue);
      expect(json['ipv6-mode'], 'ipv4_only');
      expect(json['block-ads'], isTrue);
      final List<dynamic> rules =
          (json['route-rule'] as Map<String, dynamic>)['rules'] as List<dynamic>;
      final Set<String> names = <String>{
        for (final dynamic rule in rules)
          '${(rule as Map<String, dynamic>)['name']}',
      };
      expect(names, contains('umbrella-split-direct-sites'));
      expect(names, contains('umbrella-split-block-sites'));
      expect(names, contains('umbrella-split-direct-ip'));
      expect(names, contains('umbrella-block-webrtc-stun'));
      expect(names, contains('umbrella-dns-block-trackers'));
    });

    test('gaming profile keeps QUIC and polls faster', () {
      final Map<String, dynamic> json = UmbrellaCore.settingsJson(
        tun: true,
        systemProxy: false,
        port: 2080,
        networkSettings: const AppSettings(
          connectionProfile: ConnectionProfile.gaming,
          blockQuic: true,
        ),
      );
      expect(json['block-quic'], isFalse);
      expect(json['url-test-interval'], 60);
    });
  });
}
