import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../platform/services.dart';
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

/// Falls snow or rain over the page area on an occasion's exact day.
///
/// It is purely visual: pointer input passes through it, and it does not
/// animate when the system asks for reduced motion. One loop lasts 60 seconds
/// and every particle completes a whole number of falls per loop, so the
/// animation restarts without a visible jump.
class OccasionEffectLayer extends StatefulWidget {
  const OccasionEffectLayer({super.key, required this.occasion});

  final Occasion occasion;

  @override
  State<OccasionEffectLayer> createState() => _OccasionEffectLayerState();
}

class _OccasionEffectLayerState extends State<OccasionEffectLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 60),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _progress.stop();
    } else if (!_progress.isAnimating) {
      _progress.repeat();
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return const SizedBox.shrink();
    }
    final Occasion occasion = widget.occasion;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _OccasionEffectPainter(
            progress: _progress,
            effect: occasion.effect,
            colors: _occasionColors(occasion.effect, dark),
            seed: occasion.id.length * 97 + occasion.month * 31 + occasion.day,
          ),
        ),
      ),
    );
  }
}

/// Colours chosen for each effect so it stays visible on dark and light themes.
List<Color> _occasionColors(OccasionEffect effect, bool dark) {
  switch (effect) {
    case OccasionEffect.snow:
      return dark
          ? const <Color>[Colors.white]
          : const <Color>[Color(0xFF5B7083)];
    case OccasionEffect.rain:
      return dark
          ? const <Color>[Color(0xFFB3E5FC)]
          : const <Color>[Color(0xFF1565C0)];
    case OccasionEffect.sparks:
      return dark
          ? const <Color>[Color(0xFFFFB74D), Color(0xFFFFF176)]
          : const <Color>[Color(0xFFE65100), Color(0xFFF9A825)];
    case OccasionEffect.petals:
      return dark
          ? const <Color>[Color(0xFFF8BBD0), Color(0xFFFFFFFF)]
          : const <Color>[Color(0xFFD81B60), Color(0xFFF48FB1)];
    case OccasionEffect.leaves:
      return dark
          ? const <Color>[Color(0xFFFFB74D), Color(0xFFFF8A65)]
          : const <Color>[Color(0xFFBF360C), Color(0xFF8D6E63)];
    case OccasionEffect.pomegranate:
      return dark
          ? const <Color>[Color(0xFFFF8A80), Color(0xFFEF5350)]
          : const <Color>[Color(0xFFB71C1C), Color(0xFF880E4F)];
    case OccasionEffect.grass:
      return dark
          ? const <Color>[Color(0xFFA5D6A7), Color(0xFF81C784)]
          : const <Color>[Color(0xFF2E7D32), Color(0xFF66BB6A)];
  }
}

class _OccasionEffectPainter extends CustomPainter {
  _OccasionEffectPainter({
    required this.progress,
    required this.effect,
    required this.colors,
    required this.seed,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final OccasionEffect effect;
  final List<Color> colors;
  final int seed;

  static const int _particles = 46;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || colors.isEmpty) return;
    final double t = progress.value;
    final math.Random random = math.Random(seed);
    final Paint fill = Paint();
    final Paint line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final Paint glow = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5);
    for (int i = 0; i < _particles; i++) {
      final double startX = random.nextDouble();
      final double phase = random.nextDouble();
      final int falls = 1 + random.nextInt(2);
      final double radius = 1.4 + random.nextDouble() * 2.4;
      final double opacity = 0.35 + random.nextDouble() * 0.5;
      final double sway = (random.nextDouble() - 0.5) * 0.06;
      final double spin = random.nextDouble() * math.pi;
      final double fall = (phase + falls * t) % 1.0;
      final double travel = size.height + 40;
      // Sparks rise from the fire; everything else falls.
      final double y = effect == OccasionEffect.sparks
          ? size.height + 20 - fall * travel
          : fall * travel - 20;
      final double x = startX * size.width +
          math.sin((phase + t) * 2 * math.pi) * size.width * sway;
      final Color color = colors[i % colors.length].withValues(alpha: opacity);
      fill.color = color;
      line.color = color;
      glow.color = color;
      if (effect == OccasionEffect.snow) {
        canvas.drawCircle(Offset(x, y), radius, fill);
      } else if (effect == OccasionEffect.rain) {
        final double length = 10 + radius * 4;
        line
          ..strokeWidth = 1.2
          ..color = color.withValues(alpha: opacity * 0.6);
        canvas.drawLine(
          Offset(x, y),
          Offset(x - length * 0.25, y + length),
          line,
        );
      } else if (effect == OccasionEffect.sparks) {
        canvas.drawCircle(Offset(x, y), radius * 0.6, glow);
      } else if (effect == OccasionEffect.pomegranate) {
        // Most particles are arils; every sixth is a whole small fruit with a crown.
        _paintPomegranate(
          canvas,
          Offset(x, y),
          radius,
          color,
          math.max(opacity, 0.6),
          whole: i % 6 == 0,
        );
      } else if (effect == OccasionEffect.grass) {
        final double blade = 8 + radius * 3;
        line.strokeWidth = 1.6;
        canvas.drawLine(Offset(x, y), Offset(x + blade * 0.2, y - blade), line);
      } else {
        final bool petal = effect == OccasionEffect.petals;
        canvas.save();
        canvas.translate(x, y);
        canvas.rotate(spin + (phase + t) * 2 * math.pi);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset.zero,
            width: petal ? radius * 1.5 : radius * 2.2,
            height: petal ? radius * 2.2 : radius * 1.1,
          ),
          fill,
        );
        canvas.restore();
      }
    }
  }

  void _paintPomegranate(
    Canvas canvas,
    Offset center,
    double radius,
    Color color,
    double alpha, {
    required bool whole,
  }) {
    final double r = whole ? radius * 2.4 : radius * 1.7;
    final Paint body = Paint()..color = color.withValues(alpha: alpha);
    final Paint edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = const Color(0xFF4A0010).withValues(alpha: alpha);
    final Paint glint = Paint()..color = Colors.white.withValues(alpha: alpha * 0.75);
    canvas.drawCircle(center, r, body);
    canvas.drawCircle(center, r, edge);
    canvas.drawCircle(center + Offset(-r * 0.35, -r * 0.35), r * 0.28, glint);
    if (whole) {
      final Path crown = Path()
        ..moveTo(center.dx - r * 0.5, center.dy - r * 0.8)
        ..lineTo(center.dx - r * 0.25, center.dy - r * 1.4)
        ..lineTo(center.dx, center.dy - r * 0.95)
        ..lineTo(center.dx + r * 0.25, center.dy - r * 1.4)
        ..lineTo(center.dx + r * 0.5, center.dy - r * 0.8)
        ..close();
      canvas.drawPath(crown, body);
      canvas.drawPath(crown, edge);
    }
  }

  @override
  bool shouldRepaint(covariant _OccasionEffectPainter oldDelegate) {
    return oldDelegate.effect != effect ||
        oldDelegate.colors != colors ||
        oldDelegate.seed != seed;
  }
}
