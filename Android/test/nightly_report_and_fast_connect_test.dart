import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:umbrella_vpn/state/power_controller.dart';
import 'package:umbrella_vpn/state/security_controller.dart';
import 'package:umbrella_vpn/state/settings_controller.dart';
import 'package:umbrella_vpn/state/subscription_controller.dart';
import 'package:umbrella_vpn/state/toast_controller.dart';
import 'package:umbrella_vpn/ui/pages/account_page.dart';
import 'package:umbrella_vpn/ui/pages/settings_page.dart';
import 'package:umbrella_vpn/ui/widgets/common.dart';
import 'package:umbrella_vpn/vpn/https_ad_filter_proxy.dart';
import 'package:umbrella_vpn/vpn/vpn_controller.dart';

class _FakeNative implements NativeBridge {
  @override
  bool get available => true;

  @override
  Future<bool> isElevated() async => false;

  @override
  Future<DeviceProfile> deviceInfo() async => const DeviceProfile(
        hostname: 'TEST-ANDROID',
        os: 'Android 15',
        arch: 'arm64-v8a',
      );

  @override
  Future<SecurityScanResult> scanDeviceSecurity() async =>
      const SecurityScanResult(clean: true);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestSound implements SoundService {
  @override
  bool enabled = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestWindow implements WindowService {
  @override
  bool closeToTray = true;

  @override
  bool notificationsEnabled = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestVpn extends ChangeNotifier implements VpnController {
  @override
  FilterSettings get contentFilter => FilterSettings.empty;

  @override
  List<VpnNode> get nodes => const <VpnNode>[];

  @override
  VpnStatus get status => VpnStatus.disconnected;

  @override
  bool get httpsCaTrusted => false;

  @override
  bool get httpsCaStatusChecked => true;

  @override
  String get httpsCaCertPath => '';

  @override
  HttpsFilterStats get httpsFilterStats => const HttpsFilterStats();

  @override
  bool get isHttpsFilterProxyActive => false;

  @override
  Future<bool> refreshHttpsCaStatus({bool notify = true}) async => false;

  @override
  void setEmergencyNodes(List<VpnNode> items, {required bool enabled}) {}

  @override
  Future<void> applyNodes(
    List<VpnNode> list, {
    bool measure = true,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

http.Response _jsonResponse(Map<String, dynamic> body, {int status = 200}) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: const <String, String>{
      'content-type': 'application/json; charset=utf-8',
    },
  );
}

Future<AuthController> _createRestoredAuth({
  required Account initialAccount,
  required MockClient client,
  String token = 'tok-nightly-android',
}) async {
  final LocalStore store = LocalStore.instance;
  await store.init();
  await store.write(StoreKeys.deviceId, 'android-nightly-dev');
  await store.writeJson(
    StoreKeys.session,
    SessionData(
      token: token,
      uuid: initialAccount.uuid,
      deviceId: 'android-nightly-dev',
      account: initialAccount,
      filter: FilterSettings.empty,
    ).toJson(),
  );

  final AuthController auth = AuthController(
    native: _FakeNative(),
    store: store,
    gateway: GatewayClient(
      baseUrl: 'https://gateway.example.test',
      enableNativeTransport: false,
      client: client,
    ),
  );
  await auth.restore();
  await Future<void>.delayed(const Duration(milliseconds: 10));
  return auth;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String uuid = '11111111-2222-3333-4444-555555555555';
  const MethodChannel nativeChannel = MethodChannel('ir.umbrella.app/native');

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      StoreKeys.deviceId: 'android-nightly-dev',
    });
    await LocalStore.instance.init();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, null);
    await LocalStore.instance.remove(StoreKeys.session);
  });

  group('گزارش شبانه و همگام سازی با ربات تلگرام (اندروید)', () {
    test('Account نگاشت nightly_report_enabled را با پیش فرض روشن و round-trip انجام می دهد', () {
      final Account defaulted = Account.fromJson(<String, dynamic>{'uuid': uuid});
      expect(defaulted.nightlyReportEnabled, isTrue);

      final Account disabled = Account.fromJson(<String, dynamic>{
        'uuid': uuid,
        'nightly_report_enabled': false,
      });
      expect(disabled.nightlyReportEnabled, isFalse);

      final Account copied = disabled.copyWith(nightlyReportEnabled: true);
      expect(copied.nightlyReportEnabled, isTrue);

      final Map<String, dynamic> encoded = disabled.toJson();
      expect(encoded['nightly_report_enabled'], isFalse);
      expect(Account.fromJson(encoded).nightlyReportEnabled, isFalse);
    });

    test('GatewayClient و AuthController گزارش شبانه را دوطرفه با ربات همگام و ذخیره می کنند', () async {
      bool serverNightly = true;
      final List<Map<String, dynamic>> posted = <Map<String, dynamic>>[];

      final MockClient client = MockClient((http.Request request) async {
        final String path = request.url.path;
        if (path.endsWith('/account/nightly-report')) {
          final Map<String, dynamic> body =
              jsonDecode(request.body) as Map<String, dynamic>;
          posted.add(body);
          serverNightly = body['enabled'] == true;
          return _jsonResponse(<String, dynamic>{
            'nightly_report_enabled': serverNightly,
          });
        }
        if (path.endsWith('/account/refresh')) {
          return _jsonResponse(<String, dynamic>{
            'account': <String, dynamic>{
              'uuid': uuid,
              'name': 'کاربر',
              'phone': '09123456789',
              'is_active': true,
              'enable': true,
              'nightly_report_enabled': serverNightly,
            },
            'filter': const <String, dynamic>{},
            'offers': const <String, dynamic>{},
          });
        }
        if (path.endsWith('/app/heartbeat')) {
          return _jsonResponse(<String, dynamic>{
            'ok': true,
            'account': <String, dynamic>{
              'uuid': uuid,
              'name': 'کاربر',
              'phone': '09123456789',
              'is_active': true,
              'enable': true,
              'nightly_report_enabled': serverNightly,
            },
            'bot_linked': true,
          });
        }
        return _jsonResponse(<String, dynamic>{'ok': true});
      });

      final AuthController auth = await _createRestoredAuth(
        initialAccount: const Account(
          uuid: uuid,
          name: 'کاربر',
          phone: '09123456789',
          isActive: true,
        ),
        client: client,
      );

      expect(auth.nightlyReportEnabled, isTrue);
      final bool offOk = await auth.setNightlyReportEnabled(false);
      expect(offOk, isTrue);
      expect(auth.nightlyReportEnabled, isFalse);
      expect(posted.last['enabled'], isFalse);

      // Bot changes preference to true -> refreshAccount syncs it to app.
      serverNightly = true;
      await auth.refreshAccount(silent: true);
      expect(auth.nightlyReportEnabled, isTrue);

      // App changes to false, and restoring from disk keeps the synced state.
      expect(await auth.setNightlyReportEnabled(false), isTrue);
      auth.dispose();

      final AuthController restored = AuthController(
        native: _FakeNative(),
        store: LocalStore.instance,
        gateway: GatewayClient(
          baseUrl: 'https://gateway.example.test',
          enableNativeTransport: false,
          client: client,
        ),
      );
      await restored.restore();
      expect(restored.nightlyReportEnabled, isFalse);
      restored.dispose();
    });

    test('AuthController در خطای سرور وضعیت گزارش شبانه را به حالت قبل برمی گرداند', () async {
      final MockClient failingClient = MockClient((http.Request request) async {
        if (request.url.path.endsWith('/account/nightly-report')) {
          return _jsonResponse(
            <String, dynamic>{'error': 'server_error', 'message': 'خطای آزمایشی'},
            status: 500,
          );
        }
        return _jsonResponse(<String, dynamic>{'ok': true});
      });

      final AuthController auth = await _createRestoredAuth(
        initialAccount: const Account(
          uuid: uuid,
          isActive: true,
          nightlyReportEnabled: true,
        ),
        client: failingClient,
      );

      final bool ok = await auth.setNightlyReportEnabled(false);
      expect(ok, isFalse);
      expect(auth.nightlyReportEnabled, isTrue);
      expect(auth.error, isNotEmpty);
      auth.dispose();
    });

    testWidgets('تنظیم گزارش شبانه در صفحه حساب کاربری و تنظیمات عمومی نمایش داده و همگام می شود', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      bool serverNightly = true;
      final MockClient client = MockClient((http.Request request) async {
        final String path = request.url.path;
        if (path.endsWith('/account/nightly-report')) {
          final Map<String, dynamic> body =
              jsonDecode(request.body) as Map<String, dynamic>;
          serverNightly = body['enabled'] == true;
          return _jsonResponse(<String, dynamic>{
            'nightly_report_enabled': serverNightly,
          });
        }
        if (path.endsWith('/account/refresh')) {
          return _jsonResponse(<String, dynamic>{
            'account': <String, dynamic>{
              'uuid': uuid,
              'name': 'کاربر آزمایشی',
              'phone': '09123456789',
              'is_active': true,
              'enable': true,
              'nightly_report_enabled': serverNightly,
            },
            'filter': const <String, dynamic>{},
            'offers': const <String, dynamic>{},
          });
        }
        return _jsonResponse(<String, dynamic>{'ok': true});
      });

      final AuthController auth = (await tester.runAsync(
        () => _createRestoredAuth(
          initialAccount: Account(
            uuid: uuid,
            name: 'کاربر آزمایشی',
            phone: '09123456789',
            isActive: true,
            packageDays: 30,
            usageLimitGb: 50,
            expiryDate: DateTime.now().add(const Duration(days: 20)),
            nightlyReportEnabled: true,
          ),
          client: client,
        ),
      ))!;
      final _TestVpn vpn = _TestVpn();
      final SubscriptionController subs = SubscriptionController(
        vpn: vpn,
        auth: auth,
        enableNativeTransport: false,
        client: client,
      );
      final SettingsController settings = SettingsController(
        native: _FakeNative(),
        sound: _TestSound(),
        window: _TestWindow(),
      );
      final PowerController power = PowerController(
        readStatus: () async => null,
      );
      final ToastController toasts = ToastController();

      bool cleanedUp = false;
      Future<void> cleanUp() async {
        if (cleanedUp) return;
        cleanedUp = true;
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        subs.dispose();
        settings.dispose();
        power.dispose();
        auth.dispose();
        vpn.dispose();
        toasts.dispose();
      }

      addTearDown(cleanUp);

      // 1. SettingsPage -> General category
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<NativeBridge>.value(value: _FakeNative()),
            ChangeNotifierProvider<AuthController>.value(value: auth),
            ChangeNotifierProvider<SettingsController>.value(value: settings),
            ChangeNotifierProvider<PowerController>.value(value: power),
            ChangeNotifierProvider<VpnController>.value(value: vpn),
            ChangeNotifierProvider<ToastController>.value(value: toasts),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: SettingsPage(initialSection: SettingsCategory.general),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder settingsToggle =
          find.byKey(const ValueKey<String>('settings-nightly-report-toggle'));
      expect(settingsToggle, findsOneWidget);
      expect(tester.widget<ToggleRow>(settingsToggle).value, isTrue);

      await tester.ensureVisible(settingsToggle);
      await tester.tap(
        find.descendant(of: settingsToggle, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(auth.nightlyReportEnabled, isFalse);
      expect(serverNightly, isFalse);
      expect(tester.widget<ToggleRow>(settingsToggle).value, isFalse);

      // 2. AccountPage -> Profile tab reflects synced state and toggles back on
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthController>.value(value: auth),
            ChangeNotifierProvider<SubscriptionController>.value(value: subs),
            ChangeNotifierProvider<ToastController>.value(value: toasts),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(body: AccountPage()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final BuildContext tabContext = tester.element(find.byType(TabBar));
      DefaultTabController.of(tabContext).animateTo(3);
      await tester.pumpAndSettle();

      final Finder accountToggle =
          find.byKey(const ValueKey<String>('account-nightly-report-toggle'));
      expect(accountToggle, findsOneWidget);
      expect(tester.widget<ToggleRow>(accountToggle).value, isFalse);

      await tester.ensureVisible(accountToggle);
      await tester.tap(
        find.descendant(of: accountToggle, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(auth.nightlyReportEnabled, isTrue);
      expect(serverNightly, isTrue);
      expect(tester.widget<ToggleRow>(accountToggle).value, isTrue);
      expect(tester.takeException(), isNull);
      await cleanUp();
    });
  });

  group('اتصال سریع پیش از سبز شدن پایش امنیتی (اندروید)', () {
    test('اسکنر کاتلین در حالت quick اسکن دیسک و SAF و تحلیل عمیق را رد می کند', () {
      final String scannerKt = File(
        '${Directory.current.path}/android/app/src/main/kotlin/ir/umbrella/vpn/UmbrellaSecurityScanner.kt',
      ).readAsStringSync();
      expect(
        scannerKt,
        contains('if (!quick) inspectInstalledAppBehavioralRisk'),
      );
      expect(scannerKt, contains('if (!quick) {'));
      expect(scannerKt, contains('isOtherVpnTransportActive(context)'));
    });

    test('ensureCleanBeforeConnect هنگام آبی بودن پایش اولیه سریع وصل می شود و پشت اسکن کامل گیر نمی کند', () async {
      final Completer<Map<String, Object?>> stuckFullScan =
          Completer<Map<String, Object?>>();
      bool holdQuickScan = false;
      final Completer<Map<String, Object?>> stuckQuickScan =
          Completer<Map<String, Object?>>();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (MethodCall call) async {
        if (call.method == 'scanDeviceSecurity') {
          final Map<Object?, Object?>? args =
              call.arguments as Map<Object?, Object?>?;
          final bool isQuick = args != null && args['quick'] == true;
          if (isQuick) {
            if (holdQuickScan) {
              return stuckQuickScan.future;
            }
            return <String, Object?>{
              'clean': true,
              'scannedProcesses': 12,
              'scannedApps': 12,
              'scannedFiles': 0,
              'scannedAtMs': 1700000000000,
              'threats': <Object?>[],
            };
          }
          return stuckFullScan.future;
        }
        return null;
      });

      final NativeBridge realNative = NativeBridge();
      final SecurityScannerController security =
          SecurityScannerController(native: realNative);

      // Start initial monitoring scan (remains pending / blue badge).
      final Future<SecurityScanResult> bgScan = security.scanNow(silent: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(security.scanning, isTrue);
      expect(security.hasCompletedInitialScan, isFalse);
      expect(security.shortBadgeLabel, 'در حال پایش امنیتی');

      // Connect security check finishes immediately via quick scan without awaiting bgScan.
      final Stopwatch swQuick = Stopwatch()..start();
      final SecurityScanResult quickResult =
          await security.ensureCleanBeforeConnect();
      swQuick.stop();
      expect(quickResult.hasThreats, isFalse);
      expect(swQuick.elapsedMilliseconds, lessThan(400));
      expect(security.hasCompletedInitialScan, isTrue);
      expect(security.shortBadgeLabel, 'دستگاه ایمن است');

      // Even if quick scan stalls, ensureCleanBeforeConnect times out quickly (~600ms) instead of blocking connect.
      holdQuickScan = true;
      final Stopwatch swTimeout = Stopwatch()..start();
      final SecurityScanResult fallbackResult =
          await security.ensureCleanBeforeConnect();
      swTimeout.stop();
      expect(fallbackResult.hasThreats, isFalse);
      expect(swTimeout.elapsedMilliseconds, lessThan(1500));

      // Clean up pending completers before disposing.
      stuckFullScan.complete(<String, Object?>{
        'clean': true,
        'scannedProcesses': 12,
        'scannedApps': 12,
        'scannedFiles': 10,
        'scannedAtMs': 1700000001000,
        'threats': <Object?>[],
      });
      if (!stuckQuickScan.isCompleted) {
        stuckQuickScan.complete(<String, Object?>{'clean': true, 'threats': <Object?>[]});
      }
      await bgScan;
      security.dispose();
    });

    test('ensureCleanBeforeConnect تهدید واقعی در quick scan را مسدود می کند', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (MethodCall call) async {
        if (call.method == 'scanDeviceSecurity') {
          return <String, Object?>{
            'clean': false,
            'scannedProcesses': 5,
            'threats': <Map<String, Object?>>[
              <String, Object?>{
                'key': 'vpn:psiphon',
                'name': 'Psiphon (فیلترشکن ناسازگار)',
                'category': 'conflicting_vpn',
                'severity': 'high',
                'target': 'com.psiphon3',
                'detail': 'فیلترشکن متعارض فعال است.',
                'remediationKind': 'uninstall',
                'packageName': 'com.psiphon3',
                'active': true,
              },
            ],
          };
        }
        return null;
      });

      final SecurityScannerController security =
          SecurityScannerController(native: NativeBridge());
      final SecurityScanResult blocked =
          await security.ensureCleanBeforeConnect();
      expect(blocked.hasThreats, isTrue);
      expect(blocked.threats.first.key, 'vpn:psiphon');
      security.dispose();
    });
  });
}
