import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

class FlagView extends StatelessWidget {
  const FlagView({
    super.key,
    required this.code,
    this.width = AppMetrics.flagWidth,
    this.radius = AppMetrics.radiusXs,
  });

  final String code;
  final double width;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final String normalized = code.trim().toLowerCase();
    if (normalized.length != 2) {
      return SizedBox(width: width, height: width * 0.72);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        width: width,
        height: width * 0.72,
        decoration: BoxDecoration(
          border: Border.all(color: colors.border),
          borderRadius: BorderRadius.circular(radius),
        ),
        child: TickerMode(
          enabled: true,
          child: Image.asset(
            'assets/flags/$normalized.png',
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (BuildContext context, Object error, StackTrace? stack) =>
                Center(
              child: Icon(
                Icons.public_rounded,
                size: width * 0.52,
                color: colors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
