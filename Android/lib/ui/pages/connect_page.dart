import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/persian.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../platform/services.dart';
import '../../state/auth_controller.dart';
import '../../state/security_controller.dart';
import '../../state/subscription_controller.dart';
import '../../state/toast_controller.dart';
import '../../state/update_controller.dart';
import '../../vpn/proxy_security.dart';
import '../../vpn/vpn_controller.dart';
import '../widgets/common.dart';
import '../widgets/flag_view.dart';
import '../widgets/live_clock.dart';
import '../widgets/quick_connection_panel.dart';
import '../widgets/security_shield_dialog.dart';

class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key});

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  bool _updatePopupOpen = false;
  String _updatePopupVersion = '';
  String _securityPopupKey = '';
  bool _securityPopupOpen = false;
  bool _preConnectBusy = false;
  bool _orbFocused = false;
  int _preConnectEpoch = 0;

  static String _connectedFlag(VpnController vpn) {
    final String fromExit = vpn.geo.flagCode;
    if (fromExit.isNotEmpty) return fromExit;
    return vpn.activeNode?.flagCode ?? '';
  }

  void _scheduleSecurityPopup(SecurityScannerController security) {
    final String key = security.threats.map((SecurityThreat t) => t.name).join('|');
    if (_securityPopupOpen || key == _securityPopupKey) {
      return;
    }
    _securityPopupOpen = true;
    _securityPopupKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _securityPopupOpen = false;
        return;
      }
      unawaited(
        SecurityShieldDialog.show(context).whenComplete(() {
          _securityPopupOpen = false;
        }),
      );
    });
  }

  void _scheduleUpdatePopup(UpdateController updates, UpdateInfo info) {
    if (_updatePopupOpen || _updatePopupVersion == info.version) {
      return;
    }
    _updatePopupOpen = true;
    _updatePopupVersion = info.version;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _updatePopupOpen = false;
        return;
      }
      showDialog<void>(
        context: context,
        barrierDismissible: !info.mandatory,
        builder: (BuildContext dialogContext) {
          return PopScope(
            canPop: !info.mandatory,
            child: ListenableBuilder(
              listenable: updates,
              builder: (BuildContext innerContext, Widget? child) {
                if (!updates.showBanner &&
                    !updates.downloading &&
                    !updates.installing) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).maybePop();
                    }
                  });
                }
                return AlertDialog(
                  scrollable: true,
                  contentPadding: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppMetrics.radiusHuge),
                  ),
                  content: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: AppMetrics.telegramDialogWidth),
                    child: SingleChildScrollView(
                      child: _UpdateBanner(
                        updates: updates,
                        info: info,
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ).whenComplete(() => _updatePopupOpen = false);
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final SubscriptionController subs =
          context.read<SubscriptionController>();
      final AuthController auth = context.read<AuthController>();
      final VpnController vpn = context.read<VpnController>();
      await OccasionService.instance.load();
      if (!mounted) {
        return;
      }
      setState(() {});
      if (auth.signedIn &&
          subs.totalNodes == 0 &&
          !subs.loadingAll &&
          !subs.personalLoading) {
        await subs.syncPersonal();
      }
      if (mounted &&
          !vpn.measuring &&
          vpn.nodes.isNotEmpty &&
          vpn.nodes.every((VpnNode node) => !node.hasPing)) {
        unawaited(vpn.refreshPings(all: false, tunnelProbe: false));
      }
    });
  }

  static String _connectedNote(VpnController vpn) {
    final int ping = vpn.activePingMs;
    if (ping > 0) {
      return 'پینگ ${Fa.ms(ping)}';
    }
    return 'اتصال امن برقرار است';
  }

  static IconData _greetingIcon() {
    switch (Fa.greetingKey()) {
      case 'morning':
        return Icons.wb_twilight_rounded;
      case 'noon':
        return Icons.wb_sunny_rounded;
      case 'evening':
        return Icons.nights_stay_rounded;
      default:
        return Icons.bedtime_rounded;
    }
  }

  Future<void> _cancelConnection(
    VpnController vpn,
    ToastController toasts,
  ) async {
    if (_preConnectBusy && !vpn.status.busy) {
      setState(() {
        _preConnectEpoch++;
        _preConnectBusy = false;
      });
      toasts.info('اتصال لغو شد');
      return;
    }
    await vpn.cancel();
    if (!mounted) {
      return;
    }
    toasts.info('اتصال لغو شد');
  }

  Future<void> _toggleConnection(
    VpnController vpn,
    SubscriptionController subs,
    ToastController toasts,
  ) async {
    if (vpn.status.busy || _preConnectBusy) {
      return;
    }
    if (vpn.status.active) {
      await vpn.disconnect();
      if (!mounted) return;
      toasts.info('اتصال قطع شد');
      return;
    }
    final AuthController auth = context.read<AuthController>();
    if (!auth.signedIn) {
      toasts.error('ورود لازم است', 'ابتدا وارد حساب کاربری خود شوید.');
      return;
    }
    if (!auth.account.canConnect) {
      toasts.error(auth.account.statusLabelFa, auth.account.accessReason);
      return;
    }
    Future<ConnectOutcome>? pendingConnect;
    if (vpn.nodes.isEmpty) {
      final int epoch = ++_preConnectEpoch;
      setState(() => _preConnectBusy = true);
      try {
        await subs.syncPersonal();
        if (!mounted || epoch != _preConnectEpoch) {
          return;
        }
        pendingConnect = vpn.connect();
      } finally {
        if (mounted && epoch == _preConnectEpoch && _preConnectBusy) {
          setState(() => _preConnectBusy = false);
        }
      }
    }
    final ConnectOutcome outcome = await (pendingConnect ?? vpn.connect());
    if (!mounted) {
      return;
    }
    if (outcome.ok) {
      toasts.success('به سرور آمبرلا متصل شد', _connectedNote(vpn));
    } else if (outcome.needsSecurityCleanup) {
      toasts.error('سپر امنیتی اتصال را مسدود کرد', outcome.message);
      unawaited(SecurityShieldDialog.show(context));
    } else if (!outcome.cancelled) {
      toasts.error('اتصال برقرار نشد', outcome.message);
    }
  }

  void _openConnectionSettings() {
    final UmbrellaColors colors = context.colors;
    final Size viewport = MediaQuery.sizeOf(context);
    showModalBottomSheet<void>(
      context: context,
      anchorPoint: Offset(viewport.width / 2, viewport.height / 2),
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      enableDrag: true,
      constraints: const BoxConstraints(maxWidth: AppMetrics.dialogMaxWidth),
      backgroundColor: colors.surface,
      barrierColor: colors.background.withValues(alpha: 0.68),
      elevation: AppMetrics.space6,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppMetrics.radiusXxl),
        ),
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (BuildContext context) => const _ConnectionSettingsSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final VpnController vpn = context.watch<VpnController>();
    final AuthController auth = context.watch<AuthController>();
    final SubscriptionController subs = context.watch<SubscriptionController>();
    final SecurityScannerController? security =
        context.maybeWatch<SecurityScannerController>();
    final UpdateController? updates = context.maybeWatch<UpdateController>();
    final UpdateInfo? availableUpdate = updates?.available;
    if (updates != null && availableUpdate != null && updates.showBanner) {
      _scheduleUpdatePopup(updates, availableUpdate);
    }
    if (security != null && security.hasBlockingThreats) {
      _scheduleSecurityPopup(security);
    }
    final ToastController toasts = context.read<ToastController>();
    final UmbrellaColors colors = context.colors;
    final bool preConnecting =
        _preConnectBusy && vpn.status == VpnStatus.disconnected;
    final VpnStatus status =
        preConnecting ? VpnStatus.connecting : vpn.status;
    final String statusMessage =
        preConnecting ? 'در حال آماده سازی اتصال...' : vpn.message;
    final Color tone = VpnVisuals.color(context, status);
    final bool connected = status == VpnStatus.connected;
    final String flagCode = connected ? _connectedFlag(vpn) : '';
    final Account account = auth.account;

    final bool hasAccessBanner = !account.canConnect;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints outer) {
        final bool phoneSized = outer.maxWidth < 520;
        final EdgeInsets pagePad = phoneSized
            ? const EdgeInsets.symmetric(
                horizontal: AppMetrics.space3,
                vertical: AppMetrics.space2,
              )
            : AppMetrics.responsivePagePadding(context);
        final bool compactCard =
            outer.maxWidth < 480 || outer.maxHeight < 640;
        final EdgeInsets cardPad = phoneSized
            ? const EdgeInsets.symmetric(
                horizontal: AppMetrics.space3 + 2,
                vertical: AppMetrics.space2 + 2,
              )
            : (compactCard
                ? const EdgeInsets.fromLTRB(
                    AppMetrics.space4,
                    AppMetrics.space3,
                    AppMetrics.space4,
                    AppMetrics.space3,
                  )
                : const EdgeInsets.fromLTRB(
                    AppMetrics.space6,
                    AppMetrics.space5,
                    AppMetrics.space6,
                    AppMetrics.space5,
                  ));
        final double innerWidth =
            (outer.maxWidth - pagePad.horizontal - cardPad.horizontal)
                .clamp(200.0, 2000.0);
        final double innerHeight =
            (outer.maxHeight - pagePad.vertical - cardPad.vertical)
                .clamp(200.0, 2000.0);
        final bool landscapeSplit =
            innerWidth >= 480 && innerHeight < 470;
        final bool shortHeight = !landscapeSplit && outer.maxHeight < 700;
        final bool veryNarrow = innerWidth < 290;

        final Widget greetingBlock = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.space1 / 2),
                  child: Icon(
                    _greetingIcon(),
                    size: phoneSized ? AppMetrics.iconSm : AppMetrics.iconMd,
                    color: colors.warning,
                  ),
                ),
                const SizedBox(width: AppMetrics.space2),
                Expanded(
                  child: Text(
                    Fa.num(
                      'سلام ${account.displayName}، '
                      '${Fa.greeting()}',
                    ),
                    softWrap: true,
                    style: (phoneSized || landscapeSplit
                            ? Theme.of(context).textTheme.titleSmall
                            : Theme.of(context).textTheme.titleMedium)
                        ?.copyWith(fontWeight: FontWeight.w900),
                  ),
                ),
              ],
            ),
            if (!landscapeSplit && !shortHeight) ...<Widget>[
              const SizedBox(height: AppMetrics.space1 / 2),
              LiveDateTimeLine(
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                      fontSize: phoneSized ? AppMetrics.fontCaption : null,
                    ),
              ),
            ],
          ],
        );

        final Widget header = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (veryNarrow && !landscapeSplit) ...<Widget>[
              greetingBlock,
              const SizedBox(height: AppMetrics.space2),
              Wrap(
                spacing: AppMetrics.space2,
                runSpacing: AppMetrics.space1,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  if (security != null)
                    const SecurityStatusBadge(dense: true),
                  if (subs.needsLogin)
                    Pill(
                      label: 'برای اشتراک وارد شو',
                      icon: Icons.login_rounded,
                      color: colors.warning,
                      dense: true,
                    ),
                ],
              ),
            ] else ...<Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Expanded(child: greetingBlock),
                  if (subs.needsLogin && innerWidth >= 420) ...<Widget>[
                    const SizedBox(width: AppMetrics.space2),
                    Pill(
                      label: 'برای اشتراک وارد شو',
                      icon: Icons.login_rounded,
                      color: colors.warning,
                      dense: landscapeSplit,
                    ),
                  ],
                  if (security != null && landscapeSplit) ...<Widget>[
                    const SizedBox(width: AppMetrics.space2),
                    const SecurityStatusBadge(dense: true),
                  ],
                  if (security != null && !landscapeSplit) ...<Widget>[
                    const SizedBox(width: AppMetrics.space2),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: innerWidth * 0.44,
                      ),
                      child: SecurityStatusBadge(dense: phoneSized),
                    ),
                  ],
                ],
              ),
              if (subs.needsLogin && innerWidth < 420 && !landscapeSplit)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.space1),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Pill(
                      label: 'برای اشتراک وارد شو',
                      icon: Icons.login_rounded,
                      color: colors.warning,
                      dense: true,
                    ),
                  ),
                ),
            ],
            if (hasAccessBanner)
              Padding(
                padding: EdgeInsets.only(
                  top: landscapeSplit ? AppMetrics.space1 : AppMetrics.space2,
                ),
                child: _AccessBanner(
                  title: account.channelDisabled
                      ? 'عضویت در کانال رسمی تلگرام ضروری است'
                      : (account.enable
                          ? 'اشتراک شما اجازه اتصال ندارد'
                          : 'حساب شما مسدود شده است'),
                  message: account.accessReason,
                  dense: phoneSized || landscapeSplit,
                ),
              ),
          ],
        );

        Widget buildOrbWidget(double orbSize) {
          return Semantics(
            button: true,
            label: status.busy
                ? 'لغو اتصال'
                : (status.active ? 'قطع اتصال' : 'اتصال'),
            child: InkWell(
              customBorder: const CircleBorder(),
              onFocusChange: (bool focused) {
                if (_orbFocused != focused && mounted) {
                  setState(() => _orbFocused = focused);
                }
              },
              onTap: status == VpnStatus.disconnecting
                  ? null
                  : withUiClick(
                      context,
                      status.busy
                          ? () => _cancelConnection(vpn, toasts)
                          : () => _toggleConnection(vpn, subs, toasts),
                    ),
              child: Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  StatusOrb(
                    image: vpn.orbImage,
                    color: tone,
                    size: orbSize,
                    active: status.busy,
                  ),
                  if (!status.busy)
                    Positioned(
                      right: orbSize * 0.06,
                      bottom: orbSize * 0.06,
                      child: Container(
                        width: orbSize * 0.24,
                        height: orbSize * 0.24,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: (status.active
                                  ? colors.danger
                                  : colors.primary)
                              .withValues(alpha: 0.94),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: (status.active
                                      ? colors.danger
                                      : colors.primary)
                                  .withValues(alpha: 0.38),
                              blurRadius: 24,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: Icon(
                          Icons.power_settings_new_rounded,
                          size: orbSize * 0.12,
                          color: colors.onPrimary,
                        ),
                      ),
                    ),
                  if (_orbFocused)
                    IgnorePointer(
                      child: Container(
                        width: orbSize,
                        height: orbSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: colors.primary, width: 4),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        }

        Widget buildStatusTexts({required bool dense}) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (connected && flagCode.isNotEmpty) ...<Widget>[
                    FlagView(code: flagCode),
                    const SizedBox(width: AppMetrics.space2),
                  ],
                  Flexible(
                    child: Text(
                      Fa.num(
                        connected ? 'به سرور آمبرلا متصل شد' : status.label,
                      ),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            fontSize: dense ? AppMetrics.fontStatusDense : AppMetrics.fontStatus,
                            height: 1.25,
                            fontWeight: FontWeight.w900,
                            color: tone,
                          ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: dense ? AppMetrics.space1 / 2 : AppMetrics.space1),
              if (connected)
                _PingLine(pingMs: vpn.activePingMs)
              else
                Text(
                  Fa.num(statusMessage),
                  textAlign: TextAlign.center,
                  style: (dense
                          ? Theme.of(context).textTheme.bodySmall
                          : Theme.of(context).textTheme.bodyMedium)
                      ?.copyWith(color: colors.textSecondary),
                ),
              if (connected &&
                  vpn.activeNode != null &&
                  ProxySecurity.warning(vpn.activeNode!) != null) ...<Widget>[
                SizedBox(height: dense ? AppMetrics.space1 / 2 : AppMetrics.space1),
                Text(
                  Fa.num(ProxySecurity.warning(vpn.activeNode!)!),
                  textAlign: TextAlign.center,
                  style: (dense
                          ? Theme.of(context).textTheme.bodySmall
                          : Theme.of(context).textTheme.bodyMedium)
                      ?.copyWith(color: colors.warning),
                ),
              ],
              if (!connected && vpn.hostCheckSummary.isNotEmpty) ...<Widget>[
                SizedBox(height: dense ? AppMetrics.space1 / 2 : AppMetrics.space1),
                Text(
                  Fa.num(vpn.hostCheckSummary),
                  textAlign: TextAlign.center,
                  style: (dense
                          ? Theme.of(context).textTheme.bodySmall
                          : Theme.of(context).textTheme.bodyMedium)
                      ?.copyWith(color: colors.textSecondary),
                ),
              ],
              if (vpn.settings.antiShutdownMode) ...<Widget>[
                SizedBox(height: dense ? AppMetrics.space1 / 2 : AppMetrics.space1),
                Text(
                  Fa.num(
                    vpn.usingCachedNodes
                        ? 'حالت ضد قطع اینترنت روشن است؛ از آخرین پیکربندی سالم ذخیره شده استفاده می شود.'
                        : 'حالت ضد قطع اینترنت روشن است.',
                  ),
                  textAlign: TextAlign.center,
                  style: (dense
                          ? Theme.of(context).textTheme.bodySmall
                          : Theme.of(context).textTheme.bodyMedium)
                      ?.copyWith(color: colors.textSecondary),
                ),
              ],
            ],
          );
        }

        Widget buildControls({
          required double buttonHeight,
          required double secondaryHeight,
          required double gapAfterPrimary,
        }) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppMetrics.controlMaxWidth,
                ),
                child: SizedBox(
                width: double.infinity,
                child: status.busy
                    ? GradientButton(
                        label: status == VpnStatus.disconnecting
                            ? 'در حال لغو...'
                            : 'لغو اتصال',
                        icon: Icons.cancel_rounded,
                        height: buttonHeight,
                        tone: colors.warning,
                        tvAutofocus: true,
                        loading: status == VpnStatus.disconnecting,
                        onPressed: status == VpnStatus.disconnecting
                            ? null
                            : () => _cancelConnection(vpn, toasts),
                      )
                    : GradientButton(
                        label: status.active ? 'قطع اتصال' : 'اتصال',
                        icon: Icons.power_settings_new_rounded,
                        height: buttonHeight,
                        tone: status.active ? colors.danger : colors.primary,
                        tvAutofocus: true,
                        onPressed: () =>
                            _toggleConnection(vpn, subs, toasts),
                      ),
                ),
              ),
              if (!account.canConnect)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.space2),
                  child: Text(
                    Fa.num('اتصال تا تمدید یا رفع مسدودی اشتراک ممکن نیست.'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: colors.danger),
                  ),
                ),
              SizedBox(height: gapAfterPrimary),
              ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppMetrics.controlMaxWidth,
                ),
                child: SizedBox(
                width: double.infinity,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: secondaryHeight),
                  child: OutlinedButton.icon(
                  key: const ValueKey<String>(
                    'connection-settings-button',
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(0, secondaryHeight),
                    backgroundColor:
                        colors.surfaceHigh.withValues(alpha: 0.55),
                    side: BorderSide(
                      color: colors.border.withValues(alpha: 0.9),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.space3,
                    ),
                    textStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  onPressed: withUiClick(context, _openConnectionSettings),
                  icon: Icon(
                    Icons.tune_rounded,
                    size: AppMetrics.iconSm,
                    color: colors.primary,
                  ),
                  label: const Text('تنظیمات اتصال'),
                  ),
                ),
                ),
              ),
            ],
          );
        }

        final LinearGradient cardGradient = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color.alphaBlend(
              tone.withValues(
                alpha: Theme.of(context).brightness == Brightness.light
                    ? 0.08
                    : 0.12,
              ),
              colors.surface,
            ),
            colors.surface,
            colors.backgroundAlt,
          ],
        );

        if (landscapeSplit) {
          return heightFloorScroll(context, outer, Padding(
            padding: pagePad,
            child: GlassCard(
              radius: AppMetrics.radiusXl,
              padding: cardPad,
              gradient: cardGradient,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  header,
                  Expanded(
                    child: LayoutBuilder(
                      builder: (BuildContext context, BoxConstraints centerBox) {
                        final double cW = centerBox.maxWidth;
                        final double cH = centerBox.maxHeight;
                        final double sideOrb = (cH - 58)
                            .clamp(108.0, 190.0)
                            .clamp(108.0, cW * 0.36);
                        return Row(
                          children: <Widget>[
                            Expanded(
                              flex: 4,
                              child: Center(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      buildOrbWidget(sideOrb),
                                      const SizedBox(height: AppMetrics.space2),
                                      SizedBox(
                                        width: cW * 0.42,
                                        child: buildStatusTexts(dense: false),
                                      ),
                                    ],
                                    ),
                                    ),
                                  ),
                            ),
                            const SizedBox(width: AppMetrics.space4),
                            Expanded(
                              flex: 5,
                              child: Center(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: SizedBox(
                                    width: (cW * 0.54)
                                        .clamp(220.0, AppMetrics.controlMaxWidth),
                                    child: buildControls(
                                      buttonHeight: AppMetrics.controlHeightSmall,
                                      secondaryHeight: AppMetrics.controlHeightSmall,
                                      gapAfterPrimary: AppMetrics.space2,
                                    ),
                                    ),
                                    ),
                                  ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: AppMetrics.space2),
                  _ConnectionStats(
                    vpn: vpn,
                    connected: connected,
                    dense: true,
                  ),
                ],
              ),
            ),
          ), baseHeight: 640, onlyWhenScaled: true);
        }

        return heightFloorScroll(context, outer, Padding(
          padding: pagePad,
          child: GlassCard(
            radius: compactCard ? AppMetrics.radiusXl : AppMetrics.radiusHuge,
            padding: cardPad,
            gradient: cardGradient,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                header,
                Expanded(
                  child: LayoutBuilder(
                    builder: (BuildContext context, BoxConstraints centerBox) {
                      final double cW = centerBox.maxWidth;
                      final double cH = centerBox.maxHeight;
                      final bool desktopSized =
                          cH >= 480 && cW >= 540;
                      final double buttonHeight = desktopSized
                          ? AppMetrics.controlHeightLarge
                          : (cH >= 430
                              ? AppMetrics.controlHeight
                              : AppMetrics.controlHeightSmall);
                      const double secondaryHeight =
                          AppMetrics.controlHeightSmall;
                      final double gapStatus = desktopSized
                          ? AppMetrics.space3
                          : (shortHeight
                              ? AppMetrics.space1
                              : AppMetrics.space2);
                      final double gapButton = desktopSized
                          ? AppMetrics.space5
                          : (shortHeight
                              ? AppMetrics.space2
                              : AppMetrics.space3);
                      final double gapPrimary = desktopSized
                          ? AppMetrics.space4
                          : (shortHeight
                              ? AppMetrics.space2
                              : AppMetrics.space2 + 2);
                      final double reserved =
                          (desktopSized ? 72 : 66) +
                          buttonHeight +
                          secondaryHeight +
                          gapStatus +
                          gapButton +
                          gapPrimary +
                          (!account.canConnect ? 28 : 0) +
                          6;
                      final double maxOrb = desktopSized
                          ? (cH < 560 ? 250 : (cH < 640 ? 290 : 330))
                          : 224;
                      final double minOrb =
                          outer.maxHeight < 630 ? 96.0 : 126.0;
                      final double orb = (cH - reserved)
                          .clamp(minOrb, maxOrb)
                          .clamp(minOrb, (cW - 12).clamp(minOrb, 330.0));

                      return Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: SizedBox(
                            width: cW,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                buildOrbWidget(orb),
                                SizedBox(height: gapStatus),
                                buildStatusTexts(dense: shortHeight),
                                SizedBox(height: gapButton),
                                buildControls(
                                  buttonHeight: buttonHeight,
                                  secondaryHeight: secondaryHeight,
                                  gapAfterPrimary: gapPrimary,
                                ),
                              ],
                            ),
                            ),
                            ),
                          );
                    },
                  ),
                ),
                SizedBox(
                  height: phoneSized ? AppMetrics.space2 : AppMetrics.space3,
                ),
                _ConnectionStats(
                  vpn: vpn,
                  connected: connected,
                  compact: phoneSized,
                  dense: shortHeight,
                ),
              ],
            ),
          ),
        ), baseHeight: 640, onlyWhenScaled: true);
      },
    );
  }
}

class _ConnectionSettingsSheet extends StatelessWidget {
  const _ConnectionSettingsSheet();

  @override
  Widget build(BuildContext context) {
    final bool enabled = !context.watch<VpnController>().status.busy;
    return ConstrainedBox(
      key: const ValueKey<String>('connection-settings-sheet'),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.86,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom + AppMetrics.space3,
        ),
        child: Center(
          child: QuickConnectionPanel(
            enabled: enabled,
            onClose: () => Navigator.of(context).pop(),
          ),
        ),
      ),
    );
  }
}

class _ConnectionStats extends StatelessWidget {
  const _ConnectionStats({
    required this.vpn,
    required this.connected,
    this.compact = false,
    this.dense = false,
  });

  final VpnController vpn;
  final bool connected;
  final bool compact;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final List<(String, String, IconData, Color)> values =
        <(String, String, IconData, Color)>[
      (
        'پینگ',
        vpn.activePingMs > 0 ? Fa.ms(vpn.activePingMs) : '—',
        Icons.speed_rounded,
        colors.success,
      ),
      (
        'مدت اتصال',
        connected ? Fa.duration(vpn.stats.connectedFor) : '—',
        Icons.timer_outlined,
        colors.info,
      ),
      (
        'دریافتی',
        vpn.stats.available ? Fa.bytes(vpn.stats.rx) : '—',
        Icons.south_rounded,
        colors.primary,
      ),
      (
        'ارسالی',
        vpn.stats.available ? Fa.bytes(vpn.stats.tx) : '—',
        Icons.north_rounded,
        colors.warning,
      ),
    ];
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double scale = MediaQuery.textScalerOf(context)
            .scale(1)
            .clamp(1.0, 2.0)
            .toDouble();
        final bool narrow = constraints.maxWidth / scale < 540;
        final double gap = dense ? AppMetrics.space2 : AppMetrics.space3;
        final double tileWidth = narrow
            ? (constraints.maxWidth - gap) / 2
            : (constraints.maxWidth - gap * 3) / 4;
        return Wrap(
          spacing: gap,
          runSpacing: compact || dense ? AppMetrics.space1 + 2 : AppMetrics.space2,
          children: values
              .map(
                ((String, String, IconData, Color) value) => SizedBox(
                  width: tileWidth,
                  child: _ConnectionStatTile(
                    label: value.$1,
                    value: value.$2,
                    icon: value.$3,
                    accent: value.$4,
                    connected: connected,
                    compact: compact,
                    dense: dense,
                  ),
                ),
              )
              .toList(),
        );
      },
    );
  }
}

class _ConnectionStatTile extends StatelessWidget {
  const _ConnectionStatTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
    this.connected = false,
    this.compact = false,
    this.dense = false,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color accent;
  final bool connected;
  final bool compact;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: dense
            ? AppMetrics.space2
            : (compact ? AppMetrics.space2 : AppMetrics.space3),
        vertical: dense
            ? AppMetrics.space1 + 2
            : (compact ? AppMetrics.space1 + 1 : AppMetrics.space2 + 2),
      ),
      decoration: BoxDecoration(
        color: colors.surfaceHigh.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(
          dense ? AppMetrics.radiusMd : AppMetrics.radiusLg,
        ),
        border: Border.all(
          color: connected && accent == colors.success
              ? colors.success.withValues(alpha: 0.35)
              : colors.border,
        ),
      ),
      child: Row(
        children: <Widget>[
          IconSquare(
            icon: icon,
            color: accent,
            size: dense ? 26 : (compact ? 28 : AppMetrics.iconBoxMd),
            radius: dense ? AppMetrics.radiusSm : AppMetrics.radiusMd,
          ),
          SizedBox(width: dense || compact ? AppMetrics.space2 : AppMetrics.space3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  Fa.num(label),
                  softWrap: true,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.textSecondary,
                        fontSize: dense ? AppMetrics.fontMicro : null,
                      ),
                ),
                SizedBox(height: dense || compact ? 1 : AppMetrics.space1),
                Text(
                  Fa.num(value),
                  softWrap: true,
                  style: (dense
                          ? Theme.of(context).textTheme.labelMedium
                          : Theme.of(context).textTheme.titleSmall)
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PingLine extends StatelessWidget {
  const _PingLine({required this.pingMs});

  final int pingMs;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final bool known = pingMs > 0;
    final Color tone = !known
        ? colors.textSecondary
        : (pingMs < 80
            ? colors.success
            : (pingMs < 180 ? colors.warning : colors.danger));
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(Icons.speed_rounded, size: AppMetrics.iconSm, color: tone),
        const SizedBox(width: AppMetrics.space2),
        Flexible(
          child: Text(
            Fa.num(known ? 'پینگ ${Fa.ms(pingMs)}' : 'پینگ در حال اندازه گیری'),
            textAlign: TextAlign.center,
            softWrap: true,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: tone,
                  fontWeight: FontWeight.w800,
                ),
          ),
        ),
      ],
    );
  }
}

class _AccessBanner extends StatelessWidget {
  const _AccessBanner({
    required this.title,
    required this.message,
    this.dense = false,
  });

  final String title;
  final String message;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: dense ? AppMetrics.space3 : AppMetrics.space4,
        vertical: dense ? AppMetrics.space2 : AppMetrics.space3,
      ),
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        border: Border.all(color: colors.danger.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.lock_rounded,
            size: dense ? AppMetrics.iconSm : AppMetrics.iconMd,
            color: colors.danger,
          ),
          const SizedBox(width: AppMetrics.space2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  Fa.num(title),
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                        color: colors.danger,
                      ),
                ),
                Text(
                  Fa.num(message),
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: colors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({
    required this.updates,
    required this.info,
  });

  final UpdateController updates;
  final UpdateInfo info;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final TextTheme text = Theme.of(context).textTheme;
    final bool active = updates.downloading || updates.installing;
    final bool hasError = updates.error.isNotEmpty;
    final Color accent = hasError ? colors.danger : colors.primary;
    final Color heroForeground =
        AppTheme.gradientForeground(accent, colors.primaryDeep);
    final List<String> changelog = info.changelogItems;
    final String badge = info.preRelease ? 'نسخه آزمایشی' : 'بروزرسانی';
    final String subtitle = hasError
        ? updates.error
        : active
            ? (updates.phase.isNotEmpty
                ? updates.phase
                : 'در حال دریافت بسته به روز رسانی...')
            : (changelog.isNotEmpty
                ? 'امکانات این نسخه:'
                : 'برای دریافت و نصب خودکار اقدام کنید.');

    final Widget actionButton = (updates.downloading && !updates.installing)
        ? OutlinedButton(
            key: const ValueKey<String>('connect-update-action-button'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(AppMetrics.controlHeight),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusButton),
              ),
            ),
            onPressed: withUiClick(context, updates.cancelDownload),
            child: const Text('لغو'),
          )
        : FilledButton.icon(
            key: const ValueKey<String>('connect-update-action-button'),
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: colors.onPrimary,
              minimumSize: const Size.fromHeight(AppMetrics.controlHeight),
              textStyle: const TextStyle(
                fontFamily: AppTheme.fontFamily,
                fontSize: AppMetrics.fontButton,
                fontWeight: FontWeight.w900,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusButton),
              ),
            ),
            onPressed: updates.installing
                ? null
                : withUiClick(
                    context,
                    () => unawaited(updates.downloadAndInstall()),
                  ),
            icon: const Icon(Icons.download_rounded, size: AppMetrics.iconMd),
            label: Text(
              updates.installing
                  ? 'در حال نصب...'
                  : (hasError ? 'تلاش دوباره' : 'دریافت و نصب'),
            ),
          );

    final Widget? laterButton = (!active && !info.mandatory)
        ? TextButton(
            key: const ValueKey<String>('connect-update-dismiss-button'),
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(AppMetrics.minTouchTarget),
              foregroundColor: colors.textSecondary,
            ),
            onPressed: withUiClick(context, updates.dismissBanner),
            child: const Text('بعداً'),
          )
        : null;

    final Widget? closeButton = (!active && !info.mandatory)
        ? IconButton(
            tooltip: 'بستن',
            visualDensity: VisualDensity.standard,
            onPressed: withUiClick(context, updates.dismissBanner),
            icon: Icon(
              Icons.close_rounded,
              size: AppMetrics.iconMd,
              color: heroForeground,
            ),
          )
        : null;

    final Widget hero = Container(
      height: 150,
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: <Color>[accent, colors.primaryDeep],
        ),
      ),
      child: Stack(
        children: <Widget>[
          Center(
            child: Container(
              width: 84,
              height: 84,
              padding: const EdgeInsets.all(AppMetrics.space2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.16),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 18,
                  ),
                ],
              ),
              child: Image.asset(BrandAssets.logo, fit: BoxFit.contain),
            ),
          ),
          PositionedDirectional(
            start: AppMetrics.space3,
            top: AppMetrics.space3,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.space3,
                vertical: AppMetrics.space1,
              ),
              decoration: BoxDecoration(
                color: colors.primaryDeep.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
              ),
              child: Text(
                badge,
                style: TextStyle(
                  color: heroForeground,
                  fontSize: AppMetrics.fontCaption,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
          if (closeButton != null)
            PositionedDirectional(end: 2, top: 2, child: closeButton),
        ],
      ),
    );

    final Widget body = Padding(
      padding: const EdgeInsets.fromLTRB(
        AppMetrics.space5,
        AppMetrics.space5,
        AppMetrics.space5,
        AppMetrics.space5,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            Fa.num('نسخه جدید فیلترشکن آمبرلا'),
            textAlign: TextAlign.center,
            style: text.titleLarge?.copyWith(
              fontWeight: FontWeight.w900,
              color: colors.textPrimary,
              height: 1.3,
            ),
          ),
          const SizedBox(height: AppMetrics.space1),
          Text(
            Fa.num('نسخه \u2066${info.version}\u2069 · $subtitle'),
            textAlign: TextAlign.center,
            softWrap: true,
            style: text.bodyMedium?.copyWith(color: colors.textSecondary),
          ),
          if (!active && !hasError && changelog.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppMetrics.space4),
            for (final String item in changelog)
              Padding(
                padding: const EdgeInsets.only(bottom: AppMetrics.space2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.check_circle_rounded,
                      size: AppMetrics.iconSm,
                      color: accent,
                    ),
                    const SizedBox(width: AppMetrics.space2),
                    Expanded(
                      child: Text(
                        Fa.num(item),
                        softWrap: true,
                        style: text.bodyMedium?.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (updates.downloading) ...<Widget>[
            const SizedBox(height: AppMetrics.space3),
            ProgressLine(
              value: updates.progress,
              color: accent,
              height: 6,
            ),
          ],
          const SizedBox(height: AppMetrics.space5),
          actionButton,
          if (laterButton != null) ...<Widget>[
            const SizedBox(height: AppMetrics.space1),
            laterButton,
          ],
        ],
      ),
    );

    return Container(
      key: const ValueKey<String>('connect-update-banner'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppMetrics.radiusHuge),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[hero, body],
      ),
    );
  }
}
