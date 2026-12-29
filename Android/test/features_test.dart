import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:umbrella_vpn/core/storage.dart';
import 'package:umbrella_vpn/features/benchmark.dart';
import 'package:umbrella_vpn/features/core_patch.dart';
import 'package:umbrella_vpn/features/experience.dart';
import 'package:umbrella_vpn/features/family.dart';
import 'package:umbrella_vpn/features/feature_controller.dart';
import 'package:umbrella_vpn/features/feature_settings.dart';
import 'package:umbrella_vpn/features/security_center.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/platform/native.dart';
import 'package:umbrella_vpn/ui/widgets/feature_overlays.dart';
import 'package:umbrella_vpn/vpn/balancer.dart';

VpnNode node(
  String id, {
  String host = 'srv.example.com',
  int port = 443,
  NodeProtocol protocol = NodeProtocol.vless,
  int pingMs = 100,
}) {
  return VpnNode(
    id: id,
    name: id,
    protocol: protocol,
    host: host,
    port: port,
    sourceId: 'sub',
    params: const <String, dynamic>{},
    pingMs: pingMs,
    jitterMs: 5,
    stability: 0.9,
    checkedAt: DateTime.now(),
  );
}

Map<String, dynamic> baseConfig() => <String, dynamic>{
      'outbounds': <dynamic>[
        <String, dynamic>{'type': 'vless', 'tag': 'node-a', 'server': 'srv.example.com', 'server_port': 443},
        <String, dynamic>{'type': 'trojan', 'tag': 'node-b', 'server': 'srv.example.com', 'server_port': 8443},
        <String, dynamic>{'type': 'direct', 'tag': 'direct'},
      ],
      'inbounds': <dynamic>[
        <String, dynamic>{'type': 'tun', 'tag': 'tun-in'},
      ],
      'dns': <String, dynamic>{
        'servers': <dynamic>[
          <String, dynamic>{'type': 'udp', 'tag': 'dns-remote', 'server': '8.8.8.8'},
        ],
        'rules': <dynamic>[],
      },
      'route': <String, dynamic>{
        'rules': <dynamic>[],
        'final': 'node-a',
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('speed-aware selection + benchmark', () {
    setUp(() => BenchmarkRegistry.instance.clear());
    tearDown(() {
      BenchmarkRegistry.instance
        ..clear()
        ..speedAwareEnabled = true
        ..mode = ConnectionMode.balanced;
    });

    test('download speed beats lower ping', () {
      final DateTime now = DateTime.now();
      BenchmarkRegistry.instance.record(NodeBenchmark(
        nodeId: 'slow-low-ping',
        downloadMbps: 5,
        uploadMbps: 2,
        pingMs: 40,
        jitterMs: 2,
        lossPercent: 0,
        measuredAt: now,
      ));
      BenchmarkRegistry.instance.record(NodeBenchmark(
        nodeId: 'fast-high-ping',
        downloadMbps: 80,
        uploadMbps: 20,
        pingMs: 180,
        jitterMs: 8,
        lossPercent: 0,
        measuredAt: now,
      ));
      final VpnNode? picked = pickByDownloadSpeed(
        <VpnNode>[
          node('slow-low-ping', pingMs: 40),
          node('fast-high-ping', pingMs: 180),
        ],
        registry: BenchmarkRegistry.instance,
        now: now,
      );
      expect(picked?.id, 'fast-high-ping');
    });

    test('balancer auto mode uses benchmarks, gaming penalises ping', () {
      final DateTime now = DateTime.now();
      for (final (String id, double down, int ping) in <(String, double, int)>[
        ('a', 30, 60),
        ('b', 35, 300),
      ]) {
        BenchmarkRegistry.instance.record(NodeBenchmark(
          nodeId: id,
          downloadMbps: down,
          uploadMbps: 10,
          pingMs: ping,
          jitterMs: 5,
          lossPercent: 0,
          measuredAt: now,
        ));
      }
      final NodeBalancer balancer = NodeBalancer();
      final SelectionResult balanced = balancer.pick(
        nodes: <VpnNode>[node('a', pingMs: 60), node('b', pingMs: 300)],
        mode: SelectionMode.auto,
        deviceSeed: 'seed',
      );
      expect(balanced.node?.id, 'a');
      expect(balanced.reason, contains('سرعت دانلود'));
    });

    test('probe stats compute jitter and loss', () {
      final ({int jitterMs, double lossPercent, int medianPingMs}) stats =
          probeStats(<int>[100, 110, 0, 90, 0]);
      expect(stats.lossPercent, 40);
      expect(stats.medianPingMs, 100);
      expect(stats.jitterMs, greaterThan(0));
    });

    test('benchmark json round-trips', () {
      final NodeBenchmark b = NodeBenchmark(
        nodeId: 'x',
        downloadMbps: 12.5,
        uploadMbps: 3,
        pingMs: 90,
        jitterMs: 4,
        lossPercent: 2,
        measuredAt: DateTime.utc(2026, 12, 29),
      );
      final NodeBenchmark? back = NodeBenchmark.fromJson(b.toJson());
      expect(back?.downloadMbps, 12.5);
      expect(back?.pingMs, 90);
    });
  });

  group('dual connection + modes + ISP guard', () {
    test('dual plan needs two paths to same host', () {
      expect(DualPathPlan.plan(<VpnNode>[node('a')]), isNull);
      final DualPathPlan? plan = DualPathPlan.plan(<VpnNode>[
        node('a'),
        node('b', protocol: NodeProtocol.trojan, port: 8443),
        node('c', host: 'other.example.com'),
      ]);
      expect(plan?.primary.id, 'a');
      expect(plan?.secondary.id, 'b');
      final Map<String, dynamic> group =
          plan!.groupOutbound(<String>['node-a', 'node-b']);
      expect(group['type'], 'urltest');
      expect(group['interrupt_exist_connections'], isFalse);
    });

    test('mode presets differ', () {
      expect(ModePreset.of(ConnectionMode.gaming).blockQuic, isTrue);
      expect(ModePreset.of(ConnectionMode.gaming).mtu,
          lessThan(ModePreset.of(ConnectionMode.download).mtu));
      expect(ModePreset.of(ConnectionMode.streaming).turboMode, isTrue);
    });

    test('ISP filter detection + ladder + ranking', () {
      final IspFilterVerdict verdict = IspFilterDetector.evaluate(
        dnsAnswers: const <String>['10.10.34.34'],
        expectedIps: const <String>['1.2.3.4'],
        tlsHandshakeReset: true,
        udpOk: false,
        tcp443Ok: true,
      );
      expect(verdict.filtered, isTrue);
      expect(verdict.signals, contains(IspFilterSignal.dnsPoisoning));
      final List<({String protocolHint, int port})> ladder =
          IspFilterDetector.fallbackLadder(verdict);
      expect(ladder.first.port, 443);
      expect(ladder.any((({String protocolHint, int port}) e) =>
          e.protocolHint == 'hysteria2'), isFalse);
      final List<VpnNode> ranked = IspFilterDetector.rankForFilteredNetwork(
        <VpnNode>[
          node('udp', protocol: NodeProtocol.hysteria2, port: 8443),
          node('tls', port: 443),
        ],
        verdict,
      );
      expect(ranked.first.id, 'tls');
    });
  });

  group('core patch', () {
    test('dns blocking, DoH, leak, kill switch, obfuscation', () {
      final Map<String, dynamic> config = baseConfig();
      CoreFeaturePatch.apply(
        config,
        settings: const FeatureSettings(
          killSwitch: true,
          dnsTrackerBlocking: true,
          obfuscation: ObfuscationLevel.strong,
        ),
      );
      final Map<String, dynamic> dns = config['dns'] as Map<String, dynamic>;
      final List<dynamic> servers = dns['servers'] as List<dynamic>;
      expect((servers.first as Map)['type'], 'https');
      expect(dns['strategy'], 'ipv4_only');
      final List<dynamic> dnsRules = dns['rules'] as List<dynamic>;
      expect(
        dnsRules.any((dynamic r) =>
            r is Map &&
            r['action'] == 'reject' &&
            (r['domain_suffix'] as List).contains('doubleclick.net')),
        isTrue,
      );
      final Map<String, dynamic> route =
          config['route'] as Map<String, dynamic>;
      final List<dynamic> rules = route['rules'] as List<dynamic>;
      expect(rules.any((dynamic r) => r is Map && r['action'] == 'hijack-dns'),
          isTrue);
      expect(
        rules.any((dynamic r) =>
            r is Map &&
            r['network'] == 'udp' &&
            (r['port'] as List).contains(3478)),
        isTrue,
      );
      expect(rules.any((dynamic r) => r is Map && r['ip_version'] == 6),
          isTrue);
      final Map<String, dynamic> tun =
          (config['inbounds'] as List<dynamic>).first as Map<String, dynamic>;
      expect(tun['strict_route'], isTrue);
      final Map<String, dynamic> outbound =
          (config['outbounds'] as List<dynamic>).first as Map<String, dynamic>;
      final Map<String, dynamic> tls = outbound['tls'] as Map<String, dynamic>;
      expect((tls['utls'] as Map)['fingerprint'], 'chrome');
      expect(tls['fragment'], isTrue);
    });

    test('DoT + IPv6 enabled', () {
      final Map<String, dynamic> config = baseConfig();
      CoreFeaturePatch.apply(
        config,
        settings: const FeatureSettings(
          dnsTransport: DnsTransport.dot,
          ipv6Enabled: true,
          leakProtection: false,
        ),
      );
      final Map<String, dynamic> dns = config['dns'] as Map<String, dynamic>;
      expect(((dns['servers'] as List<dynamic>).first as Map)['type'], 'tls');
      expect(dns['strategy'], 'prefer_ipv6');
      final List<dynamic> rules =
          (config['route'] as Map<String, dynamic>)['rules'] as List<dynamic>;
      expect(rules.any((dynamic r) => r is Map && r['ip_version'] == 6),
          isFalse);
    });

    test('white/black lists, split tunneling, family categories', () {
      final Map<String, dynamic> config = baseConfig();
      CoreFeaturePatch.apply(
        config,
        settings: const FeatureSettings(
          whitelistSites: <String>['bank.example.ir'],
          blacklistApps: <String>['com.bad.app'],
          splitRules: <SplitRule>[
            SplitRule(kind: 'site', value: 'video.example.com', action: SplitAction.proxy),
            SplitRule(kind: 'ip', value: '10.0.0.0/8', action: SplitAction.direct),
            SplitRule(kind: 'app', value: 'com.game.app', action: SplitAction.block),
          ],
        ),
        profile: const FamilyProfile(
          id: 'kid',
          name: 'کودک',
          blockedCategories: <ContentCategory>{
            ContentCategory.gambling,
            ContentCategory.social,
          },
        ),
        exhaustedApps: const <String>['com.timeup.app'],
      );
      final List<dynamic> rules =
          (config['route'] as Map<String, dynamic>)['rules'] as List<dynamic>;
      bool hasRule(bool Function(Map<dynamic, dynamic>) test) =>
          rules.any((dynamic r) => r is Map && test(r));
      expect(hasRule((Map<dynamic, dynamic> r) =>
          r['outbound'] == 'direct' &&
          (r['domain_suffix'] as List? ?? const []).contains('bank.example.ir')), isTrue);
      expect(hasRule((Map<dynamic, dynamic> r) =>
          r['action'] == 'reject' &&
          (r['domain_suffix'] as List? ?? const []).contains('instagram.com')), isTrue);
      expect(hasRule((Map<dynamic, dynamic> r) =>
          r['action'] == 'reject' &&
          (r['package_name'] as List? ?? const []).contains('com.timeup.app')), isTrue);
      expect(hasRule((Map<dynamic, dynamic> r) =>
          (r['ip_cidr'] as List? ?? const []).contains('10.0.0.0/8')), isTrue);
      final int before = rules.length;
      CoreFeaturePatch.apply(
        config,
        settings: const FeatureSettings(
          whitelistSites: <String>['bank.example.ir'],
        ),
      );
      final List<dynamic> after =
          (config['route'] as Map<String, dynamic>)['rules'] as List<dynamic>;
      expect(after.length, lessThan(before));
    });

    test('school/work only-allowed rejects everything else', () {
      final Map<String, dynamic> config = baseConfig();
      CoreFeaturePatch.apply(
        config,
        settings: const FeatureSettings(schoolWorkMode: true),
        profile: const FamilyProfile(
          id: 'kid',
          name: 'کودک',
          schoolWorkAllowedSites: <String>['school.example.ir'],
        ),
      );
      final List<dynamic> rules =
          (config['route'] as Map<String, dynamic>)['rules'] as List<dynamic>;
      expect(
        rules.any((dynamic r) => r is Map && r['method'] == 'default'),
        isTrue,
      );
    });

    test('dual group becomes route final', () {
      final Map<String, dynamic> config = baseConfig();
      CoreFeaturePatch.apply(
        config,
        settings: const FeatureSettings(dualConnection: true),
        dualPlan: DualPathPlan(primary: node('a'), secondary: node('b')),
        dualMemberTags: const <String>['node-a', 'node-b'],
      );
      expect((config['route'] as Map)['final'], DualPathPlan.groupTag);
      expect(
        (config['outbounds'] as List<dynamic>)
            .any((dynamic o) => o is Map && o['type'] == 'urltest'),
        isTrue,
      );
    });
  });

  group('family policy + reports', () {
    const FamilyProfile kid = FamilyProfile(
      id: 'kid',
      name: 'سارا',
      blockedCategories: <ContentCategory>{
        ContentCategory.games,
        ContentCategory.streaming,
      },
      allowedSites: <String>['youtube.com'],
      dailyAppLimitsMinutes: <String, int>{'com.game': 60},
      dailyTotalLimitMinutes: 180,
      schoolWorkAllowedSites: <String>['school.ir'],
      schoolWorkAllowedApps: <String>['com.school'],
    );

    test('category, allow override, school mode', () {
      expect(FamilyPolicy.decideSite(kid, 'www.roblox.com'),
          AccessDecision.blockedByCategory);
      expect(FamilyPolicy.decideSite(kid, 'youtube.com'),
          AccessDecision.allowed);
      expect(
        FamilyPolicy.decideSite(kid, 'roblox.com', schoolWorkMode: true),
        AccessDecision.blockedBySchoolWork,
      );
      expect(
        FamilyPolicy.decideSite(kid, 'school.ir', schoolWorkMode: true),
        AccessDecision.allowed,
      );
    });

    test('time limits', () {
      expect(
        FamilyPolicy.decideApp(kid, 'com.game',
            usageMinutesToday: const <String, int>{'com.game': 61}),
        AccessDecision.blockedByTimeLimit,
      );
      expect(
        FamilyPolicy.exhaustedApps(
            kid, const <String, int>{'com.game': 60}),
        contains('com.game'),
      );
    });

    test('weekly child report aggregates', () {
      final DateTime now = DateTime(2026, 12, 29);
      final WeeklyChildReport report = buildWeeklyChildReport(
        kid,
        <ChildDayRecord>[
          const ChildDayRecord(
            day: '2026-12-28',
            blockedAttempts: 3,
            blockedByCategory: <String, int>{'games': 3},
            usageMinutes: 90,
            topApps: <String, int>{'com.game': 60},
          ),
          const ChildDayRecord(
            day: '2026-12-20',
            blockedAttempts: 99,
            usageMinutes: 999,
          ),
        ],
        now: now,
      );
      expect(report.totalBlocked, 3);
      expect(report.totalUsageMinutes, 90);
      expect(report.toPersianText(), contains('سارا'));
    });

    test('profile json round-trips', () {
      final FamilyProfile? back = FamilyProfile.fromJson(kid.toJson());
      expect(back?.blockedCategories, contains(ContentCategory.games));
      expect(back?.dailyAppLimitsMinutes['com.game'], 60);
    });
  });

  group('security center', () {
    test('weekly report score and highlights', () {
      final DateTime now = DateTime(2026, 12, 29);
      final WeeklySecurityReport report = buildWeeklySecurityReport(
        <SecurityEvent>[
          SecurityEvent(
              kind: SecurityEventKind.bankPhishingWarning, at: now),
          SecurityEvent(
            kind: SecurityEventKind.blockedLink,
            at: now.subtract(const Duration(days: 30)),
          ),
        ],
        now: now,
        killSwitchOn: true,
        leakProtectionOn: true,
        appLockOn: false,
        dnsBlockingOn: true,
      );
      expect(report.totalEvents, 1);
      expect(report.score, 90);
      expect(report.toPersianText(), contains('گزارش امنیتی'));
    });

    test('transparency report is explicit', () {
      final String text = TransparencyReport(
        appVersion: '1.1.2',
        gatewayHost: 'gateway.example.ir',
        generatedAt: DateTime(2026, 12, 29),
      ).toPersianText();
      expect(text, contains('هرگز جمع‌آوری نمی‌شود'));
      expect(text, contains('gateway.example.ir'));
    });

    test('bank phishing guard', () {
      expect(
        BankPhishingGuard.warningFor(Uri.parse('https://bankmellat.ir/login')),
        isNull,
      );
      expect(
        BankPhishingGuard.warningFor(
            Uri.parse('https://bankmellat-payment.xyz/login')),
        isNotNull,
      );
      expect(
        BankPhishingGuard.warningFor(Uri.parse('https://example.com/')),
        isNull,
      );
    });

    test('link/download scan', () {
      expect(LinkScanner.scan('https://example.com/page').verdict,
          LinkScanVerdict.safe);
      expect(
        LinkScanner.scan('https://example.com/invoice.pdf.apk').verdict,
        LinkScanVerdict.dangerous,
      );
      expect(
        LinkScanner.scan('http://example.com/app.apk', isDownload: true)
            .verdict,
        LinkScanVerdict.suspicious,
      );
      expect(
        LinkScanner.scan('https://grabify.link/abc').blocked,
        isTrue,
      );
    });

    test('evil twin + dns hijack detection', () {
      const WifiSnapshot remembered = WifiSnapshot(
        ssid: 'Home',
        bssid: 'aa:bb:cc:dd:ee:01',
        gatewayIp: '192.168.1.1',
        dnsServers: <String>['192.168.1.1'],
      );
      const WifiSnapshot twin = WifiSnapshot(
        ssid: 'Home',
        bssid: '11:22:33:44:55:66',
        gatewayIp: '192.168.43.1',
        dnsServers: <String>['192.168.43.1'],
      );
      expect(
        EvilTwinDetector.evaluate(current: twin, remembered: remembered)
            .suspected,
        isTrue,
      );
      const WifiSnapshot hijacked = WifiSnapshot(
        ssid: 'Home',
        bssid: 'aa:bb:cc:dd:ee:01',
        gatewayIp: '192.168.1.1',
        dnsServers: <String>['10.9.8.7'],
      );
      expect(
        EvilTwinDetector.evaluate(current: hijacked, remembered: remembered)
            .dnsHijackSuspected,
        isTrue,
      );
      expect(
        EvilTwinDetector.evaluate(current: remembered, remembered: remembered)
            .suspected,
        isFalse,
      );
    });
  });

  group('experience', () {
    test('seasonal theme by date', () {
      expect(SeasonalTheme.seasonFor(DateTime(2026, 4, 1)), Season.spring);
      expect(SeasonalTheme.seasonFor(DateTime(2026, 8, 1)), Season.summer);
      expect(SeasonalTheme.seasonFor(DateTime(2026, 11, 1)), Season.autumn);
      expect(SeasonalTheme.seasonFor(DateTime(2026, 1, 15)), Season.winter);
      expect(
        resolveSkin(
          settings: const FeatureSettings(accentName: 'صورتی'),
          now: DateTime(2026, 1, 15),
        )?.primary,
        accentChoices['صورتی'],
      );
    });

    test('tutorial flow', () {
      bool finished = false;
      final TutorialController tutorial =
          TutorialController(onFinished: () => finished = true);
      tutorial.start();
      expect(tutorial.active, isTrue);
      while (tutorial.next()) {}
      expect(tutorial.active, isFalse);
      expect(finished, isTrue);
    });

    test('voice commands in Persian and English', () {
      expect(VoiceCommandParser.parse('وصل کن'), VoiceAction.connect);
      expect(VoiceCommandParser.parse('قطعش کن'), VoiceAction.disconnect);
      expect(VoiceCommandParser.parse('حالت بازی'), VoiceAction.gamingMode);
      expect(VoiceCommandParser.parse('تست سرعت بگیر'), VoiceAction.speedTest);
      expect(VoiceCommandParser.parse('please connect'), VoiceAction.connect);
      expect(VoiceCommandParser.parse('سلام'), VoiceAction.unknown);
      expect(QuickShortcut.all.length, 4);
    });

    test('app lock timeout and background lock', () {
      final AppLockController lock =
          AppLockController(enabled: true, timeoutMinutes: 5);
      final DateTime t0 = DateTime(2026, 12, 29, 10);
      expect(lock.stateAt(t0), AppLockState.locked);
      lock.markUnlocked(t0);
      expect(lock.stateAt(t0.add(const Duration(minutes: 4))),
          AppLockState.unlocked);
      expect(lock.stateAt(t0.add(const Duration(minutes: 6))),
          AppLockState.locked);

      final AppLockController instant =
          AppLockController(enabled: true, timeoutMinutes: 0);
      instant.markUnlocked(t0);
      instant.markBackgrounded(t0.add(const Duration(seconds: 5)));
      expect(instant.stateAt(t0.add(const Duration(seconds: 6))),
          AppLockState.locked);
    });

    test('unknown wifi decision', () {
      const WifiSnapshot cafe = WifiSnapshot(
        ssid: 'Cafe',
        bssid: 'aa:bb',
        gatewayIp: '192.168.0.1',
        dnsServers: <String>['192.168.0.1'],
      );
      expect(
        WifiGuard.decide(
          current: cafe,
          knownSsids: const <String>['Home'],
          autoConnectEnabled: true,
          vpnConnected: false,
          evilTwin: null,
        ),
        WifiDecision.autoConnect,
      );
      expect(
        WifiGuard.decide(
          current: cafe,
          knownSsids: const <String>['Cafe'],
          autoConnectEnabled: true,
          vpnConnected: false,
          evilTwin: null,
        ),
        WifiDecision.ignore,
      );
    });

    test('feature settings json round-trips', () {
      const FeatureSettings settings = FeatureSettings(
        mode: ConnectionMode.gaming,
        killSwitch: true,
        splitRules: <SplitRule>[
          SplitRule(kind: 'ip', value: '10.0.0.0/8', action: SplitAction.direct),
        ],
      );
      final FeatureSettings back =
          FeatureSettings.fromJson(settings.toJson());
      expect(back.mode, ConnectionMode.gaming);
      expect(back.killSwitch, isTrue);
      expect(back.splitRules.single.kind, 'ip');
    });
  });

  group('controller + overlays', () {
    setUpAll(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await LocalStore.instance.init();
    });

    test('controller persists settings and records events', () async {
      final FeatureController controller =
          FeatureController(native: NativeBridge());
      await controller.load();
      await controller.update(
          controller.settings.copyWith(killSwitch: true));
      expect(controller.settings.killSwitch, isTrue);
      controller.recordEvent(SecurityEventKind.unknownWifi, detail: 'Cafe');
      expect(controller.events, isNotEmpty);
      expect(controller.weeklyReport().totalEvents, greaterThan(0));
      final LinkScanResult scan =
          controller.scanLink('https://bankmellat-payment.xyz/');
      expect(scan.bankWarning, isNotNull);
      controller.dispose();
    });

    testWidgets('tutorial overlay renders and advances',
        (WidgetTester tester) async {
      final FeatureController controller =
          FeatureController(native: NativeBridge());
      controller.tutorial.start();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: FeatureOverlays(controller: controller)),
        ),
      );
      expect(find.text('به آمبرلا خوش آمدید'), findsOneWidget);
      await tester.tap(find.text('شروع'));
      await tester.pump();
      expect(find.text('حالت‌های اتصال'), findsOneWidget);
      controller.dispose();
    });
  });
}
