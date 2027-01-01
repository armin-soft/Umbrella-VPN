import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_config.dart';
import '../../core/persian.dart';
import '../../core/theme.dart';
import '../../platform/services.dart';
import '../../state/security_controller.dart';
import '../../state/toast_controller.dart';
import '../../vpn/vpn_controller.dart';
import 'common.dart';
import 'security_shield_dialog.dart';

class ToastOverlay extends StatelessWidget {
  const ToastOverlay({super.key, required this.controller});

  final ToastController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? child) {
        final List<ToastMessage> items = controller.items;
        return Positioned(
          top: AppMetrics.space4,
          left: AppMetrics.space4,
          right: AppMetrics.space4,
          child: IgnorePointer(
            ignoring: items.isEmpty,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.8,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (final ToastMessage item in items)
                      _ToastCard(
                        key: ValueKey<int>(item.id),
                        message: item,
                        onClose: () => controller.dismiss(item.id),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ToastCard extends StatelessWidget {
  const _ToastCard({super.key, required this.message, required this.onClose});

  final ToastMessage message;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final Color tone;
    final IconData icon;
    switch (message.kind) {
      case ToastKind.success:
        tone = colors.success;
        icon = message.icon ?? Icons.check_circle_rounded;
        break;
      case ToastKind.warning:
        tone = colors.warning;
        icon = message.icon ?? Icons.warning_amber_rounded;
        break;
      case ToastKind.error:
        tone = colors.danger;
        icon = message.icon ?? Icons.error_rounded;
        break;
      case ToastKind.info:
        tone = colors.info;
        icon = message.icon ?? Icons.info_rounded;
        break;
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      builder: (BuildContext context, double value, Widget? child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, -AppMetrics.space4 * (1 - value)),
            child: child,
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.only(bottom: AppMetrics.space3),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppMetrics.dialogMaxWidth,
          ),
          child: Material(
            color: Colors.transparent,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: withUiClick(context, onClose),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppMetrics.space4,
                    vertical: AppMetrics.space3,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
                    border: Border.all(color: tone.withValues(alpha: 0.5)),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: tone.withValues(alpha: 0.18),
                        blurRadius: 26,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      IconSquare(
                        icon: icon,
                        color: tone,
                        size: AppMetrics.iconBoxSm,
                      ),
                      const SizedBox(width: AppMetrics.space3),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              Fa.num(message.title),
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            if (message.message.isNotEmpty) ...<Widget>[
                              const SizedBox(height: AppMetrics.space1),
                              Text(
                                Fa.num(message.message),
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(color: colors.textSecondary),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: AppMetrics.space2),
                      Icon(
                        Icons.close_rounded,
                        size: AppMetrics.iconSm,
                        color: colors.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class TitleBar extends StatelessWidget {
  const TitleBar({
    super.key,
    required this.onDragStart,
    required this.onMinimize,
    required this.onMaximize,
    required this.onClose,
    this.status,
    this.unread = 0,
    this.onNotifications,
    this.onShare,
    this.onToggleTheme,
    this.darkTheme = true,
  });

  final VpnStatus? status;
  final VoidCallback onDragStart;
  final VoidCallback onMinimize;
  final VoidCallback onMaximize;
  final VoidCallback onClose;
  final int unread;
  final VoidCallback? onNotifications;
  final VoidCallback? onShare;

  final VoidCallback? onToggleTheme;
  final bool darkTheme;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final VpnStatus? current = status;
    final Color tone =
        current == null ? colors.primary : VpnVisuals.color(context, current);

    return Container(
      height: AppMetrics.titleBarHeight,
      decoration: BoxDecoration(
        color: colors.backgroundAlt.withValues(alpha: 0.65),
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: <Widget>[
          _WindowButton(icon: Icons.close_rounded, onTap: onClose, danger: true),
          _WindowButton(icon: Icons.crop_square_rounded, onTap: onMaximize),
          _WindowButton(icon: Icons.remove_rounded, onTap: onMinimize),

          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => onDragStart(),
              onDoubleTap: onMaximize,
              child: Center(
                child: current == null
                    ? const SizedBox.shrink()
                    : Container(
                        padding: const EdgeInsets.symmetric(horizontal: AppMetrics.space3, vertical: AppMetrics.space1),
                        decoration: BoxDecoration(
                          color: tone.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
                          border: Border.all(color: tone.withValues(alpha: 0.3)),
                        ),
                        child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Container(
                            width: AppMetrics.space2,
                            height: AppMetrics.space2,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: tone,
                              boxShadow: <BoxShadow>[BoxShadow(color: tone.withValues(alpha: 0.6), blurRadius: 8)],
                            ),
                          ),
                          const SizedBox(width: AppMetrics.space2),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                Fa.num(
                                  OccasionService.instance.titleBarLabel(
                                    current.label,
                                  ),
                                ),
                                maxLines: 1,
                                softWrap: false,
                                style: Theme.of(context).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w800, color: tone),
                              ),
                            ),
                          ),
                        ],
                        ),
                      ),
              ),
            ),
          ),

          if (onShare != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppMetrics.space1),
              child: _HeaderIconButton(
                key: const ValueKey<String>('titlebar-share-button'),
                icon: Icons.share_rounded,
                tooltip: 'اشتراک گذاری',
                onTap: onShare!,
              ),
            ),
          if (onNotifications != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppMetrics.space1),
              child: _HeaderIconButton(
                icon: Icons.notifications_none_rounded,
                filledIcon: Icons.notifications_rounded,
                badge: unread,
                tooltip: 'اعلان ها',
                onTap: onNotifications!,
              ),
            ),
          const _SecurityHeaderButton(),
          if (onToggleTheme != null)
            Padding(
              padding: const EdgeInsets.only(
                left: AppMetrics.space1,
                right: AppMetrics.space2,
              ),
              child: _HeaderIconButton(
                icon: darkTheme
                    ? Icons.light_mode_rounded
                    : Icons.dark_mode_rounded,
                tooltip: darkTheme ? 'تم روشن' : 'تم تاریک',
                onTap: onToggleTheme!,
              ),
            ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: AppMetrics.space3, end: AppMetrics.space4),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => onDragStart(),
              onDoubleTap: onMaximize,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ClipOval(
                    child: TickerMode(
                      enabled: true,
                      child: Image.asset(
                        BrandAssets.logo,
                        width: AppMetrics.iconLg,
                        height: AppMetrics.iconLg,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                        errorBuilder: (BuildContext context, Object error, StackTrace? stack) => Icon(Icons.shield_rounded, size: AppMetrics.iconMd, color: colors.primary),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppMetrics.space2),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        Fa.num(AppConfig.appName),
                        maxLines: 1,
                        softWrap: false,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: colors.textPrimary,
                            ),
                      ),
                    ),
                  ),
                ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SecurityHeaderButton extends StatelessWidget {
  const _SecurityHeaderButton();

  @override
  Widget build(BuildContext context) {
    final SecurityScannerController? security =
        context.maybeWatch<SecurityScannerController>();
    if (security == null) {
      return const SizedBox.shrink();
    }
    final int threats = security.threats.length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppMetrics.space1),
      child: _HeaderIconButton(
        icon: threats > 0 ? Icons.gpp_maybe_rounded : Icons.shield_rounded,
        tooltip: security.shortBadgeLabel,
        badge: threats,
        onTap: () => unawaited(SecurityShieldDialog.show(context)),
      ),
    );
  }
}

class _HeaderIconButton extends StatefulWidget {
  const _HeaderIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.filledIcon,
    this.badge = 0,
  });

  final IconData icon;
  final IconData? filledIcon;
  final String tooltip;
  final VoidCallback onTap;
  final int badge;

  @override
  State<_HeaderIconButton> createState() => _HeaderIconButtonState();
}

class _HeaderIconButtonState extends State<_HeaderIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final bool hasBadge = widget.badge > 0;
    return Tooltip(
      message: Fa.num(widget.tooltip),
      waitDuration: const Duration(milliseconds: 500),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: withUiClick(context, widget.onTap),
          onHover: (bool value) {
            if (_hover != value) {
              setState(() => _hover = value);
            }
          },
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: AppMetrics.controlHeightSmall,
                  minHeight: AppMetrics.controlHeightSmall,
                ),
                child: Center(
                  child: Container(
                width: AppMetrics.iconButton,
                height: AppMetrics.iconButton,
                decoration: BoxDecoration(
                  color: _hover ? colors.surfaceHigh : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                  border: Border.all(
                    color: _hover ? colors.border : Colors.transparent,
                  ),
                ),
                child: Icon(
                  hasBadge
                      ? (widget.filledIcon ?? widget.icon)
                      : widget.icon,
                  size: AppMetrics.iconSm,
                  color: hasBadge ? colors.primary : colors.textSecondary,
                ),
                  ),
                ),
              ),
              if (hasBadge)
                Positioned(
                  top: -1,
                  right: -1,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.space1,
                      vertical: AppMetrics.space1,
                    ),
                    constraints: const BoxConstraints(
                      minWidth: AppMetrics.badgeMinWidth,
                    ),
                    decoration: BoxDecoration(
                      color: colors.danger,
                      borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
                      border: Border.all(color: colors.backgroundAlt, width: 1.5),
                    ),
                    child: Text(
                      Fa.num(widget.badge > 99 ? '99+' : widget.badge),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: AppMetrics.fontMicro,
                        height: 1.1,
                        color: colors.onPrimary,
                        fontWeight: FontWeight.w900,
                        fontFamily: AppTheme.fontFamily,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WindowButton extends StatefulWidget {
  const _WindowButton({
    required this.icon,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool danger;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final Color hoverColor = widget.danger ? colors.danger : colors.surfaceHigh;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: withUiClick(context, widget.onTap),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: AppMetrics.windowButtonWidth,
          height: AppMetrics.titleBarHeight,
          color: _hover ? hoverColor : Colors.transparent,
          child: Icon(
            widget.icon,
            size: AppMetrics.iconSm,
            color: _hover && widget.danger ? colors.onPrimary : colors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class NavDestination {
  const NavDestination({
    required this.label,
    required this.icon,
    required this.activeIcon,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

class SideNav extends StatelessWidget {
  const SideNav({
    super.key,
    required this.destinations,
    required this.index,
    required this.onSelect,
    required this.status,
    this.onStatusTap,
    this.onShare,
    this.updateAvailable = false,
  });

  final List<NavDestination> destinations;
  final int index;
  final ValueChanged<int> onSelect;
  final VpnStatus status;
  final VoidCallback? onStatusTap;
  final VoidCallback? onShare;
  final bool updateAvailable;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double windowWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final double width = windowWidth < AppMetrics.breakpointNav
            ? AppMetrics.navWidthCompact
            : (windowWidth < AppMetrics.breakpointNavWide
                ? AppMetrics.navWidthMedium
                : AppMetrics.navWidthWide);
        final bool compact = width < AppMetrics.navWidthMedium;
        final Color statusTone = VpnVisuals.color(context, status);
        return Container(
          width: width,
          decoration: BoxDecoration(
            color: colors.backgroundAlt,
            border: BorderDirectional(
              end: BorderSide(color: colors.border),
            ),
          ),
          child: Column(
            children: <Widget>[
              const SizedBox(height: AppMetrics.space3),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? AppMetrics.space3 : AppMetrics.space4,
                  ),
                  child: Column(
                    children: <Widget>[
                      for (int i = 0; i < destinations.length; i++)
                        _NavItem(
                          destination: destinations[i],
                          selected: i == index,
                          compact: compact,
                          showDot: updateAvailable &&
                              i == destinations.length - 1,
                          onTap: () => onSelect(i),
                        ),
                      if (onShare != null) ...<Widget>[
                        Divider(
                          height: AppMetrics.space4,
                          color: colors.border.withValues(alpha: 0.5),
                        ),
                        _NavItem(
                          key: const ValueKey<String>('sidenav-share-button'),
                          destination: const NavDestination(
                            label: 'اشتراک گذاری',
                            icon: Icons.share_outlined,
                            activeIcon: Icons.share_rounded,
                          ),
                          selected: false,
                          compact: compact,
                          onTap: onShare!,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(
                  compact ? AppMetrics.space3 : AppMetrics.space4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (!compact)
                      GlassCard(
                        onTap: onStatusTap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppMetrics.space3,
                          vertical: AppMetrics.space3,
                        ),
                        radius: AppMetrics.radiusLg,
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: AppMetrics.space2,
                              height: AppMetrics.space2,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: statusTone,
                                boxShadow: <BoxShadow>[
                                  BoxShadow(
                                    color: statusTone.withValues(alpha: 0.55),
                                    blurRadius: 8,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: AppMetrics.space2),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Text(
                                    Fa.num('اتصال'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(color: colors.textSecondary),
                                  ),
                                  Text(
                                    Fa.num(status.label),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.w800,
                                          color: statusTone,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            if (index != 0)
                              Icon(
                                Icons.chevron_left_rounded,
                                size: AppMetrics.iconSm,
                                color: colors.textSecondary,
                              ),
                          ],
                        ),
                      )
                    else
                      Center(
                        child: Tooltip(
                          message: Fa.num(status.label),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: withUiClick(context, onStatusTap),
                            child: SizedBox(
                              width: AppMetrics.minTouchTarget,
                              height: AppMetrics.minTouchTarget,
                              child: Center(
                                child: Container(
                                width: AppMetrics.space3,
                                height: AppMetrics.space3,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: statusTone,
                                ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: AppMetrics.space3),
                    if (compact &&
                        MediaQuery.textScalerOf(context).scale(1) <= 1.3)
                      Center(
                        child: Tooltip(
                          message: Fa.num(AppConfig.versionLabel),
                          child: Text(
                            Fa.num(AppConfig.versionLabel),
                            textAlign: TextAlign.center,
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(
                                  color: colors.textSecondary,
                                  fontSize: AppMetrics.fontMicro,
                                ),
                          ),
                        ),
                      )
                    else if (!compact)
                      Wrap(
                        spacing: AppMetrics.space2,
                        runSpacing: AppMetrics.space2,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          Text(
                            Fa.num(AppConfig.versionLabel),
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(color: colors.textSecondary),
                          ),
                          if (updateAvailable)
                            Pill(
                              label: 'به روز رسانی',
                              icon: Icons.system_update_rounded,
                              color: colors.warning,
                              dense: true,
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    super.key,
    required this.destination,
    required this.selected,
    required this.onTap,
    this.compact = false,
    this.showDot = false,
  });

  final NavDestination destination;
  final bool selected;
  final VoidCallback onTap;

  final bool compact;
  final bool showDot;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final bool highlight = widget.selected || _hover;
    final Widget tile = Semantics(
      selected: widget.selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: withUiClick(context, widget.onTap),
          onHover: (value) => setState(() => _hover = value),
          mouseCursor: SystemMouseCursors.click,
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
          child: Container(
          constraints: const BoxConstraints(
            minHeight: AppMetrics.navItemHeight,
          ),
          margin: const EdgeInsets.only(bottom: AppMetrics.space2),
          padding: EdgeInsets.symmetric(
            horizontal: widget.compact ? AppMetrics.space2 : AppMetrics.space3,
            vertical: AppMetrics.space3,
          ),
          decoration: BoxDecoration(
            gradient: widget.selected
                ? LinearGradient(
                    colors: <Color>[
                      colors.primary.withValues(alpha: 0.22),
                      colors.primary.withValues(alpha: 0.05),
                    ],
                  )
                : null,
            color: widget.selected
                ? null
                : (_hover ? colors.surface : Colors.transparent),
            borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
            border: Border.all(
              color: widget.selected
                  ? colors.primary.withValues(alpha: 0.45)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisAlignment: widget.compact
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: <Widget>[
              if (!widget.compact) ...<Widget>[
                Container(
                  width: AppMetrics.space1,
                  height: AppMetrics.iconSm,
                  decoration: BoxDecoration(
                    color:
                        widget.selected ? colors.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
                  ),
                ),
                const SizedBox(width: AppMetrics.space3),
              ],
              Icon(
                widget.selected
                    ? widget.destination.activeIcon
                    : widget.destination.icon,
                size: AppMetrics.iconMd,
                color: widget.selected
                    ? colors.primary
                    : (highlight ? colors.textPrimary : colors.textSecondary),
              ),
              if (!widget.compact) ...<Widget>[
                const SizedBox(width: AppMetrics.space3),
                Expanded(
                  child: Text(
                    Fa.num(widget.destination.label),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: widget.selected
                              ? colors.textPrimary
                              : (highlight
                                  ? colors.textPrimary
                                  : colors.textSecondary),
                          fontWeight: widget.selected
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                  ),
                ),
                if (widget.showDot) ...<Widget>[
                  const SizedBox(width: AppMetrics.space1),
                  Container(
                    width: AppMetrics.space2,
                    height: AppMetrics.space2,
                    decoration: BoxDecoration(
                      color: colors.warning,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ],
          ),
          ),
        ),
      ),
    );
    if (!widget.compact) {
      return tile;
    }
    return Tooltip(
      message: Fa.num(widget.destination.label),
      waitDuration: const Duration(milliseconds: 400),
      child: tile,
    );
  }
}
