import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/core/network_redaction.dart';
import 'package:umbrella_vpn/data/gateway_client.dart';
import 'package:umbrella_vpn/data/parsers.dart';
import 'package:umbrella_vpn/data/subscription_endpoints.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/platform/native.dart';
import 'package:umbrella_vpn/state/security_allowlist.dart';
import 'package:umbrella_vpn/state/subscription_controller.dart';
import 'package:umbrella_vpn/vpn/balancer.dart';
import 'package:umbrella_vpn/vpn/direct_profile.dart';
import 'package:umbrella_vpn/vpn/ping.dart';
import 'package:umbrella_vpn/vpn/proxy_security.dart';
import 'package:umbrella_vpn/vpn/startup_verification.dart';
import 'package:umbrella_vpn/vpn/vpn_controller.dart';

const String _uuid = '11111111-2222-3333-4444-555555555555';
const String _host = 'srv.example.com';

String _vmessLink(Map<String, dynamic> extra) {
  final Map<String, dynamic> data = <String, dynamic>{
    'v': '2',
    'ps': 'vmess-ws',
    'add': _host,
    'port': '8443',
    'id': _uuid,
    'aid': '0',
    'scy': 'auto',
    'net': 'ws',
    'type': 'none',
    'host': _host,
    'path': '/ws',
    'tls': 'tls',
    'sni': _host,
    ...extra,
  };
  return 'vmess://${base64Encode(utf8.encode(jsonEncode(data)))}';
}

List<String> _uriFixtures() => <String>[
      'vless://$_uuid@$_host:443?encryption=none&security=reality&type=tcp'
          '&sni=www.microsoft.com&fp=chrome&pbk=PUBKEY&sid=abcd&flow=xtls-rprx-vision#reality',
      'vless://$_uuid@$_host:8443?encryption=none&security=tls&type=xhttp'
          '&sni=$_host&path=%2Fxhttp&mode=packet-up&host=$_host#xhttp',
      'vless://$_uuid@$_host:2053?encryption=none&security=tls&type=grpc'
          '&sni=$_host&serviceName=grpc-svc#grpc',
      _vmessLink(const <String, dynamic>{}),
      'trojan://secret@$_host:443?sni=$_host&type=ws&path=%2Ftj&host=$_host#trojan',
      'ss://${base64Encode(utf8.encode('aes-256-gcm:secret'))}@$_host:8388#ss',
      'hysteria2://secret@$_host:443?sni=$_host&obfs=salamander&obfs-password=obfspw&insecure=0#hy2',
      'hysteria://$_host:443?auth=secret&peer=$_host&upmbps=50&downmbps=100#hy1',
      'tuic://$_uuid:secret@$_host:443?sni=$_host&alpn=h3&congestion-controller=bbr#tuic',
      'wireguard://PRIVKEY@$_host:51820?publickey=PUBKEY&address=10.0.0.2/32&mtu=1400#wg',
      'ssh://user:secret@$_host:22#ssh',
      'naive+https://user:secret@$_host:443?sni=$_host#naive',
      'anytls://secret@$_host:443?sni=$_host#anytls',
      'mieru://user:secret@$_host:2999?transport=TCP#mieru',
      'socks5://user:secret@$_host:1080#socks',
      'http://user:secret@$_host:8080#http',
      'https://user:secret@$_host:8443?sni=$_host#https',
      'shadowtls://secret@$_host:443?sni=$_host&version=3#shadowtls',
      'snell://secret@$_host:443?version=4&obfs=tls&obfs-host=$_host#snell',
    ];

class _FakeNative extends NativeBridge {
  int tcpCalls = 0;

  @override
  Future<int> tcpPing(String host, int port, {int timeoutMs = 1500}) async {
    tcpCalls++;
    return 42;
  }

  @override
  Future<int> ping(String host, {int timeoutMs = 1500}) async => -1;
}

VpnNode _node({
  String id = 'n1',
  NodeProtocol protocol = NodeProtocol.vless,
  int port = 443,
  Map<String, dynamic> params = const <String, dynamic>{'id': _uuid},
  int pingMs = 0,
  DateTime? checkedAt,
  String raw = '',
}) {
  return VpnNode(
    id: id,
    name: id,
    protocol: protocol,
    host: _host,
    port: port,
    sourceId: 'src',
    params: params,
    pingMs: pingMs,
    stability: 0.8,
    checkedAt: checkedAt,
    raw: raw,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('audit fixes', () {
    test('vmess verify_cert is not inverted', () {
      final VpnNode? verified = SubscriptionParser.parseUri(
        _vmessLink(const <String, dynamic>{'verify_cert': true}),
        'src',
      );
      expect(verified, isNotNull);
      expect(verified!.params['allowInsecure'], isFalse);
      final VpnNode? unverified = SubscriptionParser.parseUri(
        _vmessLink(const <String, dynamic>{'verify_cert': false}),
        'src',
      );
      expect(unverified!.params['allowInsecure'], isTrue);
      final VpnNode? explicit = SubscriptionParser.parseUri(
        _vmessLink(const <String, dynamic>{
          'verify_cert': true,
          'allowInsecure': true,
        }),
        'src',
      );
      expect(explicit!.params['allowInsecure'], isTrue);
    });

    test('gateway base requires https except loopback', () {
      expect(GatewayClient.isSecureBaseUrl('https://example.com/x'), isTrue);
      expect(GatewayClient.isSecureBaseUrl('http://example.com/x'), isFalse);
      expect(GatewayClient.isSecureBaseUrl('http://127.0.0.1:8080/x'), isTrue);
      expect(GatewayClient.isSecureBaseUrl('http://localhost/x'), isTrue);
      expect(
        GatewayClient(baseUrl: 'http://example.com/x').baseUrl,
        isNot(contains('example.com')),
      );
      final GatewayClient gw =
          GatewayClient(baseUrl: 'https://example.com/index.php?AppApi=');
      expect(gw.resolveMediaUri('http://cdn.example.com/a.png'), isNull);
      expect(
        gw.resolveMediaUri('https://cdn.example.com/a.png'),
        isNotNull,
      );
    });

    test('parser rejects out-of-range ports', () {
      expect(
        SubscriptionParser.parseUri(
          'vless://$_uuid@$_host:70000?security=tls#x',
          'src',
        ),
        isNull,
      );
      final ParseReport clash = SubscriptionParser.parse(
        'proxies:\n'
        '  - {name: bad, type: vless, server: $_host, port: 99999, uuid: $_uuid}\n',
        const SubscriptionSource(
          id: 'c',
          title: 'c',
          url: 'https://example.com',
          format: SubscriptionFormat.clash,
          icon: 'clash',
        ),
      );
      expect(clash.nodes, isEmpty);
    });

    test('ping guards: future timestamp, attempts and concurrency clamps',
        () async {
      final DateTime now = DateTime(2026, 1, 1, 12);
      expect(
        PingService.freshPingMs(
          _node(pingMs: 50, checkedAt: now.add(const Duration(hours: 1))),
          now: now,
        ),
        isNull,
      );
      final _FakeNative native = _FakeNative();
      final PingService ping = PingService(native, clock: () => now);
      final VpnNode measured = await ping.measure(_node(), attempts: 0);
      expect(native.tcpCalls, 1);
      expect(measured.pingMs, 42);
      final List<VpnNode> all =
          await ping.measureAll(<VpnNode>[_node()], concurrency: 0);
      expect(all.single.pingMs, 42);
    });

    test('redaction covers URL userinfo and single-quoted values', () {
      final String clean = redactNetworkSecrets(
        "socks://user:hunter2@$_host:1080 password: 'hunter2' "
        "token='abc123'",
      );
      expect(clean, isNot(contains('hunter2')));
      expect(clean, isNot(contains('abc123')));
      expect(clean, contains('[redacted]@'));
    });

    test('proxy security warning ignores REALITY pbk as cert pin', () {
      final VpnNode node = _node(
        params: const <String, dynamic>{
          'id': _uuid,
          'security': 'tls',
          'allowInsecure': 'true',
          'pbk': 'PUBKEY',
        },
        raw: 'vless://$_uuid@$_host:443?security=tls&allowInsecure=1',
      );
      expect(ProxySecurity.warning(node), isNotNull);
    });

    test('allowlist chunked hash matches sha256 of large file', () async {
      final Directory dir =
          await Directory.systemTemp.createTemp('umbrella_allowlist');
      addTearDown(() => dir.delete(recursive: true));
      final File file = File('${dir.path}/big.bin');
      await file.writeAsBytes(List<int>.filled(300000, 7));
      final String? syncHash = SecurityAllowlist.hashFileSync(file.path);
      final String? asyncHash = await SecurityAllowlist.hashFile(file.path);
      expect(syncHash, isNotNull);
      expect(syncHash, asyncHash);
    });

    test('direct profile validates keys and clamps mtu/keepalive', () {
      expect(
        () => DirectProfile.encode(
          _node(
            protocol: NodeProtocol.wireguard,
            port: 51820,
            params: const <String, dynamic>{
              'address': <String>['10.0.0.2/32'],
              'privateKey': '',
              'publicKey': 'PUB',
            },
          ),
        ),
        throwsFormatException,
      );
      final String encoded = DirectProfile.encode(
        _node(
          protocol: NodeProtocol.wireguard,
          port: 51820,
          params: const <String, dynamic>{
            'address': <String>['10.0.0.2/32'],
            'privateKey': 'PRIV',
            'publicKey': 'PUB',
            'mtu': 100,
            'keepalive': -5,
          },
        ),
      );
      final Map<String, dynamic> json =
          jsonDecode(encoded) as Map<String, dynamic>;
      final Map<String, dynamic> endpoint =
          (json['endpoints'] as List<dynamic>).first as Map<String, dynamic>;
      expect(endpoint['mtu'], 576);
      final Map<String, dynamic> peer =
          (endpoint['peers'] as List<dynamic>).first as Map<String, dynamic>;
      expect(peer['persistent_keepalive_interval'], 0);
    });

    test('startup verification bounds a hanging alive() check', () async {
      final Stopwatch watch = Stopwatch()..start();
      final bool ok = await StartupVerification.wait(
        probe: (Duration _) async => true,
        cancelled: () => false,
        alive: () => Future<bool>.delayed(const Duration(seconds: 5), () => true),
        budget: const Duration(milliseconds: 300),
        attemptTimeout: const Duration(milliseconds: 100),
      );
      expect(ok, isFalse);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('native contract: background allowlist, shortcut token, fail-closed',
        () {
      String read(String path) => File(path).readAsStringSync();
      final String monitor = read(
        'android/app/src/main/kotlin/ir/umbrella/vpn/bg/UmbrellaBackgroundMonitor.kt',
      );
      expect(monitor, contains('isSecurityAllowlisted'));
      final String shortcut = read(
        'android/app/src/main/kotlin/ir/umbrella/vpn/ShortcutActivity.kt',
      );
      expect(shortcut, contains('isValidShortcutToggleToken'));
      final String handler = read(
        'android/app/src/main/kotlin/ir/umbrella/vpn/MethodHandler.kt',
      );
      expect(handler, contains('followSslRedirects(false)'));
      expect(handler, contains('archiveDigests.isEmpty()'));
      expect(handler, contains('syncSecurityAllowlist'));
    });
  });

  group('Watashi/Hiddify all-protocol subscription', () {
    test('base64 V2Ray subscription parses every protocol entry', () {
      final String body =
          base64Encode(utf8.encode(_uriFixtures().join('\n')));
      final ParseReport report = SubscriptionParser.parseAuto(body, 'user-sub');
      final Set<NodeProtocol> protocols =
          report.nodes.map((VpnNode n) => n.protocol).toSet();
      expect(
        protocols,
        containsAll(<NodeProtocol>[
          NodeProtocol.vless,
          NodeProtocol.vmess,
          NodeProtocol.trojan,
          NodeProtocol.shadowsocks,
          NodeProtocol.hysteria2,
          NodeProtocol.hysteria,
          NodeProtocol.tuic,
          NodeProtocol.wireguard,
          NodeProtocol.ssh,
          NodeProtocol.naive,
          NodeProtocol.anytls,
          NodeProtocol.mieru,
          NodeProtocol.socks,
          NodeProtocol.http,
          NodeProtocol.shadowtls,
          NodeProtocol.snell,
        ]),
      );
      expect(report.nodes.length, _uriFixtures().length);
      for (final VpnNode node in report.nodes) {
        expect(node.host, _host, reason: node.name);
        expect(VpnController.supports(node), isTrue, reason: node.name);
      }
      final VpnNode reality = report.nodes.firstWhere(
        (VpnNode n) => n.name == 'reality',
      );
      expect(reality.params['security'], 'reality');
      expect(reality.params['pbk'], 'PUBKEY');
      expect(reality.params['flow'], 'xtls-rprx-vision');
      final VpnNode xhttp = report.nodes.firstWhere(
        (VpnNode n) => n.name == 'xhttp',
      );
      expect(xhttp.params['type'], 'xhttp');
      expect(VpnController.transportSupported(xhttp), isTrue);
    });

    test('clash/meta subscription parses every protocol entry', () {
      const String body = '''
proxies:
  - {name: reality, type: vless, server: $_host, port: 443, uuid: $_uuid, network: tcp, tls: true, flow: xtls-rprx-vision, servername: www.microsoft.com, client-fingerprint: chrome, reality-opts: {public-key: PUBKEY, short-id: abcd}}
  - {name: xhttp, type: vless, server: $_host, port: 8443, uuid: $_uuid, network: xhttp, tls: true, servername: $_host, xhttp-opts: {path: /xhttp, host: $_host, mode: packet-up}}
  - {name: vmess, type: vmess, server: $_host, port: 8443, uuid: $_uuid, alterId: 0, cipher: auto, network: ws, tls: true, servername: $_host, ws-opts: {path: /ws, headers: {Host: $_host}}}
  - {name: trojan, type: trojan, server: $_host, port: 443, password: secret, sni: $_host}
  - {name: ss, type: ss, server: $_host, port: 8388, cipher: aes-256-gcm, password: secret}
  - {name: hy2, type: hysteria2, server: $_host, port: 443, password: secret, sni: $_host, obfs: salamander, obfs-password: obfspw, up: 50, down: 100}
  - {name: hy1, type: hysteria, server: $_host, port: 443, auth-str: secret, sni: $_host, up: 50, down: 100}
  - {name: tuic, type: tuic, server: $_host, port: 443, uuid: $_uuid, password: secret, sni: $_host, alpn: [h3], congestion-controller: bbr, udp-relay-mode: native}
  - {name: wg, type: wireguard, server: $_host, port: 51820, ip: 10.0.0.2, ipv6: fd00::2, private-key: PRIVKEY, public-key: PUBKEY, dns: [1.1.1.1], mtu: 1400, allowed-ips: [0.0.0.0/0]}
  - {name: ssh, type: ssh, server: $_host, port: 22, username: user, password: secret}
  - {name: naive, type: naive, server: $_host, port: 443, username: user, password: secret, sni: $_host}
  - {name: anytls, type: anytls, server: $_host, port: 443, password: secret, sni: $_host}
  - {name: mieru, type: mieru, server: $_host, port: 2999, username: user, password: secret, transport: TCP}
  - {name: socks, type: socks5, server: $_host, port: 1080, username: user, password: secret}
  - {name: http, type: http, server: $_host, port: 8080, username: user, password: secret}
  - {name: shadowtls, type: shadowtls, server: $_host, port: 443, password: secret, version: 3, sni: $_host}
  - {name: snell, type: snell, server: $_host, port: 443, psk: secret, version: 4, obfs-opts: {mode: tls, host: $_host}}
''';
      final ParseReport report = SubscriptionParser.parse(
        body,
        const SubscriptionSource(
          id: 'user-clash',
          title: 'clash',
          url: 'https://example.com/clash/',
          format: SubscriptionFormat.clash,
          icon: 'clash',
        ),
      );
      expect(report.nodes.length, 17, reason: report.problems.join('|'));
      for (final VpnNode node in report.nodes) {
        expect(VpnController.usable(node), isTrue, reason: node.name);
        expect(
          VpnController.linkFor(node),
          isNotEmpty,
          reason: '${node.name} link',
        );
      }
      final VpnNode wg =
          report.nodes.firstWhere((VpnNode n) => n.name == 'wg');
      expect(wg.params['privateKey'], 'PRIVKEY');
      expect(wg.params['address'], contains('10.0.0.2/32'));
      final VpnNode hy2 =
          report.nodes.firstWhere((VpnNode n) => n.name == 'hy2');
      expect(VpnController.linkFor(hy2), contains('obfs=salamander'));
      expect(VpnController.linkFor(hy2), contains('obfs-password=obfspw'));
    });

    test('sing-box subscription parses outbounds and wireguard endpoint', () {
      final String body = jsonEncode(<String, dynamic>{
        'outbounds': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'selector', 'tag': 'select', 'outbounds': <String>['reality']},
          <String, dynamic>{
            'type': 'vless', 'tag': 'reality', 'server': _host,
            'server_port': 443, 'uuid': _uuid, 'flow': 'xtls-rprx-vision',
            'tls': <String, dynamic>{
              'enabled': true, 'server_name': 'www.microsoft.com',
              'utls': <String, dynamic>{'enabled': true, 'fingerprint': 'chrome'},
              'reality': <String, dynamic>{
                'enabled': true, 'public_key': 'PUBKEY', 'short_id': 'abcd',
              },
            },
          },
          <String, dynamic>{
            'type': 'vmess', 'tag': 'vmess', 'server': _host,
            'server_port': 8443, 'uuid': _uuid, 'security': 'auto',
            'alter_id': 0,
            'transport': <String, dynamic>{
              'type': 'ws', 'path': '/ws',
              'headers': <String, dynamic>{'Host': _host},
            },
            'tls': <String, dynamic>{'enabled': true, 'server_name': _host},
          },
          <String, dynamic>{
            'type': 'hysteria2', 'tag': 'hy2', 'server': _host,
            'server_port': 443, 'password': 'secret', 'up_mbps': 50,
            'down_mbps': 100,
            'obfs': <String, dynamic>{'type': 'salamander', 'password': 'obfspw'},
            'tls': <String, dynamic>{'enabled': true, 'server_name': _host},
          },
          <String, dynamic>{
            'type': 'tuic', 'tag': 'tuic', 'server': _host,
            'server_port': 443, 'uuid': _uuid, 'password': 'secret',
            'congestion_control': 'bbr', 'udp_relay_mode': 'native',
            'tls': <String, dynamic>{
              'enabled': true, 'server_name': _host,
              'alpn': <String>['h3'],
            },
          },
          <String, dynamic>{
            'type': 'shadowtls', 'tag': 'shadowtls', 'server': _host,
            'server_port': 443, 'version': 3, 'password': 'secret',
            'tls': <String, dynamic>{'enabled': true, 'server_name': _host},
          },
          <String, dynamic>{
            'type': 'http', 'tag': 'http', 'server': _host,
            'server_port': 8080, 'username': 'user', 'password': 'secret',
          },
          <String, dynamic>{
            'type': 'socks', 'tag': 'socks', 'server': _host,
            'server_port': 1080, 'version': '5',
            'username': 'user', 'password': 'secret',
          },
        ],
        'endpoints': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'wireguard', 'tag': 'wg', 'mtu': 1400,
            'address': <String>['10.0.0.2/32'],
            'private_key': 'PRIVKEY',
            'peers': <Map<String, dynamic>>[
              <String, dynamic>{
                'address': _host, 'port': 51820, 'public_key': 'PUBKEY',
                'allowed_ips': <String>['0.0.0.0/0', '::/0'],
                'persistent_keepalive_interval': 25,
              },
            ],
          },
        ],
      });
      final ParseReport report =
          SubscriptionParser.parseSingBox(body, 'user-singbox');
      expect(report.nodes.length, 8, reason: report.problems.join('|'));
      for (final VpnNode node in report.nodes) {
        expect(VpnController.usable(node), isTrue, reason: node.name);
        expect(VpnController.linkFor(node), isNotEmpty, reason: node.name);
      }
      final VpnNode reality =
          report.nodes.firstWhere((VpnNode n) => n.name == 'reality');
      expect(reality.params['security'], 'reality');
      expect(reality.params['pbk'], 'PUBKEY');
      expect(VpnController.linkFor(reality), contains('security=reality'));
      final VpnNode wg =
          report.nodes.firstWhere((VpnNode n) => n.name == 'wg');
      expect(wg.host, _host);
      expect(wg.port, 51820);
      expect(wg.params['address'], contains('10.0.0.2/32'));
    });

    test('subscription endpoints fetch sub, clash, singbox and wireguard', () {
      final List<SubscriptionSource> sources = SubscriptionEndpoints.build(
        subscriptionUrl: 'https://$_host/prefix/$_uuid/sub/',
        accountBase: '',
        uuid: _uuid,
      );
      final List<String> urls =
          sources.map((SubscriptionSource s) => s.url).toList();
      expect(urls, contains('https://$_host/prefix/$_uuid/sub/'));
      expect(urls, contains('https://$_host/prefix/$_uuid/clash/'));
      expect(urls, contains('https://$_host/prefix/$_uuid/singbox/'));
      expect(urls, contains('https://$_host/prefix/$_uuid/wireguard/'));
      expect(SubscriptionEndpoints.isComplete(sources), isTrue);
    });

    test('cross-format duplicates collapse to one entry per endpoint', () {
      final VpnNode fromUri = SubscriptionParser.parseUri(
        'vless://$_uuid@$_host:443?encryption=none&security=reality&type=tcp'
        '&sni=www.microsoft.com&pbk=PUBKEY&sid=abcd&flow=xtls-rprx-vision#reality',
        'user-sub',
      )!;
      final VpnNode fromClash = _node(
        id: 'clash-reality',
        params: const <String, dynamic>{
          'id': _uuid,
          'network': 'tcp',
          'security': 'reality',
          'sni': 'www.microsoft.com',
          'pbk': 'PUBKEY',
          'sid': 'abcd',
          'flow': 'xtls-rprx-vision',
        },
        raw: '{"type":"vless"}',
      );
      final List<VpnNode> deduped =
          SubscriptionController.deduplicateNodes(<VpnNode>[fromClash, fromUri]);
      expect(deduped.length, 1);
      expect(deduped.single.raw, contains('vless://'));
    });

    test('selection rotates and hash-picks across protocol+port entries', () {
      final List<VpnNode> nodes = <VpnNode>[
        _node(id: 'reality', port: 443, params: const <String, dynamic>{
          'id': _uuid, 'network': 'tcp', 'security': 'reality',
        }),
        _node(id: 'xhttp', port: 443, params: const <String, dynamic>{
          'id': _uuid, 'network': 'xhttp', 'security': 'tls', 'path': '/x',
        }),
        _node(
          id: 'hy2',
          protocol: NodeProtocol.hysteria2,
          port: 8443,
          params: const <String, dynamic>{'password': 'secret'},
        ),
        _node(
          id: 'wg',
          protocol: NodeProtocol.wireguard,
          port: 51820,
          params: const <String, dynamic>{
            'privateKey': 'PRIV', 'publicKey': 'PUB',
          },
        ),
      ];
      final NodeBalancer balancer = NodeBalancer();
      final Set<String> rotated = <String>{};
      for (int i = 0; i < nodes.length; i++) {
        final SelectionResult pick = balancer.pick(
          nodes: nodes,
          mode: SelectionMode.roundRobin,
          deviceSeed: 'device-1',
        );
        rotated.add(pick.node!.id);
      }
      expect(rotated, nodes.map((VpnNode n) => n.id).toSet());
      final String firstHash = NodeBalancer()
          .pick(
            nodes: nodes,
            mode: SelectionMode.consistentHash,
            deviceSeed: 'device-1',
          )
          .node!
          .id;
      final String secondHash = NodeBalancer()
          .pick(
            nodes: nodes.reversed.toList(),
            mode: SelectionMode.consistentHash,
            deviceSeed: 'device-1',
          )
          .node!
          .id;
      expect(secondHash, firstHash);
      final DateTime now = DateTime.now();
      final List<VpnNode> measured = <VpnNode>[
        _node(id: 'slow', pingMs: 300, checkedAt: now),
        _node(
          id: 'fast-hy2',
          protocol: NodeProtocol.hysteria2,
          port: 8443,
          pingMs: 40,
          checkedAt: now,
          params: const <String, dynamic>{'password': 'secret'},
        ),
      ];
      expect(
        NodeBalancer()
            .pick(
              nodes: measured,
              mode: SelectionMode.auto,
              deviceSeed: 'device-1',
            )
            .node!
            .id,
        'fast-hy2',
      );
    });
  });
}
