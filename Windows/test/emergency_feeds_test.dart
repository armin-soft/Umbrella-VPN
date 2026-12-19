import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:umbrella_vpn/data/emergency_feeds.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/vpn/balancer.dart';
import 'package:umbrella_vpn/vpn/vpn_controller.dart';

void main() {
  const link = 'vless://9b9d9f5d-9841-45bf-a6b9-0479de273c11@example.org:443#test';
  test('fixed public feeds and safe basic links', () {
    expect(EmergencyFeeds.urls, <String>['https://raw.githubusercontent.com/armin-soft/Umbrella-Emergency/main/All.txt']);
    final result = EmergencyFeeds.parse('$link\nvless://9b9d9f5d-9841-45bf-a6b9-0479de273c11@127.0.0.1:443#local', 0);
    expect(result.nodes.length, 1);
    expect(result.nodes.single.sourceId, 'emergency-0');
    expect(EmergencyFeeds.parse('warp://auto\npsiphon://auto', 0).nodes, isEmpty);
    expect(EmergencyFeeds.parse('//comment\n[{"type":"direct"}]', 5).nodes, isEmpty);
  });
  test('fetch does not follow redirects or send account credentials', () async {
    final client = MockClient((request) async {
      expect(request.followRedirects, isFalse);
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(request.url.toString(), EmergencyFeeds.urls[0]);
      return http.Response(link, 200);
    });
    expect((await EmergencyFeeds.fetch(client, 0)).nodes.length, 1);
    client.close();
  });
  test('oversized and HTML responses are rejected', () async {
    expect(EmergencyFeeds.parse('<html>invalid</html>', 0).nodes, isEmpty);
    final client = MockClient((_) async => http.Response.bytes(List<int>.filled(EmergencyFeeds.maxBytes + 1, 65), 200));
    expect((await EmergencyFeeds.fetch(client, 0)).nodes, isEmpty);
    expect(utf8.encode('test').length, 4);
    client.close();
  });
  test('every main server is queued before any emergency node', () {
    VpnNode mk(String id, {String src = 'src', int ping = 0}) {
      return VpnNode(
        id: id,
        name: id,
        protocol: NodeProtocol.vless,
        host: 'example.com',
        port: 443,
        sourceId: src,
        pingMs: ping,
        stability: 0.9,
        checkedAt: ping > 0 ? DateTime.now() : null,
        raw: '',
        params: const <String, dynamic>{},
      );
    }

    final main = <VpnNode>[mk('m1', ping: 80), mk('m2', ping: 90), mk('m3', ping: 100)];
    final emergency = <VpnNode>[mk('e1', src: 'emergency-0', ping: 50)];
    final ids = VpnController.buildAutoCandidates(
      personalNodes: main,
      emergencyNodes: emergency,
      balancer: NodeBalancer(),
      mode: SelectionMode.auto,
      deviceSeed: 'seed-a',
      preferredNodeId: '',
      stickyMinutes: 15,
      allowFailover: true,
      emergencyOnly: false,
      accepts: (_) => true,
    ).map((VpnNode n) => n.id).toList();
    expect(ids.length, 4);
    expect(ids.last, 'e1');
    expect(ids.take(3).toSet(), <String>{'m1', 'm2', 'm3'});
  });
  test('emergency is always on and loads only after every main server fails', () {
    final sub = File('lib/state/subscription_controller.dart').readAsStringSync();
    final conn = File('lib/ui/pages/connect_page.dart').readAsStringSync();
    final vpn = File('lib/vpn/vpn_controller.dart').readAsStringSync();
    expect(sub, contains('bool get emergencyEnabled => _auth.signedIn;'));
    expect(sub, contains('EmergencyFeeds.loadForFailover = loadEmergencyForFailover;'));
    expect(sub, isNot(contains('unawaited(refreshEmergency())')));
    expect(conn, isNot(contains('refreshEmergency')));
    expect(vpn, contains('_loadEmergencyStage('));
  });
}
