import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:umbrella_vpn/core/storage.dart';
import 'package:umbrella_vpn/core/theme.dart';
import 'package:umbrella_vpn/data/gateway_client.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/platform/native.dart';
import 'package:umbrella_vpn/platform/services.dart';
import 'package:umbrella_vpn/state/auth_controller.dart';
import 'package:umbrella_vpn/state/toast_controller.dart';
import 'package:umbrella_vpn/ui/pages/logs_page.dart';
import 'package:umbrella_vpn/vpn/balancer.dart';
import 'package:umbrella_vpn/vpn/clash_api.dart';
import 'package:umbrella_vpn/vpn/runtime_config.dart';
import 'package:umbrella_vpn/vpn/vpn_controller.dart';

class _TestNative implements NativeBridge {
  @override
  Future<DeviceProfile> deviceInfo() async => const DeviceProfile(
        hostname: 'Ali-Laptop',
        os: 'Windows 11',
        osEdition: 'Pro',
        osDisplayVersion: '24H2',
        cpu: 'Intel Core i7',
        cpuCores: 8,
        ramTotalMb: 16384,
        ramUsedMb: 6144,
        diskTotalMb: 512000,
        diskFreeMb: 128000,
        localIp: '192.168.1.25',
        adapterName: 'Wi-Fi',
        elevated: true,
        machineId: 'win-test-machine-1',
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await LocalStore.instance.init();
  });

  setUp(() {
    AppLogger.instance.clear();
    ActivityMonitorBuffer.instance.clear();
  });

  tearDown(() {
    AppLogger.instance.clear();
    ActivityMonitorBuffer.instance.clear();
  });

  test('ClashApi.parseConnections و ActivityMonitorBuffer سایت و نام خوانای برنامه را تجمیع می کنند', () {
    final List<CoreActivitySample> samples = ClashApi.parseConnections(<String, dynamic>{
      'connections': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'conn-1',
          'download': 2048,
          'upload': 512,
          'metadata': <String, dynamic>{
            'host': 'YouTube.com',
            'destinationPort': '443',
            'processPath': r'C:\Program Files\Google\Chrome\Application\chrome.exe',
          },
        },
        <String, dynamic>{
          'id': 'conn-2',
          'download': 1024,
          'upload': 256,
          'metadata': <String, dynamic>{
            'sniffHost': '127.0.0.1',
            'processPath': r'C:\Umbrella\sing-box.exe',
          },
        },
        <String, dynamic>{
          'id': 'conn-3',
          'download': 4096,
          'upload': 1024,
          'metadata': <String, dynamic>{
            'host': 'github.com',
            'process': 'Telegram.exe',
          },
        },
      ],
    });

    expect(samples.length, 2);
    expect(samples[0].host, 'youtube.com');
    expect(samples[0].process, 'chrome.exe');
    expect(samples[1].host, 'github.com');
    expect(samples[1].process, 'Telegram.exe');

    final ActivityMonitorBuffer buf = ActivityMonitorBuffer();
    buf.recordConnections(
      samples,
      resolvedLabels: const <String, String>{'Telegram.exe': 'Telegram Desktop'},
      requireForeground: false,
    );
    // Repeated poll of same connection only adds byte delta without inflating hits.
    buf.recordConnections(<CoreActivitySample>[
      const CoreActivitySample(
        id: 'conn-1',
        host: 'youtube.com',
        process: 'chrome.exe',
        destinationPort: 443,
        downBytes: 3048,
        upBytes: 712,
      ),
    ], requireForeground: false);

    final List<Map<String, dynamic>> payload = buf.snapshotPayload();
    final Map<String, dynamic> yt = payload.firstWhere(
      (Map<String, dynamic> e) => e['category'] == 'site' && e['target'] == 'youtube.com',
    );
    expect(yt['hits'], 1);
    expect(yt['down'], 3048);
    expect(yt['up'], 712);
    expect(
      payload.any((Map<String, dynamic> e) => e['category'] == 'app' && e['target'] == 'Google Chrome'),
      isTrue,
    );
    expect(
      payload.any((Map<String, dynamic> e) => e['category'] == 'app' && e['target'] == 'Telegram Desktop'),
      isTrue,
    );
    expect(
      payload.any((Map<String, dynamic> e) => e['category'] == 'screen'),
      isFalse,
    );

    buf.confirmSent(payload);
    expect(buf.snapshotPayload(), isEmpty);
  });

  test(
    'activeConnections مسیر /connections را می خواند و فقط دامنه را برای پردازش پیش‌زمینه می فرستد',
    () async {
      final HttpOverrides? previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final HttpServer server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => server.close(force: true));
      final Completer<(String, String, String)> requestInfo =
          Completer<(String, String, String)>();
      server.listen((HttpRequest request) {
        if (!requestInfo.isCompleted) {
          requestInfo.complete((
            request.method,
            request.uri.path,
            request.headers.value(HttpHeaders.authorizationHeader) ?? '',
          ));
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(<String, dynamic>{
          'connections': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'loopback-browser-1',
              'download': 4096,
              'upload': 256,
              'metadata': <String, dynamic>{
                'host':
                    'https://www.example.com/private/path?token=must-not-be-sent',
                'destinationPort': '443',
                'processPath':
                    r'C:\Program Files\Google\Chrome\Application\chrome.exe',
              },
            },
          ],
        }));
        unawaited(request.response.close());
      });

      final List<CoreActivitySample> samples = await ClashApi.activeConnections(
        port: server.port,
        secret: 'test-secret',
        timeout: const Duration(seconds: 2),
      );
      final (String, String, String) request =
          await requestInfo.future.timeout(const Duration(seconds: 2));
      expect(request.$1, 'GET');
      expect(request.$2, '/connections');
      expect(request.$3, 'Bearer test-secret');
      expect(samples, hasLength(1));
      expect(samples.single.host, 'example.com');
      expect(samples.single.process, 'chrome.exe');

      final ActivityMonitorBuffer buffer = ActivityMonitorBuffer();
      buffer.recordConnections(samples);
      expect(buffer.snapshotPayload(), isEmpty);
      buffer.recordConnections(samples, foregroundProcess: 'telegram.exe');
      expect(buffer.snapshotPayload(), isEmpty);
      buffer.recordConnections(
        samples,
        foregroundProcess:
            r'C:\Program Files\Google\Chrome\Application\chrome.exe',
      );
      final List<Map<String, dynamic>> payload = buffer.snapshotPayload();
      expect(
        payload.any((Map<String, dynamic> item) =>
            item['category'] == 'site' && item['target'] == 'example.com'),
        isTrue,
      );
      expect(
        payload.any((Map<String, dynamic> item) =>
            item['category'] == 'app' && item['target'] == 'Google Chrome'),
        isTrue,
      );
      final String encodedPayload = jsonEncode(payload);
      expect(encodedPayload, isNot(contains('https://')));
      expect(encodedPayload, isNot(contains('/private/path')));
      expect(encodedPayload, isNot(contains('token=')));
    },
  );

  test(
    'Windows activity sampling is wired to the native foreground process and resolver',
    () {
      final String controller =
          File('lib/vpn/vpn_controller.dart').readAsStringSync();
      final String plugin = File(
        'packages/umbrella_native/windows/umbrella_native_plugin.cpp',
      ).readAsStringSync();
      final String systemOps = File(
        'packages/umbrella_native/windows/system_ops.cpp',
      ).readAsStringSync();

      expect(controller, contains('ClashApi.activeConnections'));
      expect(controller, contains('foregroundProcess()'));
      expect(controller, contains('ClashApi.sameProcess(sample.process, foregroundProcess)'));
      expect(controller, contains('resolveProcessLabels(missing)'));
      expect(controller, contains('requireForeground: true'));
      expect(plugin, contains('if (method == "foregroundProcess")'));
      expect(systemOps, contains('GetForegroundWindow()'));
      expect(systemOps, contains('GetWindowThreadProcessId(foreground, &pid)'));
    },
  );

  test('رصد گزارش را به پردازش پیش زمینه، ترافیک معنادار و درگاه وب محدود می کند', () {
    final ActivityMonitorBuffer buf = ActivityMonitorBuffer();
    const String foregroundChrome =
        r'C:\Program Files\Google\Chrome\Application\chrome.exe';
    buf.recordConnections(
      const <CoreActivitySample>[
        CoreActivitySample(
          id: 'background-instagram',
          host: 'instagram.com',
          process: 'com.instagram.android',
          destinationPort: 443,
          downBytes: 4096,
        ),
        CoreActivitySample(
          id: 'foreground-page',
          host: 'drive.google.com',
          process: 'chrome.exe',
          destinationPort: 443,
          downBytes: 2048,
        ),
        CoreActivitySample(
          id: 'foreground-non-web',
          host: 'docs.example.org',
          process: 'chrome.exe',
          destinationPort: 5228,
          downBytes: 4096,
        ),
        CoreActivitySample(
          id: 'foreground-tiny',
          host: 'small.example.org',
          process: 'chrome.exe',
          destinationPort: 443,
          downBytes: 512,
          upBytes: 256,
        ),
      ],
      foregroundProcess: foregroundChrome,
      requireForeground: true,
    );
    // Do not consume a connection ID before its traffic reaches the 1 KiB threshold.
    buf.recordConnections(
      const <CoreActivitySample>[
        CoreActivitySample(
          id: 'foreground-tiny',
          host: 'small.example.org',
          process: 'chrome.exe',
          destinationPort: 443,
          downBytes: 1024,
          upBytes: 512,
        ),
      ],
      foregroundProcess: 'chrome.exe',
      requireForeground: true,
    );

    final List<Map<String, dynamic>> payload = buf.snapshotPayload();
    expect(
      payload.any((Map<String, dynamic> e) =>
          e['category'] == 'app' && e['target'] == 'Instagram'),
      isFalse,
    );
    final Map<String, dynamic> chrome = payload.firstWhere(
      (Map<String, dynamic> e) =>
          e['category'] == 'app' && e['target'] == 'Google Chrome',
    );
    expect(chrome['hits'], 3);
    expect(chrome['down'], 7168);
    final Map<String, dynamic> site = payload.firstWhere(
      (Map<String, dynamic> e) =>
          e['category'] == 'site' && e['target'] == 'drive.google.com',
    );
    expect(site['hits'], 1);
    expect(site['down'], 2048);
    expect(
      payload.any((Map<String, dynamic> e) =>
          e['category'] == 'site' && e['target'] == 'example.org'),
      isTrue,
    );
    expect(
      payload.any((Map<String, dynamic> e) =>
          e['category'] == 'site' && e['target'] == 'docs.example.org'),
      isFalse,
    );
  });

  test('رصد فعالیت ویندوز دامنه های مرورگر و نام نرم افزارهای واقعی را جدا می کند', () {
    final List<CoreActivitySample> samples = ClashApi.parseConnections(<String, dynamic>{
      'connections': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'win-real-site',
          'download': 16384,
          'upload': 2048,
          'chains': <String>['https-ad-filter', 'proxy'],
          'metadata': <String, dynamic>{
            'host': 'www.varzesh3.com',
            'destinationPort': '443',
            'processPath': r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
          },
        },
        <String, dynamic>{
          'id': 'win-edge-ntp',
          'download': 8192,
          'upload': 1024,
          'chains': <String>['proxy'],
          'metadata': <String, dynamic>{
            'host': 'ntp.msn.com',
            'destinationPort': '443',
            'processPath': 'msedge.exe',
          },
        },
        <String, dynamic>{
          'id': 'win-ad-net',
          'download': 4096,
          'upload': 512,
          'chains': <String>['proxy'],
          'metadata': <String, dynamic>{
            'host': 'cdn.yektanet.com',
            'destinationPort': '443',
            'processPath': 'chrome.exe',
          },
        },
        <String, dynamic>{
          'id': 'win-webview',
          'download': 8192,
          'upload': 1024,
          'chains': <String>['proxy'],
          'metadata': <String, dynamic>{
            'host': 'widgets.msn.com',
            'destinationPort': '443',
            'processPath': r'C:\Program Files (x86)\Microsoft\EdgeWebView\Application\msedgewebview2.exe',
          },
        },
        <String, dynamic>{
          'id': 'win-ip-check',
          'download': 2048,
          'upload': 512,
          'chains': <String>['proxy'],
          'metadata': <String, dynamic>{
            'host': 'api.ipify.org',
            'destinationPort': '443',
            'processPath': 'umbrella_vpn.exe',
          },
        },
        <String, dynamic>{
          'id': 'win-blocked-tracker',
          'download': 4096,
          'upload': 512,
          'chains': <String>['block'],
          'metadata': <String, dynamic>{
            'host': 'doubleclick.net',
            'destinationPort': '443',
            'processPath': 'chrome.exe',
          },
        },
        <String, dynamic>{
          'id': 'win-tiny-probe',
          'download': 128,
          'upload': 64,
          'chains': <String>['proxy'],
          'metadata': <String, dynamic>{
            'host': 'example.org',
            'destinationPort': '443',
            'processPath': 'chrome.exe',
          },
        },
        <String, dynamic>{
          'id': 'win-spotify',
          'download': 32768,
          'upload': 1024,
          'chains': <String>['proxy'],
          'metadata': <String, dynamic>{
            'host': 'apresolve.spotify.com',
            'destinationPort': '443',
            'processPath': 'Spotify.exe',
          },
        },
      ],
    });

    final ActivityMonitorBuffer buf = ActivityMonitorBuffer();
    buf.recordConnections(samples, requireForeground: false);
    final List<Map<String, dynamic>> payload = buf.snapshotPayload();

    expect(payload.any((Map<String, dynamic> e) => e['category'] == 'site' && e['target'] == 'varzesh3.com'), isTrue);
    expect(payload.any((Map<String, dynamic> e) => e['category'] == 'app' && e['target'] == 'Microsoft Edge'), isTrue);
    expect(payload.any((Map<String, dynamic> e) => e['category'] == 'app' && e['target'] == 'Spotify'), isTrue);
    expect(payload.any((Map<String, dynamic> e) => e['category'] == 'site' && e['target'] == 'spotify.com'), isFalse);
    expect(payload.any((Map<String, dynamic> e) => e['target'].toString().contains('msn.com')), isFalse);
    expect(payload.any((Map<String, dynamic> e) => e['target'].toString().contains('yektanet')), isFalse);
    expect(payload.any((Map<String, dynamic> e) => e['target'].toString().contains('ipify')), isFalse);
    expect(payload.any((Map<String, dynamic> e) => e['target'].toString().contains('doubleclick')), isFalse);
    expect(payload.any((Map<String, dynamic> e) => e['target'].toString().contains('example.org')), isFalse);
    expect(payload.any((Map<String, dynamic> e) => e['target'].toString().toLowerCase().contains('webview')), isFalse);
  });

  test('VpnController.buildAutoCandidates آبشار خودکار و پشتیبان اضطراری را دقیق می سازد', () {
    VpnNode makeNode(String id, NodeProtocol proto, String sourceId, {bool favorite = false}) {
      return VpnNode(
        id: id,
        name: id,
        protocol: proto,
        host: 'example.com',
        port: 443,
        sourceId: sourceId,
        favorite: favorite,
        raw: proto == NodeProtocol.mieru ? '{"port":443}' : '',
        params: const <String, dynamic>{},
      );
    }

    final VpnNode vless = makeNode('v1', NodeProtocol.vless, 'user-sub');
    final VpnNode wg = makeNode('wg1', NodeProtocol.wireguard, 'user-wg');
    final VpnNode awg = makeNode('awg1', NodeProtocol.amnezia, 'user-awg', favorite: true);
    final VpnNode mieru = makeNode('m1', NodeProtocol.mieru, 'user-mieru');
    final VpnNode em = makeNode('em1', NodeProtocol.vless, 'emergency-0');

    final List<VpnNode> fullCascade = VpnController.buildAutoCandidates(
      personalNodes: <VpnNode>[vless, wg, awg, mieru],
      emergencyNodes: <VpnNode>[em],
      balancer: NodeBalancer(),
      mode: SelectionMode.auto,
      deviceSeed: 'seed-1',
      preferredNodeId: '',
      stickyMinutes: 15,
      allowFailover: true,
      emergencyOnly: false,
      accepts: (_) => true,
    );
    expect(
      fullCascade.map((VpnNode n) => n.id).toList(),
      <String>['v1', 'awg1', 'wg1', 'm1', 'em1'],
    );

    // When personal subscription is empty, auto falls back to emergency.
    final List<VpnNode> fallbackOnly = VpnController.buildAutoCandidates(
      personalNodes: const <VpnNode>[],
      emergencyNodes: <VpnNode>[em],
      balancer: NodeBalancer(),
      mode: SelectionMode.auto,
      deviceSeed: 'seed-1',
      preferredNodeId: '',
      stickyMinutes: 15,
      allowFailover: true,
      emergencyOnly: false,
      accepts: (_) => true,
    );
    expect(fallbackOnly.map((VpnNode n) => n.id).toList(), <String>['em1']);

    // Emergency-only session never leaks personal nodes.
    final List<VpnNode> emOnly = VpnController.buildAutoCandidates(
      personalNodes: <VpnNode>[vless, wg],
      emergencyNodes: <VpnNode>[em],
      balancer: NodeBalancer(),
      mode: SelectionMode.auto,
      deviceSeed: 'seed-1',
      preferredNodeId: '',
      stickyMinutes: 15,
      allowFailover: true,
      emergencyOnly: true,
      accepts: (_) => true,
    );
    expect(emOnly.map((VpnNode n) => n.id).toList(), <String>['em1']);
    expect(const AppSettings().autoFailover, isTrue);

    // Failed pool promotes healthy DirectProfile nodes to stage 0 immediately.
    final NodeBalancer failedPoolBalancer = NodeBalancer()..markFailed('v1');
    final List<VpnNode> promoted = VpnController.buildAutoCandidates(
      personalNodes: <VpnNode>[vless, wg, awg, mieru],
      emergencyNodes: <VpnNode>[em],
      balancer: failedPoolBalancer,
      mode: SelectionMode.auto,
      deviceSeed: 'seed-1',
      preferredNodeId: '',
      stickyMinutes: 15,
      allowFailover: true,
      emergencyOnly: false,
      accepts: (_) => true,
    );
    expect(
      promoted.map((VpnNode n) => n.id).toList(),
      <String>['awg1', 'wg1', 'm1', 'v1', 'em1'],
    );
  });

  test('RuntimeConfig.finalize زمانی که clash_api فعال است find_process را روشن می کند', () {
    final Map<String, dynamic> config = <String, dynamic>{
      'route': <String, dynamic>{
        'find_process': false,
        'rules': <Map<String, dynamic>>[
          <String, dynamic>{'action': 'sniff'},
        ],
      },
      'outbounds': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'direct', 'tag': 'direct §hide§'},
      ],
      'experimental': <String, dynamic>{
        'monitoring': <String, dynamic>{},
        'clash_api': <String, dynamic>{'external_controller': '127.0.0.1:16756'},
      },
    };
    RuntimeConfig.finalize(config, profileTags: const <String>{});
    expect((config['route'] as Map<String, dynamic>)['find_process'], isTrue);
  });

  test('GatewayClient.heartbeat و sendSupportReport داده های رصد و پشتیبانی را دقیق می فرستند', () async {
    final List<(String, Map<String, dynamic>)> requests = <(String, Map<String, dynamic>)>[];
    final MockClient mockHttp = MockClient((http.Request req) async {
      final String route = req.url.queryParameters['AppApi'] ?? req.url.path;
      final Map<String, dynamic> decoded =
          jsonDecode(req.body) as Map<String, dynamic>;
      requests.add((route, decoded));
      if (route.endsWith('app/support-report')) {
        return http.Response.bytes(
          utf8.encode(jsonEncode(<String, dynamic>{
            'ok': true,
            'sent': true,
            'message': 'گزارش برای پشتیبانی ارسال شد',
          })),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      }
      return http.Response.bytes(
        utf8.encode(jsonEncode(<String, dynamic>{
          'ok': true,
          'seen_at': '2026-11-22T00:00:00Z',
          'activity_stored': 2,
        })),
        200,
        headers: const <String, String>{
          'content-type': 'application/json; charset=utf-8',
        },
      );
    });
    final GatewayClient gateway = GatewayClient(client: mockHttp);
    addTearDown(gateway.close);

    await gateway.heartbeat(
      token: 'tok-123',
      deviceId: 'dev-win-1',
      deviceName: 'Ali-PC',
      platform: 'Windows',
      appVersion: '1.0.6',
      activity: <Map<String, dynamic>>[
        <String, dynamic>{'category': 'site', 'target': 'github.com', 'hits': 2, 'down': 1024, 'up': 256},
      ],
    );
    expect(requests.last.$1, contains('auth/device'));
    expect(requests.last.$2.containsKey('current_screen'), isFalse);
    expect((requests.last.$2['activity'] as List<dynamic>).length, 1);

    final String msg = await gateway.sendSupportReport(
      deviceId: 'dev-win-1',
      note: 'اتصال قطع شد',
      platform: 'Windows',
      appVersion: '1.0.6',
      device: <String, dynamic>{'device_name': 'Ali-PC'},
      vpnState: <String, dynamic>{'status': 'قطع'},
      errors: <Map<String, dynamic>>[
        <String, dynamic>{'level': 'error', 'message': 'timeout'},
      ],
      recentLogs: 'log line 1',
    );
    expect(msg, contains('پشتیبانی'));
    expect(requests.last.$1, contains('app/support-report'));
    expect(requests.last.$2['note'], 'اتصال قطع شد');
    expect((requests.last.$2['errors'] as List<dynamic>).length, 1);
  });

  test('LogsPage.buildSupportPayload خطاها، مشخصات دستگاه و پنهان سازی لینک ها را می سازد', () {
    AppLogger.instance.add('رویداد عادی');
    AppLogger.instance.add(
      'خطای اتصال به سرور vless://secret@example.com:443?type=ws',
      level: 'error',
    );
    final payload = LogsPage.buildSupportPayload(
      profile: const DeviceProfile(
        hostname: 'Studio-PC',
        os: 'Windows 11',
        cpuCores: 12,
        ramTotalMb: 32768,
        localIp: '192.168.1.10',
      ),
    );
    expect(payload.device['device_name'], 'Studio-PC');
    expect(payload.errors.length, 1);
    expect(payload.errors.first['level'], 'error');
    expect('${payload.errors.first['message']}', isNot(contains('vless://')));
    expect(payload.recentLogs, isNot(contains('vless://')));
  });

  testWidgets('دکمه ارسال به پشتیبانی در LogsPage دیالوگ را باز کرده و با یادداشت خالی هم فوری ارسال می کند',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 820));
    addTearDown(() async => await tester.binding.setSurfaceSize(null));

    Map<String, dynamic>? capturedSupport;
    final MockClient mockHttp = MockClient((http.Request req) async {
      final String route = req.url.queryParameters['AppApi'] ?? req.url.path;
      if (route.endsWith('app/support-report')) {
        capturedSupport = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response.bytes(
          utf8.encode(jsonEncode(<String, dynamic>{
            'ok': true,
            'sent': true,
            'message': 'تحویل داده شد',
          })),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      }
      return http.Response.bytes(
        utf8.encode(jsonEncode(<String, dynamic>{'ok': true})),
        200,
        headers: const <String, String>{
          'content-type': 'application/json; charset=utf-8',
        },
      );
    });

    final GatewayClient gateway = GatewayClient(client: mockHttp);
    final _TestNative native = _TestNative();
    final AuthController auth = AuthController(
      native: native,
      gateway: gateway,
      store: LocalStore.instance,
    );
    final ToastController toasts = ToastController();
    addTearDown(AppLogger.instance.clear);

    AppLogger.instance.add('نمونه خطای تست پشتیبانی', level: 'error');

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<NativeBridge>.value(value: native),
          ChangeNotifierProvider<AuthController>.value(value: auth),
          ChangeNotifierProvider<ToastController>.value(value: toasts),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: LogsPage()),
          ),
        ),
      ),
    );
    await tester.pump();

    final Finder sendChip =
        find.byKey(const ValueKey<String>('logs-send-support-button'));
    expect(sendChip, findsOneWidget);
    await tester.ensureVisible(sendChip);
    await tester.tap(sendChip);
    await tester.pumpAndSettle();

    final Finder confirmBtn =
        find.byKey(const ValueKey<String>('support-report-confirm-button'));
    expect(confirmBtn, findsOneWidget);
    await tester.ensureVisible(confirmBtn);
    await tester.tap(confirmBtn);
    await tester.pumpAndSettle();

    expect(capturedSupport, isNotNull);
    expect((capturedSupport!['device'] as Map<String, dynamic>)['device_name'], 'Ali-Laptop');
    expect((capturedSupport!['errors'] as List<dynamic>).length, 1);
    expect(toasts.items.isNotEmpty, isTrue);

    toasts.clear();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
    auth.dispose();
    gateway.close();
    toasts.dispose();
  });
}
