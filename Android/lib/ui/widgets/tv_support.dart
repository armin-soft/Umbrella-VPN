import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

bool isTelevisionPlatformInfo(Map<String, dynamic> info) {
  return info['isTelevision'] == true ||
      info['hasLeanback'] == true ||
      info['uiModeType'] == 4;
}

double tvTextScaleFactor(double current) {
  if (!current.isFinite || current <= 0) {
    return 1.2;
  }
  return math.max(current, math.min(current * 1.2, 1.8));
}

EdgeInsets tvOverscanPadding(Size size) {
  return EdgeInsets.symmetric(
    horizontal: (size.width * 0.025).clamp(16.0, 48.0).toDouble(),
    vertical: (size.height * 0.03).clamp(12.0, 32.0).toDouble(),
  );
}

class TvScope extends InheritedWidget {
  const TvScope({super.key, required this.isTelevision, required super.child});

  final bool isTelevision;

  static bool of(BuildContext context) {
    final TvScope? scope = context
        .dependOnInheritedWidgetOfExactType<TvScope>();
    if (scope?.isTelevision ?? false) {
      return true;
    }
    return MediaQuery.maybeNavigationModeOf(context) ==
        NavigationMode.directional;
  }

  @override
  bool updateShouldNotify(TvScope oldWidget) =>
      isTelevision != oldWidget.isTelevision;
}

class TvViewport extends StatelessWidget {
  const TvViewport({
    super.key,
    required this.nativeIsTelevision,
    required this.child,
  });

  final bool nativeIsTelevision;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final MediaQueryData mediaQuery = MediaQuery.of(context);
    final bool isTelevision =
        nativeIsTelevision ||
        mediaQuery.navigationMode == NavigationMode.directional;
    if (!isTelevision) {
      return TvScope(isTelevision: false, child: child);
    }
    final EdgeInsets overscan = tvOverscanPadding(mediaQuery.size);
    final Size contentSize = Size(
      math.max(0, mediaQuery.size.width - overscan.horizontal),
      math.max(0, mediaQuery.size.height - overscan.vertical),
    );
    return TvScope(
      isTelevision: true,
      child: ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Padding(
          padding: overscan,
          child: MediaQuery(
            data: mediaQuery.copyWith(
              size: contentSize,
              padding: EdgeInsets.zero,
              viewPadding: EdgeInsets.zero,
              textScaler: TextScaler.linear(
                tvTextScaleFactor(mediaQuery.textScaler.scale(1)),
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class TvFocusable extends StatefulWidget {
  const TvFocusable({
    super.key,
    required this.onActivate,
    required this.child,
    this.autofocus = false,
    this.borderRadius = AppMetrics.radiusLg,
    this.semanticLabel,
  });

  final VoidCallback? onActivate;
  final Widget child;
  final bool autofocus;
  final double borderRadius;
  final String? semanticLabel;

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;

  void _onFocusChange(bool focused) {
    if (_focused != focused && mounted) {
      setState(() => _focused = focused);
    }
    if (focused) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final bool enabled = widget.onActivate != null;
    final Widget content = AnimatedScale(
      scale: _focused && enabled ? 1.015 : 1,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          border: Border.all(
            color: _focused && enabled ? colors.primary : Colors.transparent,
            width: 3,
          ),
        ),
        child: widget.child,
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      child: Actions(
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onActivate?.call();
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: widget.autofocus && enabled && TvScope.of(context),
          canRequestFocus: enabled,
          onFocusChange: _onFocusChange,
          child: content,
        ),
      ),
    );
  }
}
