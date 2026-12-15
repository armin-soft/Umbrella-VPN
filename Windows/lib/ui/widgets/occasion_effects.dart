import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../platform/services.dart';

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
    final bool snow = occasion.effect == OccasionEffect.snow;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _OccasionEffectPainter(
            progress: _progress,
            snow: snow,
            color: snow ? Colors.white : Color(occasion.tint),
            seed: occasion.id.length * 97 + occasion.month * 31 + occasion.day,
          ),
        ),
      ),
    );
  }
}

class _OccasionEffectPainter extends CustomPainter {
  _OccasionEffectPainter({
    required this.progress,
    required this.snow,
    required this.color,
    required this.seed,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final bool snow;
  final Color color;
  final int seed;

  static const int _particles = 46;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final double t = progress.value;
    final math.Random random = math.Random(seed);
    final Paint flake = Paint()..color = color;
    final Paint drop = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < _particles; i++) {
      final double startX = random.nextDouble();
      final double phase = random.nextDouble();
      final int falls = 1 + random.nextInt(2);
      final double radius = 1.4 + random.nextDouble() * 2.4;
      final double opacity = 0.35 + random.nextDouble() * 0.5;
      final double sway = (random.nextDouble() - 0.5) * 0.06;
      final double fall = (phase + falls * t) % 1.0;
      final double y = fall * (size.height + 40) - 20;
      final double x = startX * size.width +
          math.sin((phase + t) * 2 * math.pi) * size.width * sway;
      if (snow) {
        flake.color = color.withValues(alpha: opacity);
        canvas.drawCircle(Offset(x, y), radius, flake);
      } else {
        final double length = 10 + radius * 4;
        drop.color = color.withValues(alpha: opacity * 0.6);
        canvas.drawLine(
          Offset(x, y),
          Offset(x - length * 0.25, y + length),
          drop,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _OccasionEffectPainter oldDelegate) {
    return oldDelegate.snow != snow ||
        oldDelegate.color != color ||
        oldDelegate.seed != seed;
  }
}
