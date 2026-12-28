import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/persian.dart';
import '../../core/storage.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../platform/native.dart';
import '../../platform/services.dart';
import '../../state/auth_controller.dart';
import '../../state/motion_controller.dart';
import '../../state/settings_controller.dart';
import '../../state/subscription_controller.dart';
import '../../state/update_controller.dart';
import '../../vpn/vpn_controller.dart';
import '../pages/about_page.dart';
import '../pages/account_page.dart';
import '../pages/connect_page.dart';
import '../pages/logs_page.dart';
import '../pages/device_page.dart';
import '../pages/settings_page.dart';
import '../pages/updates_page.dart';
import '../widgets/brand_widgets.dart';
import '../widgets/common.dart';
import '../widgets/share_app_dialog.dart';
import '../widgets/shell_widgets.dart';
import '../widgets/telegram_channel_dialog.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.windowService});

  final WindowService windowService;

  static bool isLifecycleVisible(AppLifecycleState? state) {
    return state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
  }

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  int _index = 0;
  bool _appVisible = true;
  bool _wasLeftApp = false;
  bool _assetsPrecached = false;
  bool _telegramPromptOpen = false;
  StreamSubscription<String>? _traySub;
  Timer? _telegramInitTimer;
  Timer? _telegramPeriodicTimer;
  Timer? _occasionTimer;
  Timer? _occasionStartTimer;
  bool _forceUpdateNoticed = false;
  Occasion? _occasionToday;
  AuthController? _boundAuth;
  UpdateController? _boundUpdates;
  bool _updateNoticeBusy = false;

  static const List<NavDestination> _destinations = <NavDestination>[
    NavDestination(label: 'اتصال', icon: Icons.shield_outlined, activeIcon: Icons.shield_rounded),
    NavDestination(label: 'دستگاه من', icon: Icons.computer_outlined, activeIcon: Icons.computer_rounded),
    NavDestination(label: 'حساب من', icon: Icons.person_outline_rounded, activeIcon: Icons.person_rounded),
    NavDestination(label: 'تنظیمات', icon: Icons.settings_outlined, activeIcon: Icons.settings_rounded),
    NavDestination(label: 'گزارش ها', icon: Icons.receipt_long_outlined, activeIcon: Icons.receipt_long_rounded),
    NavDestination(label: 'درباره', icon: Icons.info_outline_rounded, activeIcon: Icons.info_rounded),
    NavDestination(label: 'به روز رسانی', icon: Icons.system_update_outlined, activeIcon: Icons.system_update_rounded),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appVisible = AppShell.isLifecycleVisible(
      WidgetsBinding.instance.lifecycleState,
    );
    final NativeBridge native = context.read<NativeBridge>();
    _traySub = native.trayEvents.listen(_handleTrayEvent);
    _telegramInitTimer = Timer(const Duration(milliseconds: 550), () {
      unawaited(_maybeShowTelegramChannelPrompt());
    });
    _occasionToday = OccasionService.instance.activeAt(DateTime.now());
    scheduleMicrotask(
      () => OccasionService.instance.publishToday(_occasionToday),
    );
    _occasionTimer = Timer.periodic(const Duration(minutes: 20), (_) {
      unawaited(_refreshOccasion());
    });
    _occasionStartTimer = Timer(
      const Duration(seconds: 3),
      () => unawaited(_refreshOccasion()),
    );
    OccasionService.instance.today.addListener(_onOccasionChanged);
    _telegramPeriodicTimer = Timer.periodic(const Duration(hours: 6), (_) {
      unawaited(_maybeShowTelegramChannelPrompt());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AuthController? auth = context.maybeRead<AuthController>();
    if (!identical(_boundAuth, auth)) {
      if (_boundAuth?.onAnnouncementUpdated == _onAnnouncementUpdated) {
        _boundAuth?.onAnnouncementUpdated = null;
      }
      if (_boundAuth?.onPromoAnnouncementUpdated ==
          _onPromoAnnouncementUpdated) {
        _boundAuth?.onPromoAnnouncementUpdated = null;
      }
      _boundAuth = auth;
      if (auth != null) {
        auth.onAnnouncementUpdated = _onAnnouncementUpdated;
        auth.onPromoAnnouncementUpdated = _onPromoAnnouncementUpdated;
      }
    }
    final UpdateController? updates = context.maybeRead<UpdateController>();
    if (!identical(_boundUpdates, updates)) {
      _boundUpdates?.removeListener(_onUpdateChanged);
      _boundUpdates = updates;
      _boundUpdates?.addListener(_onUpdateChanged);
      unawaited(_refreshUpdateNotice());
    }
    if (_assetsPrecached) {
      return;
    }
    _assetsPrecached = true;
    for (final String asset in <String>[
      BrandAssets.logo,
      ...BrandAssets.all,
    ]) {
      unawaited(
        precacheImage(AssetImage(asset), context).catchError((Object _) {}),
      );
    }
  }

  void _onUpdateChanged() {
    unawaited(_refreshUpdateNotice());
  }

  /// Once per new version: adds it to the notification list and sends a tray/status-bar
  /// balloon. The popup on the connect page is separate and stays until dismissed.
  Future<void> _refreshUpdateNotice() async {
    if (!mounted || _updateNoticeBusy || !LocalStore.instance.isReady) return;
    final UpdateInfo? info = _boundUpdates?.available;
    if (info == null || info.version.isEmpty) return;
    if ((LocalStore.instance.read(StoreKeys.updateNoticedVersion) ?? '') == info.version) {
      return;
    }
    const String title = 'نسخه جدید فیلترشکن آمبرلا';
    final String body = 'نسخه ${info.version} آماده دریافت و نصب است.';
    context.maybeRead<AuthController>()?.recordLocalNotification(
      title: title,
      body: body,
    );
    _updateNoticeBusy = true;
    try {
      final TrayService? tray = context.maybeRead<TrayService>();
      final bool sent = tray != null && await tray.balloon(title, body);
      if (!mounted) return;
      if (sent || tray == null) {
        await LocalStore.instance.write(StoreKeys.updateNoticedVersion, info.version);
      }
    } finally {
      _updateNoticeBusy = false;
    }
  }

  void _onAnnouncementUpdated(AppAnnouncement _) {
    unawaited(_maybeShowTelegramChannelPrompt());
  }

  void _onPromoAnnouncementUpdated(PromoAnnouncement _) {
    unawaited(_maybeShowTelegramChannelPrompt());
  }

  @override
  void dispose() {
    _boundUpdates?.removeListener(_onUpdateChanged);
    if (_boundAuth?.onAnnouncementUpdated == _onAnnouncementUpdated) {
      _boundAuth?.onAnnouncementUpdated = null;
    }
    if (_boundAuth?.onPromoAnnouncementUpdated ==
        _onPromoAnnouncementUpdated) {
      _boundAuth?.onPromoAnnouncementUpdated = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _traySub?.cancel();
    _telegramInitTimer?.cancel();
    _telegramPeriodicTimer?.cancel();
    _occasionTimer?.cancel();
    _occasionStartTimer?.cancel();
    OccasionService.instance.today.removeListener(_onOccasionChanged);
    super.dispose();
  }

  Future<void> _maybeShowTelegramChannelPrompt() async {
    if (!mounted ||
        !_appVisible ||
        widget.windowService.isHiddenToTray ||
        _telegramPromptOpen) {
      return;
    }
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      return;
    }
    _telegramPromptOpen = true;
    try {
      final AuthController? auth = context.maybeRead<AuthController>();
      bool shownChannel = false;
      if (auth != null) {
        shownChannel = await TelegramChannelPrompt.showAnnouncementIfDue(
          context,
          announcement: auth.announcement,
        );
      } else {
        shownChannel = await TelegramChannelPrompt.showIfDue(context);
      }
      if (!shownChannel &&
          mounted &&
          _appVisible &&
          !widget.windowService.isHiddenToTray &&
          auth != null) {
        final ModalRoute<dynamic>? currentRoute = ModalRoute.of(context);
        if (currentRoute == null || currentRoute.isCurrent) {
          await _showDuePromoAnnouncements(context, auth);
        }
      }
    } catch (_) {
    } finally {
      _telegramPromptOpen = false;
    }
  }

  Future<void> _showDuePromoAnnouncements(
    BuildContext context,
    AuthController auth,
  ) async {
    for (final PromoAnnouncement promo in auth.promoQueue) {
      if (!mounted || !context.mounted) {
        return;
      }
      await PromoAnnouncementPrompt.showIfDue(
        context,
        promo: promo,
        initialImageBytes: auth.promoImageBytesFor(promo),
        loadImage: () => auth.loadPromoImageBytesFor(promo),
      );
    }
  }

  PromoAnnouncement? _promoForActionUrl(AuthController auth, String url) {
    final String wanted = url.trim();
    for (final PromoAnnouncement promo in auth.promoQueue) {
      if (promo.buttonUrl.trim() == wanted) {
        return promo;
      }
    }
    return null;
  }

  DateTime? _lastAutoSyncAt;

  void _triggerAutoSync({bool force = false, bool accountOnly = false}) {
    if (!mounted) {
      return;
    }
    final DateTime now = DateTime.now();
    final DateTime? last = _lastAutoSyncAt;
    if (!force &&
        last != null &&
        now.difference(last) < const Duration(seconds: 8)) {
      return;
    }
    _lastAutoSyncAt = now;
    final AuthController auth = context.read<AuthController>();
    final SubscriptionController subs = context.read<SubscriptionController>();
    final VpnController vpn = context.read<VpnController>();
    if (auth.signedIn) {
      if (accountOnly) {
        unawaited(auth.refreshAccount(silent: true));
      } else {
        unawaited(auth.autoSync());
        if (!subs.personalLoading && !subs.loadingAll) {
          unawaited(subs.syncPersonal());
        }
      }
    }
    if (!accountOnly && !vpn.status.active && !vpn.status.busy) {
      unawaited(vpn.refreshIp());
    }
  }

  void _propagateVisibility(bool visible) {
    context.maybeRead<MotionController>()?.setAppVisible(visible);
    context.maybeRead<VpnController>()?.setAppVisible(visible);
    context.maybeRead<AuthController>()?.setAppVisible(visible);
  }

  /// Tells the user, once the tray is ready, that a required update blocks connecting.
  Future<void> _refreshForceUpdate() async {
    if (!mounted || _forceUpdateNoticed || !ForceUpdateControl.instance.requiresUpdate) {
      return;
    }
    // The update popup on the connect page already shows this while the window is open;
    // the tray balloon is only for when the app is hidden or minimized.
    if (widget.windowService.isVisible) return;
    final TrayService? tray = context.maybeRead<TrayService>();
    if (tray == null) return;
    final bool sent = await tray.balloon(
      'بروزرسانی لازم است',
      'برای اتصال، نرم افزار را به آخرین نسخه پایدار بروزرسانی کنید.',
      warning: true,
    );
    if (sent) _forceUpdateNoticed = true;
  }

  void _onOccasionChanged() {
    if (!mounted) return;
    final Occasion? today = OccasionService.instance.today.value;
    if (today?.id != _occasionToday?.id) setState(() => _occasionToday = today);
  }

  /// Updates today's occasion and sends its notice once per exact day.
  Future<void> _refreshOccasion() async {
    if (!mounted) return;
    final DateTime now = DateTime.now();
    final Occasion? today = OccasionService.instance.activeAt(now);
    if (today?.id != _occasionToday?.id) {
      setState(() => _occasionToday = today);
    }
    OccasionService.instance.publishToday(today);
    unawaited(_refreshForceUpdate());
    final Occasion? due = await OccasionService.instance.pendingNotice(now);
    if (due == null || !mounted) return;
    final TrayService? tray = context.maybeRead<TrayService>();
    final bool sent = tray != null && await tray.balloon(due.notice, due.subtitle);
    // Recorded only after the taskbar/notification really went out; otherwise
    // the next refresh (timer or app resume) retries the same notice.
    if (sent) await OccasionService.instance.markNoticeShown(due, now);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool visible = AppShell.isLifecycleVisible(state);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _wasLeftApp = true;
    }
    _propagateVisibility(visible);
    if (_appVisible != visible && mounted) {
      setState(() => _appVisible = visible);
    }
    if (state == AppLifecycleState.resumed) {
      _triggerAutoSync(force: _index == 2);
      unawaited(_refreshOccasion());
      final AuthController? auth = context.maybeRead<AuthController>();
      if (auth != null) {
        unawaited(auth.syncAnnouncement());
      }
      final UpdateController? updates = context.maybeRead<UpdateController>();
      final SettingsController? settings =
          context.maybeRead<SettingsController>();
      if (updates != null) {
        if (_wasLeftApp) {
          _wasLeftApp = false;
          updates.resetBannerDismissal();
        }
        if (settings == null || settings.settings.checkUpdatesOnStart) {
          unawaited(updates.checkIfDue(silent: true));
        }
      }
      unawaited(_maybeShowTelegramChannelPrompt());
    }
  }

  Future<void> _handleTrayEvent(String event) async {
    final VpnController vpn = context.read<VpnController>();
    switch (event) {
      case 'show':
        await widget.windowService.show();
        _propagateVisibility(true);
        if (mounted && !_appVisible) {
          setState(() => _appVisible = true);
        }
        _triggerAutoSync(force: true);
        unawaited(_maybeShowTelegramChannelPrompt());
        break;
      case 'balloon_click':
        await widget.windowService.show();
        _propagateVisibility(true);
        if (mounted) {
          setState(() {
            _appVisible = true;
            _index = 0;
          });
        }
        _triggerAutoSync(force: true);
        final TrayService? tray = context.maybeRead<TrayService>();
        final AuthController? auth = context.maybeRead<AuthController>();
        final String? promoUrl = tray?.consumeRecentPromoActionUrl();
        final PromoAnnouncement? clicked = (promoUrl == null || auth == null)
            ? null
            : _promoForActionUrl(auth, promoUrl);
        if (clicked != null && auth != null) {
          final AuthController shownAuth = auth;
          unawaited(
            PromoAnnouncementPrompt.show(
              context,
              promo: clicked,
              initialImageBytes: shownAuth.promoImageBytesFor(clicked),
              loadImage: () => shownAuth.loadPromoImageBytesFor(clicked),
            ),
          );
        } else {
          unawaited(_maybeShowTelegramChannelPrompt());
        }
        break;
      case 'servers':
        await widget.windowService.show();
        _propagateVisibility(true);
        if (mounted) {
          setState(() {
            _appVisible = true;
            _index = 0;
          });
        }
        unawaited(_maybeShowTelegramChannelPrompt());
        break;
      case 'settings':
        await widget.windowService.show();
        _propagateVisibility(true);
        if (mounted) {
          setState(() {
            _appVisible = true;
            _settingsNavVersion++;
            _index = 3;
          });
        }
        unawaited(_maybeShowTelegramChannelPrompt());
        break;
      case 'toggle':
        if (vpn.status.active) {
          await vpn.disconnect();
        } else {
          await vpn.connect();
        }
        break;
      case 'quit':
        try {
          await widget.windowService.hide();
        } catch (_) {}
        await vpn.shutdownForExit();
        await widget.windowService.quit();
        break;
      default:
        break;
    }
  }

  void _openNotifications() {
    final AuthController auth = context.read<AuthController>();
    showDialog<void>(
      context: context,
      builder: (BuildContext context) {
        return _NotificationsDialog(auth: auth);
      },
    );
  }

  void _openShareDialog() {
    ShareAppDialog.show(
      context,
      initialPlatform: ShareTargetPlatform.windows,
    );
  }

  int _settingsNavVersion = 0;

  Widget _buildActivePage(int index) {
    switch (index) {
      case 1:
        return const DevicePage();
      case 2:
        return const AccountPage();
      case 3:
        return SettingsPage(key: ValueKey<int>(_settingsNavVersion));
      case 4:
        return const LogsPage();
      case 5:
        return const AboutPage();
      case 6:
        return const UpdatesPage();
      case 0:
      default:
        return const ConnectPage();
    }
  }

  @override
  Widget build(BuildContext context) {
    final VpnStatus vpnStatus = context.select<VpnController, VpnStatus>(
      (VpnController v) => v.status,
    );
    final int unreadCount = context.select<AuthController, int>(
      (AuthController a) => a.unreadCount,
    );
    final bool hasUpdate = context.select<UpdateController, bool>(
      (UpdateController u) => u.available != null,
    );
    final SettingsController settings = context.read<SettingsController>();
    final bool occasionEffects = context.select<SettingsController, bool>(
      (SettingsController s) => s.settings.occasionEffects,
    );
    final UmbrellaColors colors = context.colors;

    return Scaffold(
      backgroundColor: colors.background,
      body: Column(
        children: <Widget>[
          TitleBar(
            status: vpnStatus,
            onDragStart: widget.windowService.startDragging,
            onMinimize: widget.windowService.minimize,
            onMaximize: widget.windowService.toggleMaximize,
            onClose: () => widget.windowService.onWindowClose(),
            unread: unreadCount,
            onNotifications: _openNotifications,
            onShare: _openShareDialog,
            onToggleTheme: () => settings.toggleTheme(
              effectiveBrightness: Theme.of(context).brightness,
            ),
            darkTheme: Theme.of(context).brightness == Brightness.dark,
          ),
          Expanded(
            child: Row(
              children: <Widget>[
                SideNav(
                  destinations: _destinations,
                  index: _index,
                  onSelect: (int value) {
                    playUiClick(context);
                    setState(() {
                      if (value == 3) {
                        _settingsNavVersion++;
                      }
                      _index = value;
                    });
                    if (value == 2) {
                      _triggerAutoSync(force: true, accountOnly: true);
                    }
                  },
                  status: vpnStatus,
                  onStatusTap: () {
                    playUiClick(context);
                    if (_index != 0) {
                      setState(() => _index = 0);
                    }
                  },
                  onShare: _openShareDialog,
                  updateAvailable: hasUpdate,
                ),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: AppMetrics.maxContentWidth,
                      ),
                      child: SizedBox.expand(
                        child: RepaintBoundary(
                          child: Stack(
                            fit: StackFit.expand,
                            children: <Widget>[
                              Offstage(
                                offstage: _index != 1,
                                child: TickerMode(
                                  enabled: _appVisible && _index == 1,
                                  child: MenuPageBackdrop(
                                    child: const DevicePage(),
                                  ),
                                ),
                              ),
                              Offstage(
                                offstage: _index != 6,
                                child: TickerMode(
                                  enabled: _appVisible && _index == 6,
                                  child: MenuPageBackdrop(
                                    child: const UpdatesPage(),
                                  ),
                                ),
                              ),
                              if (_index != 1 && _index != 6)
                                TickerMode(
                                  enabled: _appVisible,
                                  child: _index == 0
                                      ? _buildActivePage(_index)
                                      : MenuPageBackdrop(
                                          child: _buildActivePage(_index),
                                        ),
                                ),
                                if (_occasionToday != null && occasionEffects)
                                  Positioned.fill(
                                    child: OccasionEffectLayer(
                                      occasion: _occasionToday!,
                                    ),
                                  ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NotificationsDialog extends StatefulWidget {
  const _NotificationsDialog({required this.auth});

  final AuthController auth;

  @override
  State<_NotificationsDialog> createState() => _NotificationsDialogState();
}

class _NotificationsDialogState extends State<_NotificationsDialog> {
  bool _unreadOnly = false;
  final Set<String> _expandedKeys = <String>{};
  Timer? _autoPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(widget.auth.fetchNotifications(includeHistory: true));
    });
    _autoPollTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && widget.auth.signedIn) {
        unawaited(widget.auth.fetchNotifications(includeHistory: true));
      }
    });
  }

  @override
  void dispose() {
    _autoPollTimer?.cancel();
    super.dispose();
  }

  static Color _tone(UmbrellaColors colors, String level) {
    switch (level.toLowerCase()) {
      case 'error':
      case 'danger':
        return colors.danger;
      case 'warning':
        return colors.warning;
      case 'success':
        return colors.success;
      default:
        return colors.info;
    }
  }

  static IconData _icon(String level) {
    switch (level.toLowerCase()) {
      case 'error':
      case 'danger':
        return Icons.error_rounded;
      case 'warning':
        return Icons.warning_amber_rounded;
      case 'success':
        return Icons.check_circle_rounded;
      default:
        return Icons.campaign_rounded;
    }
  }

  void _onTapItem(AppNotification item) {
    final String key = item.identityKey;
    widget.auth.markNotificationRead(item);
    setState(() {
      if (!_expandedKeys.remove(key)) {
        _expandedKeys.add(key);
      }
    });
  }

  static String _headerSubtitle(int total, int unread) {
    if (total == 0) {
      return 'هنوز اعلانی ثبت نشده است';
    }
    if (unread > 0) {
      return '${Fa.num(unread)} اعلان خوانده نشده از ${Fa.num(total)} اعلان';
    }
    return '${Fa.num(total)} اعلان ثبت شده (همه خوانده شده)';
  }

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return Dialog(
      insetPadding: const EdgeInsets.all(AppMetrics.space7),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: AppMetrics.dialogMaxWidth,
          maxHeight: AppMetrics.dialogMaxHeight,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.space5,
            AppMetrics.space5,
            AppMetrics.space5,
            AppMetrics.space4,
          ),
          child: ListenableBuilder(
            listenable: widget.auth,
            builder: (BuildContext context, Widget? child) {
              final List<AppNotification> all = widget.auth.notifications;
              final int unread = widget.auth.unreadCount;
              final bool loading = widget.auth.loadingNotifications;
              final List<AppNotification> items = _unreadOnly
                  ? all.where((AppNotification n) => !n.read).toList()
                  : all;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      IconSquare(
                        icon: Icons.notifications_active_rounded,
                        color: colors.primary,
                        size: AppMetrics.iconBoxLg,
                      ),
                      const SizedBox(width: AppMetrics.space3),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              Fa.num('اعلان ها'),
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w900),
                            ),
                            Text(
                              Fa.num(_headerSubtitle(all.length, unread)),
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(color: colors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      if (loading)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppMetrics.space2,
                          ),
                          child: SizedBox(
                            width: AppMetrics.iconSm,
                            height: AppMetrics.iconSm,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.primary,
                            ),
                          ),
                        ),
                      const SizedBox(width: AppMetrics.space2),
                      IconAction(
                        icon: Icons.close_rounded,
                        tooltip: 'بستن',
                        size: AppMetrics.iconBoxSm,
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppMetrics.space3),

                  Wrap(
                    spacing: AppMetrics.space2,
                    runSpacing: AppMetrics.space2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      _FilterChip(
                        icon: Icons.inbox_rounded,
                        label: 'همه',
                        count: all.length,
                        selected: !_unreadOnly,
                        onTap: () => setState(() => _unreadOnly = false),
                      ),
                      _FilterChip(
                        icon: Icons.mark_email_unread_rounded,
                        label: 'خوانده نشده',
                        count: unread,
                        selected: _unreadOnly,
                        onTap: () => setState(() => _unreadOnly = true),
                      ),
                      if (unread > 0)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(
                              0,
                              AppMetrics.controlHeightSmall,
                            ),
                          ),
                          onPressed: withUiClick(
                            context,
                            widget.auth.markNotificationsRead,
                          ),
                          icon: const Icon(
                            Icons.done_all_rounded,
                            size: AppMetrics.iconSm,
                          ),
                          label: Text(Fa.num('همه خوانده شد')),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppMetrics.space3),
                  const Divider(height: AppMetrics.space1),
                  const SizedBox(height: AppMetrics.space3),

                  Expanded(
                    child: items.isEmpty
                        ? EmptyState(
                            icon: _unreadOnly
                                ? Icons.mark_email_read_rounded
                                : Icons.notifications_off_rounded,
                            title: _unreadOnly
                                ? 'اعلان خوانده نشده ای نیست'
                                : 'اعلانی وجود ندارد',
                            message: _unreadOnly
                                ? 'برای مشاهده اعلان های قبلی روی بخش «همه» بزنید.'
                                : 'اعلان های تازه و قبلی حساب و اشتراک شما اینجا نگهداری و نمایش داده می شوند.',
                          )
                        : ListView.separated(
                            itemCount: items.length,
                            separatorBuilder:
                                (BuildContext context, int index) =>
                                    const SizedBox(height: AppMetrics.space2),
                            itemBuilder: (BuildContext context, int index) {
                              final AppNotification item = items[index];
                              final Color tone = _tone(colors, item.level);
                              final bool expanded =
                                  _expandedKeys.contains(item.identityKey);
                              return GlassCard(
                                onTap: () => _onTapItem(item),
                                padding: const EdgeInsets.all(AppMetrics.space3),
                                radius: AppMetrics.radiusMd,
                                borderColor: !item.read
                                    ? colors.primary.withValues(alpha: 0.4)
                                    : colors.border,
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    IconSquare(
                                      icon: _icon(item.level),
                                      color: tone,
                                      size: AppMetrics.iconBoxSm,
                                    ),
                                    const SizedBox(width: AppMetrics.space3),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: <Widget>[
                                          Row(
                                            children: <Widget>[
                                              if (!item.read) ...<Widget>[
                                                Container(
                                                  width: AppMetrics.space2,
                                                  height: AppMetrics.space2,
                                                  decoration: BoxDecoration(
                                                    shape: BoxShape.circle,
                                                    color: colors.primary,
                                                  ),
                                                ),
                                                const SizedBox(
                                                  width: AppMetrics.space2,
                                                ),
                                              ],
                                              Expanded(
                                                child: Text(
                                                  Fa.num(item.compactTitle),
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .titleSmall
                                                      ?.copyWith(
                                                        color:
                                                            colors.textPrimary,
                                                        fontWeight: !item.read
                                                            ? FontWeight.w800
                                                            : FontWeight.w700,
                                                      ),
                                                ),
                                              ),
                                              const SizedBox(
                                                width: AppMetrics.space2,
                                              ),
                                              Flexible(
                                                child: Text(
                                                  Fa.num(
                                                    Fa.relative(item.sentAt),
                                                  ),
                                                  textAlign: TextAlign.end,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .labelSmall
                                                      ?.copyWith(
                                                        color: colors
                                                            .textSecondary,
                                                        fontSize: AppMetrics
                                                            .fontMicro,
                                                      ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (item.compactBody.isNotEmpty) ...<
                                              Widget>[
                                            const SizedBox(
                                              height: AppMetrics.space1,
                                            ),
                                            Text(
                                              Fa.num(item.compactBody),
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color:
                                                        colors.textSecondary,
                                                    height: 1.5,
                                                  ),
                                            ),
                                          ],
                                          if (expanded &&
                                              item.historyBody.trim().isNotEmpty &&
                                              item.historyBody !=
                                                  item.compactBody) ...<Widget>[
                                            const SizedBox(
                                              height: AppMetrics.space2,
                                            ),
                                            Text(
                                              Fa.num(item.historyBody),
                                              softWrap: true,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color:
                                                        colors.textSecondary,
                                                    height: 1.5,
                                                  ),
                                            ),
                                          ],
                                          if (expanded &&
                                              item.sentAt != null) ...<Widget>[
                                            const SizedBox(
                                              height: AppMetrics.space2,
                                            ),
                                            Text(
                                              Fa.num(
                                                Fa.dateTime(item.sentAt),
                                              ),
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelSmall
                                                  ?.copyWith(
                                                    color:
                                                        colors.textSecondary,
                                                    fontSize:
                                                        AppMetrics.fontMicro,
                                                  ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: AppMetrics.space3),
                  OutlinedButton.icon(
                    onPressed: withUiClick(context, () => Navigator.of(context).pop()),
                    icon: const Icon(
                      Icons.check_rounded,
                      size: AppMetrics.iconSm,
                    ),
                    label: Text(Fa.num('بستن')),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final Color fg = selected ? colors.primary : colors.textSecondary;
    return InkWell(
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      onTap: withUiClick(context, onTap),
      child: Container(
        constraints: const BoxConstraints(
          minHeight: AppMetrics.controlHeightSmall,
        ),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.space3,
          vertical: AppMetrics.space2,
        ),
        decoration: BoxDecoration(
          color: selected
              ? colors.primary.withValues(alpha: 0.16)
              : colors.surfaceHigh,
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          border: Border.all(
            color: selected
                ? colors.primary.withValues(alpha: 0.5)
                : colors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: AppMetrics.iconXs, color: fg),
            const SizedBox(width: AppMetrics.space1),
            Text(
              Fa.num(label),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: selected ? FontWeight.w900 : FontWeight.w600,
                    color: fg,
                  ),
            ),
            const SizedBox(width: AppMetrics.space1),
            Text(
              Fa.num(count),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w800,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
