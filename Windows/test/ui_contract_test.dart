import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String read(String path) =>
      File(path).readAsStringSync().replaceAll('\r\n', '\n');

  group('لغو مجوز دستگاه از تلگرام', () {
    test('درگاه دسترسی نشست را با اعتماد دستگاه می سنجد', () {
      final String gateway = read('../Telegram-BOT/Core/App/App-Gateway.php');
      expect(gateway.contains('Device_Trusted'), isTrue);
      expect(gateway.contains("'device_revoked'"), isTrue);
      expect(gateway.contains('`D`.`Is_Trusted`'), isTrue);
    });

    test('لغو دستگاه، اعلان می سازد و نشست های همان دستگاه را می بندد', () {
      final String bot = read('../Telegram-BOT/Bot/App-Link.php');
      expect(bot.contains('INSERT INTO `App_Notifications`'), isTrue);
      expect(bot.contains("'warning'"), isTrue);
      expect(bot.contains('UPDATE `App_Sessions` SET `Revoked_At` = CURRENT_TIMESTAMP'), isTrue);
      expect(bot.contains('مجوز لغو شد؛ برنامه از حساب خارج خواهد شد'), isTrue);
    });

    test('برنامه مجوز را دوره ای می سنجد، قطع اتصال را اعلام و سپس خارج می شود', () {
      final String auth = read('lib/state/auth_controller.dart');
      expect(auth.contains('Duration(seconds: 30)'), isTrue);
      expect(auth.contains('_handleDeviceRevoked(error.message)'), isTrue);
      expect(auth.contains("_tray?.balloon('مجوز این دستگاه لغو شد'"), isTrue);
      expect(auth.contains('_isStaleDeviceRevocation(item)'), isTrue);
      expect(auth.contains('مجوز این دستگاه لغو شد'), isTrue);
      expect(auth.contains('await signOut(callServer: false);'), isTrue);
      final String app = read('lib/main.dart');
      expect(app.contains('onSessionRevoked'), isTrue);
      expect(app.contains('مجوز استفاده از این دستگاه لغو شد'), isTrue);
    });
  });

  group('دکمه لغو اتصال', () {
    test('صفحه اتصال دکمه «لغو اتصال» دارد', () {
      final String page = read('lib/ui/pages/connect_page.dart');
      expect(page.contains('لغو اتصال'), isTrue);
      expect(page.contains('_cancelConnection'), isTrue);
    });

    test('کنترلر اتصال متد لغو دارد و حلقه تلاش را می شکند', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('Future<void> cancel()'), isTrue);
      expect(controller.contains('_cancelRequested'), isTrue);
      expect(controller.contains('cancelled'), isTrue);
    });
  });

  group('تنظیمات هسته', () {
    test('فایل تنظیمات کامل است و پرچم های تکراری فرستاده نمی شوند', () {
      final String core = read('lib/vpn/umbrella_core.dart');
      expect(core.contains("'remote-dns-address'"), isTrue);
      expect(core.contains("'direct-dns-address'"), isTrue);
      expect(core.contains("'mtu'"), isTrue);
      expect(core.contains("'tun-implementation'"), isTrue);
      expect(core.contains('settingsPath.isEmpty'), isTrue);
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('UmbrellaCore.settingsJson('), isTrue);
      expect(controller.contains('settingsPath: settingsPath'), isTrue);
      expect(read('lib/vpn/core_runtime.dart').contains("'-d', settingsPath"), isTrue);
    });

    test('آمادگی تونل با نشانی درست کارت شبکه سنجیده می شود', () {
      final String config = read('lib/core/app_config.dart');
      expect(config.contains('172.19.0.1/28'), isTrue);
      expect(config.contains('172.19.0.1/30'), isFalse);
      final String native = read('packages/umbrella_native/windows/system_ops.cpp');
      expect(native.contains('0xAC130000u'), isTrue);
      expect(native.contains('ERROR_BUFFER_OVERFLOW'), isTrue);
    });

    test('سنجش تونل سریال است و هر نمونه فایل تنظیمات خودش را دارد', () {
      final String ping = read('lib/vpn/core_ping.dart');
      expect(ping.contains('int concurrency = 1'), isTrue);
      expect(ping.contains('settingsPath: settingsFile.path'), isTrue);
      expect(ping.contains('networkSettings: settings'), isTrue);
    });

    test('سنجش پینگ هیچ وقت هسته یتیم روی پورت ها نمی گذارد', () {
      final String ping = read('lib/vpn/core_ping.dart');
      expect(ping.contains('final List<Process> _running'), isTrue);
      expect(ping.contains('Future<void> stopAll()'), isTrue);
      expect(ping.contains('_running.add(process)'), isTrue);
      expect(ping.contains('_running.remove(process)'), isTrue);
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('_corePing.stopAll()'), isTrue);
      expect(controller.contains('_stopProbes'), isTrue);
      final int connectAt = controller.indexOf('Future<ConnectOutcome> connect(');
      expect(connectAt, greaterThan(0));
      final String inConnect = controller.substring(
        connectAt,
        controller.indexOf('Future<_AttemptResult> _attempt('),
      );
      expect(
        inConnect.indexOf('_stopProbes'),
        lessThan(inConnect.indexOf('accessGuard?.call()')),
      );
    });

    test('سنجش و اتصال هیچ وقت همزمان پورت های هسته را نمی خواهند', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('if (_status.busy) {'), isTrue);
      expect(controller.contains('if (_status.active) {'), isTrue);
    });

    test('پیام «تاخیر تونل نتیجه نداد» هر بار تکرار نمی شود', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('_tunnelFailureReported'), isTrue);
      final int warn = controller.indexOf('سنجش تاخیر تونل نتیجه نداد');
      expect(warn, greaterThan(0));
      final String before = controller.substring(warn - 900, warn);
      expect(before.contains('_tunnelFailureReported'), isTrue);
    });

    test('اگر پورت دست برنامه دیگری باشد، صاحبش در گزارش می آید', () {
      final String core = read('lib/vpn/umbrella_core.dart');
      expect(core.contains('Get-NetTCPConnection'), isFalse);
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('UmbrellaCore.portHolders(held)'), isFalse);
      expect(controller.contains('UmbrellaCore.holders(\n      held,\n      native: _native,'),
          isTrue);
      expect(controller.contains('const Duration(seconds: 5)'), isTrue);
    });

    test('هنگام سبز شدن، تونل سالم با یک سنجش تنها کشته نمی شود', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('if (geo.ip.isEmpty) {'), isTrue);
      expect(controller.contains('_tunnelFlowsNow'), isTrue);
    });

    test('دو اتصال همزمان روی پورت ثابت هسته با هم نمی جنگند', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('_connectInFlight'), isTrue);
      expect(controller.contains('یک اتصال در حال انجام است'), isTrue);
    });

    test('ریلیتی با موتور TLS ویندوز کشته نمی شود', () {
      final String core = read('lib/vpn/umbrella_core.dart');
      expect(core.contains("'use-system-tls-engine': false"), isTrue);
    });

    test('HTTP verification cannot be bypassed by stale core statistics', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('final bool flows = await StartupVerification.wait'), isTrue);
      expect(controller.contains('CoreConnectivityState.started'), isTrue);
      expect(controller.contains('CoreConnectivityState.noAvailableProxies'), isTrue);
      expect(controller.contains('since: sessionStart'), isTrue);
      expect(controller.contains('final bool proxy = await VerifiedProbe.check'), isTrue);
      expect(controller.contains('_coreReportsWorkingTunnel'), isFalse);
      expect(controller.contains('_clashTunnelVerdict'), isFalse);
    });

    test('نشانی سنجش سلامت گره، سنجش سرعت نیست', () {
      final String config = read('lib/core/app_config.dart');
      expect(config.contains('connectionTestUrls'), isTrue);
      expect(config.contains('generate_204'), isTrue);

      final String core = read('lib/vpn/umbrella_core.dart');
      expect(
        core.contains("'connection-test-url': AppConfig.connectionTestUrls"),
        isTrue,
      );
      expect(
        core.contains("'connection-test-url': AppConfig.speedTestUrl"),
        isFalse,
      );
    });

    test('همه سرورهای سازگار به هسته داده می شوند، نه فقط یکی', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('_linkPool'), isTrue);
      expect(controller.contains('pool.length >= '), isFalse);
      expect(controller.contains('add(chosen);'), isTrue);
    });

    test('explicit server selection and disabled failover isolate the runtime pool', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('_singleNodeSession =\n        requested != null ||'), isTrue);
      expect(controller.contains('if (_singleNodeSession) {'), isTrue);
      expect(controller.contains('? umbrellaCliBinary\n        : UmbrellaCore.engineBinary'), isTrue);
      expect(controller.contains('preparationEpoch != _connectionEpoch'), isTrue);
      expect(controller.contains('resolveEndpoints: false'), isTrue);
      expect(read('lib/vpn/runtime_config.dart').contains('autoKeepTopThreshold'), isTrue);
    });

    test('کل اشتراک امتحان می شود، نه چهار سرور اول', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('list.length >= 4'), isFalse);
      expect(controller.contains('list\n      ..addAll(pinned)\n      ..addAll(ordinary);'), isTrue);
      expect(controller.contains('_maxPoolLinks = 30'), isFalse);
      expect(controller.contains('_maxPoolLinks = 1000'), isFalse);
      expect(controller.contains('_connectBudget'), isTrue);
    });

    test('هسته مانند Hiddify بدون صف مرحله ای سریع ترین گره را برمی گزیند و سوییچ می کند', () {
      final String core = read('lib/vpn/umbrella_core.dart');
      expect(core.contains("'keep-top': -1"), isTrue);
      expect(core.contains("'ipinfo-url': ''"), isTrue);
      expect(core.contains("'url-test-interval': batterySaving"), isTrue);
      expect(core.contains('? 1800'), isTrue);
      expect(core.contains(': 600)'), isTrue);
      expect(core.contains("'default-proxy': 'lowest'"), isTrue);
    });

    test('پورت هسته فقط از هسته ای غیر از خودمان پس گرفته می شود', () {
      final String core = read('lib/vpn/umbrella_core.dart');
      expect(core.contains('holdsPortAgainstUs'), isTrue);
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('holder.holdsPortAgainstUs'), isTrue);
    });

    test('سلام ساعت روز، تاریخ کامل و ساعت زنده دارد', () {
      final String persian = read('lib/core/persian.dart');
      expect(persian.contains('static String greeting('), isTrue);
      expect(persian.contains('صبح بخیر'), isTrue);
      expect(persian.contains('static String weekDay('), isTrue);
      expect(persian.contains('weekDays[(time.weekday - 1) % 7]'), isTrue);

      final String clock = read('lib/ui/widgets/live_clock.dart');
      expect(clock.contains('Timer.periodic'), isTrue);
      expect(clock.contains('Fa.fullDateTime'), isTrue);

      final String page = read('lib/ui/pages/connect_page.dart');
      expect(page.contains('Fa.greeting()'), isTrue);
      expect(page.contains('LiveDateTimeLine'), isTrue);
    });

    test('پس از اتصال نام سرور نمایش داده نمی شود، فقط «به سرور آمبرلا متصل شد»', () {
      final String page = read('lib/ui/pages/connect_page.dart');
      expect(page.contains('به سرور آمبرلا متصل شد'), isTrue);
      expect(page.contains('activeNode?.name'), isFalse);
      expect(page.contains("'به سرور آمبرلا متصل شد'"), isTrue);

      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('متصل به \${node.name}'), isFalse);
      expect(controller.contains('\${node.name} | \${Fa.ms(node.pingMs)}'), isFalse);
      expect(controller.contains('اتصال به \${node.name}'), isFalse);
      expect(controller.contains('\${node.host}:\${node.port}'), isFalse);
    });

    test('پینگ سرور متصل زیر وضعیت اتصال نشان داده می شود', () {
      final String page = read('lib/ui/pages/connect_page.dart');
      expect(page.contains('_PingLine'), isTrue);
      expect(page.contains('vpn.activePingMs'), isTrue);
    });

    test('نسخه در نوار کناری به شکل ساده 1.0.16 است', () {
      final String config = read('lib/core/app_config.dart');
      expect(config.contains('static String get versionLabel => installedVersion;'), isTrue);
      expect(config.contains('versionPhrase'), isTrue);
      final String nav = read('lib/ui/widgets/shell_widgets.dart');
      expect(nav.contains('AppConfig.versionLabel'), isTrue);
    });

    test('نوار بالا وضعیت را وسط و اعلان و تم را چپ می گذارد', () {
      final String shell = read('lib/ui/widgets/shell_widgets.dart');
      expect(shell.contains('_HeaderIconButton'), isTrue);
      expect(shell.contains('onNotifications'), isTrue);
      final String bar =
          shell.substring(shell.indexOf('class TitleBar'), shell.indexOf('class _HeaderIconButton'));
      expect(bar.contains('Center('), isTrue);
    });

    test('منوی خروج کامل برنامه از پوسته و نوار کناری حذف شده است', () {
      final String appShell = read('lib/ui/shell/app_shell.dart');
      expect(appShell.contains('ExitPage('), isFalse);
      expect(appShell.contains("label: 'خروج'"), isFalse);
      final String nav = read('lib/ui/widgets/shell_widgets.dart');
      expect(nav.contains('exitIndex'), isFalse);
      expect(nav.contains("label: 'خروج'"), isFalse);
    });

    test('اعلان ویندوز آیکون خود برنامه را دارد و آیکون سینی را پاک نمی کند', () {
      final String tray = read('packages/umbrella_native/windows/tray_icon.cpp');
      expect(tray.contains('NIIF_USER | NIIF_LARGE_ICON'), isTrue);
      expect(tray.contains('data_.hBalloonIcon'), isTrue);
      expect(tray.contains('balloon_icon_'), isTrue);
      expect(tray.contains('ExtractIconExW'), isTrue);
      expect(tray.contains('NIF_INFO | NIF_ICON | NIF_TIP'), isTrue);
      expect(tray.contains('NIF_TIP | NIF_ICON'), isTrue);
    });

    test('به روز رسانی از صفحه انتشار گیت هاب خوانده می شود، نه سرور پنل', () {
      final String config = read('lib/core/app_config.dart');
      expect(config.contains('releaseApiUrl'), isTrue);
      expect(config.contains('releasesPageUrl'), isTrue);
      expect(config.contains('api/windows/update.json'), isFalse);

      final String services = read('lib/platform/services.dart');
      expect(services.contains('_checkGithubRelease'), isTrue);
      expect(services.contains('SHA256SUMS.txt'), isTrue);
      final String updates = read('lib/state/update_controller.dart');
      expect(updates.contains('SafeUrlLauncher.open'), isTrue);
      final String main = read('lib/main.dart');
      expect(main.contains('updates.checkIfDue(silent: true)'), isTrue);
      expect(main.contains('updates.check(silent: true)'), isFalse);
    });

    test('چیدمان ویندوز ریسپانسیو است', () {
      final String nav = read('lib/ui/widgets/shell_widgets.dart');
      expect(nav.contains('LayoutBuilder'), isTrue);
      expect(nav.contains('compact'), isTrue);
      expect(nav.contains('Tooltip'), isTrue);
    });

    test('حساب من: منو و دکمه های همگام سازی دستی حذف شده و کاملاً خودکار است', () {
      final String account = read('lib/ui/pages/account_page.dart');
      expect(account.contains('اشتراک من'), isFalse);
      expect(account.contains('بررسی نشانی های اشتراک'), isFalse);
      expect(account.contains('خواندن دوباره از پنل'), isFalse);
      expect(account.contains('همگام سازی با تلگرام'), isFalse);
      expect(account.contains('_TelegramSyncButton'), isFalse);
      expect(account.contains('اتصال و سینک حساب'), isFalse);
      expect(account.contains('_autoSync'), isTrue);
      expect(account.contains('https://t.me/UmbrellaVPN_BOT'), isTrue);
      expect(account.contains('_openTelegramBot'), isTrue);
    });

    test('بخش ابزار برنامه: تنظیمات، گزارش ها و دستگاه ریسپانسیو هستند', () {
      final String common2 = read('lib/ui/widgets/common.dart');
      expect(common2.contains('class ResponsiveColumns'), isFalse);
      final String device = read('lib/ui/pages/device_page.dart');
      expect(device.contains('LayoutBuilder'), isTrue);
      expect(device.contains('AppMetrics.breakpointColumns'), isTrue);
      final String about = read('lib/ui/pages/about_page.dart');
      expect(about.contains('LayoutBuilder'), isTrue);
    });

    test('درباره: بخش های فنی اضافه ندارد و کارت بررسی دسترسی حفظ شده است', () {
      final String about = read('lib/ui/pages/about_page.dart');
      expect(about.contains('اجزای فنی'), isFalse);
      expect(about.contains('سرویس های متصل'), isFalse);
      expect(about.contains('PageHeader('), isTrue);
      expect(about.contains('PageBanner('), isFalse);
      expect(about.contains('_AccessCheckCard'), isTrue);
    });

    test('آزادسازی پورت هسته چند بار تلاش می کند، نه یک بار', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('دوباره بررسی و آزادسازی می شود'), isTrue);
    });

    test('پورت های ثابت هسته پیش از اجرا آزاد می شوند', () {
      final String core = read('lib/vpn/umbrella_core.dart');
      expect(core.contains('reservedPorts'), isTrue);
      expect(core.contains('releasePorts'), isFalse);
      expect(core.contains("'--listen'"), isFalse);
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('_freeCorePorts'), isTrue);
      expect(controller.contains('_explainCoreExit'), isTrue);
    });
  });

  group('آزادسازی خودکار پورت', () {
    test('صاحب پورت پیدا می شود و می تواند بسته شود', () {
      final String core = read('lib/vpn/umbrella_core.dart');
      expect(core.contains('static Future<List<PortHolder>> holders('), isTrue);
      expect(core.contains('static Future<bool> killPid('), isTrue);
      expect(core.contains('class PortHolder'), isTrue);

      final String native = read('lib/platform/native.dart');
      expect(native.contains('pidsHoldingPort'), isTrue);
      expect(native.contains('processNameOf'), isTrue);
      expect(native.contains('processPathOf'), isTrue);
      expect(native.contains("'netstat'"), isTrue);

      final String ops = read('packages/umbrella_native/windows/system_ops.cpp');
      expect(ops.contains('SystemOps::PidsHoldingPort'), isTrue);
      expect(ops.contains('GetExtendedTcpTable'), isTrue);
      expect(ops.contains('QueryFullProcessImageNameW'), isTrue);
      final String plugin =
          read('packages/umbrella_native/windows/umbrella_native_plugin.cpp');
      expect(plugin.contains('"pidsHoldingPort"'), isTrue);
    });

    test('فقط هسته های شناخته شده بسته می شوند، نه هر برنامه ای', () {
      final String core = read('lib/vpn/umbrella_core.dart');
      expect(core.contains('bool get isForeignCore'), isTrue);
      expect(core.contains("'hiddify'"), isTrue);
      expect(core.contains("'sing-box'"), isTrue);
      expect(core.contains("'xray'"), isTrue);
      expect(core.contains('یک هسته فیلترشکن دیگر'), isTrue);
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('_settings.freeCorePorts'), isTrue);
      expect(read('lib/models/models.dart').contains('this.freeCorePorts = true'),
          isTrue);
      expect(read('lib/ui/pages/settings_page.dart').contains('freeCorePorts'),
          isTrue);
    });

    test('همه پورت ها بررسی می شوند، نه فقط دو پورت ثابت', () {
      final String core = read('lib/vpn/umbrella_core.dart');
      expect(core.contains('static const List<int> appPorts'), isTrue);
      expect(core.contains('static const List<int> allPorts'), isTrue);
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('_heldPorts(UmbrellaCore.appPorts)'), isTrue);
      expect(controller.contains('_killOwnCores'), isTrue);
    });

    test('اگر پورت آزاد نشد، دلیلش دقیق گفته می شود', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('چرا خودکار بسته نشد'), isTrue);
      expect(controller.contains('برنامه های صاحب پورت'), isTrue);
      expect(controller.contains('پورت \$ports آزاد نشد'), isTrue);
    });
  });

  group('گزارش ها و خطاها', () {
    test('هر خطا می تواند جزئیات کامل داشته باشد', () {
      final String utils = read('lib/core/utils.dart');
      expect(utils.contains('class LogDetail'), isTrue);
      expect(utils.contains('final List<LogDetail> details'), isTrue);
      expect(utils.contains('bool get hasDetails'), isTrue);
    });

    test('گزارش هسته کامل نگه داشته می شود، نه ۶۰۰ نویسه آخر', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('_coreDiagnostics'), isTrue);
      expect(controller.contains('خروجی کامل هسته'), isTrue);
      expect(controller.contains('فرمان اجرا و مسیرها'), isTrue);
      expect(controller.contains('سروری که با آن تلاش شد'), isFalse);
      expect(controller.contains(r'اتصال به ${node.name}'), isFalse);
      expect(controller.contains(r'میزبان: ${node.host}'), isFalse);
      expect(controller.contains(r'تغییر سرور به ${node.name}'), isFalse);
      expect(controller.contains('فایل لینک سرور:'), isFalse);
      expect(controller.contains('پورت های هسته در همین لحظه'), isTrue);
      expect(controller.contains('maxChars = 300'), isTrue);
      expect(controller.contains('maxChars = 600'), isFalse);
      final String subs = read('lib/state/subscription_controller.dart');
      expect(subs.contains(r'): $uri'), isFalse);
      expect(subs.contains(r'| ${state.source.url}'), isFalse);
      expect(subs.contains(r'منبع ${uri.host}'), isFalse);
      expect(read('lib/vpn/balancer.dart').contains(r'${node.name}'), isFalse);
      expect(read('lib/vpn/cli_session.dart').contains(r'${node.name}'), isFalse);
      expect(read('lib/platform/services.dart').contains('static String redact('), isTrue);
    });

    test('خطاهای مهم جزئیات دارند', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('details: await _coreDiagnostics'), isTrue);
      expect(controller.contains('چرا خودکار بسته نشد'), isTrue);
      expect(controller.contains('_whyNoUsableServer'), isTrue);
      expect(controller.contains('_protocolBreakdown'), isTrue);
      expect(controller.contains('کجای نصب را بگردید'), isTrue);
    });

    test('گزارش ها به تفکیک روز با سربرگ تاریخ نمایش داده می شوند', () {
      final String page = read('lib/ui/pages/logs_page.dart');
      expect(page.contains('Fa.tehranDate(entry.time)'), isTrue);
      expect(page.contains('final List<Object> rows'), isTrue);
      expect(page.contains('row is String'), isTrue);
    });

    test('صفحه گزارش ها جزئیات را باز می کند و کپی می کند', () {
      final String page = read('lib/ui/pages/logs_page.dart');
      expect(page.contains('_DetailPanel'), isTrue);
      expect(page.contains('جزئیات کامل'), isTrue);
      expect(page.contains('کپی جزئیات'), isTrue);
      expect(page.contains('باز کردن جزئیات همه خطاها'), isTrue);
      expect(page.contains('SelectableText'), isTrue);
    });

    test('فایل گزارش جزئیات و اطلاعات محیط را هم دارد', () {
      final String services = read('lib/platform/services.dart');
      expect(services.contains('environmentText'), isTrue);
      expect(services.contains('lineDetailText'), isTrue);
      expect(services.contains('── \${detail.title} ──'), isTrue);
      expect(services.contains('await environmentText()'), isTrue);
    });
  });

  group('نسخه', () {
    test('نسخه در همه فایل ها یکی است و هیچ جا دستی تکرار نمی شود', () {
      final String config = read('lib/core/app_config.dart');
      final RegExpMatch? match =
          RegExp(r"static const String version = '([0-9.]+)'").firstMatch(config);
      expect(match, isNotNull);
      final String version = match!.group(1)!;
      expect(RegExp('version: ${RegExp.escape(version)}(-[0-9A-Za-z.]+)?\\+').hasMatch(read('pubspec.yaml')), isTrue);
      expect(
        RegExp('#define AppVersion "${RegExp.escape(version)}(-[0-9A-Za-z.]+)?"').hasMatch(read('installer/umbrella.iss')),
        isTrue,
      );
      expect(config.contains('static String get versionLabel'), isTrue);
      expect(config.contains('نسخه ۱٫۰٫۰'), isFalse);

    });
  });

  group('صفحه اتصال', () {
    test('بخش پایین که نام سرور را نشان می داد حذف شده است', () {
      final String page = read('lib/ui/pages/connect_page.dart');
      expect(page.contains('_ActiveServerBar'), isFalse);
      expect(page.contains('_MiniStat'), isFalse);
    });

    test('آی پی دستگاه در صفحه اتصال نیست و پرچم کنار متن اتصال است', () {
      final String page = read('lib/ui/pages/connect_page.dart');
      expect(page.contains('_IpChip'), isFalse);
      expect(page.contains('_deviceIp'), isFalse);
      expect(page.contains('_flagForIp'), isFalse);
      expect(page.contains('FlagView('), isTrue);
      expect(page.contains('SecurityStatusBadge'), isTrue);
    });
  });

  group('منوی کناری', () {
    test('نام سازنده در پایین منو نمایش داده نمی شود', () {
      final String nav = read('lib/ui/widgets/shell_widgets.dart');
      expect(nav.contains('AppConfig.developer'), isFalse);
      expect(nav.contains('آرمین سافت'), isFalse);
    });

    test('صفحه دستگاه و به روز رسانی برای ناوبری مجدد حفظ می شوند', () {
      final String shell = read('lib/ui/shell/app_shell.dart');
      expect(shell.contains('offstage: _index != 1'), isTrue);
      expect(shell.contains('child: const DevicePage()'), isTrue);
      expect(shell.contains('enabled: _appVisible && _index == 1'), isTrue);
      expect(shell.contains('offstage: _index != 6'), isTrue);
      expect(shell.contains('child: const UpdatesPage()'), isTrue);
      expect(shell.contains('enabled: _appVisible && _index == 6'), isTrue);
    });
  });

  group('دستگاه من', () {
    test('فقط اطلاعات دستگاه را نشان می دهد', () {
      final List<String> code = read('lib/ui/pages/device_page.dart')
          .split('\n')
          .where((String line) => !line.trimLeft().startsWith('//'))
          .toList();
      for (final String moved in <String>[
        'هسته اتصال',
        'مدت اتصال',
        'حالت اتصال',
        'سرور فعال',
        'تایید عبور ترافیک',
      ]) {
        expect(
          code.any((String line) => line.contains(moved)),
          isFalse,
          reason: '$moved باید در صفحه دیگری باشد',
        );
      }
    });

    test('آمار اتصال در صفحه اتصال اصلی است و صفحه منوی جداگانه ندارد', () {
      final String page = read('lib/ui/pages/connect_page.dart');
      expect(page.contains('_ConnectionStats'), isTrue);
      expect(page.contains('مدت اتصال'), isTrue);
      expect(page.contains('دریافتی'), isTrue);
      expect(page.contains('ارسالی'), isTrue);
      final String shell = read('lib/ui/shell/app_shell.dart');
      expect(shell.contains('ConnectionPage('), isFalse);
      expect(shell.contains("label: 'وضعیت اتصال'"), isFalse);
    });
  });

  group('اعلان ها', () {
    test('اعلان تازه با صدا اعلام می شود', () {
      final String auth = read('lib/state/auth_controller.dart');
      expect(auth.contains("_sound?.play('notify')"), isTrue);
      expect(auth.contains('_announce('), isTrue);
    });

    test('اعلان های قبلی هنگام به روز رسانی پاک نمی شوند و تغییر تم بی وقفه است', () {
      final String auth = read('lib/state/auth_controller.dart');
      expect(auth.contains('mergeNotificationHistory('), isTrue);
      expect(auth.contains('_notifications = items;'), isFalse);
      final String app = read('lib/app.dart');
      expect(app.contains('themeAnimationDuration: Duration.zero'), isTrue);
      final String gateway = read('../Telegram-BOT/Core/App/App-Gateway.php');
      expect(gateway.contains("\$_GET['history']"), isTrue);
      expect(gateway.contains("'full_body' => \$Formatted['full_body']"), isTrue);
      expect(auth.contains('x.fullBody != y.fullBody'), isTrue);
      expect(auth.contains('fullBody: item.fullBody'), isTrue);
      final String shell = read('lib/ui/shell/app_shell.dart');
      expect(shell.contains('item.historyBody'), isTrue);
    });

    test('صدای اعلان در دارایی های برنامه هست', () {
      expect(File('assets/sounds/notify.wav').existsSync(), isTrue);
      final String pubspec = read('pubspec.yaml');
      expect(pubspec.contains('assets/sounds/'), isTrue);
    });
  });

  group('هسته', () {
    test('تنها هسته همراه نسخه، موتور هسته است', () {
      final String manifest = read('assets/cores/manifest.json');
      final Map<String, dynamic> json =
          jsonDecode(manifest) as Map<String, dynamic>;
      final List<dynamic> cores = json['cores'] as List<dynamic>;
      expect(cores.length, 1);
      final Map<String, dynamic> core = cores.first as Map<String, dynamic>;
      expect(core['id'], 'hiddify');
      expect(core['cli_prefix'], 'umbrella');
      expect(core['binary'], 'UmbrellaCli.exe');
      expect(core['inside'], 'UmbrellaCore.dll');
      final String text = manifest.toLowerCase();
      for (final String gone in <String>[
        'sing-box',
        'xray',
        'mihomo',
        'clash-meta',
        'mieru',
        'wireguard-go',
        'amneziawg',
      ]) {
        expect(text.contains(gone), isFalse, reason: gone);
      }
    });

    test('هسته با خط فرمان خودش اجرا می شود', () {
      final String core = read('lib/vpn/umbrella_core.dart');
      expect(core.contains("'run'"), isTrue);
      expect(core.contains("'-c'"), isTrue);
      expect(core.contains("'--in-proxy-port'"), isTrue);
      expect(core.contains("'--tun'"), isTrue);
      expect(core.contains("'--system-proxy'"), isTrue);
      expect(core.contains('UmbrellaCli.exe'), isTrue);
      expect(core.contains('UmbrellaCoreEngine.exe'), isTrue);
    });

    test('هیچ هسته دستی دیگری اجرا نمی شود', () {
      for (final String path in <String>[
        'lib/vpn/vpn_controller.dart',
        'lib/vpn/core_ping.dart',
        'lib/vpn/cores.dart',
      ]) {
        final String text = read(path);
        for (final String gone in <String>[
          'sing-box.exe',
          'xray.exe',
          'mihomo.exe',
          'mieru.exe',
          'amneziawg.exe',
        ]) {
          expect(text.contains(gone), isFalse, reason: '$path → $gone');
        }
      }
    });

    test('نام سرور در گزارش ها دوبار «سرور» نمی گیرد', () {
      final String controller = read('lib/vpn/vpn_controller.dart');
      expect(controller.contains('سرور سرور'), isFalse);
      expect(controller.contains('_nodeLabel'), isTrue);
    });
  });

  group('فایل های اجرایی هسته', () {
    test('لانچر کتابخانه را از مسیر بار می کند، نه با پیوند نام', () {
      final String launcher = read('native/umbrella_launcher.c');
      expect(launcher.contains('LoadLibraryExW'), isTrue);
      expect(launcher.contains('GetProcAddress'), isTrue);
      expect(launcher.contains('"parseCli"'), isTrue);
      expect(launcher.contains('SetDllDirectoryW'), isTrue);
      expect(launcher.contains('CommandLineToArgvW'), isTrue);
      expect(launcher.contains('__declspec(dllimport) parseCli'), isFalse);
    });

    test('هر سه فایل اجرایی از همان منبع و با آیکون آمبرلا ساخته می شوند', () {
      final String cmake = read('windows/CMakeLists.txt');
      for (final String exe in <String>[
        'UmbrellaCli',
        'UmbrellaAdmin',
        'UmbrellaCoreEngine',
      ]) {
        expect(cmake.contains('OUTPUT_NAME "$exe"'), isTrue, reason: exe);
      }
      final String res = read('native/umbrella_launcher.rc');
      expect(res.contains('app_icon.ico'), isTrue);
      expect(res.contains('فیلترشکن آمبرلا'), isTrue);
      expect(res.contains('1 ICON'), isTrue);
      expect(cmake.contains('requireAdministrator'), isTrue);
    });

    test('هیچ متن نمایشی در برنامه نام هیدیفای ندارد', () {
      final List<File> files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((File file) => file.path.endsWith('.dart'))
          .toList();
      expect(files, isNotEmpty);
      const List<String> allowed = <String>[
        "static const String id = 'hiddify';",
        "static const String tunAdapterHint = 'hiddify';",
        "'hiddify',",
        "lower.startsWith('hiddify') ||",
      ];
      for (final File file in files) {
        final List<String> lines = file.readAsLinesSync();
        for (int i = 0; i < lines.length; i++) {
          final String line = lines[i].trimLeft();
          if (line.startsWith('//')) {
            continue;
          }
          if (allowed.any((String ok) => line.contains(ok))) {
            continue;
          }
          final String lower = line.toLowerCase();
          expect(lower.contains('هیدیفای'), isFalse,
              reason: '${file.path}:${i + 1} → $line');
          expect(lower.contains('hiddify'), isFalse,
              reason: '${file.path}:${i + 1} → $line');
        }
      }
      expect(read('lib/main.dart').contains('هسته آمبرلا آماده است'), isTrue);
    });
  });

  group('اشتراک و منوی اتصال', () {
    test('فقط مسیر `/sub/` در تنظیمات و سازنده اشتراک وجود دارد و هیچ منبع اضافه ای نیست', () {
      for (final String path in <String>[
        'lib/core/app_config.dart',
        'lib/data/subscription_endpoints.dart',
      ]) {
        final String text = read(path);
        for (final String forbidden in <String>[
          'mihomo/all.yml',
          'clash/meta/all.yml',
          'full-singbox.json',
          'sub64/',
          'all.txt',
          'wireguard/?asn=',
          'amnezia/?asn=',
          'mieru/?asn=',
        ]) {
          expect(text.contains(forbidden), isFalse, reason: '$path → $forbidden');
        }
      }
      final String endpoints = read('lib/data/subscription_endpoints.dart');
      expect(endpoints.contains("'sub/'"), isTrue);
      final String config = read('lib/core/app_config.dart');
      expect(
        config.contains("'https://user.umbrella-server.ir/D6qnVQXRwa/'"),
        isTrue,
      );
      expect(
        config.contains('11111111-2222-4333-8444-555555555555'),
        isFalse,
        reason: 'هیچ شناسه اشتراک اشتراکی یا عمومی نباید در تنظیمات برنامه باشد',
      );
      expect(config.contains('defaultSubscriptionUrl'), isFalse);
      final String subCtrl = read('lib/state/subscription_controller.dart');
      for (final String forbidden in <String>[
        '_activateFallbackSources',
        '_fallbackActive',
        'منابع عمومی استفاده می شود',
        'پیکربندی پشتیبان برنامه',
      ]) {
        expect(
          subCtrl.contains(forbidden),
          isFalse,
          reason: '$forbidden نباید در کنترلر اشتراک وجود داشته باشد',
        );
      }
    });

    test('تنظیمات اتصال به شکل برگه متحرک باز می شود و منوی منطقه حذف است', () {
      final String connect = read('lib/ui/pages/connect_page.dart');
      expect(connect.contains('منطقه و سرورها'), isFalse);
      expect(connect.contains('_RegionProxyDialog'), isFalse);
      expect(connect.contains('_pickServerRegion'), isFalse);
      expect(connect.contains('_ConnectionSettingsSheet'), isTrue);
      expect(connect.contains('connection-settings-sheet'), isTrue);
      expect(connect.contains('showModalBottomSheet<void>'), isTrue);
      expect(connect.contains('showDragHandle: true'), isTrue);
      expect(connect.contains('_ConnectionModeDialog'), isFalse);
      expect(connect.contains('_ModeDialog'), isFalse);
      expect(connect.contains('QuickConnectionPanel('), isTrue);
      final String quick = read('lib/ui/widgets/quick_connection_panel.dart');
      expect(quick.contains("'اشتراک گذاری اتصال'"), isTrue);
      expect(quick.contains("'امنیت بیشتر'"), isFalse);
      expect(quick.contains("'رفع فیلتر پروکسی'"), isFalse);
      expect(quick.contains('LanSharingDialog.show'), isTrue);
    });

    test('منوها فقط یک سربرگ اصلی دارند و بنر هویتی دوم ندارند', () {
      for (final String page in <String>[
        'device_page',
        'account_page',
        'settings_page',
        'logs_page',
        'about_page',
        'updates_page',
      ]) {
        final String text = read('lib/ui/pages/$page.dart');
        expect(text.contains('PageHeader('), isTrue, reason: page);
        expect(text.contains('padding: AppMetrics.responsivePagePadding(context)'), isTrue, reason: page);
      }
      for (final String page in <String>[
        'about_page',
        'account_page',
        'connect_page',
        'device_page',
        'landing_page',
        'login_page',
        'logs_page',
        'settings_page',
        'updates_page',
      ]) {
        expect(
          read('lib/ui/pages/$page.dart').contains('PageBanner('),
          isFalse,
          reason: '$page نباید سربرگ دومی داشته باشد',
        );
      }
      for (final String page in <String>[
        'device_page',
        'account_page',
        'about_page',
        'updates_page',
      ]) {
        final String text = read('lib/ui/pages/$page.dart');
        expect(text.contains('SectionHeader('), isTrue, reason: page);
        expect(text.contains('AppMetrics.radiusXl'), isTrue, reason: page);
      }
      final String settingsText = read('lib/ui/pages/settings_page.dart');
      for (final String title in <String>[
        "title: 'اعلان ها و صدا'",
        "title: 'عیب یابی'",
      ]) {
        expect(settingsText.contains(title), isTrue, reason: title);
      }
      expect(settingsText.contains("title: 'انتخاب سرور'"), isFalse);
      final String quickPanel =
          read('lib/ui/widgets/quick_connection_panel.dart');
      expect(quickPanel.contains("'quick-selection-mode'"), isTrue);
      expect(settingsText.contains('title: \'انتخاب سرور، اعلان'), isFalse);
      final String shell = read('lib/ui/shell/app_shell.dart');
      expect(shell.contains('SizedBox.expand('), isTrue);
      for (final String page in <String>[
        'device_page',
        'account_page',
        'settings_page',
        'logs_page',
        'about_page',
        'updates_page',
      ]) {
        expect(
          read('lib/ui/pages/$page.dart')
              .contains('padding: AppMetrics.responsivePagePadding(context)'),
          isTrue,
          reason: page,
        );
      }
    });
  });

  group('دور ۳۲ — اتصال واقعی، پرچم و آیکون', () {
    test('پاسخ ۴xx هرگز مدرک عبور ترافیک نیست', () {
      final String probe = read('lib/vpn/tunnel_probe.dart');
      expect(probe.contains('code >= 200 && code < 400'), isTrue);
      final String text = read('lib/vpn/vpn_controller.dart');
      expect(text.contains('minimumSuccesses: 2'), isTrue);
      final String verified = read('lib/vpn/verified_probe.dart');
      expect(verified.contains('status == 204 && body.isEmpty'), isTrue);
      expect(verified.contains('request.followRedirects = false'), isTrue);
    });

    test('تغییر آی پی به تنهایی اتصال را تایید نمی کند', () {
      final String text = read('lib/vpn/vpn_controller.dart');
      expect(text.contains('final bool ipChanged'), isTrue);
      expect(text.contains('_tunnelVerified = ipChanged && passes;'), isTrue);
    });

    test('آی پی کش شده از مسیر تونل برنمی گردد', () {
      final String services = read('lib/platform/services.dart');
      expect(services.contains('GeoInfo.empty'), isTrue);
      expect(services.contains('if (proxy.isNotEmpty)'), isTrue);
    });

    test('پورت هسته با تلاش دوباره آزاد می شود، نه یک بار', () {
      final String text = read('lib/vpn/vpn_controller.dart');
      expect(text.contains('Future<bool> _freeCorePortsWithRetry()'), isTrue);
      expect(text.contains('_freeCorePortsWithRetry()'), isTrue);
      expect(text.contains('_sweepOrphanChildren'), isTrue);
    });

    test('اعلان ویندوز آیکون خود برنامه را می آورَد', () {
      final String tray =
          read('packages/umbrella_native/windows/tray_icon.cpp');
      expect(tray.contains('NIIF_USER'), isTrue);
      expect(tray.contains('NIIF_LARGE_ICON'), isTrue);
      expect(tray.contains('balloon_icon_'), isTrue);
      expect(tray.contains('ExtractIconExW'), isTrue);
      final String runner = read('windows/runner/main.cpp');
      expect(runner.contains('SetCurrentProcessExplicitAppUserModelID'), isTrue);
      final String iss = read('installer/umbrella.iss');
      expect(iss.contains('AppUserModelID: "Umbrella.VPN.Desktop"'), isTrue);
    });

    test('همه صفحه ها هدر یکسان دارند', () {
      for (final String page in <String>[
        'device_page',
        'account_page',
        'logs_page',
        'updates_page',
        'settings_page',
        'about_page',
      ]) {
        expect(
          read('lib/ui/pages/$page.dart').contains('PageHeader('),
          isTrue,
          reason: page,
        );
      }
    });

    test('متن محیط گزارش، فارسی و با ارقام فارسی است', () {
      final String services = read('lib/platform/services.dart');
      expect(services.contains('_systemLabel()'), isTrue);
      expect(
        services.contains('Platform.operatingSystemVersion}'),
        isFalse,
        reason: 'رشته خام ویندوز نباید در گزارش بیاید',
      );
    });
  });

  group('دور ۳۱ — تایید واقعی تونل', () {
    String controller() => read('lib/vpn/vpn_controller.dart');

    test('byte counters and log messages cannot mark a connection verified', () {
      final String text = controller();
      expect(text.contains('grownRx >= grownTx'), isFalse);
      expect(text.contains('return _coreReportsWorkingTunnel'), isFalse);
      expect(text.contains('Future<bool> _trafficReturns('), isTrue);
      expect(text.contains('VerifiedProbe.check'), isTrue);
    });

    test('verification uses HTTPS and an explicit proxy, without redirects', () {
      final String text = read('lib/vpn/verified_probe.dart');
      expect(text.contains('https://cp.cloudflare.com/generate_204'), isFalse);
      expect(text.contains('https://www.gstatic.com/generate_204'), isTrue);
      expect(text.contains('findProxy'), isTrue);
      expect(text.contains('request.followRedirects = false'), isTrue);
      expect(text.contains('badCertificateCallback'), isFalse);
    });
  });

  group('دور ۳۱ — منو و ظاهر', () {
    test('حالت انتخاب سرور دستی جایی در رابط کاربری نیست', () {
      for (final String path in <String>[
        'lib/ui/pages/connect_page.dart',
        'lib/ui/pages/settings_page.dart',
        'lib/ui/shell/app_shell.dart',
      ]) {
        final String text = read(path);
        expect(text.contains('انتخاب دستی'), isFalse, reason: path);
        expect(text.contains('SelectionMode.manual'), isFalse, reason: path);
      }
      final String models = read('lib/models/models.dart');
      expect(models.contains('SelectionModeList.visible'), isTrue);
      final int visibleAt =
          models.indexOf('static const List<SelectionMode> visible');
      final int visibleEnd = models.indexOf('];', visibleAt);
      final String visibleBody =
          models.substring(visibleAt, visibleEnd);
      expect(visibleBody.contains('SelectionMode.manual'), isFalse);
      expect(models.contains('_withoutManual'), isTrue);
    });

    test('منوی خروج برنامه نمایش داده نمی شود', () {
      final String shell = read('lib/ui/widgets/shell_widgets.dart');
      final String appShell = read('lib/ui/shell/app_shell.dart');
      expect(shell.contains("label: 'خروج'"), isFalse);
      expect(appShell.contains("label: 'خروج'"), isFalse);
      expect(appShell.contains('ExitPage('), isFalse);
    });

    test('صفحه های اصلی پوسته مدرن و ریسپانسیو هستند', () {
      for (final String path in <String>[
        'lib/ui/pages/device_page.dart',
        'lib/ui/pages/account_page.dart',
      ]) {
        final String text = read(path);
        expect(text.contains('GlassCard'), isTrue, reason: path);
        expect(text.contains('SectionHeader'), isTrue, reason: path);
        expect(text.contains('LayoutBuilder'), isTrue, reason: path);
      }
      final String device = read('lib/ui/pages/device_page.dart');
      expect(device.contains('LiveDateTimeLine'), isFalse);
      final String connect = read('lib/ui/pages/connect_page.dart');
      expect(connect.contains('GlassCard'), isTrue);
      expect(connect.contains('LayoutBuilder'), isTrue);
      expect(connect.contains('LiveDateTimeLine'), isTrue);
    });
  });

  group('حذف نرم افزار', () {
    test('پوشه نصب کاملا برداشته می شود، نه فقط فایل های نصب شده', () {
      final String iss = read('installer/umbrella.iss');
      expect(iss.contains('RemoveInstallFolder'), isTrue);
      expect(iss.contains('Wait-Process'), isTrue);
      expect(iss.contains('Remove-Item -LiteralPath'), isTrue);
      expect(iss.contains('Set-Location'), isTrue);
      expect(iss.contains('GetFolderPath'), isTrue);
      expect(iss.contains('PsQuote'), isTrue);
    });
  });

  group('یکدستی اندازه های رابط کاربری', () {
    test('مقیاس اندازه ها در یک کلاس واحد تعریف شده', () {
      final String theme = read('lib/core/theme.dart');
      expect(theme.contains('class AppMetrics'), isTrue);
      for (final String token in <String>[
        'space1',
        'space2',
        'space3',
        'space4',
        'space5',
        'space6',
        'radiusSm',
        'radiusMd',
        'radiusLg',
        'radiusXl',
        'radiusXxl',
        'controlHeight',
        'controlHeightSmall',
        'controlHeightLarge',
        'iconButton',
        'navItemHeight',
        'titleBarHeight',
        'windowButtonWidth',
        'breakpointNav',
        'breakpointNavWide',
        'breakpointColumns',
        'maxContentWidth',
      ]) {
        expect(theme.contains('static const double $token'), isTrue,
            reason: 'AppMetrics.$token باید تعریف شود');
      }
      expect(
        RegExp('static const double controlHeight = 52').hasMatch(theme),
        isTrue,
      );
      expect(
        RegExp('static const double controlHeightSmall = minTouchTarget').hasMatch(theme),
        isTrue,
      );
      expect(
        RegExp('static const double controlHeightLarge = 56').hasMatch(theme),
        isTrue,
      );
      expect(
        RegExp('static const double titleBarHeight = 54').hasMatch(theme),
        isTrue,
      );
      expect(
        RegExp('static const double windowButtonWidth = 48').hasMatch(theme),
        isTrue,
      );
      expect(
        RegExp('static const EdgeInsets pagePadding = EdgeInsets.all\\(space6\\)')
            .hasMatch(theme),
        isTrue,
      );
      expect(
        RegExp('static const EdgeInsets cardPadding = EdgeInsets.all\\(space5\\)')
            .hasMatch(theme),
        isTrue,
      );
    });

    test('همه صفحه ها و ویجت های رابط از مقیاس اندازه استفاده می کنند', () {
      final List<String> files = Directory('lib/ui')
          .listSync(recursive: true)
          .whereType<File>()
          .map((File f) => f.path)
          .where((String path) => path.endsWith('.dart'))
          .toList();
      expect(files, isNotEmpty);
      for (final String path in files) {
        final String text = read(path);
        final bool hasSizes = RegExp(
          r'SizedBox|EdgeInsets|fontSize|BorderRadius|width:|height:',
        ).hasMatch(text);
        if (!hasSizes) continue;
        expect(text.contains('AppMetrics.'), isTrue,
            reason: '$path باید از AppMetrics استفاده کند');
      }
    });

    test('عدد اندازه خام در رابط کاربری نمانده است', () {
      final RegExp raw = RegExp(
        r'(SizedBox\(\s*(width|height):\s*[0-9.]+|'
        r'EdgeInsets\.(all|only|fromLTRB|symmetric)\([^)]*[0-9]|'
        r'BorderRadius\.circular\([0-9.]+\)|'
        r'fontSize:\s*[0-9.]+)',
      );
      final RegExp tokens = RegExp(r'AppMetrics\.\w+');
      final List<String> files = Directory('lib/ui')
          .listSync(recursive: true)
          .whereType<File>()
          .map((File f) => f.path)
          .where((String path) => path.endsWith('.dart'))
          .toList();
      for (final String path in files) {
        final String text = read(path).replaceAll(tokens, 'AppMetrics');
        final Iterable<RegExpMatch> matches = raw.allMatches(text);
        expect(
          matches.length,
          0,
          reason: '$path: '
              '${matches.map((RegExpMatch m) => m.group(0)).join(' | ')}',
        );
      }
    });

    test('نوار کناری واقعا ریسپانسیو است، نه فقط ادعا', () {
      final String theme = read('lib/core/theme.dart');
      final int minWindow = int.parse(
        RegExp(r'preferredMinimum = Size\((\d+),')
            .firstMatch(read('lib/platform/services.dart'))!
            .group(1)!,
      );
      final int navBreak = int.parse(
        RegExp('static const double breakpointNav = (\\d+)')
            .firstMatch(theme)!
            .group(1)!,
      );
      final int navWideBreak = int.parse(
        RegExp('static const double breakpointNavWide = (\\d+)')
            .firstMatch(theme)!
            .group(1)!,
      );
      expect(navBreak, greaterThan(minWindow),
          reason: 'مرز نوار کناری باید بالای کمینه پنجره باشد');
      expect(navWideBreak, greaterThan(navBreak));
      expect(navBreak, 840);
      expect(navWideBreak, 1120);
      expect(theme.contains('static const double breakpointPhone = 600'), isTrue);
      expect(theme.contains('static const double breakpointCompact = 520'), isTrue);
      expect(theme.contains('static const double breakpointGrid = 640'), isTrue);
      expect(theme.contains('static const double breakpointColumns = 720'), isTrue);
      expect(theme.contains('static const double minTouchTarget = 48'), isTrue);
      expect(theme.contains('responsivePagePadding'), isTrue);
      final String nav = read('lib/ui/widgets/shell_widgets.dart');
      expect(nav.contains('navWidthCompact'), isTrue);
      expect(nav.contains('navWidthMedium'), isTrue);
      expect(nav.contains('navWidthWide'), isTrue);
    });

    test('محتوا در پنجره های پهن زیر حداکثر پهنا می ماند', () {
      final String shell = read('lib/ui/shell/app_shell.dart');
      expect(shell.contains('maxContentWidth'), isTrue);
      expect(shell.contains('Center('), isTrue);
    });

    test('نسخه در همه صفحه ها از یک عدد خوانده می شود', () {
      for (final String path in <String>[
        'lib/ui/pages/landing_page.dart',
        'lib/ui/pages/login_page.dart',
        'lib/ui/widgets/shell_widgets.dart',
      ]) {
        final String text = read(path);
        expect(text.contains('نسخه ۱٫۰٫۰'), isFalse, reason: path);
        expect(text.contains('AppConfig.versionLabel'), isTrue, reason: path);
      }
    });
  });

  group('درخواست های ۱۸گانه رابط ورود و منوها', () {
    test('۱. صفحه ورود از تم روشن و تاریک پوسته پیروی می کند', () {
      final String login = read('lib/ui/pages/login_page.dart');
      expect(login.contains('Theme.of(context)'), isTrue);
      expect(login.contains('AppTheme'), isTrue);
      expect(login.contains('darkTheme: Theme.of(context).brightness == Brightness.dark'), isTrue);
      expect(read('lib/ui/shell/app_shell.dart').contains('darkTheme: Theme.of(context).brightness == Brightness.dark'), isTrue);
    });

    test('ورودی شماره تلفن صریحاً چپ به راست است', () {
      final String login = read('lib/ui/pages/login_page.dart');
      expect(login.contains('textDirection: TextDirection.ltr'), isTrue);
      expect(login.contains('textAlign: TextAlign.left'), isTrue);
    });

    test('متن های جست و جو و دعوت کانال فارسی و بدون نیم فاصله هستند', () {
      final String contentFilter =
          read('lib/ui/widgets/content_control.dart');
      expect(contentFilter.contains('search domain...'), isFalse);
      expect(contentFilter.contains('جست وجوی دامنه'), isTrue);
      final String channelDialog =
          read('lib/ui/widgets/telegram_channel_dialog.dart');
      expect(channelDialog.contains('به روز رسانی ها'), isTrue);
      expect(channelDialog.contains('\u200C'), isFalse);
    });

    test('ورودی های تعرفه دلخواه رقم فارسی نشان می دهند و محاسبه دقیق می ماند', () {
      final String account = read('lib/ui/pages/account_page.dart');
      expect(
        account.contains('TextEditingController(text: Fa.num(terms.minDays))'),
        isTrue,
      );
      expect(account.contains("Fa.num(terms.minGb).replaceAll('.', '٫')"), isTrue);
      expect(account.contains('Fa.toEn(days.text)'), isTrue);
      expect(account.contains("replaceAll('٫', '.')"), isTrue);
    });

    test('نشانی ها و شناسه های فنی در نمایش فارسی دقیق می مانند', () {
      final String common = read('lib/ui/widgets/common.dart');
      expect(common.contains('this.technicalValue = false'), isTrue);
      expect(
        common.contains('technicalValue ? value : Fa.num(value)'),
        isTrue,
      );
      final String device = read('lib/ui/pages/device_page.dart');
      expect(device.contains('value: _technicalAddress(device.localIp)'), isTrue);
      expect(device.contains('technicalValue: hasLocalIp'), isTrue);
      final String account = read('lib/ui/pages/account_page.dart');
      expect(account.contains('technicalValue: true'), isTrue);
      expect(account.contains('value: account.telegramId'), isTrue);
      expect(account.contains('value: account.wgIpv4'), isFalse);
      expect(account.contains('value: account.awgIpv4'), isFalse);
      final String login = read('lib/ui/pages/login_page.dart');
      expect(login.contains('auth.gatewayHost,'), isTrue);
      expect(login.contains('textDirection: TextDirection.ltr'), isTrue);
      expect(login.contains("Fa.num('نشانی فعلی درگاه:"), isFalse);
      final String vpn = read('lib/vpn/vpn_controller.dart');
      expect(vpn.contains(r"'آی پی خروجی: ${_geo.ip}'"), isTrue);
      final String models = read('lib/models/models.dart');
      expect(models.contains(r"buffer.write(' | نشانی داخلی: $localIp');"), isTrue);
      expect(models.contains('Fa.num(localIp)'), isFalse);
    });

    test('۲. فوتر حقوق محفوظ از صفحات ورود و معرفی حذف شده است', () {
      expect(read('lib/ui/pages/landing_page.dart').contains('حقوق محفوظ'), isFalse);
      expect(read('lib/ui/pages/about_page.dart').contains('حقوق محفوظ'), isFalse);
    });

    test('۳. کد ورود پس از تکمیل شش رقم خودکار تایید می شود', () {
      final String login = read('lib/ui/pages/login_page.dart');
      expect(login.contains('_onCodeChanged'), isTrue);
      expect(login.contains('value.length != 6'), isTrue);
      expect(login.contains('await auth.verifyCode(value)'), isTrue);
    });

    test('۴. ورود ناموفق پیام امنیتی دقیق و دکمه دستگاه من دارد', () {
      final String gateway = read('../Telegram-BOT/Core/App/App-Gateway.php');
      expect(gateway.contains('اگر این تلاش از طرف شما نبود، کد تأیید را برای کسی نفرستید و از «📱دستگاه من» در منوی خدمات ربات، دستگاه های ناشناس را حذف کنید.'), isTrue);
      expect(gateway.contains("'text' => '📱 دستگاه من'"), isTrue);
    });

    test('۵. IP در پیام های ورود تلگرام فارسی سازی می شود', () {
      final String gateway = read('../Telegram-BOT/Core/App/App-Gateway.php');
      expect(gateway.contains('آی پی:'), isTrue);
      expect(gateway.contains('Helper::toPersian(\$IP)'), isTrue);
    });

    test('۶. تایید دستگاه و فیلتر اعلان لغو مجوز کهنه اتمیک است', () {
      final String gateway = read('../Telegram-BOT/Core/App/App-Gateway.php');
      expect(gateway.contains('Database::getInstance()->transaction'), isTrue);
      expect(gateway.contains('FOR UPDATE'), isTrue);
      expect(gateway.contains("str_contains(\$Notice, 'مجوز این دستگاه لغو شد')"), isTrue);
    });

    test('۷. زیر پیام حساب آمبرلا منوی اصلی ناخواسته قرار نمی گیرد', () {
      final String link = read('../Telegram-BOT/Bot/App-Link.php');
      expect(link.contains("Menu::section('👤', 'حساب کاربری'"), isTrue);
      expect(link.contains('TelegramClient::inlineKeyboard(\$Rows)'), isTrue);
      expect(link.contains('main_menu'), isFalse);
      expect(link.contains("['inline_keyboard' => []]"), isTrue);
    });

    test('۸. کارت اتصال دست کم به اندازه تمام فضای صفحه است', () {
      final String page = read('lib/ui/pages/connect_page.dart');
      expect(page.contains('minHeight: (constraints.maxHeight - pagePad.vertical)'), isTrue);
      expect(page.contains('padding: pagePad'), isTrue);
      expect(page.contains('responsivePagePadding(context)'), isTrue);
      expect(page.contains('LayoutBuilder('), isTrue);
    });

    test('۹. نام آمبرلا در سمت چپ نوار عنوان قرار گرفته است', () {
      final String shell = read('lib/ui/widgets/shell_widgets.dart');
      final String bar = shell.substring(shell.indexOf('class TitleBar'), shell.indexOf('class _HeaderIconButton'));
      expect(bar.indexOf('Fa.num(AppConfig.appName)'), greaterThan(bar.indexOf('onToggleTheme')));
    });

    test('۱۰. اجرای CLI مسیر اجرایی و آرگومان ها را جدا و امن می فرستد', () {
      final String cli = read('lib/vpn/cli_session.dart');
      expect(cli.contains('title,'), isTrue);
      expect(cli.contains('...file.args,'), isTrue);
      expect(cli.contains('file.exe,'), isTrue);
      expect(cli.contains('File(file.exe).existsSync()'), isTrue);
      expect(cli.contains('_quote('), isFalse);
      expect(cli.contains('final String command ='), isFalse);
    });

    test('پس از نصب به روزرسانی شماره موبایل در فرم ورود باقی می ماند', () {
      final String auth = read('lib/state/auth_controller.dart');
      expect(auth.contains("_phone = _store.read(StoreKeys.lastPhone) ?? ''"), isTrue);
      expect(auth.contains('await _store.write(StoreKeys.lastPhone, phone);'), isTrue);
    });

    test('۱۱. IP دستگاه از صفحه اتصال حذف و پرچم کنار متن اتصال است', () {
      final String page = read('lib/ui/pages/connect_page.dart');
      expect(page.contains('FlagView(code: flagCode'), isTrue);
      expect(page.contains('vpn.geo.ip == ip'), isFalse);
      expect(page.contains('آی پی اتصال'), isFalse);
    });

    test('۱۲. تاریخ و ساعت از صفحه دستگاه من حذف شده است', () {
      expect(read('lib/ui/pages/device_page.dart').contains('LiveDateTimeLine'), isFalse);
    });

    test('۱۳. منوی وضعیت اتصال حذف و آمار به صفحه اتصال منتقل شده است', () {
      final String shell = read('lib/ui/shell/app_shell.dart');
      final String page = read('lib/ui/pages/connect_page.dart');
      expect(shell.contains('ConnectionPage('), isFalse);
      expect(shell.contains("label: 'وضعیت اتصال'"), isFalse);
      for (final String label in <String>['پینگ', 'مدت اتصال', 'دریافتی', 'ارسالی']) {
        expect(page.contains(label), isTrue, reason: label);
      }
    });

    test('۱۴. حساب لینک ربات رسمی دارد و دکمه خروج حساب ندارد', () {
      final String account = read('lib/ui/pages/account_page.dart');
      expect(account.contains('https://t.me/UmbrellaVPN_BOT'), isTrue);
      expect(account.contains('signOut('), isFalse);
      expect(account.contains('renewalDueAt(_now)'), isTrue);
      expect(account.contains('account-renewal-notice'), isTrue);
      expect(account.contains('account-active-subscription'), isTrue);
      expect(account.contains('TabBar('), isTrue);
      expect(account.contains('TabBarView('), isTrue);
      expect(account.contains('account-section-tabs'), isTrue);
      expect(account.contains('_buildAccountRail()'), isFalse);
      expect(account.contains('_buildCompactSectionPicker()'), isFalse);
      expect(account.contains('account.panelId'), isFalse);
    });

    test('۱۵. تنظیمات مدرن و شش بخشی است و ارجاع درباره در آن نیست', () {
      final String settings = read('lib/ui/pages/settings_page.dart');
      expect(settings.contains('class _Section'), isTrue);
      expect(settings.contains('enum SettingsCategory'), isTrue);
      expect(settings.contains('class _CategoryNavTile'), isTrue);
      expect(settings.contains('class _ThemeCardSelector'), isTrue);
      expect(settings.contains("'عمومی'"), isTrue);
      expect(settings.contains("'زنجیره'"), isFalse);
      expect(settings.contains('SettingsCategory.navigationItems'), isTrue);
      expect(settings.contains("'امنیت بیشتر و رفع مسدودیت'"), isFalse);
      final String shell = read('lib/ui/shell/app_shell.dart');
      final String quick = read('lib/ui/widgets/quick_connection_panel.dart');
      expect(shell.contains('SettingsCategory.chain'), isFalse);
      expect(quick.contains('quick-chain-settings'), isFalse);
      expect(quick.contains('quick-extra-security'), isFalse);
      expect(quick.contains('quick-proxy-unblocker'), isFalse);
      expect(settings.contains("'مسیریابی'"), isTrue);
      expect(settings.contains("'دی ان اس'"), isTrue);
      expect(settings.contains("'ورودی'"), isTrue);
      expect(settings.contains("'ترفندهای اتصال امن'"), isTrue);
      expect(settings.contains('GlassCard'), isTrue);
      expect(settings.contains('درباره'), isFalse);
    });

    test('۱۶. منوی به روزرسانی آخر است و نوار درصد دارد', () {
      final String shell = read('lib/ui/shell/app_shell.dart');
      expect(shell.indexOf("label: 'به روز رسانی'"), greaterThan(shell.indexOf("label: 'درباره'")));
      expect(read('lib/ui/pages/updates_page.dart').contains('ProgressLine('), isTrue);
      expect(read('lib/ui/widgets/common.dart').contains('Fa.percent(value * 100)'), isTrue);
    });

    test('۱۷. صفحه درباره از کارت های مدرن استفاده می کند', () {
      final String about = read('lib/ui/pages/about_page.dart');
      expect(about.contains('GlassCard'), isTrue);
      expect(about.contains('LayoutBuilder'), isTrue);
    });

    test('۱۸. منوی خروج کل برنامه از پوسته حذف شده است', () {
      final String shell = read('lib/ui/shell/app_shell.dart');
      final String nav = read('lib/ui/widgets/shell_widgets.dart');
      expect(shell.contains("label: 'خروج'"), isFalse);
      expect(shell.contains('ExitPage('), isFalse);
      expect(nav.contains('exitIndex'), isFalse);
    });

    test('۱۹. سلب مسئولیت اشخاص ثالث حذف شده و عبارات و اعداد فارسی بدون نیم فاصله اند', () {
      final String connect = read('lib/ui/pages/connect_page.dart');
      expect(connect.contains('اشخاص ثالث'), isFalse);
      expect(connect.contains('سلب مسئولیت'), isFalse);
      expect(File('lib/ui/widgets/emergency_list.dart').existsSync(), isFalse);
      expect(read('lib/ui/widgets/bypass_control.dart').contains('وی پی ان'), isTrue);
      expect(read('lib/ui/pages/settings_page.dart').contains('وی پی ان'), isTrue);

      for (final String dirName in <String>['lib/ui', 'lib/vpn', 'lib/state']) {
        for (final FileSystemEntity ent
            in Directory(dirName).listSync(recursive: true)) {
          if (ent is! File || !ent.path.endsWith('.dart')) continue;
          final String text = ent.readAsStringSync();
          expect(
            text.contains('\u200c'),
            isFalse,
            reason: '${ent.path} نباید نیم فاصله داشته باشد',
          );
        }
      }
    });

    test('۲۰. سنجش سلامت و پینگ زنده حالت پروکسی محلی و رجیستری ویندوز بی خطا هستند', () {
      final String vpn = read('lib/vpn/vpn_controller.dart');
      expect(vpn.contains('!_activePlanTun'), isTrue);
      expect(vpn.contains('if (_probeProxyPort > 0) {\n      await _measureLiveLink();'), isTrue);
      expect(vpn.contains('TunnelProbe.openLink(\n        port,\n        proxyUser: _probeProxyUser,'), isTrue);

      final String sysOps = read('packages/umbrella_native/windows/system_ops.cpp');
      expect(sysOps.contains('server_type == REG_SZ'), isTrue);
      expect(sysOps.contains('ContainsWideInsensitive(server, L"127.0.0.1:")'), isTrue);
      expect(sysOps.contains('disable_status != ERROR_SUCCESS'), isTrue);
      expect(sysOps.contains('if (hidden) {\n    flags |= CREATE_NO_WINDOW;\n  }'), isTrue);
      expect(sysOps.contains('std::find(buffer, buffer + max_chars'), isTrue);

      final String winWindow = read('windows/runner/win32_window.cpp');
      expect(winWindow.contains('GetDpiForWindowSafe'), isFalse);

      final String scannerCpp = read('packages/umbrella_native/windows/security_scanner.cpp');
      expect(scannerCpp.contains('std::find(buf, buf + max_chars'), isTrue);
      expect(scannerCpp.contains('std::find(wptr, wptr + max_chars'), isTrue);

      final String utilsDart = read('lib/core/utils.dart');
      expect(utilsDart.contains("'0931'"), isFalse);
      expect(utilsDart.contains("'0932'"), isFalse);
      expect(utilsDart.contains("'0934'"), isFalse);

      final String httpsProxy = read('lib/vpn/https_ad_filter_proxy.dart');
      expect(httpsProxy.contains('if (buffered.wasChunked)'), isTrue);

      final int waitPortsAt = vpn.indexOf('Future<bool> _waitForPorts(');
      final String waitPortsBody = vpn.substring(waitPortsAt, waitPortsAt + 420);
      expect(waitPortsBody.contains('await _heldPorts(ports)'), isTrue);
      final int failAt = vpn.indexOf('Future<void> _failAndCleanup(');
      final String failBody = vpn.substring(failAt, failAt + 450);
      expect(failBody.contains('await _stopHttpsFilterProxy();'), isTrue);
    });
  });
}
