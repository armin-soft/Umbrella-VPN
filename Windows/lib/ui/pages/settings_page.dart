import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/persian.dart';
import '../../core/theme.dart';
import '../../core/ui_formatters.dart';
import '../../models/models.dart';
import '../../state/auth_controller.dart';
import '../../state/settings_controller.dart';
import '../../state/power_controller.dart';
import '../../state/toast_controller.dart';
import '../../vpn/https_ad_filter_proxy.dart';
import '../../vpn/vpn_controller.dart';
import '../widgets/app_route_dialog.dart';
import '../widgets/common.dart';
import '../widgets/bypass_control.dart';
import '../widgets/lan_sharing_dialog.dart';
import '../widgets/security_shield_dialog.dart';

enum SettingsCategory {
  general,
  routing,
  dns,
  inbound,
  tlsTricks,
  battery;

  static const List<SettingsCategory> navigationItems = <SettingsCategory>[
    SettingsCategory.general,
    SettingsCategory.routing,
    SettingsCategory.dns,
    SettingsCategory.inbound,
    SettingsCategory.tlsTricks,
    SettingsCategory.battery,
  ];
}

extension SettingsCategoryX on SettingsCategory {
  String get title {
    switch (this) {
      case SettingsCategory.general:
        return 'عمومی';
      case SettingsCategory.battery:
        return 'باتری لپ تاپ';
      case SettingsCategory.routing:
        return 'مسیریابی';
      case SettingsCategory.dns:
        return 'دی ان اس';
      case SettingsCategory.inbound:
        return 'ورودی';
      case SettingsCategory.tlsTricks:
        return 'ترفندهای اتصال امن';
    }
  }

  String get listSubtitle {
    switch (this) {
      case SettingsCategory.general:
        return 'پوسته برنامه، سینی سیستم، اتصال خودکار و گزارش ها';
      case SettingsCategory.battery:
        return 'کاهش مصرف پس زمینه هنگام استفاده از باتری';
      case SettingsCategory.routing:
        return 'آی پی نسخه ۶، سایت های مستقیم و تفکیک برنامه ها';
      case SettingsCategory.dns:
        return 'سرورهای دی ان اس اصلی و مستقیم و دی ان اس مجازی';
      case SettingsCategory.inbound:
        return 'تونل کامل، تنظیمات ورودی و اشتراک در شبکه محلی';
      case SettingsCategory.tlsTricks:
        return 'تکه تکه سازی بسته ها، مبهم سازی نام سرور و لایه پرکننده';
    }
  }

  String get detailSubtitle {
    switch (this) {
      case SettingsCategory.general:
        return 'پوسته برنامه، رفتار پنجره و سینی سیستم، انتخاب خودکار سرور، اعلان ها و گزارش ها';
      case SettingsCategory.battery:
        return 'مدیریت مصرف برنامه هنگام کار با باتری لپ تاپ';
      case SettingsCategory.routing:
        return 'قوانین توکار، آی پی نسخه ۶، سایت های مستقیم و تفکیک برنامه ها';
      case SettingsCategory.dns:
        return 'سرورهای دی ان اس اصلی و مستقیم، شیوه انتخاب نشانی و دی ان اس مجازی';
      case SettingsCategory.inbound:
        return 'تنظیمات تونل کامل، پروکسی محلی و اشتراک اتصال در شبکه محلی';
      case SettingsCategory.tlsTricks:
        return 'تکه تکه سازی بسته ها، درهم سازی حروف نام سرور و لایه گذاری برای عبور از محدودیت ها';
    }
  }

  IconData get icon {
    switch (this) {
      case SettingsCategory.general:
        return Icons.tune_rounded;
      case SettingsCategory.battery:
        return Icons.battery_saver_rounded;
      case SettingsCategory.routing:
        return Icons.alt_route_rounded;
      case SettingsCategory.dns:
        return Icons.dns_rounded;
      case SettingsCategory.inbound:
        return Icons.settings_input_component_rounded;
      case SettingsCategory.tlsTricks:
        return Icons.enhanced_encryption_rounded;
    }
  }

  Color accentColor(UmbrellaColors colors) {
    switch (this) {
      case SettingsCategory.general:
        return colors.primary;
      case SettingsCategory.battery:
        return colors.success;
      case SettingsCategory.routing:
        return colors.info;
      case SettingsCategory.dns:
        return colors.success;
      case SettingsCategory.inbound:
        return colors.primary;
      case SettingsCategory.tlsTricks:
        return colors.warning;
    }
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.initialSection});

  final SettingsCategory? initialSection;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  SettingsCategory? _section;
  bool _httpsCaBusy = false;
  @override
  void initState() {
    super.initState();
    _section = widget.initialSection;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      final VpnController vpn = context.read<VpnController>();
      final SettingsController settings = context.read<SettingsController>();
      unawaited(() async {
        final bool wasTrusted = vpn.httpsCaTrusted;
        final bool nowTrusted = await vpn.refreshHttpsCaStatus();
        if (!wasTrusted &&
            nowTrusted &&
            settings.settings.httpsAdFilter &&
            vpn.status.active) {
          vpn.scheduleLiveReload();
        }
      }());
    }
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSection != widget.initialSection) {
      _section = widget.initialSection;
    }
  }

  Future<void> _applyRuntime(
    VpnController vpn,
    Future<void> Function() action,
  ) async {
    await action();
    if (vpn.status.active) {
      vpn.scheduleLiveReload();
    }
  }

  Future<void> _editTextValue({
    required String title,
    required String label,
    required String initialValue,
    String hint = '',
    bool numericOnly = false,
    String? Function(String value)? validator,
    required Future<void> Function(String value) onSubmit,
  }) async {
    final String? result = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => _ValueInputDialog(
        title: title,
        label: label,
        initialValue: initialValue,
        hint: hint,
        numericOnly: numericOnly,
        validator: validator,
      ),
    );
    if (result == null || !mounted) {
      return;
    }
    try {
      await onSubmit(result);
    } on FormatException catch (error) {
      if (mounted) {
        context.read<ToastController>().error(error.message, title);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final SettingsController settings = context.watch<SettingsController>();
    final VpnController vpn = context.read<VpnController>();
    final bool isLaptop = context.select<PowerController?, bool>(
      (power) => power?.isLaptop == true,
    );
    final bool batterySaving = context.select<PowerController?, bool>(
      (power) => power?.active == true,
    );
    final ToastController toasts = context.read<ToastController>();
    final AppSettings cfg = settings.settings;

    if (_section == null) {
      return _buildRootMenu(context, colors, cfg, isLaptop);
    }

    final SettingsCategory active =
        _section == SettingsCategory.battery && !isLaptop
        ? SettingsCategory.general
        : _section!;
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
        SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
            DismissIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              setState(() => _section = null);
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: Padding(
            padding: AppMetrics.responsivePagePadding(context),
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final double scale = MediaQuery.textScalerOf(context)
                    .scale(1)
                    .clamp(1.0, 2.0)
                    .toDouble();
                final bool compactHeight = constraints.maxHeight < 500 * scale;
                final Widget heading = PageHeader(
                  title: active.title,
                  eyebrow: 'بخش تنظیمات',
                  premium: true,
                  subtitle: active.detailSubtitle,
                  icon: active.icon,
                  actions: <Widget>[
                    OutlinedButton.icon(
                      key: const ValueKey<String>('settings-back-button'),
                      onPressed: withUiClick(
                        context,
                        () => setState(() => _section = null),
                      ),
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        size: AppMetrics.iconSm,
                      ),
                      label: const Text('بازگشت به تنظیمات'),
                    ),
                  ],
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (compactHeight)
                      Flexible(child: SingleChildScrollView(child: heading))
                    else
                      heading,
                    const SizedBox(height: AppMetrics.space4),
                    Expanded(
                      child: SingleChildScrollView(
                        key: ValueKey<String>('settings-detail-${active.name}'),
                        child: _buildCategoryContent(
                          context: context,
                          category: active,
                          colors: colors,
                          settings: settings,
                          vpn: vpn,
                          toasts: toasts,
                          cfg: cfg,
                          batterySaving: batterySaving,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmResetAllSettings() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('بازنشانی همه تنظیمات'),
        content: const Text(
          'همه تنظیمات به حالت پیش فرض برگردند؟',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('انصراف'),
          ),
          FilledButton(
            key: const ValueKey<String>('settings-reset-all-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('بازنشانی'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await context.read<SettingsController>().resetToDefaults();
    if (!mounted) return;
    final VpnController vpn = context.read<VpnController>();
    if (vpn.status.active) vpn.scheduleLiveReload();
    context.read<ToastController>().success(
      'همه تنظیمات به حالت پیش فرض برگشت',
    );
  }

  Widget _buildRootMenu(
    BuildContext context,
    UmbrellaColors colors,
    AppSettings cfg,
    bool isLaptop,
  ) {
    final List<SettingsCategory> categories = SettingsCategory.navigationItems
        .where((category) => category != SettingsCategory.battery || isLaptop)
        .toList(growable: false);
    return SingleChildScrollView(
      key: const PageStorageKey<String>('settings-root-scroll'),
      padding: AppMetrics.responsivePagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const PageHeader(
            title: 'تنظیمات',
            eyebrow: 'مرکز تنظیمات',
            premium: true,
            subtitle: 'پیکربندی عمومی، مسیریابی، دی ان اس، ورودی و ترفندهای اتصال امن',
            icon: Icons.settings_rounded,
            actions: <Widget>[SecurityStatusBadge()],
          ),
          const SizedBox(height: AppMetrics.space4),
          GlassCard(
            radius: AppMetrics.radiusXl,
            padding: const EdgeInsets.symmetric(vertical: AppMetrics.space2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int i = 0; i < categories.length; i++) ...<Widget>[
                  if (i > 0)
                    Divider(
                      height: AppMetrics.space1,
                      indent: AppMetrics.space9,
                      endIndent: AppMetrics.space4,
                      color: colors.border,
                    ),
                  _CategoryNavTile(
                    category: categories[i],
                    badge: _categoryBadge(context, categories[i], cfg),
                    onTap: () {
                      playUiClick(context);
                      setState(() => _section = categories[i]);
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppMetrics.space4),
          OutlinedButton.icon(
            key: const ValueKey<String>('settings-reset-all-button'),
            onPressed: withUiClick(context, _confirmResetAllSettings),
            icon: const Icon(
              Icons.settings_backup_restore_rounded,
              size: AppMetrics.iconSm,
            ),
            label: const Text('بازنشانی همه تنظیمات به پیش فرض'),
          ),
        ],
      ),
    );
  }

  String? _categoryBadge(
    BuildContext context,
    SettingsCategory category,
    AppSettings cfg,
  ) {
    switch (category) {
      case SettingsCategory.general:
        return null;
      case SettingsCategory.battery:
        return cfg.batteryOptimization ? 'روشن' : 'خاموش';
      case SettingsCategory.routing:
        final bool hasBypass = context.select<AuthController?, bool>(
          (auth) =>
              (auth?.filter.bypassIran ?? false) ||
              (auth?.filter.bypassDomains.isNotEmpty ?? false),
        );
        final int activeApps = cfg.appRoutes
            .where((AppRouteRule r) => r.enabled)
            .length;
        if (activeApps > 0) {
          return Fa.num('$activeApps برنامه');
        }
        if (hasBypass) {
          return 'عبور مستقیم';
        }
        return 'ضد تبلیغات';
      case SettingsCategory.dns:
        return cfg.enableFakeDns ? 'دی ان اس مجازی' : null;
      case SettingsCategory.inbound:
        return cfg.allowConnectionFromLan
            ? 'تونل کامل · اشتراک روشن'
            : 'تونل کامل';
      case SettingsCategory.tlsTricks:
        return cfg.tlsTricks.anyEnabled ? 'فعال' : null;
    }
  }

  Widget _buildCategoryContent({
    required BuildContext context,
    required SettingsCategory category,
    required UmbrellaColors colors,
    required SettingsController settings,
    required VpnController vpn,
    required ToastController toasts,
    required AppSettings cfg,
    required bool batterySaving,
  }) {
    switch (category) {
      case SettingsCategory.battery:
        return _buildBatterySection(settings, cfg, batterySaving);
      case SettingsCategory.general:
        return _buildGeneralSection(
          context,
          colors,
          settings,
          vpn,
          toasts,
          cfg,
        );
      case SettingsCategory.routing:
        return _buildRoutingSection(
          context,
          colors,
          settings,
          vpn,
          toasts,
          cfg,
        );
      case SettingsCategory.dns:
        return _buildDnsSection(context, colors, settings, vpn, cfg);
      case SettingsCategory.inbound:
        return _buildInboundSection(context, colors, settings, vpn, cfg);
      case SettingsCategory.tlsTricks:
        return _buildTlsTricksSection(context, colors, settings, vpn, cfg);
    }
  }

  Widget _buildBatterySection(
    SettingsController settings,
    AppSettings cfg,
    bool active,
  ) {
    return _Section(
      icon: Icons.battery_saver_rounded,
      title: 'بهینه سازی باتری لپ تاپ',
      subtitle: 'فاصله سنجش سرعت و پینگ نمایشی بیشتر می شود؛ اتصال، پایش سلامت و اعلان ها حفظ می شوند.',
      children: <Widget>[
        ToggleRow(
          key: const ValueKey<String>('battery-optimization-toggle'),
          icon: Icons.battery_saver_rounded,
          title: 'بهینه سازی خودکار باتری',
          subtitle: !cfg.batteryOptimization
              ? 'خاموش است'
              : active
              ? 'اکنون فعال است'
              : 'روی باتری یا در حالت صرفه جویی سیستم فعال می شود',
          value: cfg.batteryOptimization,
          onChanged: settings.setBatteryOptimization,
        ),
      ],
    );
  }

  Widget _buildGeneralSection(
    BuildContext context,
    UmbrellaColors colors,
    SettingsController settings,
    VpnController vpn,
    ToastController toasts,
    AppSettings cfg,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _Section(
          icon: Icons.palette_rounded,
          title: 'حالت پوسته',
          subtitle: 'انتخاب رنگ بندی تیره، روشن یا هماهنگ با سیستم',
          children: <Widget>[
            _ThemeCardSelector(
              selected: cfg.theme,
              onChanged: settings.setTheme,
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.space5),
        _Section(
          icon: Icons.desktop_windows_rounded,
          title: 'دسکتاپ و اتصال خودکار',
          subtitle: 'شروع با سیستم، سینی سیستم و رفتار خودکار اتصال',
          children: <Widget>[
            ToggleRow(
              icon: Icons.rocket_launch_rounded,
              title: 'شروع هنگام ورود به سیستم',
              subtitle: 'اجرای خودکار آمبرلا پس از ورود به سیستم',
              value: cfg.startWithWindows,
              onChanged: settings.setStartWithWindows,
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.close_fullscreen_rounded,
              title: 'بستن به سینی سیستم',
              subtitle: 'فعال ماندن اتصال در کنار ساعت هنگام بستن پنجره',
              value: cfg.closeToTray,
              onChanged: settings.setCloseToTray,
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.speed_rounded,
              title: 'نمایش سرعت در سینی سیستم',
              subtitle: 'نمایش سرعت زنده دریافت و ارسال کنار ساعت',
              value: cfg.showSpeedInTray,
              onChanged: settings.setShowSpeedInTray,
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.bolt_rounded,
              title: 'اتصال خودکار در شروع برنامه',
              subtitle: 'برقراری خودکار اتصال به محض باز شدن آمبرلا',
              value: cfg.autoConnect,
              onChanged: settings.setAutoConnect,
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.cleaning_services_rounded,
              title: 'آزادسازی خودکار پورت ها',
              subtitle: 'بستن پردازش های مانده روی پورت هسته پیش از اتصال',
              value: cfg.freeCorePorts,
              onChanged: settings.setFreeCorePorts,
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.space5),
        _Section(
          icon: Icons.notifications_active_rounded,
          title: 'اعلان ها و صدا',
          subtitle: 'پیام های سیستم، صداها و جلوه های صفحه اتصال',
          children: <Widget>[
            ToggleRow(
              icon: Icons.notifications_active_rounded,
              title: 'اعلان های سیستم',
              subtitle: 'نمایش اعلان های کوتاه برای تغییر وضعیت اتصال و حساب',
              value: cfg.notificationsEnabled,
              onChanged: settings.setNotifications,
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.volume_up_rounded,
              title: 'صداهای برنامه',
              subtitle: 'پخش صدا برای منوها، کنترل ها، اعلان ها و وضعیت اتصال',
              value: cfg.soundEnabled,
              onChanged: settings.setSound,
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.auto_awesome_rounded,
              title: 'جلوه مناسبت ها',
              subtitle:
                  'بارش برف یا باران تصویری و اعلان فقط در روز دقیق مناسبت',
              value: cfg.occasionEffects,
              onChanged: settings.setOccasionEffects,
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.music_note_rounded,
              title: 'صدای مناسبتی هنگام اتصال',
              subtitle: 'صدای نرم مخصوص مناسبت فقط هنگام اتصال پخش می شود',
              value: cfg.occasionSound,
              onChanged: settings.setOccasionSound,
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.space5),
        _Section(
          icon: Icons.build_rounded,
          title: 'عیب یابی',
          subtitle: 'سطح گزارش هسته و ابزارهای تعمیر شبکه',
          children: <Widget>[
            AnchoredSelectField<String>(
              label: 'سطح گزارش هسته',
              leadingIcon: Icons.receipt_long_rounded,
              value: CoreLogLevel.normalize(cfg.logLevel),
              options: const <SelectOption<String>>[
                SelectOption<String>(
                  value: 'warn',
                  label: 'هشدار (پیشنهادی)',
                  subtitle: 'سبک و بهینه برای استفاده روزمره',
                  icon: Icons.warning_amber_rounded,
                ),
                SelectOption<String>(
                  value: 'info',
                  label: 'اطلاعات',
                  subtitle: 'ثبت رویدادهای اصلی اتصال',
                  icon: Icons.info_outline_rounded,
                ),
                SelectOption<String>(
                  value: 'debug',
                  label: 'عیب یابی (۱۰ دقیقه)',
                  subtitle: 'جزئیات کامل با بازگشت خودکار به هشدار',
                  icon: Icons.bug_report_rounded,
                ),
                SelectOption<String>(
                  value: 'error',
                  label: 'فقط خطا',
                  subtitle: 'ثبت خطاهای بحرانی',
                  icon: Icons.error_outline_rounded,
                ),
              ],
              onChanged: (String level) =>
                  _applyRuntime(vpn, () => settings.setLogLevel(level)),
            ),
            const Divider(height: AppMetrics.space4),
            Wrap(
              spacing: AppMetrics.space2,
              runSpacing: AppMetrics.space2,
              children: <Widget>[
                ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: AppMetrics.controlHeightSmall,
                  ),
                  child: OutlinedButton.icon(
                    icon: const Icon(
                      Icons.settings_backup_restore_rounded,
                      size: AppMetrics.iconSm,
                    ),
                    label: const Text('تعمیر شبکه سیستم'),
                    onPressed: withUiClick(context, () async {
                      await vpn.restoreNetwork();
                      toasts.success('تنظیمات شبکه سیستم بازگردانی شد');
                    }),
                  ),
                ),
                if (!settings.elevated)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: AppMetrics.controlHeightSmall,
                    ),
                    child: FilledButton.icon(
                      icon: const Icon(
                        Icons.admin_panel_settings_rounded,
                        size: AppMetrics.iconSm,
                      ),
                      label: const Text('اجرا با دسترسی مدیر'),
                      onPressed: withUiClick(
                        context,
                        settings.requestElevation,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildRoutingSection(
    BuildContext context,
    UmbrellaColors colors,
    SettingsController settings,
    VpnController vpn,
    ToastController toasts,
    AppSettings cfg,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _Section(
          icon: Icons.route_rounded,
          title: 'قوانین مسیریابی',
          subtitle: 'عبور مستقیم شبکه محلی، دسته های کنترل محتوا و تنظیم آی پی نسخه ۶',
          children: <Widget>[
            AnchoredSelectField<Ipv6RouteMode>(
              label: 'حالت مسیریابی آی پی نسخه ۶',
              leadingIcon: Icons.language_rounded,
              value: cfg.ipv6RouteMode,
              options: <SelectOption<Ipv6RouteMode>>[
                for (final Ipv6RouteMode m in Ipv6RouteMode.values)
                  SelectOption<Ipv6RouteMode>(
                    value: m,
                    label: m.label,
                    subtitle: m.description,
                    icon: m.icon,
                  ),
              ],
              onChanged: (Ipv6RouteMode picked) =>
                  _applyRuntime(vpn, () => settings.setIpv6RouteMode(picked)),
            ),
            const Divider(height: AppMetrics.space4),
            ToggleRow(
              icon: Icons.lan_outlined,
              title: 'دور زدن شبکه محلی',
              subtitle:
                  'ارسال مستقیم ترافیک شبکه خانگی و اداری بدون عبور از تونل',
              value: cfg.bypassLan,
              onChanged: (bool v) =>
                  _applyRuntime(vpn, () => settings.setBypassLan(v)),
            ),
            const Divider(height: AppMetrics.space3),
            _buildHttpsAdFilterSection(
              context,
              colors,
              settings,
              vpn,
              toasts,
              cfg,
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.travel_explore_rounded,
              title: 'گشودن نشانی مقصد',
              subtitle: 'تبدیل نام دامنه به نشانی آی پی پیش از ارسال به خروجی',
              value: cfg.resolveDestination,
              onChanged: (bool v) =>
                  _applyRuntime(vpn, () => settings.setResolveDestination(v)),
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.speed_outlined,
              title: 'مسدودسازی کوئیک',
              subtitle:
                  'هدایت مرورگرها به اتصال پایدار برای جلوگیری از قطع و وصل',
              value: cfg.blockQuic,
              onChanged: (bool v) =>
                  _applyRuntime(vpn, () => settings.setBlockQuic(v)),
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.call_split_rounded,
              title: 'اتصال دوگانه',
              subtitle: 'مسیر پشتیبان با پروتکل دیگر روی همان سرور آماده می ماند تا تعویض سریع باشد',
              value: cfg.dualConnection,
              onChanged: (bool v) =>
                  _applyRuntime(vpn, () => settings.setDualConnection(v)),
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.shield_rounded,
              title: 'کلید قطع اضطراری',
              subtitle: 'با دیواره آتش سیستم، اگر تونل قطع شود اینترنت بیرون از تونل بسته می ماند؛ دسترسی مدیر لازم است (فعلا فقط ویندوز)',
              value: cfg.killSwitch,
              onChanged: (bool v) =>
                  _applyRuntime(vpn, () => settings.setKillSwitch(v)),
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.track_changes_rounded,
              title: 'مسدودسازی ردیاب و بدافزار در DNS',
              subtitle:
                  'دامنه های ردیاب، فیشینگ و بدافزار در سطح DNS بسته می شوند',
              value: cfg.dnsBlockTrackers,
              onChanged: (bool v) =>
                  _applyRuntime(vpn, () => settings.setDnsBlockTrackers(v)),
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.water_drop_outlined,
              title: 'جلوگیری از نشت DNS و IPv6',
              subtitle: 'مسیریابی سخت گیرانه و بستن IPv6 بیرون از تونل',
              value: cfg.leakProtection,
              onChanged: (bool v) =>
                  _applyRuntime(vpn, () => settings.setLeakProtection(v)),
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.videocam_off_outlined,
              title: 'بستن WebRTC',
              subtitle: 'سرورهای STUN شناخته شده بسته می شوند تا مرورگر نشانی واقعی را آشکار نکند؛ ممکن است تماس تصویری مختل شود',
              value: cfg.webrtcBlock,
              onChanged: (bool v) =>
                  _applyRuntime(vpn, () => settings.setWebrtcBlock(v)),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.space5),
        _Section(
          icon: Icons.apps_rounded,
          title: 'مسیریابی بر اساس برنامه',
          subtitle: 'تعیین کنید هر فایل اجرایی سیستم از تونل عبور کند، مستقیم وصل شود یا مسدود گردد',
          trailing: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: AppMetrics.controlHeightSmall,
            ),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.add_rounded, size: AppMetrics.iconSm),
              label: const Text('افزودن برنامه'),
              onPressed: withUiClick(context, () async {
                final AppRouteRule? created = await showDialog<AppRouteRule>(
                  context: context,
                  builder: (BuildContext context) => const AppRouteDialog(),
                );
                if (created == null || !mounted) {
                  return;
                }
                final List<AppRouteRule> next = <AppRouteRule>[
                  ...cfg.appRoutes.where(
                    (AppRouteRule item) =>
                        item.process.toLowerCase() !=
                        created.process.toLowerCase(),
                  ),
                  created,
                ];
                await _applyRuntime(vpn, () => settings.setAppRoutes(next));
              }),
            ),
          ),
          children: cfg.appRoutes.isEmpty
              ? <Widget>[
                  Text(
                    'هنوز قانونی ثبت نشده است؛ همه برنامه ها از مسیر پیش فرض عبور می کنند.',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.textSecondary),
                  ),
                ]
              : <Widget>[
                  for (int i = 0; i < cfg.appRoutes.length; i++) ...<Widget>[
                    if (i > 0) const Divider(height: AppMetrics.space2),
                    _AppRouteTile(
                      rule: cfg.appRoutes[i],
                      onToggle: (bool enabled) async {
                        final List<AppRouteRule> next = List<AppRouteRule>.of(
                          cfg.appRoutes,
                        );
                        next[i] = AppRouteRule(
                          process: next[i].process,
                          action: next[i].action,
                          enabled: enabled,
                        );
                        await _applyRuntime(
                          vpn,
                          () => settings.setAppRoutes(next),
                        );
                      },
                      onDelete: () async {
                        final List<AppRouteRule> next = List<AppRouteRule>.of(
                          cfg.appRoutes,
                        )..removeAt(i);
                        await _applyRuntime(
                          vpn,
                          () => settings.setAppRoutes(next),
                        );
                      },
                    ),
                  ],
                ],
        ),
        const SizedBox(height: AppMetrics.space5),
        const _Section(
          icon: Icons.alt_route_rounded,
          title: 'عبور مستقیم سایت ها',
          subtitle:
              'سایت های انتخاب شده خارج از وی پی ان، همگام با ربات تلگرام',
          children: <Widget>[BypassControlCard()],
        ),
      ],
    );
  }

  Future<void> _handleInstallWindowsHttpsCa(
    VpnController vpn,
    SettingsController settings,
    ToastController toasts, {
    bool enableAfterInstall = false,
  }) async {
    if (_httpsCaBusy) return;
    setState(() => _httpsCaBusy = true);
    try {
      final ({bool ok, bool needsManualConfirm, String message}) res = await vpn
          .installHttpsCa();
      if (!mounted) return;
      if (res.ok && vpn.httpsCaTrusted) {
        if (enableAfterInstall && !settings.settings.httpsAdFilter) {
          await _enableDeepFilter(vpn, settings, toasts);
        }
        toasts.success(
          'گواهی محلی در سیستم نصب شد',
          'فیلتر عمیق HTTPS برای حذف تبلیغات یوتیوب و سایت ها آماده است.',
        );
      } else {
        toasts.warning(
          'نصب گواهی انجام نشد',
          res.message.isEmpty
              ? 'پنجره تایید گواهی سیستم تایید نشد؛ برای فعال سازی دوباره تلاش کنید.'
              : res.message,
        );
      }
    } finally {
      if (mounted) setState(() => _httpsCaBusy = false);
    }
  }

  Future<void> _handleRemoveWindowsHttpsCa(
    VpnController vpn,
    SettingsController settings,
    ToastController toasts,
  ) async {
    if (_httpsCaBusy) return;
    setState(() => _httpsCaBusy = true);
    try {
      final ({bool ok, String message}) res = await vpn.removeHttpsCa();
      if (!mounted) return;
      if (res.ok && !vpn.httpsCaTrusted) {
        if (settings.settings.httpsAdFilter) {
          await _applyRuntime(vpn, () => settings.setHttpsAdFilter(false));
        }
        toasts.info('گواهی محلی از مخزن سیستم حذف شد');
      } else {
        toasts.warning(
          'حذف کامل گواهی نیاز به تایید دارد',
          res.message.isEmpty ? 'حذف گواهی توسط کاربر لغو شد.' : res.message,
        );
      }
    } finally {
      if (mounted) setState(() => _httpsCaBusy = false);
    }
  }

  Future<void> _confirmAndInstallWindowsHttpsCa(
    VpnController vpn,
    SettingsController settings,
    ToastController toasts, {
    bool enableAfterInstall = false,
  }) async {
    final UmbrellaColors colors = context.colors;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Row(
          children: <Widget>[
            Icon(
              Icons.shield_rounded,
              color: colors.info,
              size: AppMetrics.iconMd,
            ),
            const SizedBox(width: AppMetrics.space3),
            const Expanded(child: Text('نصب گواهی محلی آمبرلا در سیستم')),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'برای حذف تبلیغات درون ویدیویی یوتیوب و بنرهای درون صفحه ای سایت ها، '
                'نیاز است یک گواهی محلی در مخزن ریشه مطمئن سیستم (CurrentUser Root) ثبت شود.\n\n'
                'این گواهی به صورت اختصاصی و تصادفی فقط روی همین کامپیوتر ساخته شده است، '
                'هیچ ارتباطی با اینترنت ندارد و در هر لحظه از همین صفحه قابل حذف است.',
                style: Theme.of(dialogContext).textTheme.bodySmall
                    ?.copyWith(height: 1.55),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: withUiClick(
              dialogContext,
              () => Navigator.of(dialogContext).pop(false),
            ),
            child: const Text('انصراف'),
          ),
          FilledButton.icon(
            icon: const Icon(
              Icons.verified_user_rounded,
              size: AppMetrics.iconSm,
            ),
            label: const Text('نصب گواهی محلی'),
            onPressed: withUiClick(
              dialogContext,
              () => Navigator.of(dialogContext).pop(true),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _handleInstallWindowsHttpsCa(
        vpn,
        settings,
        toasts,
        enableAfterInstall: enableAfterInstall,
      );
    }
  }

  Future<void> _enableDeepFilter(
    VpnController vpn,
    SettingsController settings,
    ToastController toasts,
  ) async {
    final AuthController? auth = context.maybeRead<AuthController>();
    if (auth != null &&
        auth.signedIn &&
        !auth.filter.activeBotCategories.contains('ads')) {
      if (auth.filter.globalEnabled) {
        toasts.info(
          'دسته تبلیغات توسط مدیریت سراسری خاموش است و فیلتر عمیق بدون آن اجرا نمی شود',
          'فیلتر عمیق',
        );
      } else {
        final FilterSettings next = auth.filter.copyWith(
          enabled: true,
          categories: <String>[...auth.filter.activeBotCategories, 'ads'],
          customDomains: auth.filter.normalizedCustomDomains,
        );
        final bool ok = await auth.saveFilter(next);
        if (ok) {
          toasts.success('دسته «تبلیغات و ردیاب ها» خودکار فعال شد');
        }
      }
    }
    await _applyRuntime(vpn, () => settings.setHttpsAdFilter(true));
  }

  Widget _buildHttpsAdFilterSection(
    BuildContext context,
    UmbrellaColors colors,
    SettingsController settings,
    VpnController vpn,
    ToastController toasts,
    AppSettings cfg,
  ) {
    final bool trusted = vpn.httpsCaTrusted;
    final HttpsFilterStats stats = vpn.httpsFilterStats;
    final bool isBroad = cfg.httpsAdFilterMode == 'broad';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ToggleRow(
          icon: Icons.filter_center_focus_rounded,
          title: 'فیلتر عمیق تبلیغات HTTPS (یوتیوب و وبسایت ها)',
          subtitle: 'حذف تبلیغات ویدیویی یوتیوب و بنرهای وبسایت ها با گواهی محلی؛ پیش نیاز آن دسته «تبلیغات و ردیاب ها» است که با روشن کردن این گزینه خودکار فعال می شود',
          value: cfg.httpsAdFilter,
          onChanged: (bool next) async {
            if (!next) {
              await _applyRuntime(vpn, () => settings.setHttpsAdFilter(false));
              return;
            }
            final bool nowTrusted = vpn.httpsCaStatusChecked
                ? vpn.httpsCaTrusted
                : await vpn.refreshHttpsCaStatus();
            if (!nowTrusted && mounted) {
              await _confirmAndInstallWindowsHttpsCa(
                vpn,
                settings,
                toasts,
                enableAfterInstall: true,
              );
              return;
            }
            await _enableDeepFilter(vpn, settings, toasts);
          },
        ),
        const SizedBox(height: AppMetrics.space2),
        Container(
          padding: const EdgeInsets.all(AppMetrics.space3),
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            border: Border.all(
              color: trusted
                  ? colors.success.withValues(alpha: 0.35)
                  : (cfg.httpsAdFilter
                        ? colors.warning.withValues(alpha: 0.45)
                        : colors.border),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Wrap(
                spacing: AppMetrics.space2,
                runSpacing: AppMetrics.space2,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: <Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        trusted
                            ? Icons.verified_rounded
                            : Icons.gpp_maybe_rounded,
                        size: AppMetrics.iconSm,
                        color: trusted ? colors.success : colors.warning,
                      ),
                      const SizedBox(width: AppMetrics.space2),
                      Pill(
                        label: trusted
                            ? 'گواهی محلی در سیستم نصب است'
                            : (cfg.httpsAdFilter
                                  ? 'گواهی نصب نیست (موتور عمیق در حالت ایمن متوقف است)'
                                  : 'نیازمند نصب یک باره گواهی محلی'),
                        color: trusted ? colors.success : colors.warning,
                        dense: true,
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: AppMetrics.space2,
                    runSpacing: AppMetrics.space2,
                    children: <Widget>[
                      if (!trusted)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: AppMetrics.controlHeightSmall,
                          ),
                          child: FilledButton.icon(
                            icon: _httpsCaBusy
                                ? const SizedBox(
                                    width: AppMetrics.iconSm,
                                    height: AppMetrics.iconSm,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(
                                    Icons.download_rounded,
                                    size: AppMetrics.iconSm,
                                  ),
                            label: Text(
                              _httpsCaBusy ? 'در حال نصب...' : 'نصب گواهی محلی',
                            ),
                            onPressed: _httpsCaBusy
                                ? null
                                : withUiClick(
                                    context,
                                    () => _confirmAndInstallWindowsHttpsCa(
                                      vpn,
                                      settings,
                                      toasts,
                                      enableAfterInstall: !cfg.httpsAdFilter,
                                    ),
                                  ),
                          ),
                        )
                      else
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: AppMetrics.controlHeightSmall,
                          ),
                          child: OutlinedButton.icon(
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: AppMetrics.iconSm,
                            ),
                            label: const Text('حذف گواهی'),
                            onPressed: _httpsCaBusy
                                ? null
                                : withUiClick(
                                    context,
                                    () => _handleRemoveWindowsHttpsCa(
                                      vpn,
                                      settings,
                                      toasts,
                                    ),
                                  ),
                          ),
                        ),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: AppMetrics.controlHeightSmall,
                        ),
                        child: OutlinedButton.icon(
                          icon: const Icon(
                            Icons.refresh_rounded,
                            size: AppMetrics.iconSm,
                          ),
                          label: const Text('بررسی وضعیت'),
                          onPressed: withUiClick(context, () async {
                            final bool ok = await vpn.refreshHttpsCaStatus();
                            if (!mounted) return;
                            if (ok) {
                              toasts.success('گواهی محلی در سیستم تایید شد');
                              if (cfg.httpsAdFilter && vpn.status.active) {
                                vpn.scheduleLiveReload();
                              }
                            } else {
                              toasts.info('گواهی محلی در مخزن سیستم نصب نیست');
                            }
                          }),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (cfg.httpsAdFilter) ...<Widget>[
                const SizedBox(height: AppMetrics.space3),
                Text(
                  'محدوده فیلتر عمیق HTTPS:',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppMetrics.space2),
                Wrap(
                  spacing: AppMetrics.space2,
                  runSpacing: AppMetrics.space2,
                  children: <Widget>[
                    ChoiceChip(
                      label: const Text('هوشمند (یوتیوب و سایت های منتخب)'),
                      selected: !isBroad,
                      onSelected: (bool sel) {
                        if (sel && isBroad) {
                          unawaited(
                            _applyRuntime(
                              vpn,
                              () => settings.setHttpsAdFilterMode('smart'),
                            ),
                          );
                        }
                      },
                    ),
                    ChoiceChip(
                      label: const Text(
                        'گسترده (همه سایت ها به جز بانک ها و پیام رسان ها)',
                      ),
                      selected: isBroad,
                      onSelected: (bool sel) {
                        if (sel && !isBroad) {
                          unawaited(
                            _applyRuntime(
                              vpn,
                              () => settings.setHttpsAdFilterMode('broad'),
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ],
              if (cfg.httpsAdFilter) ...<Widget>[
                const SizedBox(height: AppMetrics.space2),
                Text(
                  Fa.num(vpn.httpsFilterState.labelFa),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: vpn.httpsFilterState == HttpsFilterState.running
                        ? colors.success
                        : colors.warning,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              if (vpn.isHttpsFilterProxyActive ||
                  stats.interceptedConnections > 0) ...<Widget>[
                const SizedBox(height: AppMetrics.space2),
                Text(
                  Fa.num(
                    'اتصال بررسی شده: ${stats.interceptedConnections}  |  تبلیغ خنثی شده: ${stats.blockedRequests}  |  صفحه تمیز شده: ${stats.injectedHtmlPages + stats.prunedJsonResponses}',
                  ),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.textSecondary),
                ),
              ],
              const SizedBox(height: AppMetrics.space2),
              Text(
                'راهنمای یوتیوب بدون تبلیغ: در مرورگرهای Chrome و Edge پس از نصب گواهی و روشن کردن این گزینه، تبلیغات یوتیوب و سایت ها خودکار حذف می شوند؛ برای بهترین نتیجه در مرورگرهای دیگر نیز می توانید افزونه رایگان uBlock Origin را نصب کنید.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.textSecondary, height: 1.5),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDnsSection(
    BuildContext context,
    UmbrellaColors colors,
    SettingsController settings,
    VpnController vpn,
    AppSettings cfg,
  ) {
    final List<SelectOption<String>> dnsOptions = <SelectOption<String>>[
      for (final MapEntry<String, String> entry in NetworkDns.presets.entries)
        SelectOption<String>(
          value: entry.key,
          label: entry.value,
          subtitle: NetworkDns.subtitleFa(entry.key),
          icon: NetworkDns.iconFor(entry.key),
        ),
    ];
    final List<SelectOption<DnsDomainStrategy>> strategyOptions =
        <SelectOption<DnsDomainStrategy>>[
          for (final DnsDomainStrategy s in DnsDomainStrategy.values)
            SelectOption<DnsDomainStrategy>(
              value: s,
              label: s.label,
              icon: s.icon,
            ),
        ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _Section(
          icon: Icons.cloud_done_outlined,
          title: 'دی ان اس اصلی (داخل تونل)',
          subtitle:
              'پاسخ گویی به نام دامنه سایت هایی که از سرور آمبرلا عبور می کنند',
          children: <Widget>[
            AnchoredSelectField<String>(
              label: 'دی ان اس اصلی',
              leadingIcon: Icons.dns_rounded,
              value: NetworkDns.normalizeRemote(cfg.remoteDns),
              options: dnsOptions,
              onChanged: (String v) =>
                  _applyRuntime(vpn, () => settings.setRemoteDns(v)),
            ),
            const SizedBox(height: AppMetrics.space3),
            AnchoredSelectField<DnsDomainStrategy>(
              label: 'شیوه انتخاب نشانی دی ان اس اصلی',
              leadingIcon: Icons.alt_route_rounded,
              value: cfg.remoteDnsStrategy,
              options: strategyOptions,
              onChanged: (DnsDomainStrategy s) =>
                  _applyRuntime(vpn, () => settings.setRemoteDnsStrategy(s)),
            ),
            const Divider(height: AppMetrics.space4),
            ToggleRow(
              icon: Icons.flash_on_rounded,
              title: 'فعال سازی دی ان اس مجازی',
              subtitle: 'پاسخ فوری با نشانی مجازی برای کاهش تاخیر باز شدن دامنه ها در حالت تونل کامل',
              value: cfg.enableFakeDns,
              onChanged: (bool v) =>
                  _applyRuntime(vpn, () => settings.setEnableFakeDns(v)),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.space5),
        _Section(
          icon: Icons.router_outlined,
          title: 'دی ان اس پروکسی ها (مستقیم)',
          subtitle: 'برای پیدا کردن نشانی سرورهای پروکسی و سایت های بدون فیلتر استفاده می شود',
          children: <Widget>[
            AnchoredSelectField<String>(
              label: 'دی ان اس مستقیم',
              leadingIcon: Icons.router_rounded,
              value: NetworkDns.normalizeDirect(cfg.directDns),
              options: dnsOptions,
              onChanged: (String v) =>
                  _applyRuntime(vpn, () => settings.setDirectDns(v)),
            ),
            const SizedBox(height: AppMetrics.space3),
            AnchoredSelectField<DnsDomainStrategy>(
              label: 'شیوه انتخاب نشانی دی ان اس مستقیم',
              leadingIcon: Icons.call_split_rounded,
              value: cfg.directDnsStrategy,
              options: strategyOptions,
              onChanged: (DnsDomainStrategy s) =>
                  _applyRuntime(vpn, () => settings.setDirectDnsStrategy(s)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildInboundSection(
    BuildContext context,
    UmbrellaColors colors,
    SettingsController settings,
    VpnController vpn,
    AppSettings cfg,
  ) {
    final String secret = cfg.lanSharingPassword.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _Section(
          icon: Icons.login_rounded,
          title: 'تنظیمات تونل کامل',
          subtitle:
              'اتصال سراسری از کارت شبکه امن مجازی و تنظیمات سطح پایین تونل',
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(AppMetrics.space3),
              decoration: BoxDecoration(
                color: colors.info.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                border: Border.all(color: colors.info.withValues(alpha: 0.22)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(Icons.shield_rounded, color: colors.info),
                  const SizedBox(width: AppMetrics.space2),
                  Expanded(
                    child: Text(
                      Fa.num(
                        'اتصال فقط از تونل کامل انجام می شود؛ اگر ساخت تونل ناموفق باشد، '
                        'اتصال بدون جایگزین پروکسی متوقف می شود.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.textPrimary, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppMetrics.space3),
            AnchoredSelectField<TunStack>(
              label: 'پیاده سازی کارت شبکه تونل',
              leadingIcon: Icons.layers_outlined,
              value: cfg.tunStack,
              options: <SelectOption<TunStack>>[
                for (final TunStack stack in TunStack.values)
                  SelectOption<TunStack>(
                    value: stack,
                    label: stack.label,
                    icon: stack.icon,
                  ),
              ],
              onChanged: (TunStack picked) =>
                  _applyRuntime(vpn, () => settings.setTunStack(picked)),
            ),
            const Divider(height: AppMetrics.space4),
            _EditableValueRow(
              icon: Icons.straighten_rounded,
              title: 'اندازه بسته تونل',
              value: Fa.num('${cfg.mtu}'),
              onTap: () => _editTextValue(
                title: 'اندازه بسته تونل',
                label: 'بین ۱۲۸۰ تا ۹۰۰۰ (پیش فرض ۹۰۰۰)',
                initialValue: '${cfg.mtu}',
                numericOnly: true,
                validator: (String v) {
                  final int? n = int.tryParse(v.trim());
                  return n != null && n >= 1280 && n <= 9000
                      ? null
                      : 'عددی بین ۱۲۸۰ تا ۹۰۰۰ وارد کنید';
                },
                onSubmit: (String v) => _applyRuntime(
                  vpn,
                  () => settings.setMtu(int.parse(v.trim())),
                ),
              ),
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.lock_outline_rounded,
              title: 'مسیربندی سخت گیرانه',
              subtitle: 'جلوگیری از نشت بسته ها خارج از کارت شبکه تونل',
              value: cfg.strictRoute,
              onChanged: (bool v) =>
                  _applyRuntime(vpn, () => settings.setStrictRoute(v)),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.space5),
        _Section(
          icon: Icons.computer_rounded,
          title: 'پروکسی محلی (این دستگاه)',
          subtitle: 'پورت ترکیبی ساکس ۵ و وب روی نشانی ۱۲۷.۰.۰.۱',
          children: <Widget>[
            _EditableValueRow(
              icon: Icons.settings_ethernet_rounded,
              title: 'پورت پروکسی محلی',
              value: Fa.num('${cfg.mixedPort}'),
              onTap: () => _editTextValue(
                title: 'پورت پروکسی محلی',
                label: 'بین ۱۰۲۴ تا ۶۵۵۳۵',
                initialValue: '${cfg.mixedPort}',
                numericOnly: true,
                validator: (String v) {
                  final int? p = int.tryParse(v.trim());
                  return p != null &&
                          LanSharing.isValidPort(
                            p,
                            forbiddenPort: cfg.lanSharingPort,
                          )
                      ? null
                      : 'پورتی بین ۱۰۲۴ تا ۶۵۵۳۵ و متفاوت از پورت اشتراک وارد کنید';
                },
                onSubmit: (String v) => _applyRuntime(
                  vpn,
                  () => settings.setMixedPort(int.parse(v.trim())),
                ),
              ),
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.swap_calls_rounded,
              title: 'باز ماندن در حالت تونل کامل',
              subtitle: 'فعال ماندن پورت ۱۲۷.۰.۰.۱ هنگام روشن بودن تونل کامل',
              value: cfg.localProxyInVpn,
              onChanged: (bool v) =>
                  _applyRuntime(vpn, () => settings.setLocalProxyInVpn(v)),
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.password_rounded,
              title: 'درخواست رمز در پروکسی محلی',
              subtitle: 'الزام به وارد کردن رمز برای دسترسی به پروکسی محلی',
              value: cfg.localProxyAuth,
              onChanged: (bool v) async {
                if (v && secret.isEmpty) {
                  await settings.setLanSharingPassword(
                    LanSharing.generateSecret(),
                  );
                }
                await _applyRuntime(vpn, () => settings.setLocalProxyAuth(v));
              },
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.space5),
        _Section(
          icon: Icons.wifi_tethering_rounded,
          title: 'اشتراک گذاری اتصال در شبکه محلی',
          subtitle:
              'اتصال گوشی، لپ تاپ و سایر دستگاه های هم شبکه با رمزینه تصویری',
          trailing: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: AppMetrics.controlHeightSmall,
            ),
            child: OutlinedButton.icon(
              icon: const Icon(
                Icons.qr_code_2_rounded,
                size: AppMetrics.iconSm,
              ),
              label: const Text('رمزینه تصویری'),
              onPressed: withUiClick(
                context,
                () => LanSharingDialog.show(context),
              ),
            ),
          ),
          children: <Widget>[
            ToggleRow(
              icon: Icons.share_rounded,
              title: 'اشتراک در شبکه محلی',
              subtitle: 'باز کردن درگاه ساکس ۵ روی شبکه وای فای و کابلی فعلی',
              value: cfg.allowConnectionFromLan,
              onChanged: (bool v) => _applyRuntime(
                vpn,
                () => settings.setAllowConnectionFromLan(v),
              ),
            ),
            const Divider(height: AppMetrics.space3),
            _EditableValueRow(
              icon: Icons.numbers_rounded,
              title: 'پورت اشتراک',
              value: Fa.num('${cfg.lanSharingPort}'),
              onTap: () => _editTextValue(
                title: 'پورت اشتراک شبکه محلی',
                label: 'بین ۱۰۲۴ تا ۶۵۵۳۵ (پیش فرض ۱۲۳۳۸)',
                initialValue: '${cfg.lanSharingPort}',
                numericOnly: true,
                validator: (String v) {
                  final int? p = int.tryParse(v.trim());
                  return p != null &&
                          LanSharing.isValidPort(
                            p,
                            forbiddenPort: cfg.mixedPort,
                          )
                      ? null
                      : 'پورتی بین ۱۰۲۴ تا ۶۵۵۳۵ و متفاوت از پورت محلی وارد کنید';
                },
                onSubmit: (String v) => _applyRuntime(
                  vpn,
                  () => settings.setLanSharingPort(int.parse(v.trim())),
                ),
              ),
            ),
            const Divider(height: AppMetrics.space3),
            _EditableValueRow(
              icon: secret.isEmpty
                  ? Icons.lock_open_rounded
                  : Icons.lock_rounded,
              title: 'رمز پروکسی',
              value: secret.isEmpty ? 'رمز تنظیم نشده' : 'تنظیم شده (••••••••)',
              valueColor: secret.isEmpty ? colors.danger : colors.success,
              onTap: () =>
                  LanSharingDialog.editPassword(context, settings, vpn),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTlsTricksSection(
    BuildContext context,
    UmbrellaColors colors,
    SettingsController settings,
    VpnController vpn,
    AppSettings cfg,
  ) {
    final TlsTricksSettings tls = cfg.tlsTricks;

    Future<void> saveTls(TlsTricksSettings next) =>
        _applyRuntime(vpn, () => settings.setTlsTricks(next));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _Section(
          icon: Icons.content_cut_rounded,
          title: 'تکه تکه سازی بسته ها',
          subtitle: 'تقسیم بسته اولیه اتصال امن به تکه های کوچک با مکث تصادفی برای عبور از بازرسی عمیق شبکه',
          children: <Widget>[
            ToggleRow(
              icon: Icons.call_split_rounded,
              title: 'فعال سازی تکه تکه سازی',
              subtitle: 'اعمال خودکار روی خروجی های رمزنگاری شده پشتیبان',
              value: tls.enableFragment,
              onChanged: (bool v) => saveTls(tls.copyWith(enableFragment: v)),
            ),
            const Divider(height: AppMetrics.space3),
            _EditableValueRow(
              icon: Icons.straighten_rounded,
              title: 'اندازه تکه ها (بایت)',
              value: Fa.num(tls.fragmentSize),
              ltrValue: true,
              onTap: () => _editTextValue(
                title: 'اندازه تکه ها',
                label: 'عدد یا بازه (پیش فرض ۱۰-۱۰۰)',
                initialValue: tls.fragmentSize,
                hint: '۱۰-۱۰۰',
                validator: (String v) => TlsTricksSettings.isValidRange(v)
                    ? null
                    : 'بازه عددی معتبر وارد کنید (مانند ۱۰-۱۰۰)',
                onSubmit: (String v) =>
                    saveTls(tls.copyWith(fragmentSize: v.trim())),
              ),
            ),
            const Divider(height: AppMetrics.space3),
            _EditableValueRow(
              icon: Icons.timer_outlined,
              title: 'تاخیر بین تکه ها (میلی ثانیه)',
              value: Fa.num(tls.fragmentSleep),
              ltrValue: true,
              onTap: () => _editTextValue(
                title: 'تاخیر بین تکه ها',
                label: 'عدد یا بازه (پیش فرض ۵۰-۲۰۰)',
                initialValue: tls.fragmentSleep,
                hint: '۵۰-۲۰۰',
                validator: (String v) =>
                    TlsTricksSettings.isValidRange(v, min: 0)
                    ? null
                    : 'بازه عددی معتبر وارد کنید (مانند ۵۰-۲۰۰)',
                onSubmit: (String v) =>
                    saveTls(tls.copyWith(fragmentSleep: v.trim())),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.space5),
        _Section(
          icon: Icons.enhanced_encryption_outlined,
          title: 'مبهم سازی نام سرور و اندازه بسته',
          subtitle: 'تغییر تصادفی حروف نام دامنه و طول بسته آغاز اتصال امن',
          children: <Widget>[
            ToggleRow(
              icon: Icons.text_fields_rounded,
              title: 'درهم سازی حروف نام سرور',
              subtitle:
                  'ترکیب تصادفی حروف در نام دامنه ارسالی هنگام برقراری اتصال',
              value: tls.mixedSniCase,
              onChanged: (bool v) => saveTls(tls.copyWith(mixedSniCase: v)),
            ),
            const Divider(height: AppMetrics.space3),
            ToggleRow(
              icon: Icons.unfold_more_rounded,
              title: 'افزودن لایه پرکننده بسته',
              subtitle: 'تغییر اندازه بسته آغاز اتصال به بازه دلخواه',
              value: tls.enablePadding,
              onChanged: (bool v) => saveTls(tls.copyWith(enablePadding: v)),
            ),
            const Divider(height: AppMetrics.space3),
            _EditableValueRow(
              icon: Icons.photo_size_select_large_rounded,
              title: 'اندازه لایه پرکننده (بایت)',
              value: Fa.num(tls.paddingSize),
              ltrValue: true,
              onTap: () => _editTextValue(
                title: 'اندازه لایه پرکننده',
                label: 'عدد یا بازه بین ۱ تا ۱۶٬۰۰۰ (پیش فرض ۱۲۰۰-۱۵۰۰)',
                initialValue: tls.paddingSize,
                hint: '۱۲۰۰-۱۵۰۰',
                validator: (String v) =>
                    TlsTricksSettings.isValidRange(
                      v,
                      min: 1,
                      max: TlsTricksSettings.maxPaddingSize,
                    )
                    ? null
                    : 'بازه عددی بین ۱ تا ۱۶٬۰۰۰ وارد کنید (مانند ۱۲۰۰-۱۵۰۰)',
                onSubmit: (String v) =>
                    saveTls(tls.copyWith(paddingSize: v.trim())),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _CategoryNavTile extends StatelessWidget {
  const _CategoryNavTile({
    required this.category,
    required this.onTap,
    this.badge,
  });

  final SettingsCategory category;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final String subtitle = category.listSubtitle;
    final Color accent = category.accentColor(colors);

    return InkWell(
      key: ValueKey<String>('settings-category-${category.name}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.space5,
          vertical: AppMetrics.space4,
        ),
        child: Row(
          children: <Widget>[
            IconSquare(
              icon: category.icon,
              color: accent,
              size: AppMetrics.iconBoxMd,
              radius: AppMetrics.radiusMd,
            ),
            const SizedBox(width: AppMetrics.space4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    Fa.num(category.title),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppMetrics.space1),
                  Text(
                    Fa.num(subtitle),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.textSecondary),
                  ),
                ],
              ),
            ),
            if (badge != null) ...<Widget>[
              Flexible(
                child: Pill(
                  label: badge!,
                  icon: Icons.check_circle_rounded,
                  color: accent,
                  dense: true,
                ),
              ),
              const SizedBox(width: AppMetrics.space2),
            ],
            Icon(
              Icons.chevron_left_rounded,
              size: AppMetrics.iconMd,
              color: colors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _EditableValueRow extends StatelessWidget {
  const _EditableValueRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.onTap,
    this.ltrValue = false,
    this.valueColor,
  });

  final IconData icon;
  final String title;
  final String value;
  final VoidCallback onTap;
  final bool ltrValue;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return InkWell(
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      onTap: withUiClick(context, onTap),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.space2,
          vertical: AppMetrics.space2,
        ),
        child: Row(
          children: <Widget>[
            Icon(icon, size: AppMetrics.iconMd, color: colors.textSecondary),
            const SizedBox(width: AppMetrics.space3),
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: AppMetrics.space2),
            Flexible(
              child: Text(
                Fa.num(value),
                textDirection: ltrValue ? TextDirection.ltr : null,
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: valueColor ?? colors.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: AppMetrics.space2),
            Icon(
              Icons.edit_rounded,
              size: AppMetrics.iconXs,
              color: colors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _AppRouteTile extends StatelessWidget {
  const _AppRouteTile({
    required this.rule,
    required this.onToggle,
    required this.onDelete,
  });

  final AppRouteRule rule;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final Widget pill = Pill(
      label: rule.action.label,
      icon: rule.action.icon,
      color: rule.action == AppRouteAction.block
          ? colors.danger
          : (rule.action == AppRouteAction.direct
                ? colors.info
                : colors.primary),
      dense: true,
    );
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double scale = MediaQuery.textScalerOf(context)
            .scale(1)
            .clamp(1.0, 2.0)
            .toDouble();
        final bool narrow =
            constraints.maxWidth / scale < AppMetrics.controlMaxWidth;
        final Widget mainRow = Row(
          children: <Widget>[
            Switch.adaptive(
              value: rule.enabled,
              onChanged: withUiClickValue(context, onToggle),
            ),
            const SizedBox(width: AppMetrics.space2),
            Icon(
              rule.isPath ? Icons.folder_rounded : Icons.apps_rounded,
              size: AppMetrics.iconSm,
              color: rule.enabled ? colors.primary : colors.textSecondary,
            ),
            const SizedBox(width: AppMetrics.space2),
            Expanded(
              child: Text(
                Fa.num(rule.process),
                textDirection: TextDirection.ltr,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (!narrow) pill,
            IconButton(
              tooltip: 'حذف قانون',
              onPressed: withUiClick(context, onDelete),
              icon: Icon(
                Icons.delete_outline_rounded,
                size: AppMetrics.iconMd,
                color: colors.danger,
              ),
            ),
          ],
        );
        if (!narrow) {
          return mainRow;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            mainRow,
            Padding(
              padding: const EdgeInsetsDirectional.only(
                start: AppMetrics.space2,
                bottom: AppMetrics.space1,
              ),
              child: pill,
            ),
          ],
        );
      },
    );
  }
}

class _ValueInputDialog extends StatefulWidget {
  const _ValueInputDialog({
    required this.title,
    required this.label,
    required this.initialValue,
    required this.hint,
    required this.numericOnly,
    this.validator,
  });

  final String title;
  final String label;
  final String initialValue;
  final String hint;
  final bool numericOnly;
  final String? Function(String value)? validator;

  @override
  State<_ValueInputDialog> createState() => _ValueInputDialogState();
}

class _ValueInputDialogState extends State<_ValueInputDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: Fa.num(widget.initialValue),
  );
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final String value = Fa.toEn(_ctrl.text.trim());
    final String? err = widget.validator?.call(value);
    if (err != null) {
      setState(() => _error = Fa.num(err));
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return AlertDialog(
      scrollable: true,
      insetPadding: AppMetrics.responsivePagePadding(context),
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
        side: BorderSide(color: colors.border),
      ),
      title: Row(
        children: <Widget>[
          IconSquare(
            icon: widget.numericOnly
                ? Icons.pin_rounded
                : Icons.edit_note_rounded,
            color: colors.primary,
            size: AppMetrics.iconBoxSm,
            radius: AppMetrics.radiusSm,
          ),
          const SizedBox(width: AppMetrics.space3),
          Expanded(child: Text(Fa.num(widget.title))),
        ],
      ),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        textDirection: TextDirection.ltr,
        keyboardType: widget.numericOnly
            ? TextInputType.number
            : TextInputType.text,
        inputFormatters: widget.numericOnly
            ? <TextInputFormatter>[
                FilteringTextInputFormatter.allow(RegExp(r'[0-9۰-۹]')),
                const PersianDigitsFormatter(),
              ]
            : const <TextInputFormatter>[PersianDigitsFormatter()],
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: Fa.num(widget.label),
          hintText: widget.hint.isEmpty ? null : Fa.num(widget.hint),
          errorText: _error,
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: withUiClick(context, () => Navigator.of(context).pop()),
          child: const Text('انصراف'),
        ),
        FilledButton(
          onPressed: withUiClick(context, _submit),
          child: const Text('ذخیره'),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.children,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      radius: AppMetrics.radiusXl,
      padding: AppMetrics.responsiveCardPadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SectionHeader(
            title: title,
            subtitle: subtitle,
            icon: icon,
            trailing: trailing,
          ),
          const SizedBox(height: AppMetrics.space4),
          ...children,
        ],
      ),
    );
  }
}

class _ThemeCardSelector extends StatelessWidget {
  const _ThemeCardSelector({required this.selected, required this.onChanged});

  final ThemePreference selected;
  final ValueChanged<ThemePreference> onChanged;

  @override
  Widget build(BuildContext context) {
    const List<(ThemePreference, String, String)> items =
        <(ThemePreference, String, String)>[
          (ThemePreference.dark, 'تیره', 'کنتراست بالا و مناسب شب'),
          (ThemePreference.light, 'روشن', 'خوانا در محیط های پرنور'),
          (ThemePreference.system, 'هماهنگ با سیستم', 'تغییر خودکار با سیستم'),
        ];
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double scale = MediaQuery.textScalerOf(context)
            .scale(1)
            .clamp(1.0, 2.0)
            .toDouble();
        Widget card(int i) => _ThemeOptionCard(
          preference: items[i].$1,
          title: items[i].$2,
          subtitle: items[i].$3,
          selected: selected == items[i].$1,
          onTap: () {
            playUiClick(context);
            onChanged(items[i].$1);
          },
        );
        if (constraints.maxWidth / scale < AppMetrics.controlMaxWidth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (int i = 0; i < items.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: AppMetrics.space3),
                card(i),
              ],
            ],
          );
        }
        return Row(
          children: <Widget>[
            for (int i = 0; i < items.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: AppMetrics.space3),
              Expanded(child: card(i)),
            ],
          ],
        );
      },
    );
  }
}

class _ThemeOptionCard extends StatelessWidget {
  const _ThemeOptionCard({
    required this.preference,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final ThemePreference preference;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  IconData get _icon {
    switch (preference) {
      case ThemePreference.dark:
        return Icons.dark_mode_rounded;
      case ThemePreference.light:
        return Icons.light_mode_rounded;
      case ThemePreference.system:
        return Icons.brightness_auto_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return Material(
      color: selected
          ? colors.primary.withValues(alpha: 0.12)
          : colors.surfaceHigh.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(AppMetrics.space3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
            border: Border.all(
              color: selected ? colors.primary : colors.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    _icon,
                    size: AppMetrics.iconMd,
                    color: selected ? colors.primary : colors.textSecondary,
                  ),
                  const SizedBox(width: AppMetrics.space2),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: AppMetrics.iconMd,
                    color: selected ? colors.primary : colors.textSecondary,
                  ),
                ],
              ),
              const SizedBox(height: AppMetrics.space1),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: colors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
