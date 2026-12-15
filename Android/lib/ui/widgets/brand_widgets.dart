import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../vpn/vpn_controller.dart';

class OperatorBadge extends StatelessWidget {
  const OperatorBadge({
    super.key,
    required this.operator,
    this.compact = false,
  });

  final MobileOperator operator;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final double height =
        compact ? AppMetrics.iconLg : AppMetrics.iconBoxSm;
    final Widget mark = operator.hasLogo
        ? Container(
            height: height,
            padding: EdgeInsets.symmetric(
              horizontal: AppMetrics.space2,
              vertical: AppMetrics.space1,
            ),
            decoration: BoxDecoration(
              color: operator == MobileOperator.unknown
                  ? colors.surfaceHigh
                  : operator.chipColor,
              borderRadius: BorderRadius.circular(
                compact ? AppMetrics.radiusSm : AppMetrics.radiusMd,
              ),
              border: Border.all(color: colors.border),
            ),
            child: Image.asset(
              operator.logoAsset,
              height: compact ? AppMetrics.iconSm : AppMetrics.iconLg,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              filterQuality: FilterQuality.high,
              errorBuilder: (BuildContext context, Object error, StackTrace? stack) =>
                  _FallbackMark(operator: operator, compact: compact),
            ),
          )
        : _FallbackMark(operator: operator, compact: compact);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        mark,
        if (!compact) ...<Widget>[
          const SizedBox(width: AppMetrics.space2),
          Text(
            Fa.num(operator.label),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: operator == MobileOperator.unknown
                      ? colors.textSecondary
                      : colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ],
    );
  }
}

class _FallbackMark extends StatelessWidget {
  const _FallbackMark({required this.operator, required this.compact});

  final MobileOperator operator;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final double size =
        compact ? AppMetrics.iconLg : AppMetrics.iconBoxSm;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: <Color>[
            operator.color,
            Color.lerp(operator.color, Colors.black, 0.35)!,
          ],
        ),
        border: Border.all(color: context.colors.border),
      ),
      alignment: Alignment.center,
      child: Text(
        operator.shortLabel,
        style: TextStyle(
          fontSize: AppMetrics.fontMicro,
          fontWeight: FontWeight.w900,
          color: operator == MobileOperator.irancell
              ? const Color(0xFF1A1A1A)
              : Colors.white,
          fontFamily: AppTheme.fontFamily,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class StateChip {
  const StateChip({required this.image, required this.label, required this.status});

  final String image;
  final String label;
  final VpnStatus status;
}

class StateGallery extends StatelessWidget {
  const StateGallery({super.key, required this.current, this.compact = false});

  final VpnStatus current;
  final bool compact;

  static const List<StateChip> chips = <StateChip>[
    StateChip(image: BrandAssets.connected, label: 'متصل', status: VpnStatus.connected),
    StateChip(image: BrandAssets.connecting, label: 'در حال اتصال', status: VpnStatus.connecting),
    StateChip(image: BrandAssets.disconnected, label: 'قطع', status: VpnStatus.disconnected),
    StateChip(image: BrandAssets.reconnecting, label: 'اتصال دوباره', status: VpnStatus.reconnecting),
    StateChip(image: BrandAssets.switching, label: 'تغییر سرور', status: VpnStatus.switching),
    StateChip(image: BrandAssets.failed, label: 'خطا', status: VpnStatus.failed),
  ];

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final double size =
        compact ? AppMetrics.iconBoxLg : AppMetrics.iconBoxHero;
    return Wrap(
      spacing: AppMetrics.space3,
      runSpacing: AppMetrics.space3,
      children: <Widget>[
        for (final StateChip chip in chips)
          Builder(
            builder: (BuildContext context) {
              final bool active = chip.status == current ||
                  (chip.status == VpnStatus.connecting &&
                      current == VpnStatus.preparing);
              return AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: compact ? 74 : 88,
                padding: const EdgeInsets.symmetric(
                  vertical: AppMetrics.space3,
                ),
                decoration: BoxDecoration(
                  color: active
                      ? colors.primary.withValues(alpha: 0.10)
                      : colors.surface,
                  borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
                  border: Border.all(
                    color: active ? colors.primary.withValues(alpha: 0.55) : colors.border,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    ClipOval(
                      child: TickerMode(
                        enabled: true,
                        child: Image.asset(
                          chip.image,
                          width: size,
                          height: size,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          filterQuality: FilterQuality.medium,
                          color: active ? null : Colors.white.withValues(alpha: 0.72),
                          colorBlendMode: active ? null : BlendMode.modulate,
                          errorBuilder: (BuildContext context, Object error, StackTrace? stack) =>
                              Icon(
                            Icons.shield_outlined,
                            size: size * 0.6,
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppMetrics.space2),
                    Text(
                      Fa.num(chip.label),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: compact
                            ? AppMetrics.fontMicro
                            : AppMetrics.fontCaption,
                        fontFamily: AppTheme.fontFamily,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                        color: active ? colors.textPrimary : colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}

class BrandMark extends StatelessWidget {
  const BrandMark({
    super.key,
    this.size = AppMetrics.iconBoxXl,
    this.showTitle = true,
  });

  final double size;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ClipOval(
          child: TickerMode(
            enabled: true,
            child: Image.asset(
              BrandAssets.logo,
              width: size,
              height: size,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (BuildContext context, Object error, StackTrace? stack) =>
                  Icon(Icons.beach_access_rounded, size: size * 0.8, color: colors.primary),
            ),
          ),
        ),
        if (showTitle) ...<Widget>[
          const SizedBox(width: AppMetrics.space3),
          Flexible(
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                Fa.num('فیلترشکن آمبرلا'),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
              ),
              Text(
                Fa.num('نسل جدید اتصال امن'),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                    ),
              ),
            ],
          ),
          ),
        ],
      ],
    );
  }
}
