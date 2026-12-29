import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:umbrella_vpn/core/storage.dart';
import 'package:umbrella_vpn/core/theme.dart';
import 'package:umbrella_vpn/features/feature_controller.dart';
import 'package:umbrella_vpn/platform/native.dart';
import 'package:umbrella_vpn/platform/services.dart';
import 'package:umbrella_vpn/state/auth_controller.dart';
import 'package:umbrella_vpn/state/power_controller.dart';
import 'package:umbrella_vpn/state/settings_controller.dart';
import 'package:umbrella_vpn/state/subscription_controller.dart';
import 'package:umbrella_vpn/state/toast_controller.dart';
import 'package:umbrella_vpn/state/update_controller.dart';
import 'package:umbrella_vpn/ui/pages/about_page.dart';
import 'package:umbrella_vpn/ui/pages/account_page.dart';
import 'package:umbrella_vpn/ui/pages/connect_page.dart';
import 'package:umbrella_vpn/ui/pages/device_page.dart';
import 'package:umbrella_vpn/ui/pages/features_page.dart';
import 'package:umbrella_vpn/ui/pages/landing_page.dart';
import 'package:umbrella_vpn/ui/pages/login_page.dart';
import 'package:umbrella_vpn/ui/pages/logs_page.dart';
import 'package:umbrella_vpn/ui/pages/settings_page.dart';
import 'package:umbrella_vpn/ui/pages/updates_page.dart';
import 'package:umbrella_vpn/ui/shell/app_shell.dart';
import 'package:umbrella_vpn/ui/widgets/advanced_network_settings.dart';
import 'package:umbrella_vpn/ui/widgets/bypass_control.dart';
import 'package:umbrella_vpn/ui/widgets/content_control.dart';
import 'package:umbrella_vpn/ui/widgets/lan_sharing_dialog.dart';
import 'package:umbrella_vpn/ui/widgets/quick_connection_panel.dart';
import 'package:umbrella_vpn/ui/widgets/security_shield_dialog.dart';
import 'package:umbrella_vpn/ui/widgets/share_app_dialog.dart';
import 'package:umbrella_vpn/ui/widgets/telegram_channel_dialog.dart';
import 'package:umbrella_vpn/vpn/https_ad_filter_proxy.dart';
import 'package:umbrella_vpn/vpn/vpn_controller.dart';

class _FakeNative implements NativeBridge {
  int batteryIgnoreCalls = 0;
  int vpnSettingsCalls = 0;
  bool batteryOptimized = true;
  bool canInstall = true;
  bool notificationGranted = true;

  @override
  bool get available => true;

  @override
  Future<bool> isElevated() async => true;

  @override
  Future<bool> requestIgnoreBatteryOptimization() async {
    batteryIgnoreCalls++;
    return true;
  }

  @override
  Future<bool> openVpnSystemSettings() async {
    vpnSettingsCalls++;
    return true;
  }

  @override
  Future<bool> setAutostart(bool enabled) async => true;

  @override
  Future<bool> startSmsUserConsent() async => false;

  @override
  Future<void> stopSmsUserConsent() async {}

  @override
  Future<void> setNotificationsEnabled(bool enabled) async {}

  @override
  Future<void> updateConnectedNotification({
    required String title,
    required String body,
    bool alert = false,
  }) async {}

  @override
  Future<void> showOccasionNotice({required String title, required String body}) async {}

  @override
  Future<void> cancelOccasionNotice() async {}

  @override
  Future<void> showTrayBalloon({
    required String title,
    required String body,
    bool warning = false,
  }) async {}

  @override
  Future<bool> showPromoBalloon({
    required String title,
    required String body,
    String actionUrl = '',
    Uint8List? imageBytes,
  }) async =>
      true;

  @override
  Stream<String> smsCodeEvents() => const Stream<String>.empty();

  @override
  Future<bool> setPerAppProxy({
    required String mode,
    List<String>? includePackages,
    List<String>? excludePackages,
  }) async =>
      true;

  @override
  Future<List<InstalledAppInfo>> getInstalledApps() async =>
      const <InstalledAppInfo>[
        InstalledAppInfo(
          packageName: 'org.telegram.messenger',
          name: 'Telegram',
        ),
      ];

  @override
  Future<DeviceProfile> deviceInfo() async => DeviceProfile(
        hostname: 'Umbrella Phone',
        username: 'Pixel 8',
        os: 'اندروید ۱۵ (سطح ۳۵)',
        osDisplayVersion: '15',
        osBuild: 35,
        arch: 'arm64-v8a',
        cpuCores: 8,
        ramTotalMb: 8192,
        ramUsedMb: 4096,
        ramLoadPercent: 50,
        diskTotalMb: 122880,
        diskFreeMb: 61440,
        hasBattery: true,
        batteryPercent: 80,
        powerPlugged: false,
        uptimeSeconds: 1800,
        localIp: '192.168.1.50',
        elevated: true,
        batteryOptimized: batteryOptimized,
        canRequestInstallPackages: canInstall,
        notificationGranted: notificationGranted,
      );

  @override
  Future<bool> requestStorageScanAccess() async => true;

  @override
  Future<int> closeConflictingVpns() async => 0;

  @override
  Future<bool> openExternalUrl(
    String url, {
    String title = '',
    String body = '',
  }) async =>
      true;

  @override
  Future<bool> stopCore() async => true;

  @override
  Future<bool> shutdownCores() async => true;

  @override
  Future<Map<String, dynamic>> getCoreStatus() async =>
      const <String, dynamic>{};

  @override
  Stream<AndroidServiceEvent> serviceEvents() =>
      const Stream<AndroidServiceEvent>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSound implements SoundService {
  @override
  bool enabled = true;

  final List<String> played = <String>[];

  @override
  Future<void> play(String name) async {
    if (enabled) {
      played.add(name);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWindow implements WindowService {
  @override
  bool closeToTray = true;

  @override
  bool notificationsEnabled = true;

  bool hideCalled = false;

  @override
  bool get isVisible => true;

  @override
  bool get isHiddenToTray => false;

  @override
  void setLifecycleVisible(bool visible) {}

  @override
  Future<void> hide() async {
    hideCalled = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeVpn extends ChangeNotifier implements VpnController {
  @override
  String get hostCheckSummary => '';
  @override
  FilterSettings get contentFilter => FilterSettings.empty;

  VpnStatus current = VpnStatus.disconnected;
  DeviceProfile currentDevice = const DeviceProfile(
    hostname: 'Umbrella Phone',
    username: 'Pixel 8',
    osDisplayVersion: '15',
    osBuild: 35,
    arch: 'arm64-v8a',
    cpuCores: 8,
    ramTotalMb: 8192,
    ramUsedMb: 4096,
    ramLoadPercent: 50,
    diskTotalMb: 122880,
    diskFreeMb: 61440,
    hasBattery: true,
    batteryPercent: 80,
    powerPlugged: false,
    uptimeSeconds: 1800,
    localIp: '192.168.1.50',
    batteryOptimized: true,
    canRequestInstallPackages: false,
    notificationGranted: false,
  );
  int reloads = 0;
  bool shutdownCalled = false;

  @override
  VpnStatus get status => current;

  @override
  String get orbImage => status.image;

  @override
  DeviceProfile get device => currentDevice;

  @override
  GeoInfo get geo => const GeoInfo();

  @override
  VpnNode? get activeNode => null;

  @override
  int get activePingMs => 0;

  @override
  String get message => 'آماده برای اتصال';

  @override
  bool get measuring => false;

  @override
  List<VpnNode> get nodes => const <VpnNode>[];

  @override
  bool get emergencySession => false;

  @override
  bool get autoSession => false;

  @override
  TunnelStats get stats => const TunnelStats();

  @override
  String get realIp => '';

  @override
  String get exitIp => '';

  @override
  void scheduleLiveReload() {
    reloads++;
  }

  @override
  Future<void> refreshIp() async {}

  @override
  Future<void> refreshPings({bool all = true, bool tunnelProbe = true}) async {}

  @override
  void setBatterySaving(bool value) {}

  @override
  void setAppVisible(bool visible) {}

  @override
  Future<void> shutdownForExit() async {
    shutdownCalled = true;
  }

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
  Future<({bool ok, bool needsManualConfirm, String message})> installHttpsCa() async =>
      (ok: false, needsManualConfirm: false, message: '');

  @override
  Future<bool> openAndroidCertificateSettings() async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Harness {
  _Harness() {
    settings = SettingsController(native: native, sound: _FakeSound(), window: window);
    auth = AuthController(native: native, sound: _FakeSound(), tray: TrayService(native));
    final MockClient empty = MockClient((http.Request _) async => http.Response('[]', 200));
    subs = SubscriptionController(vpn: vpn, auth: auth, client: empty, enableNativeTransport: false);
    updates = UpdateController(native, service: UpdateService(client: empty, preferredAbi: 'arm64-v8a'));
    features = FeatureController(native: native);
  }
  final _FakeNative native = _FakeNative();
  final _FakeWindow window = _FakeWindow();
  final _FakeVpn vpn = _FakeVpn();
  final ToastController toasts = ToastController();
  final PowerController power = PowerController(
    readStatus: () async => const BatteryPowerState(
      hasBattery: true, onBattery: false, energySaver: false,
      ignoringBatteryOptimizations: true),
  );
  late final SettingsController settings;
  late final AuthController auth;
  late final SubscriptionController subs;
  late final UpdateController updates;
  late final FeatureController features;

  Widget wrap(Widget child, double scale, {bool dark = true}) {
    return MultiProvider(
      providers: [
        Provider<NativeBridge>.value(value: native),
        Provider<WindowService>.value(value: window),
        Provider<SoundService>.value(value: _FakeSound()),
        ChangeNotifierProvider<SettingsController>.value(value: settings),
        ChangeNotifierProvider<AuthController>.value(value: auth),
        ChangeNotifierProvider<SubscriptionController>.value(value: subs),
        ChangeNotifierProvider<VpnController>.value(value: vpn),
        ChangeNotifierProvider<UpdateController>.value(value: updates),
        ChangeNotifierProvider<ToastController>.value(value: toasts),
        ChangeNotifierProvider<PowerController>.value(value: power),
        ChangeNotifierProvider<FeatureController>.value(value: features),
      ],
      child: MaterialApp(
        theme: dark ? AppTheme.dark() : AppTheme.light(),
        builder: (BuildContext c, Widget? w) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: Directionality(textDirection: TextDirection.rtl, child: w!),
        ),
        home: Scaffold(body: child),
      ),
    );
  }

  void dispose() {
    subs.dispose(); updates.dispose(); features.dispose();
    auth.dispose(); settings.dispose(); power.dispose(); toasts.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await LocalStore.instance.init();
  });

  const List<Size> sizes = <Size>[
    Size(320, 568), Size(360, 740), Size(600, 960),
    Size(768, 1024), Size(1280, 800), Size(800, 360),
  ];

  final Map<String, Widget Function(_Harness)> pages =
      <String, Widget Function(_Harness)>{
    'connect': (_) => const ConnectPage(),
    'account': (_) => const AccountPage(),
    'device': (_) => const DevicePage(),
    'features': (_) => const FeaturesPage(),
    'settings': (_) => const SettingsPage(),
    'logs': (_) => const LogsPage(),
    'updates': (_) => const UpdatesPage(),
    'about': (_) => const AboutPage(),
    'login': (_) => const LoginPage(),
    'landing': (_) => LandingPage(onStart: () {}),
    'shell': (h) => AppShell(windowService: h.window),
    'shareDialog': (_) => const ShareAppDialog(),
    'lanDialog': (_) => const LanSharingDialog(),
    'shieldDialog': (_) => const SecurityShieldDialog(),
    'telegramDialog': (_) => const TelegramChannelDialog(animate: false),
    'quickPanel': (_) => const SingleChildScrollView(
        child: QuickConnectionPanel(enabled: true)),
    'contentCard': (_) =>
        const SingleChildScrollView(child: ContentControlCard()),
    'bypassCard': (_) =>
        const SingleChildScrollView(child: BypassControlCard()),
    'advancedNetwork': (_) =>
        const SingleChildScrollView(child: AdvancedNetworkSettings()),
    'promoDialog': (_) => const PromoAnnouncementDialog(
          animate: false,
          promo: PromoAnnouncement(
            enabled: true,
            title: 'پیشنهاد ویژه اشتراک با عنوان بسیار طولانی برای سنجش شکست متن',
            body: 'توضیح طولانی پیشنهاد که در مقیاس متن بزرگ و عرض کم هم باید '
                'کامل خوانا بماند و از کادر بیرون نزند و دکمه اقدام هم دیده شود',
            buttonText: 'فعال سازی همین حالا',
          ),
        ),
  };

  for (final MapEntry<String, Widget Function(_Harness)> page in pages.entries) {
    for (final Size size in sizes) {
      for (final double scale in <double>[1.0, 1.3, 2.0]) {
        testWidgets(
          '${page.key} ${size.width.toInt()}x${size.height.toInt()} scale $scale no overflow',
          (WidgetTester tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });
            final _Harness h = _Harness();
            addTearDown(h.dispose);
            final List<String> errors = <String>[];
            final void Function(FlutterErrorDetails)? prev = FlutterError.onError;
            FlutterError.onError = (FlutterErrorDetails d) {
              final String s = d.toString();
              if (s.contains('overflow') || s.contains('Overflow') ||
                  s.contains('RenderFlex') || s.contains('unbounded')) {
                errors.add(s);
              }
            };
            try {
              await tester.pumpWidget(h.wrap(page.value(h), scale));
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 120));
              final Finder scrollable = find.byType(Scrollable);
              if (scrollable.evaluate().isNotEmpty) {
                for (int i = 0; i < 5; i++) {
                  await tester.drag(scrollable.first, const Offset(0, -500),
                      warnIfMissed: false);
                  await tester.pump(const Duration(milliseconds: 80));
                }
              }
            } finally {
              FlutterError.onError = prev;
            }
            final Object? ex = tester.takeException();
            expect(errors, isEmpty, reason: errors.join('\n---\n'));
            expect(ex, isNull, reason: '$ex');
            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 6));
          },
        );
      }
    }
  }
  for (final String name in <String>[
    'connect', 'settings', 'account', 'login', 'shell', 'shareDialog',
    'shieldDialog',
  ]) {
    for (final Size size in <Size>[const Size(320, 568), const Size(1280, 800)]) {
      testWidgets('light $name ${size.width.toInt()} scale 2.0 no overflow',
          (WidgetTester tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final _Harness h = _Harness();
        addTearDown(h.dispose);
        await tester.pumpWidget(h.wrap(pages[name]!(h), 2.0, dark: false));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 6));
      });
    }
  }

  testWidgets('shell tabs and more sheet at 320 scale 2.0 no overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final _Harness h = _Harness();
    addTearDown(h.dispose);
    await tester.pumpWidget(h.wrap(AppShell(windowService: h.window), 2.0));
    await tester.pump();
    for (final String label in <String>['حساب من', 'تنظیمات', 'گزارش ها', 'اتصال']) {
      final Finder dest = find.text(label).last;
      await tester.tap(dest, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.takeException(), isNull, reason: label);
    }
    await tester.tap(find.text('بیشتر').last, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull, reason: 'more sheet');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });
  for (final SettingsCategory section in SettingsCategory.navigationItems) {
    for (final Size size in <Size>[const Size(320, 568), const Size(768, 1024)]) {
      testWidgets('settings $section ${size.width.toInt()} scale 2.0',
          (WidgetTester tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final _Harness h = _Harness();
        addTearDown(h.dispose);
        final List<String> errors = <String>[];
        final void Function(FlutterErrorDetails)? prev = FlutterError.onError;
        FlutterError.onError = (FlutterErrorDetails d) => errors.add(d.toString());
        try {
        await tester.pumpWidget(
            h.wrap(SettingsPage(initialSection: section), 2.0));
        await tester.pump();
        final Finder scrollable = find.byType(Scrollable);
        if (scrollable.evaluate().isNotEmpty) {
          for (int i = 0; i < 5; i++) {
            await tester.drag(scrollable.first, const Offset(0, -500),
                warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 80));
          }
        }
        } finally {
          FlutterError.onError = prev;
        }
        expect(errors.where((String e) => e.contains('overflow')), isEmpty,
            reason: errors.join('\n---\n'));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 6));
      });
    }
  }

  for (final VpnStatus status in <VpnStatus>[
    VpnStatus.connected, VpnStatus.connecting, VpnStatus.failed,
  ]) {
    for (final Size size in <Size>[
      const Size(320, 568), const Size(800, 360), const Size(1280, 800),
    ]) {
      testWidgets('connect $status ${size.width.toInt()} scale 2.0',
          (WidgetTester tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final _Harness h = _Harness();
        addTearDown(h.dispose);
        h.vpn.current = status;
        await tester.pumpWidget(h.wrap(const ConnectPage(), 2.0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 6));
      });
    }
  }

  for (final String name in <String>['device', 'account']) {
    testWidgets('$name every tab at 320 scale 2.0',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final _Harness h = _Harness();
      addTearDown(h.dispose);
      await tester.pumpWidget(h.wrap(pages[name]!(h), 2.0));
      await tester.pump();
      final int tabCount = find.byType(Tab).evaluate().length;
      for (int i = 0; i < tabCount; i++) {
        await tester.tap(find.byType(Tab).at(i), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull, reason: 'tab $i');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  }
}
