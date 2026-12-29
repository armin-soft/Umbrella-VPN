import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/data/parsers.dart';
import 'package:umbrella_vpn/data/subscription_endpoints.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/state/subscription_controller.dart';
import 'package:umbrella_vpn/vpn/balancer.dart';
import 'package:umbrella_vpn/vpn/direct_profile.dart';
import 'package:umbrella_vpn/vpn/vpn_controller.dart';

void main() {
  const String uuid = '11111111-2222-4333-8444-555555555555';
  const String host = 'srv.example.com';
  const String wgPrivate = 'aGVsbG8td2lyZWd1YXJkLXByaXZhdGUta2V5LTEyMzQ1Njc=';
  const String wgPublic = 'aGVsbG8td2lyZWd1YXJkLXB1YmxpYy1rZXktMTIzNDU2Nzg=';

  VpnNode onlyNode(ParseReport report, NodeProtocol protocol) {
    final List<VpnNode> matches = report.nodes
        .where((VpnNode n) => n.protocol == protocol)
        .toList();
    expect(
      matches,
      hasLength(1),
      reason: 'expected one $protocol in ${report.nodes} ${report.problems}',
    );
    final VpnNode node = matches.single;
    expect(VpnController.usable(node), isTrue, reason: '$protocol usable');
    expect(
      VpnController.linkFor(node),
      isNotEmpty,
      reason: '$protocol linkFor',
    );
    return node;
  }

  group('subscription endpoints fetch every Watashi format automatically', () {
    test('sub, clashmeta, singbox, xray, wireguard, amnezia, mieru', () {
      final List<SubscriptionSource> sources = SubscriptionEndpoints.build(
        subscriptionUrl: 'https://$host/secret/$uuid/sub/',
        accountBase: 'https://$host/secret/',
        uuid: uuid,
      );
      expect(sources.map((SubscriptionSource s) => s.url).toList(), <String>[
        'https://$host/secret/$uuid/sub/',
        'https://$host/secret/$uuid/clashmeta/',
        'https://$host/secret/$uuid/singbox/',
        'https://$host/secret/$uuid/xray/',
        'https://$host/secret/$uuid/wireguard/',
        'https://$host/secret/$uuid/amnezia/',
        'https://$host/secret/$uuid/mieru/',
      ]);
      expect(SubscriptionEndpoints.isComplete(sources), isTrue);
      expect(sources.every((SubscriptionSource s) => s.personal), isTrue);
    });
  });

  group('share links (sub/)', () {
    test('wireguard share link carries keys, address and preshared key', () {
      final String link =
          'wireguard://$host:51820'
          '?pk=${Uri.encodeQueryComponent(wgPrivate)}'
          '&peer_pk=${Uri.encodeQueryComponent(wgPublic)}'
          '&local_address=10.66.0.2%2F32%2Cfd00%3A%3A2%2F128'
          '&pre_shared_key=psk-test&mtu=1280&reserved=1%2C2%2C3#WG';
      final VpnNode node = onlyNode(
        SubscriptionParser.parseAuto(link, 'user-sub'),
        NodeProtocol.wireguard,
      );
      expect(node.params['privateKey'], wgPrivate);
      expect(node.params['publicKey'], wgPublic);
      final Map<String, dynamic> encoded =
          jsonDecode(VpnController.linkFor(node)) as Map<String, dynamic>;
      final Map<String, dynamic> endpoint =
          (encoded['endpoints'] as List<dynamic>).single
              as Map<String, dynamic>;
      expect(endpoint['address'], contains('10.66.0.2/32'));
      expect(endpoint['mtu'], 1280);
      final Map<String, dynamic> peer =
          (endpoint['peers'] as List<dynamic>).single as Map<String, dynamic>;
      expect(peer['public_key'], wgPublic);
      expect(peer['pre_shared_key'], 'psk-test');
    });

    test('x-prefixed core links and http/snell/socks links parse', () {
      final String body = <String>[
        'xvless://$uuid@$host:443?security=reality&pbk=abc&sid=01&sni=www.example.com&type=tcp&flow=xtls-rprx-vision#Reality',
        'xtrojan://$uuid@$host:8443?security=tls&sni=$host&type=ws&path=%2Fws&host=$host#TrojanWS',
        'socks5://user:pass@$host:1080#Socks',
        'https://user:pass@$host:8443?sni=$host#HttpsProxy',
        'snell://psk-test@$host:8388?version=4&obfs=http&obfs-host=www.example.com#Snell',
      ].join('\n');
      final ParseReport report = SubscriptionParser.parseAuto(body, 'user-sub');
      expect(report.nodes, hasLength(5), reason: '${report.problems}');
      onlyNode(report, NodeProtocol.vless);
      onlyNode(report, NodeProtocol.trojan);
      onlyNode(report, NodeProtocol.socks);
      onlyNode(report, NodeProtocol.http);
      final VpnNode snell = onlyNode(report, NodeProtocol.snell);
      expect(VpnController.linkFor(snell), contains('snell://'));
    });

    test('base64 list with comment headers keeps every entry', () {
      final String list = <String>[
        'vless://$uuid@$host:443?security=tls&sni=$host&type=xhttp&path=%2Fx&host=$host&mode=packet-up#XHTTP',
        'hysteria2://$uuid@$host:443?obfs=salamander&obfs-password=obfs1&sni=$host&mport=61001-62000#Hy2',
        'tuic://$uuid:$uuid@$host:54053?congestion_control=bbr&udp_relay_mode=native&sni=$host&alpn=h3#TUIC',
      ].join('\n');
      final String body =
          '#profile-title: Watashi\n'
          '#subscription-userinfo: upload=0; download=0; total=100; expire=1999999999\n'
          '${base64Encode(utf8.encode(list))}';
      final ParseReport report = SubscriptionParser.parseAuto(body, 'user-sub');
      expect(report.nodes, hasLength(3));
      final VpnNode xhttp = onlyNode(report, NodeProtocol.vless);
      expect(xhttp.params['type'], 'xhttp');
      onlyNode(report, NodeProtocol.hysteria2);
      onlyNode(report, NodeProtocol.tuic);
    });
  });

  group('Clash/Meta YAML', () {
    const String clash =
        '''
proxies:
  - name: Reality
    type: vless
    server: $host
    port: 443
    uuid: $uuid
    tls: true
    servername: www.example.com
    client-fingerprint: chrome
    flow: xtls-rprx-vision
    network: tcp
    reality-opts:
      public-key: reality-public-key
      short-id: "0123"
  - name: XHTTP
    type: vless
    server: $host
    port: 443
    uuid: $uuid
    tls: true
    servername: $host
    network: xhttp
    xhttp-opts:
      path: /xhttp
      host: $host
      mode: packet-up
  - name: VMessGRPC
    type: vmess
    server: $host
    port: 8443
    uuid: $uuid
    alterId: 0
    cipher: auto
    tls: true
    servername: $host
    network: grpc
    grpc-opts:
      grpc-service-name: vmess-grpc
  - name: TrojanWS
    type: trojan
    server: $host
    port: 8443
    password: $uuid
    sni: $host
    network: ws
    ws-opts:
      path: /trojan-ws
      headers:
        Host: $host
  - name: SSShadowTLS
    type: ss
    server: $host
    port: 20443
    cipher: 2022-blake3-aes-256-gcm
    password: ss-password
    plugin: shadow-tls
    plugin-opts:
      host: www.example.com
      password: shadow-password
      version: 3
  - name: Hy2
    type: hysteria2
    server: $host
    port: 443
    password: $uuid
    obfs: salamander
    obfs-password: obfs1
    sni: $host
    alpn: [h3]
    ports: 61001-62000
    hop-interval: 30
    up: 100 Mbps
    down: 200 Mbps
  - name: TUIC
    type: tuic
    server: $host
    port: 54053
    uuid: $uuid
    password: $uuid
    congestion-controller: bbr
    udp-relay-mode: native
    sni: $host
    alpn: [h3]
    reduce-rtt: true
  - name: WG
    type: wireguard
    server: $host
    port: 51820
    ip: 10.66.0.2
    ipv6: fd00::2
    private-key: $wgPrivate
    public-key: $wgPublic
    pre-shared-key: psk-test
    mtu: 1280
    udp: true
  - name: AWG
    type: wireguard
    server: $host
    port: 51821
    ip: 10.67.0.2
    private-key: $wgPrivate
    public-key: $wgPublic
    amnezia-wg-option:
      jc: 4
      jmin: 10
      jmax: 20
      s1: 32
      h1: 123
  - name: SSH
    type: ssh
    server: $host
    port: 55240
    username: $uuid
    private-key: ssh-private-key
    host-key: ssh-host-key
  - name: NaiveQUIC
    type: naive
    server: $host
    port: 443
    username: $uuid
    password: naive-pass
    sni: $host
    quic: true
  - name: AnyTLS
    type: anytls
    server: $host
    port: 443
    password: $uuid
    sni: $host
    alpn: [h2]
  - name: Mieru
    type: mieru
    server: $host
    port: 8964
    username: mieru-user
    password: mieru-pass
    transport: UDP
    multiplexing: MULTIPLEXING_LOW
    handshake-mode: HANDSHAKE_NO_WAIT
  - name: Socks
    type: socks5
    server: $host
    port: 1080
    username: user
    password: pass
  - name: HttpsProxy
    type: http
    server: $host
    port: 8443
    username: user
    password: pass
    tls: true
    sni: $host
  - name: Snell
    type: snell
    server: $host
    port: 8388
    psk: snell-psk
    version: 4
    obfs-opts:
      mode: http
      host: www.example.com
  - name: Hy1
    type: hysteria
    server: $host
    port: 443
    auth-str: hy1-auth
    obfs: hy1-obfs
    protocol: udp
    sni: $host
    alpn: [h3]
    up: 50 Mbps
    down: 100 Mbps
''';

    test('every Clash proxy becomes a usable node with a core link', () {
      final ParseReport report = SubscriptionParser.parseAuto(
        clash,
        'user-clashmeta',
      );
      expect(report.nodes, hasLength(17), reason: '${report.problems}');
      for (final VpnNode node in report.nodes) {
        expect(VpnController.usable(node), isTrue, reason: node.name);
        expect(VpnController.linkFor(node), isNotEmpty, reason: node.name);
      }
      final VpnNode hy2 = report.nodes
          .where((VpnNode n) => n.name == 'Hy2')
          .single;
      final Uri hy2Uri = Uri.parse(VpnController.linkFor(hy2));
      expect(hy2Uri.queryParameters['obfs'], 'salamander');
      expect(hy2Uri.queryParameters['obfs-password'], 'obfs1');
      expect(hy2Uri.queryParameters['mport'], '61001-62000');
      final VpnNode tuic = onlyNode(report, NodeProtocol.tuic);
      final Uri tuicUri = Uri.parse(VpnController.linkFor(tuic));
      expect(tuicUri.queryParameters['congestion_control'], 'bbr');
      expect(tuicUri.queryParameters['udp_relay_mode'], 'native');
      final VpnNode ss = onlyNode(report, NodeProtocol.shadowsocks);
      expect(
        Uri.parse(VpnController.linkFor(ss)).queryParameters['plugin'],
        contains('shadow-tls'),
      );
      final VpnNode trojan = onlyNode(report, NodeProtocol.trojan);
      final Uri trojanUri = Uri.parse(VpnController.linkFor(trojan));
      expect(trojanUri.queryParameters['type'], 'ws');
      expect(trojanUri.queryParameters['path'], '/trojan-ws');
      final VpnNode wg = onlyNode(report, NodeProtocol.wireguard);
      expect(wg.params['privateKey'], wgPrivate);
      final VpnNode awg = onlyNode(report, NodeProtocol.amnezia);
      expect(awg.params['jc'].toString(), '4');
      final VpnNode mieru = onlyNode(report, NodeProtocol.mieru);
      final Map<String, dynamic> mieruEncoded =
          jsonDecode(DirectProfile.encode(mieru)) as Map<String, dynamic>;
      expect(
        ((mieruEncoded['outbounds'] as List<dynamic>).single
            as Map<String, dynamic>)['portBindings'],
        hasLength(1),
      );
    });

    test('base64-wrapped Clash YAML parses too', () {
      final String body = base64Encode(utf8.encode(clash));
      final ParseReport report = SubscriptionParser.parseAuto(
        body,
        'user-clashmeta',
      );
      expect(report.nodes, hasLength(17));
    });
  });

  group('sing-box JSON', () {
    final String singbox = jsonEncode(<String, dynamic>{
      'outbounds': <Object>[
        <String, dynamic>{
          'type': 'selector',
          'tag': 'select',
          'outbounds': <String>['Reality'],
        },
        <String, dynamic>{
          'type': 'vless',
          'tag': 'Reality',
          'server': host,
          'server_port': 443,
          'uuid': uuid,
          'flow': 'xtls-rprx-vision',
          'tls': <String, dynamic>{
            'enabled': true,
            'server_name': 'www.example.com',
            'utls': <String, dynamic>{'enabled': true, 'fingerprint': 'chrome'},
            'reality': <String, dynamic>{
              'enabled': true,
              'public_key': 'reality-public-key',
              'short_id': '0123',
            },
          },
        },
        <String, dynamic>{
          'type': 'vmess',
          'tag': 'VMessWS',
          'server': host,
          'server_port': 8443,
          'uuid': uuid,
          'security': 'auto',
          'alter_id': 0,
          'tls': <String, dynamic>{
            'enabled': true,
            'server_name': host,
            'alpn': <String>['h2'],
          },
          'transport': <String, dynamic>{
            'type': 'ws',
            'path': '/vmess-ws',
            'headers': <String, String>{'Host': host},
            'max_early_data': 2048,
            'early_data_header_name': 'Sec-WebSocket-Protocol',
          },
        },
        <String, dynamic>{
          'type': 'trojan',
          'tag': 'TrojanGRPC',
          'server': host,
          'server_port': 8443,
          'password': uuid,
          'tls': <String, dynamic>{'enabled': true, 'server_name': host},
          'transport': <String, dynamic>{
            'type': 'grpc',
            'service_name': 'trojan-grpc',
          },
        },
        <String, dynamic>{
          'type': 'shadowsocks',
          'tag': 'SS',
          'server': host,
          'server_port': 20443,
          'method': '2022-blake3-aes-256-gcm',
          'password': 'ss-password',
          'plugin': 'obfs-local',
          'plugin_opts': 'obfs=http;obfs-host=www.example.com',
          'udp_over_tcp': true,
        },
        <String, dynamic>{
          'type': 'hysteria2',
          'tag': 'Hy2',
          'server': host,
          'server_port': 443,
          'password': uuid,
          'obfs': <String, dynamic>{'type': 'salamander', 'password': 'obfs1'},
          'up_mbps': 100,
          'down_mbps': 200,
          'tls': <String, dynamic>{
            'enabled': true,
            'server_name': host,
            'alpn': <String>['h3'],
          },
        },
        <String, dynamic>{
          'type': 'tuic',
          'tag': 'TUIC',
          'server': host,
          'server_port': 54053,
          'uuid': uuid,
          'password': uuid,
          'congestion_control': 'bbr',
          'udp_relay_mode': 'native',
          'zero_rtt_handshake': true,
          'tls': <String, dynamic>{
            'enabled': true,
            'server_name': host,
            'alpn': <String>['h3'],
          },
        },
        <String, dynamic>{
          'type': 'ssh',
          'tag': 'SSH',
          'server': host,
          'server_port': 55240,
          'user': uuid,
          'private_key': 'ssh-private-key',
          'host_key': <String>['ssh-host-key'],
        },
        <String, dynamic>{
          'type': 'naive',
          'tag': 'NaiveQUIC',
          'server': host,
          'server_port': 443,
          'username': uuid,
          'password': 'naive-pass',
          'quic': true,
          'tls': <String, dynamic>{'enabled': true, 'server_name': host},
        },
        <String, dynamic>{
          'type': 'anytls',
          'tag': 'AnyTLS',
          'server': host,
          'server_port': 443,
          'password': uuid,
          'tls': <String, dynamic>{'enabled': true, 'server_name': host},
        },
        <String, dynamic>{
          'type': 'socks',
          'tag': 'Socks',
          'server': host,
          'server_port': 1080,
          'version': '5',
          'username': 'user',
          'password': 'pass',
        },
        <String, dynamic>{
          'type': 'http',
          'tag': 'HttpsProxy',
          'server': host,
          'server_port': 8443,
          'username': 'user',
          'password': 'pass',
          'tls': <String, dynamic>{'enabled': true, 'server_name': host},
        },
        <String, dynamic>{
          'type': 'hysteria',
          'tag': 'Hy1',
          'server': host,
          'server_port': 443,
          'auth_str': 'hy1-auth',
          'obfs': 'hy1-obfs',
          'up_mbps': 50,
          'down_mbps': 100,
          'tls': <String, dynamic>{'enabled': true, 'server_name': host},
        },
        <String, dynamic>{'type': 'direct', 'tag': 'direct'},
      ],
      'endpoints': <Object>[
        <String, dynamic>{
          'type': 'wireguard',
          'tag': 'WG',
          'address': <String>['10.66.0.2/32', 'fd00::2/128'],
          'private_key': wgPrivate,
          'mtu': 1280,
          'peers': <Object>[
            <String, dynamic>{
              'address': host,
              'port': 51820,
              'public_key': wgPublic,
              'pre_shared_key': 'psk-test',
              'allowed_ips': <String>['0.0.0.0/0', '::/0'],
              'persistent_keepalive_interval': 25,
            },
          ],
        },
        <String, dynamic>{
          'type': 'awg',
          'tag': 'AWG',
          'address': <String>['10.67.0.2/32'],
          'private_key': wgPrivate,
          'peers': <Object>[
            <String, dynamic>{
              'address': host,
              'port': 51821,
              'public_key': wgPublic,
              'allowed_ips': <String>['0.0.0.0/0'],
            },
          ],
          'awg': <String, dynamic>{
            'jc': 4,
            'jmin': 10,
            'jmax': 20,
            'h1': '123',
          },
        },
      ],
    });

    test('every sing-box outbound and endpoint becomes usable', () {
      final ParseReport report = SubscriptionParser.parseAuto(
        singbox,
        'user-singbox',
      );
      expect(report.nodes, hasLength(14), reason: '${report.problems}');
      for (final VpnNode node in report.nodes) {
        expect(VpnController.usable(node), isTrue, reason: node.name);
        expect(VpnController.linkFor(node), isNotEmpty, reason: node.name);
      }
      final VpnNode reality = onlyNode(report, NodeProtocol.vless);
      final Uri realityUri = Uri.parse(VpnController.linkFor(reality));
      expect(realityUri.queryParameters['security'], 'reality');
      expect(realityUri.queryParameters['pbk'], 'reality-public-key');
      expect(realityUri.queryParameters['sid'], '0123');
      expect(realityUri.queryParameters['fp'], 'chrome');
      final VpnNode wg = onlyNode(report, NodeProtocol.wireguard);
      expect(wg.host, host);
      expect(wg.port, 51820);
      expect(wg.params['publicKey'], wgPublic);
      onlyNode(report, NodeProtocol.amnezia);
      final VpnNode hy2 = report.nodes
          .where((VpnNode n) => n.name == 'Hy2')
          .single;
      expect(
        Uri.parse(VpnController.linkFor(hy2)).queryParameters['obfs'],
        'salamander',
      );
    });

    test('base64-wrapped sing-box JSON parses too', () {
      final ParseReport report = SubscriptionParser.parseAuto(
        base64Encode(utf8.encode(singbox)),
        'user-singbox',
      );
      expect(report.nodes, hasLength(14));
    });
  });

  group('Xray JSON (xray/)', () {
    test('outbounds with streamSettings become usable nodes', () {
      final String body = jsonEncode(<String, dynamic>{
        'outbounds': <Object>[
          <String, dynamic>{
            'tag': 'Reality',
            'protocol': 'vless',
            'settings': <String, dynamic>{
              'vnext': <Object>[
                <String, dynamic>{
                  'address': host,
                  'port': 443,
                  'users': <Object>[
                    <String, dynamic>{
                      'id': uuid,
                      'flow': 'xtls-rprx-vision',
                      'encryption': 'none',
                    },
                  ],
                },
              ],
            },
            'streamSettings': <String, dynamic>{
              'network': 'tcp',
              'security': 'reality',
              'realitySettings': <String, dynamic>{
                'serverName': 'www.example.com',
                'publicKey': 'reality-public-key',
                'shortId': '0123',
                'fingerprint': 'chrome',
              },
            },
          },
          <String, dynamic>{
            'tag': 'XHTTP',
            'protocol': 'vless',
            'settings': <String, dynamic>{
              'vnext': <Object>[
                <String, dynamic>{
                  'address': host,
                  'port': 443,
                  'users': <Object>[
                    <String, dynamic>{'id': uuid, 'encryption': 'none'},
                  ],
                },
              ],
            },
            'streamSettings': <String, dynamic>{
              'network': 'xhttp',
              'security': 'tls',
              'tlsSettings': <String, dynamic>{
                'serverName': host,
                'alpn': <String>['h2'],
                'fingerprint': 'chrome',
              },
              'xhttpSettings': <String, dynamic>{
                'path': '/xhttp',
                'host': host,
                'mode': 'packet-up',
              },
            },
          },
          <String, dynamic>{
            'tag': 'TrojanWS',
            'protocol': 'trojan',
            'settings': <String, dynamic>{
              'servers': <Object>[
                <String, dynamic>{
                  'address': host,
                  'port': 8443,
                  'password': uuid,
                },
              ],
            },
            'streamSettings': <String, dynamic>{
              'network': 'ws',
              'security': 'tls',
              'tlsSettings': <String, dynamic>{'serverName': host},
              'wsSettings': <String, dynamic>{
                'path': '/trojan-ws',
                'headers': <String, String>{'Host': host},
              },
            },
          },
          <String, dynamic>{
            'tag': 'SS',
            'protocol': 'shadowsocks',
            'settings': <String, dynamic>{
              'servers': <Object>[
                <String, dynamic>{
                  'address': host,
                  'port': 20443,
                  'method': '2022-blake3-aes-256-gcm',
                  'password': 'ss-password',
                },
              ],
            },
          },
          <String, dynamic>{
            'tag': 'WG',
            'protocol': 'wireguard',
            'settings': <String, dynamic>{
              'secretKey': wgPrivate,
              'address': <String>['10.66.0.2/32'],
              'mtu': 1280,
              'peers': <Object>[
                <String, dynamic>{
                  'publicKey': wgPublic,
                  'preSharedKey': 'psk-test',
                  'endpoint': '$host:51820',
                  'allowedIPs': <String>['0.0.0.0/0'],
                  'keepAlive': 25,
                },
              ],
            },
          },
          <String, dynamic>{'tag': 'direct', 'protocol': 'freedom'},
          <String, dynamic>{'tag': 'block', 'protocol': 'blackhole'},
        ],
      });
      final ParseReport report = SubscriptionParser.parseAuto(
        body,
        'user-xray',
      );
      expect(report.nodes, hasLength(5), reason: '${report.problems}');
      for (final VpnNode node in report.nodes) {
        expect(VpnController.usable(node), isTrue, reason: node.name);
        expect(VpnController.linkFor(node), isNotEmpty, reason: node.name);
      }
      final List<VpnNode> vless = report.nodes
          .where((VpnNode n) => n.protocol == NodeProtocol.vless)
          .toList();
      expect(vless, hasLength(2));
      expect(
        vless.any(
          (VpnNode n) =>
              Uri.parse(VpnController.linkFor(n)).queryParameters['type'] ==
              'xhttp',
        ),
        isTrue,
      );
      onlyNode(report, NodeProtocol.wireguard);
    });
  });

  group('WireGuard conf', () {
    test('multiple confs in one body and zip payloads parse', () {
      String conf(int port, String ip) =>
          '''
[Interface]
PrivateKey = $wgPrivate
Address = $ip/32
DNS = 1.1.1.1
MTU = 1280
[Peer]
PublicKey = $wgPublic
PresharedKey = psk-test
Endpoint = $host:$port
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
''';
      final ParseReport report = SubscriptionParser.parseAuto(
        '${conf(51820, '10.66.0.2')}\n${conf(51821, '10.66.0.3')}',
        'user-wireguard',
      );
      expect(report.nodes, hasLength(2));
      expect(report.nodes.map((VpnNode n) => n.port).toSet(), <int>{
        51820,
        51821,
      });

      final List<int> zip = _zipStore(<String, String>{
        'wg1.conf': conf(51820, '10.66.0.2'),
        'wg2.conf': conf(51821, '10.66.0.3'),
      });
      final String? text = SubscriptionParser.decodeZipText(zip);
      expect(text, isNotNull);
      final ParseReport fromZip = SubscriptionParser.parseAuto(
        text!,
        'user-wireguard',
      );
      expect(fromZip.nodes, hasLength(2));
    });
  });

  group('cross-format deduplication and selection', () {
    test('same entry in share, clash and sing-box collapses to one', () {
      final String share =
          'vless://$uuid@$host:443?security=tls&sni=$host&type=ws&path=%2Fws&host=$host#WS';
      const String clash =
          '''
proxies:
  - name: WS
    type: vless
    server: $host
    port: 443
    uuid: $uuid
    tls: true
    servername: $host
    network: ws
    ws-opts:
      path: /ws
      headers:
        Host: $host
''';
      final String singbox = jsonEncode(<String, dynamic>{
        'outbounds': <Object>[
          <String, dynamic>{
            'type': 'vless',
            'tag': 'WS',
            'server': host,
            'server_port': 443,
            'uuid': uuid,
            'tls': <String, dynamic>{'enabled': true, 'server_name': host},
            'transport': <String, dynamic>{
              'type': 'ws',
              'path': '/ws',
              'headers': <String, String>{'Host': host},
            },
          },
        ],
      });
      final List<VpnNode> combined = <VpnNode>[
        ...SubscriptionParser.parseAuto(share, 'user-sub').nodes,
        ...SubscriptionParser.parseAuto(clash, 'user-clashmeta').nodes,
        ...SubscriptionParser.parseAuto(singbox, 'user-singbox').nodes,
      ];
      expect(combined, hasLength(3));
      final List<VpnNode> unique = SubscriptionController.deduplicateNodes(
        combined,
      );
      expect(unique, hasLength(1));
      expect(unique.single.raw, startsWith('vless://$uuid@$host:443'));
    });

    test('distinct protocol+port+transport entries on one host stay distinct', () {
      final String body = <String>[
        'vless://$uuid@$host:443?security=reality&pbk=abc&sid=01&sni=www.example.com&type=tcp#Reality',
        'vless://$uuid@$host:443?security=tls&sni=$host&type=xhttp&path=%2Fx&host=$host#XHTTP',
        'vless://$uuid@$host:443?security=tls&sni=$host&type=ws&path=%2Fws&host=$host#WS',
        'trojan://$uuid@$host:443?security=tls&sni=$host&type=tcp#Trojan',
        'hysteria2://$uuid@$host:443?sni=$host#Hy2',
        'naive+https://$uuid:pass@$host:443?sni=$host#NaiveHttps',
        'naive+quic://$uuid:pass@$host:443?sni=$host#NaiveQuic',
      ].join('\n');
      final List<VpnNode> nodes = SubscriptionParser.parseAuto(
        body,
        'user-sub',
      ).nodes;
      expect(nodes, hasLength(7));
      expect(SubscriptionController.deduplicateNodes(nodes), hasLength(7));

      final NodeBalancer balancer = NodeBalancer();
      final Set<String> rotated = <String>{};
      for (int i = 0; i < nodes.length; i++) {
        rotated.add(
          balancer
              .pick(
                nodes: nodes,
                mode: SelectionMode.roundRobin,
                deviceSeed: 'device',
              )
              .node!
              .id,
        );
      }
      expect(rotated, hasLength(nodes.length));
      final Set<String> hashed = <String>{};
      for (int i = 0; i < 400; i++) {
        hashed.add(
          NodeBalancer()
              .pick(
                nodes: nodes,
                mode: SelectionMode.consistentHash,
                deviceSeed: 'device-$i',
              )
              .node!
              .id,
        );
      }
      expect(hashed, hasLength(nodes.length));
    });

    test('auto/rotating/hash selection includes WireGuard entries', () {
      final String body = <String>[
        'vless://$uuid@$host:443?security=tls&sni=$host&type=ws&path=%2Fws&host=$host#WS',
        'trojan://$uuid@$host:8443?security=tls&sni=$host#Trojan',
      ].join('\n');
      final List<VpnNode> pool = SubscriptionParser.parseAuto(
        body,
        'user-sub',
      ).nodes;
      final VpnNode wg = SubscriptionParser.parseAuto(
        '[Interface]\nPrivateKey = $wgPrivate\nAddress = 10.66.0.2/32\n'
            '[Peer]\nPublicKey = $wgPublic\nEndpoint = $host:51820\n'
            'AllowedIPs = 0.0.0.0/0\n',
        'user-wireguard',
      ).nodes.single;
      final List<VpnNode> all = <VpnNode>[...pool, wg];

      final NodeBalancer balancer = NodeBalancer();
      final Set<String> firsts = <String>{};
      for (int i = 0; i < all.length; i++) {
        final List<VpnNode> stages = VpnController.buildAutoCandidates(
          personalNodes: all,
          emergencyNodes: const <VpnNode>[],
          balancer: balancer,
          mode: SelectionMode.roundRobin,
          deviceSeed: 'device',
          preferredNodeId: '',
          stickyMinutes: 15,
          allowFailover: true,
          emergencyOnly: false,
          accepts: (VpnNode n) => VpnController.usable(n),
        );
        expect(stages.map((VpnNode n) => n.id).toSet(), hasLength(all.length));
        firsts.add(stages.first.id);
      }
      expect(firsts, contains(wg.id));

      bool hashPickedWg = false;
      for (int i = 0; i < 200 && !hashPickedWg; i++) {
        final List<VpnNode> stages = VpnController.buildAutoCandidates(
          personalNodes: all,
          emergencyNodes: const <VpnNode>[],
          balancer: NodeBalancer(),
          mode: SelectionMode.consistentHash,
          deviceSeed: 'device-$i',
          preferredNodeId: '',
          stickyMinutes: 15,
          allowFailover: true,
          emergencyOnly: false,
          accepts: (VpnNode n) => VpnController.usable(n),
        );
        hashPickedWg = stages.first.id == wg.id;
      }
      expect(hashPickedWg, isTrue);

      final List<VpnNode> measured = <VpnNode>[
        for (final VpnNode n in all)
          n.copyWith(
            pingMs: n.id == wg.id ? 30 : 200,
            stability: 0.9,
            checkedAt: DateTime.now(),
          ),
      ];
      final List<VpnNode> autoStages = VpnController.buildAutoCandidates(
        personalNodes: measured,
        emergencyNodes: const <VpnNode>[],
        balancer: NodeBalancer(),
        mode: SelectionMode.auto,
        deviceSeed: 'device',
        preferredNodeId: '',
        stickyMinutes: 15,
        allowFailover: true,
        emergencyOnly: false,
        accepts: (VpnNode n) => VpnController.usable(n),
      );
      expect(autoStages.first.id, wg.id);
      expect(
        autoStages.map((VpnNode n) => n.id).toSet(),
        hasLength(all.length),
      );
    });
  });
}

List<int> _zipStore(Map<String, String> files) {
  final List<int> out = <int>[];
  final List<int> central = <int>[];
  void u16(List<int> b, int v) {
    b.add(v & 0xFF);
    b.add((v >> 8) & 0xFF);
  }

  void u32(List<int> b, int v) {
    b.add(v & 0xFF);
    b.add((v >> 8) & 0xFF);
    b.add((v >> 16) & 0xFF);
    b.add((v >> 24) & 0xFF);
  }

  for (final MapEntry<String, String> entry in files.entries) {
    final List<int> name = utf8.encode(entry.key);
    final List<int> data = utf8.encode(entry.value);
    final List<int> compressed = ZLibEncoder(raw: true).convert(data);
    final int offset = out.length;
    u32(out, 0x04034b50);
    u16(out, 20);
    u16(out, 0);
    u16(out, 8); // deflate
    u16(out, 0);
    u16(out, 0);
    u32(out, 0); // crc (reader must not depend on it)
    u32(out, compressed.length);
    u32(out, data.length);
    u16(out, name.length);
    u16(out, 0);
    out.addAll(name);
    out.addAll(compressed);

    u32(central, 0x02014b50);
    u16(central, 20);
    u16(central, 20);
    u16(central, 0);
    u16(central, 8);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, compressed.length);
    u32(central, data.length);
    u16(central, name.length);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, offset);
    central.addAll(name);
  }
  final int centralOffset = out.length;
  out.addAll(central);
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, files.length);
  u16(out, files.length);
  u32(out, central.length);
  u32(out, centralOffset);
  u16(out, 0);
  return out;
}
