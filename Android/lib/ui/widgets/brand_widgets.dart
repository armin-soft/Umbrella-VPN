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
    final double height = compact ? AppMetrics.iconLg : AppMetrics.iconBoxSm;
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
              errorBuilder: (
                BuildContext context,
                Object error,
                StackTrace? stack,
              ) => _FallbackMark(operator: operator, compact: compact),
            ),
          )
        : _FallbackMark(operator: operator, compact: compact);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        mark,
        if (!compact) ...<Widget>[
          const SizedBox(width: AppMetrics.space2),
          Flexible(
            child: Text(
              Fa.num(operator.label),
              softWrap: true,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: operator == MobileOperator.unknown
                    ? colors.textSecondary
                    : colors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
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
    final double size = compact ? AppMetrics.iconLg : AppMetrics.iconBoxSm;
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
  const StateChip({
    required this.image,
    required this.label,
    required this.status,
  });

  final String image;
  final String label;
  final VpnStatus status;
}

class StateGallery extends StatelessWidget {
  const StateGallery({super.key, required this.current, this.compact = false});

  final VpnStatus current;
  final bool compact;

  static const List<StateChip> chips = <StateChip>[
    StateChip(
      image: BrandAssets.connected,
      label: 'متصل',
      status: VpnStatus.connected,
    ),
    StateChip(
      image: BrandAssets.connecting,
      label: 'در حال اتصال',
      status: VpnStatus.connecting,
    ),
    StateChip(
      image: BrandAssets.disconnected,
      label: 'قطع',
      status: VpnStatus.disconnected,
    ),
    StateChip(
      image: BrandAssets.reconnecting,
      label: 'اتصال دوباره',
      status: VpnStatus.reconnecting,
    ),
    StateChip(
      image: BrandAssets.switching,
      label: 'تغییر سرور',
      status: VpnStatus.switching,
    ),
    StateChip(
      image: BrandAssets.failed,
      label: 'خطا',
      status: VpnStatus.failed,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final double size = compact ? AppMetrics.iconBoxLg : AppMetrics.iconBoxHero;
    return Wrap(
      spacing: AppMetrics.space3,
      runSpacing: AppMetrics.space3,
      children: <Widget>[
        for (final StateChip chip in chips)
          Builder(
            builder: (BuildContext context) {
              final bool active =
                  chip.status == current ||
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
                    color: active
                        ? colors.primary.withValues(alpha: 0.55)
                        : colors.border,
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
                          color: active
                              ? null
                              : Colors.white.withValues(alpha: 0.72),
                          colorBlendMode: active ? null : BlendMode.modulate,
                          errorBuilder:
                              (
                                BuildContext context,
                                Object error,
                                StackTrace? stack,
                              ) => Icon(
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
                        color: active
                            ? colors.textPrimary
                            : colors.textSecondary,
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
              errorBuilder:
                  (BuildContext context, Object error, StackTrace? stack) =>
                      Icon(
                        Icons.beach_access_rounded,
                        size: size * 0.8,
                        color: colors.primary,
                      ),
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
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w900),
                ),
                Text(
                  Fa.num('نسل جدید اتصال امن'),
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: colors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class OccasionEffectLayer extends StatefulWidget {
  const OccasionEffectLayer({
    super.key,
    required this.occasion,
    this.intensity = 0.6,
  });

  final Occasion occasion;
  final double intensity;

  @override
  State<OccasionEffectLayer> createState() => _OccasionEffectLayerState();
}

class _OccasionEffectLayerState extends State<OccasionEffectLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 10),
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
            colors: _occasionColors(occasion, dark),
            intensity: widget.intensity,
            seed: occasion.id.length * 97 + occasion.month * 31 + occasion.day,
          ),
        ),
      ),
    );
  }
}

List<Color> _occasionColors(Occasion occasion, bool dark) {
  final List<Color> exact = <Color>[
    Color(occasion.tint),
    if (occasion.secondaryTint != null) Color(occasion.secondaryTint!),
    if (occasion.accentTint != null) Color(occasion.accentTint!),
  ];
  if (exact.length > 1) return exact;
  switch (occasion.effect) {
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
          ? const <Color>[Color(0xFFFFB74D), Color(0xFFFF7043)]
          : const <Color>[Color(0xFFE65100), Color(0xFFC62828)];
    case OccasionEffect.fish:
      return dark
          ? const <Color>[Color(0xFFFFB74D), Color(0xFFB3E5FC)]
          : const <Color>[Color(0xFFE65100), Color(0xFF1565C0)];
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
    case OccasionEffect.trees:
      return dark
          ? const <Color>[Color(0xFFA5D6A7), Color(0xFF81C784)]
          : const <Color>[Color(0xFF2E7D32), Color(0xFF558B2F)];
    case OccasionEffect.crescent:
      return dark
          ? const <Color>[Color(0xFFFFE082), Color(0xFFFFD54F)]
          : const <Color>[Color(0xFFB8860B), Color(0xFFD4A017)];
  }
}

class _OccasionEffectPainter extends CustomPainter {
  _OccasionEffectPainter({
    required this.progress,
    required this.effect,
    required this.colors,
    required this.seed,
    this.intensity = 0.6,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final OccasionEffect effect;
  final List<Color> colors;
  final int seed;
  final double intensity;

  int get _count {
    switch (effect) {
      case OccasionEffect.pomegranate:
        return 22;
      case OccasionEffect.trees:
      case OccasionEffect.crescent:
        return 26;
      default:
        return 64;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || colors.isEmpty) return;
    final double t = progress.value;
    final math.Random random = math.Random(seed);
    final bool rising = effect == OccasionEffect.sparks;
    final int count = (_count * (0.25 + intensity.clamp(0.0, 1.0) * 1.5))
        .round();
    for (int i = 0; i < count; i++) {
      final double startX = random.nextDouble();
      final double phase = random.nextDouble();
      final int falls = 1 + random.nextInt(2);
      final double scale = 5.5 + random.nextDouble() * 5.0;
      final double opacity =
          (0.35 + intensity.clamp(0.0, 1.0) * 0.65) *
          (0.75 + random.nextDouble() * 0.25);
      final double sway = (random.nextDouble() - 0.5) * 0.06;
      final double spin = random.nextDouble() * math.pi * 2;
      final double fall = (phase + falls * t) % 1.0;
      final double travel = size.height + 40;
      final double y = rising
          ? size.height + 20 - fall * travel
          : fall * travel - 20;
      final double x =
          startX * size.width +
          math.sin((phase + t) * 2 * math.pi) * size.width * sway;
      final Color color = colors[i % colors.length].withValues(alpha: opacity);
      final double angle = spin + (phase + t) * math.pi;
      _paintSymbol(canvas, Offset(x, y), scale, color, angle);
    }
  }

  void _paintSymbol(
    Canvas canvas,
    Offset center,
    double scale,
    Color color,
    double angle,
  ) {
    switch (effect) {
      case OccasionEffect.snow:
        _paintSnowflake(canvas, center, scale, color, angle);
        break;
      case OccasionEffect.sparks:
        _paintFlame(canvas, center, scale, color, angle);
        break;
      case OccasionEffect.petals:
        _paintBlossom(canvas, center, scale, color, angle);
        break;
      case OccasionEffect.leaves:
        _paintLeaf(canvas, center, scale, color, angle);
        break;
      case OccasionEffect.trees:
        _paintTree(canvas, center, scale, color, angle);
        break;
      case OccasionEffect.crescent:
        _paintCrescent(canvas, center, scale, color, angle);
        break;
      case OccasionEffect.pomegranate:
        _paintPomegranate(canvas, center, scale, color, angle);
        break;
      case OccasionEffect.rain:
        _paintRaindrop(canvas, center, scale, color);
        break;
      case OccasionEffect.fish:
        _paintGoldfish(canvas, center, scale, color, angle);
        break;
    }
  }

  void _paintGoldfish(
    Canvas canvas,
    Offset center,
    double scale,
    Color color,
    double angle,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(math.sin(angle) * 0.35);
    final double w = scale * 2.6;
    final double h = scale * 1.5;
    final Paint body = Paint()..color = color;
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: w, height: h),
      body,
    );
    final Path tail = Path()
      ..moveTo(-w * 0.42, 0)
      ..lineTo(-w * 0.85, -h * 0.72)
      ..lineTo(-w * 0.85, h * 0.72)
      ..close();
    canvas.drawPath(tail, body);
    canvas.drawCircle(
      Offset(w * 0.22, -h * 0.12),
      scale * 0.16,
      Paint()..color = const Color(0xFF1B1B1B),
    );
    canvas.restore();
  }

  void _paintSnowflake(
    Canvas canvas,
    Offset center,
    double scale,
    Color color,
    double angle,
  ) {
    final double r = scale * 1.1;
    final Paint pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    for (int k = 0; k < 6; k++) {
      canvas.rotate(math.pi / 3);
      canvas.drawLine(Offset.zero, Offset(0, -r), pen);
      canvas.drawLine(Offset(0, -r * 0.55), Offset(-r * 0.3, -r * 0.8), pen);
      canvas.drawLine(Offset(0, -r * 0.55), Offset(r * 0.3, -r * 0.8), pen);
    }
    canvas.restore();
  }

  void _paintFlame(
    Canvas canvas,
    Offset center,
    double scale,
    Color color,
    double angle,
  ) {
    final double h = scale * 2.2;
    final double w = scale * 0.9;
    final Path outer = Path()
      ..moveTo(0, -h)
      ..quadraticBezierTo(w * 1.2, -h * 0.2, w * 0.6, h * 0.5)
      ..quadraticBezierTo(0, h * 0.9, -w * 0.6, h * 0.5)
      ..quadraticBezierTo(-w * 1.2, -h * 0.2, 0, -h)
      ..close();
    final Path inner = Path()
      ..moveTo(0, -h * 0.45)
      ..quadraticBezierTo(w * 0.55, h * 0.05, w * 0.3, h * 0.5)
      ..quadraticBezierTo(0, h * 0.7, -w * 0.3, h * 0.5)
      ..quadraticBezierTo(-w * 0.55, h * 0.05, 0, -h * 0.45)
      ..close();
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle * 0.25);
    canvas.drawPath(outer, Paint()..color = color);
    canvas.drawPath(inner, Paint()..color = const Color(0xFFFFF59D));
    canvas.restore();
  }

  void _paintBlossom(
    Canvas canvas,
    Offset center,
    double scale,
    Color color,
    double angle,
  ) {
    final double r = scale * 1.1;
    final Paint petal = Paint()..color = color;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    for (int k = 0; k < 5; k++) {
      canvas.save();
      canvas.rotate(k * 2 * math.pi / 5);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(0, -r * 0.5), width: r * 0.8, height: r),
        petal,
      );
      canvas.restore();
    }
    canvas.drawCircle(
      Offset.zero,
      r * 0.22,
      Paint()..color = const Color(0xFFFFF59D),
    );
    canvas.restore();
  }

  void _paintLeaf(
    Canvas canvas,
    Offset center,
    double scale,
    Color color,
    double angle,
  ) {
    final double r = scale * 1.2;
    final Path leaf = Path()
      ..moveTo(0, -r)
      ..quadraticBezierTo(r * 0.75, -r * 0.2, 0, r)
      ..quadraticBezierTo(-r * 0.75, -r * 0.2, 0, -r)
      ..close();
    final Paint vein = Paint()
      ..color = const Color(0x80000000)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    canvas.drawPath(leaf, Paint()..color = color);
    canvas.drawLine(Offset(0, -r * 0.9), Offset(0, r * 0.85), vein);
    for (final double side in <double>[-1, 1]) {
      canvas.drawLine(
        Offset(0, -r * 0.2),
        Offset(side * r * 0.45, -r * 0.55),
        vein,
      );
      canvas.drawLine(
        Offset(0, r * 0.25),
        Offset(side * r * 0.4, -r * 0.05),
        vein,
      );
    }
    canvas.restore();
  }

  void _paintTree(
    Canvas canvas,
    Offset center,
    double scale,
    Color color,
    double angle,
  ) {
    final double r = scale * 1.2;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle * 0.15);
    canvas.drawRect(
      Rect.fromLTWH(-r * 0.12, r * 0.2, r * 0.24, r * 0.9),
      Paint()..color = const Color(0xFF6D4C41),
    );
    final Paint crown = Paint()..color = color;
    canvas.drawCircle(Offset(0, -r * 0.2), r * 0.62, crown);
    canvas.drawCircle(Offset(-r * 0.36, r * 0.02), r * 0.42, crown);
    canvas.drawCircle(Offset(r * 0.36, r * 0.02), r * 0.42, crown);
    canvas.restore();
  }

  void _paintCrescent(
    Canvas canvas,
    Offset center,
    double scale,
    Color color,
    double angle,
  ) {
    final double r = scale * 1.3;
    final Path full = Path()
      ..addOval(Rect.fromCircle(center: Offset.zero, radius: r));
    final Path cut = Path()
      ..addOval(
        Rect.fromCircle(center: Offset(r * 0.5, -r * 0.2), radius: r * 0.85),
      );
    final Path moon = Path.combine(PathOperation.difference, full, cut);
    final Path star = Path();
    for (int k = 0; k < 10; k++) {
      final double rad = k.isEven ? r * 0.38 : r * 0.16;
      final double a = -math.pi / 2 + k * math.pi / 5;
      final Offset p = Offset(
        r * 1.15 + math.cos(a) * rad,
        -r * 0.95 + math.sin(a) * rad,
      );
      if (k == 0) {
        star.moveTo(p.dx, p.dy);
      } else {
        star.lineTo(p.dx, p.dy);
      }
    }
    star.close();
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle * 0.12);
    canvas.drawPath(moon, Paint()..color = color);
    canvas.drawPath(star, Paint()..color = color);
    canvas.restore();
  }

  void _paintPomegranate(
    Canvas canvas,
    Offset center,
    double scale,
    Color color,
    double angle,
  ) {
    final double r = scale * 1.25;
    final Paint body = Paint()..color = color;
    final Paint edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = const Color(0xFF4A0010).withValues(alpha: 0.85);
    final Paint glint = Paint()..color = Colors.white.withValues(alpha: 0.6);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle * 0.2);
    canvas.drawCircle(Offset.zero, r, body);
    canvas.drawCircle(Offset.zero, r, edge);
    canvas.drawCircle(Offset(-r * 0.35, -r * 0.35), r * 0.25, glint);
    final Path crown = Path()
      ..moveTo(-r * 0.45, -r * 0.8)
      ..lineTo(-r * 0.2, -r * 1.35)
      ..lineTo(0, -r * 0.95)
      ..lineTo(r * 0.2, -r * 1.35)
      ..lineTo(r * 0.45, -r * 0.8)
      ..close();
    canvas.drawPath(crown, body);
    canvas.drawPath(crown, edge);
    canvas.restore();
  }

  void _paintRaindrop(Canvas canvas, Offset center, double scale, Color color) {
    final double length = 10 + scale * 0.8;
    final Paint line = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(center, center + Offset(-length * 0.25, length), line);
  }

  @override
  bool shouldRepaint(covariant _OccasionEffectPainter oldDelegate) {
    return oldDelegate.effect != effect ||
        oldDelegate.colors != colors ||
        oldDelegate.seed != seed;
  }
}
