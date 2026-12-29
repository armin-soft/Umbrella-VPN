import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/platform/native.dart';
import 'package:umbrella_vpn/state/security_allowlist.dart';
import 'package:umbrella_vpn/vpn/balancer.dart';
import 'package:umbrella_vpn/vpn/clash_api.dart';
import 'package:umbrella_vpn/vpn/core_runtime.dart';
import 'package:umbrella_vpn/vpn/https_ad_filter_proxy.dart';
import 'package:umbrella_vpn/vpn/ping.dart';
import 'package:umbrella_vpn/vpn/umbrella_core.dart';

VpnNode _node(
  String id,
  int ping, {
  bool favorite = false,
  DateTime? checkedAt,
  String? host,
}) {
  return VpnNode(
    id: id,
    name: 'node-$id',
    protocol: NodeProtocol.vless,
    host: host ?? 'host-$id.example.com',
    port: 443,
    sourceId: 'src',
    params: const <String, dynamic>{},
    pingMs: ping,
    stability: 0.8,
    favorite: favorite,
    checkedAt: checkedAt ?? DateTime.now(),
  );
}

Map<String, dynamic> _proxies({
  required int activeDelay,
  required int otherDelay,
}) {
  final String t = DateTime.now().toUtc().toIso8601String();
  return <String, dynamic>{
    'proxies': <String, dynamic>{
      'select': <String, dynamic>{
        'type': 'Selector',
        'now': 'lowest',
        'all': <String>['lowest'],
      },
      'lowest': <String, dynamic>{
        'type': 'Balancer',
        'now': 'p1',
        'all': <String>['p1', 'p2'],
        'history': <Map<String, dynamic>>[
          <String, dynamic>{'time': t, 'delay': otherDelay},
        ],
      },
      'p1': <String, dynamic>{
        'type': 'VLESS',
        'history': <Map<String, dynamic>>[
          <String, dynamic>{'time': t, 'delay': activeDelay},
        ],
      },
      'p2': <String, dynamic>{
        'type': 'VLESS',
        'history': <Map<String, dynamic>>[
          <String, dynamic>{'time': t, 'delay': otherDelay},
        ],
      },
    },
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('A connected-but-nothing-loads', () {
    test('any-leaf alive does not mark started when active leaf dead', () {
      final CoreProxySnapshot snap =
          ClashApi.parseProxies(_proxies(activeDelay: 65535, otherDelay: 80));
      expect(snap.aliveCount, greaterThan(0));
      expect(snap.connectivity, isNot(CoreConnectivityState.started));
      expect(snap.hasLiveSelection, isFalse);
      expect(snap.selectNow, 'lowest');
    });

    test('active leaf alive marks started', () {
      final CoreProxySnapshot snap =
          ClashApi.parseProxies(_proxies(activeDelay: 90, otherDelay: 65535));
      expect(snap.connectivity, CoreConnectivityState.started);
      expect(snap.hasLiveSelection, isTrue);
      expect(snap.activeDelayMs, 90);
    });

    test('MTU default 1400 and stored legacy 9000 migrates', () {
      expect(const AppSettings().mtu, 1400);
      expect(AppSettings.fromJson(<String, dynamic>{'mtu': 9000}).mtu, 1400);
      expect(
        AppSettings.fromJson(
          <String, dynamic>{'mtu': 9000, 'mtuExplicit': true},
        ).mtu,
        9000,
      );
      expect(AppSettings.fromJson(<String, dynamic>{'mtu': 1380}).mtu, 1380);
      expect(const AppSettings().copyWith(mtu: 9000).mtuExplicit, isTrue);
    });

    test('runtime cache key includes core version and rule-set hash', () {
      String key({String core = '1', String hash = 'a'}) =>
          CoreRuntime.runtimeCacheKey(
            preparedLinks: const <String>['x'],
            fullSettings: const <String, dynamic>{},
            stickyMinutes: 15,
            hasBlockPage: false,
            coreVersion: core,
            ruleSetContentHash: hash,
          );
      expect(key(), isNot(key(core: '2')));
      expect(key(), isNot(key(hash: 'b')));
    });
  });

  group('B balancer', () {
    test('round-robin cursor persists and preview does not advance', () {
      final List<int> saved = <int>[];
      final NodeBalancer b = NodeBalancer(
        initialRoundRobinCursor: 1,
        onRoundRobinCursorChanged: saved.add,
      );
      final List<VpnNode> nodes = <VpnNode>[
        _node('a', 100),
        _node('b', 100),
        _node('c', 100),
      ];
      final VpnNode? preview1 =
          b.preview(nodes, SelectionMode.roundRobin, 'seed');
      final VpnNode? preview2 =
          b.preview(nodes, SelectionMode.roundRobin, 'seed');
      expect(preview1?.id, preview2?.id);
      expect(saved, isEmpty);
      final SelectionResult picked = b.pick(
        nodes: nodes,
        mode: SelectionMode.roundRobin,
        deviceSeed: 'seed',
      );
      expect(picked.node?.id, preview1?.id);
      expect(saved, <int>[2]);
      b.pick(
        nodes: nodes,
        mode: SelectionMode.roundRobin,
        deviceSeed: 'seed',
        advanceRoundRobin: false,
      );
      expect(saved, <int>[2]);
    });

    test('rendezvous hash is stable across id/name changes and removal', () {
      final List<VpnNode> nodes = <VpnNode>[
        _node('1', 100, host: 'a.example.com'),
        _node('2', 100, host: 'b.example.com'),
        _node('3', 100, host: 'c.example.com'),
        _node('4', 100, host: 'd.example.com'),
      ];
      final String? first = NodeBalancer()
          .pick(
            nodes: nodes,
            mode: SelectionMode.consistentHash,
            deviceSeed: 'device',
          )
          .node
          ?.host;
      final List<VpnNode> renamed = nodes
          .map((VpnNode n) => _node('x-${n.host}', 100, host: n.host))
          .toList();
      final String? second = NodeBalancer()
          .pick(
            nodes: renamed,
            mode: SelectionMode.consistentHash,
            deviceSeed: 'device',
          )
          .node
          ?.host;
      expect(second, first);
      final List<VpnNode> reduced =
          nodes.where((VpnNode n) => n.host != 'd.example.com' || n.host == first).toList();
      if (reduced.length < nodes.length) {
        expect(
          NodeBalancer()
              .pick(
                nodes: reduced,
                mode: SelectionMode.consistentHash,
                deviceSeed: 'device',
              )
              .node
              ?.host,
          first,
        );
      }
    });

    test('favorite bonus is bounded', () {
      final SelectionResult r = NodeBalancer().pick(
        nodes: <VpnNode>[
          _node('fast', 35),
          _node('pinned', 180, favorite: true),
        ],
        mode: SelectionMode.auto,
        deviceSeed: 's',
      );
      expect(r.node?.id, 'fast');
      final SelectionResult close = NodeBalancer().pick(
        nodes: <VpnNode>[
          _node('fast', 100),
          _node('pinned', 110, favorite: true),
        ],
        mode: SelectionMode.auto,
        deviceSeed: 's',
      );
      expect(close.node?.id, 'pinned');
    });

    test('stale ping does not drive auto selection', () {
      final SelectionResult r = NodeBalancer().pick(
        nodes: <VpnNode>[
          _node('stale', 10,
              checkedAt: DateTime.now().subtract(const Duration(hours: 1))),
          _node('fresh', 200),
        ],
        mode: SelectionMode.auto,
        deviceSeed: 's',
      );
      expect(r.node?.id, 'fresh');
    });
  });

  group('C ping', () {
    test('median not min', () {
      expect(PingService.medianOf(<int>[10, 100, 110]), 100);
      expect(PingService.medianOf(<int>[10, 20]), 15);
    });

    test('tcp and tunnel histories are separate, stale is null', () {
      final PingService ping = PingService(NativeBridge());
      final VpnNode node = _node('a', 0);
      final VpnNode tunneled = ping.withTunnelDelay(node, 300);
      expect(tunneled.pingMs, 300);
      expect(ping.historyFor('a', PingKind.tunnel), <int>[300]);
      expect(ping.historyFor('a', PingKind.tcp), isEmpty);
      expect(
        PingService.freshPingMs(
          _node('a', 100,
              checkedAt: DateTime.now().subtract(const Duration(hours: 1))),
        ),
        isNull,
      );
      expect(PingService.freshPingMs(_node('a', 100)), 100);
    });
  });

  group('E deep filter/content', () {
    test('adserver anchored: loadserver is not ads, adserver is', () {
      expect(UmbrellaCore.matchesAdFilterHost('loadserver.example.com'),
          isFalse);
      expect(UmbrellaCore.matchesAdFilterHost('adserver.example.com'), isTrue);
      expect(
          UmbrellaCore.matchesAdFilterHost('ads.adserver2.example.com'),
          isTrue);
    });

    test('charset preserve decision', () {
      expect(HttpsAdFilterProxy.isUtf8Charset('text/html; charset=utf-8'),
          isTrue);
      expect(
          HttpsAdFilterProxy.isUtf8Charset('text/html; charset=windows-1256'),
          isFalse);
      expect(HttpsAdFilterProxy.isUtf8Charset('text/html'), isTrue);
    });

    test('bypass wins over personal block, global wins over bypass', () {
      const FilterSettings personal = FilterSettings(
        enabled: true,
        categories: <String>['ads'],
        bypassDomains: <String>['doubleclick.net'],
      );
      expect(
        UmbrellaCore.matchesContentFilterCategory(
            personal, 'ads.doubleclick.net'),
        isNull,
      );
      const FilterSettings global = FilterSettings(
        enabled: true,
        categories: <String>['ads'],
        bypassDomains: <String>['doubleclick.net'],
        globalEnabled: true,
        globalCategories: <String>['ads'],
      );
      expect(
        UmbrellaCore.matchesContentFilterCategory(
            global, 'ads.doubleclick.net'),
        'ads',
      );
    });

    test('category-gambling hint classified', () {
      final CoreLogEntry? entry = ClashApi.parseCoreLogLine(
        '{"type":"info","payload":"[1] connection to example.com:443 rule geosite-category-gambling -> reject"}',
      );
      expect(entry?.matchedRuleHint, 'gambling');
    });
  });

  group('F shield', () {
    test('allowlist is SHA-256 bound', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final Directory dir =
          await Directory.systemTemp.createTemp('allowlist_test');
      addTearDown(() => dir.delete(recursive: true));
      final File file = File('${dir.path}/tool.apk');
      await file.writeAsString('original');
      final SecurityAllowlist list =
          SecurityAllowlist(caseInsensitive: false);
      expect(await list.add(file.path), isTrue);
      expect(list.allowsPath(file.path), isTrue);
      await file.writeAsString('replaced-malware');
      expect(list.allowsPath(file.path), isFalse);
      expect(await list.add('${dir.path}/missing.apk'), isFalse);
    });

    test('conflicting vpn is not malware', () {
      const SecurityThreat t = SecurityThreat(
        key: 'k',
        name: 'other vpn',
        category: 'conflicting_vpn',
        severity: 'medium',
        detail: '',
        target: '',
      );
      expect(t.isConflictingVpn, isTrue);
      expect(t.isMalware, isFalse);
      expect(t.isAutoRemediableFile, isFalse);
    });
  });

  group('G monitoring buffer', () {
    CoreActivitySample sample(String id, int down,
            {String process = 'chrome.exe', String host = 'example.com'}) =>
        CoreActivitySample(
          id: id,
          host: host,
          process: process,
          destinationPort: 443,
          downBytes: down,
          upBytes: 0,
        );

    test('empty id never counted; hits only for new ids', () {
      final ActivityMonitorBuffer buffer = ActivityMonitorBuffer();
      buffer.recordConnections(
        <CoreActivitySample>[sample('', 5000), sample('', 9000)],
        requireForeground: false,
      );
      expect(buffer.snapshotPayload(), isEmpty);
      buffer.recordConnections(
        <CoreActivitySample>[sample('c1', 5000)],
        requireForeground: false,
      );
      buffer.recordConnections(
        <CoreActivitySample>[sample('c1', 8000)],
        requireForeground: false,
      );
      final List<Map<String, dynamic>> payload = buffer.snapshotPayload();
      final Map<String, dynamic> site =
          payload.firstWhere((Map<String, dynamic> e) => e['category'] == 'site');
      expect(site['hits'], 1);
      expect(site['down'], 8000);
    });

    test('watermark advances even when filtered out', () {
      final ActivityMonitorBuffer buffer = ActivityMonitorBuffer();
      buffer.recordConnections(
        <CoreActivitySample>[sample('c1', 5000)],
        foregroundProcess: 'other.exe',
        requireForeground: true,
      );
      expect(buffer.snapshotPayload(), isEmpty);
      buffer.recordConnections(
        <CoreActivitySample>[sample('c1', 6000)],
        foregroundProcess: 'chrome.exe',
        requireForeground: true,
      );
      final List<Map<String, dynamic>> payload = buffer.snapshotPayload();
      final Map<String, dynamic> site =
          payload.firstWhere((Map<String, dynamic> e) => e['category'] == 'site');
      expect(site['down'], 1000);
      expect(site['hits'], 1);
    });
  });
}
