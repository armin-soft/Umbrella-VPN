import 'package:material_ui/material_ui.dart';

class OccasionSkin {
  const OccasionSkin({
    required this.primary,
    required this.secondary,
    required this.accent,
  });

  final Color primary;
  final Color secondary;
  final Color accent;
}

class UmbrellaColors extends ThemeExtension<UmbrellaColors> {
  const UmbrellaColors({
    required this.background,
    required this.backgroundAlt,
    required this.surface,
    required this.surfaceHigh,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.primary,
    required this.secondary,
    required this.accent,
    required this.primarySoft,
    required this.primaryDeep,
    required this.success,
    required this.warning,
    required this.danger,
    required this.info,
    required this.glass,
    required this.shadow,
    required this.onPrimary,
  });

  final Color background;
  final Color backgroundAlt;
  final Color surface;
  final Color surfaceHigh;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color primary;
  final Color secondary;
  final Color accent;
  final Color primarySoft;
  final Color primaryDeep;
  final Color success;
  final Color warning;
  final Color danger;
  final Color info;
  final Color glass;
  final Color shadow;
  final Color onPrimary;

  static const UmbrellaColors dark = UmbrellaColors(
    background: Color(0xFF07080B),
    backgroundAlt: Color(0xFF0C0E13),
    surface: Color(0xFF12141B),
    surfaceHigh: Color(0xFF1A1D26),
    border: Color(0xFF272B37),
    textPrimary: Color(0xFFF3F5F9),
    textSecondary: Color(0xFF9AA2B4),
    primary: Color(0xFFE11D2E),
    secondary: Color(0xFFFF5566),
    accent: Color(0xFFFFB300),
    primarySoft: Color(0xFF3A1017),
    primaryDeep: Color(0xFF8E0E1B),
    success: Color(0xFF22C55E),
    warning: Color(0xFFF59E0B),
    danger: Color(0xFFFF6B6B),
    info: Color(0xFF60A5FA),
    glass: Color(0x14FFFFFF),
    shadow: Color(0x99000000),
    onPrimary: Color(0xFFFFFFFF),
  );

  static const UmbrellaColors light = UmbrellaColors(
    background: Color(0xFFF5F6FA),
    backgroundAlt: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFF0F2F8),
    border: Color(0xFFE1E5EF),
    textPrimary: Color(0xFF10131C),
    textSecondary: Color(0xFF5B6478),
    primary: Color(0xFFD21027),
    secondary: Color(0xFFB00F22),
    accent: Color(0xFFB45309),
    primarySoft: Color(0xFFFDE7EA),
    primaryDeep: Color(0xFF9B0C1D),
    success: Color(0xFF15803D),
    warning: Color(0xFF92400E),
    danger: Color(0xFFDC2626),
    info: Color(0xFF2563EB),
    glass: Color(0x0F000000),
    shadow: Color(0x33000000),
    onPrimary: Color(0xFFFFFFFF),
  );

  @override
  UmbrellaColors copyWith({
    Color? background,
    Color? backgroundAlt,
    Color? surface,
    Color? surfaceHigh,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? primary,
    Color? secondary,
    Color? accent,
    Color? primarySoft,
    Color? primaryDeep,
    Color? success,
    Color? warning,
    Color? danger,
    Color? info,
    Color? glass,
    Color? shadow,
    Color? onPrimary,
  }) {
    return UmbrellaColors(
      background: background ?? this.background,
      backgroundAlt: backgroundAlt ?? this.backgroundAlt,
      surface: surface ?? this.surface,
      surfaceHigh: surfaceHigh ?? this.surfaceHigh,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      primary: primary ?? this.primary,
      secondary: secondary ?? this.secondary,
      accent: accent ?? this.accent,
      primarySoft: primarySoft ?? this.primarySoft,
      primaryDeep: primaryDeep ?? this.primaryDeep,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      info: info ?? this.info,
      glass: glass ?? this.glass,
      shadow: shadow ?? this.shadow,
      onPrimary: onPrimary ?? this.onPrimary,
    );
  }

  @override
  UmbrellaColors lerp(ThemeExtension<UmbrellaColors>? other, double t) {
    if (other is! UmbrellaColors) {
      return this;
    }
    Color mix(Color a, Color b) => Color.lerp(a, b, t) ?? a;
    return UmbrellaColors(
      background: mix(background, other.background),
      backgroundAlt: mix(backgroundAlt, other.backgroundAlt),
      surface: mix(surface, other.surface),
      surfaceHigh: mix(surfaceHigh, other.surfaceHigh),
      border: mix(border, other.border),
      textPrimary: mix(textPrimary, other.textPrimary),
      textSecondary: mix(textSecondary, other.textSecondary),
      primary: mix(primary, other.primary),
      secondary: mix(secondary, other.secondary),
      accent: mix(accent, other.accent),
      primarySoft: mix(primarySoft, other.primarySoft),
      primaryDeep: mix(primaryDeep, other.primaryDeep),
      success: mix(success, other.success),
      warning: mix(warning, other.warning),
      danger: mix(danger, other.danger),
      info: mix(info, other.info),
      glass: mix(glass, other.glass),
      shadow: mix(shadow, other.shadow),
      onPrimary: mix(onPrimary, other.onPrimary),
    );
  }
}

extension UmbrellaThemeX on BuildContext {
  UmbrellaColors get colors =>
      Theme.of(this).extension<UmbrellaColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? UmbrellaColors.dark
          : UmbrellaColors.light);

  LinearGradient get brandGradient => LinearGradient(
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
    colors: <Color>[colors.primary, colors.secondary, colors.primaryDeep],
  );

  LinearGradient get surfaceGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: <Color>[colors.surface, colors.backgroundAlt],
  );
}

class AppMetrics {
  const AppMetrics._();

  static const double space1 = 4;
  static const double space2 = 8;
  static const double space3 = 12;
  static const double space4 = 16;
  static const double space5 = 20;
  static const double space6 = 24;
  static const double space7 = 28;
  static const double space8 = 32;
  static const double space9 = 40;
  static const double space10 = 48;

  static const EdgeInsets pagePadding = EdgeInsets.all(space6);

  static const EdgeInsets cardPadding = EdgeInsets.all(space5);

  static bool isCompactWidth(BuildContext context) =>
      MediaQuery.sizeOf(context).width < breakpointPhone;

  static bool isTablet(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= breakpointPhone;

  static bool isLandscapePhone(BuildContext context) {
    final Size size = MediaQuery.sizeOf(context);
    return size.width > size.height && size.height < 520;
  }

  static EdgeInsets responsivePagePadding(BuildContext context) {
    final Size size = MediaQuery.sizeOf(context);
    final double h = size.width < 420
        ? space3
        : (size.width < breakpointPhone
              ? space4
              : (size.width < breakpointNav ? space5 : space6));
    final double v = size.height < 520
        ? space2
        : (size.height < 700 || size.width < 420 ? space3 : h);
    return EdgeInsets.symmetric(horizontal: h, vertical: v);
  }

  static EdgeInsets responsiveBodyPadding(BuildContext context) {
    final EdgeInsets base = responsivePagePadding(context);
    return EdgeInsets.only(
      left: base.left,
      right: base.right,
      bottom: base.bottom,
    );
  }

  static EdgeInsets responsiveCardPadding(BuildContext context) {
    final double width = MediaQuery.sizeOf(context).width;
    return EdgeInsets.all(width < 420 ? space4 : space5);
  }

  static const double radiusXs = 6;
  static const double radiusSm = 8;
  static const double radiusMd = 12;
  static const double radiusButton = 14;
  static const double radiusLg = 16;
  static const double radiusXl = 20;
  static const double radiusXxl = 24;
  static const double radiusHuge = 30;

  static const double radiusPill = 999;

  static const double fontMicro = 11;
  static const double fontCaption = 11;
  static const double fontSmall = 12;
  static const double fontBody = 14;
  static const double fontButton = 15;
  static const double fontEmphasis = 17;
  static const double fontDisplay = 28;
  static const double fontHero = 40;

  static const double fontDisplayLarge = 57;
  static const double fontDisplayMedium = 45;
  static const double fontDisplaySmall = 36;
  static const double fontHeadlineLarge = 32;
  static const double fontHeadlineMedium = 28;
  static const double fontHeadlineSmall = 24;
  static const double fontTitleLarge = 22;
  static const double fontTitle = 20;
  static const double fontTitleMedium = 16;
  static const double fontTitleSmall = 14;
  static const double fontBodyLarge = 16;
  static const double fontLabelLarge = 14;
  static const double fontLabelMedium = 12;
  static const double fontLabelSmall = 11;
  static const double fontStatus = 26;
  static const double fontStatusDense = 21;

  static const double iconXs = 14;
  static const double iconSm = 16;
  static const double iconMd = 20;
  static const double iconLg = 24;
  static const double iconXl = 32;

  static const double iconBoxSm = 32;
  static const double iconBoxMd = 36;
  static const double iconBoxLg = 40;
  static const double iconBoxXl = 48;
  static const double iconBoxHero = 56;

  static const double minTouchTarget = 48;

  static const double controlHeight = 52;
  static const double controlHeightSmall = minTouchTarget;
  static const double controlHeightLarge = 56;

  static const double iconButton = 40;

  static const double buttonMaxWidth = 240;
  static const double controlMaxWidth = 420;

  static const double navItemHeight = minTouchTarget;

  static const double titleBarHeight = 54;
  static const double windowButtonWidth = 48;

  static const double navWidthCompact = 72;
  static const double navWidthMedium = 188;
  static const double navWidthWide = 236;

  static const double breakpointPhone = 600;
  static const double breakpointNav = 840;
  static const double breakpointNavWide = 1120;

  static const double breakpointCompact = 520;
  static const double breakpointGrid = 640;
  static const double breakpointColumns = 720;

  static const double maxContentWidth = 1180;

  static const double dialogMaxWidth = 560;
  static const double dialogMaxHeight = 620;
  static const double qrDialogWidth = 372;
  static const double qrCodeSize = 200;

  static const double telegramDialogWidth = 360;
  static const double telegramHeaderHeight = 188;
  static const double telegramAvatarSize = 84;

  static const double badgeMinWidth = 14;
  static const double pillMaxWidth = 460;

  static const double logoMd = 64;
  static const double logoLg = 80;

  static const double flagWidth = 32;
  static const double flagWidthSmall = 28;

  static const double backdropGlow = 540;
  static const double backdropGlowLarge = 620;
  static const double overlayIcon = 72;
}

class AppTheme {
  const AppTheme._();

  static const String fontFamily = 'Vazirmatn';

  static const Color qrSurface = Color(0xFF151822);

  static Color gradientForeground(Color start, Color end) {
    double contrast(Color a, Color b) {
      final double x = a.computeLuminance();
      final double y = b.computeLuminance();
      return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
    }

    double worst(Color foreground) {
      final double a = contrast(foreground, start);
      final double b = contrast(foreground, end);
      return a < b ? a : b;
    }

    return worst(Colors.white) >= worst(Colors.black)
        ? Colors.white
        : Colors.black;
  }

  static final ThemeData _darkCache = _base(
    palette: UmbrellaColors.dark,
    brightness: Brightness.dark,
    scheme: const ColorScheme.dark(
      primary: Color(0xFFE11D2E),
      onPrimary: Color(0xFFFFFFFF),
      secondary: Color(0xFFFF5566),
      onSecondary: Color(0xFF1A0306),
      surface: Color(0xFF12141B),
      onSurface: Color(0xFFF3F5F9),
      error: Color(0xFFEF4444),
      onError: Color(0xFFFFFFFF),
    ),
  );

  static final ThemeData _lightCache = _base(
    palette: UmbrellaColors.light,
    brightness: Brightness.light,
    scheme: const ColorScheme.light(
      primary: Color(0xFFD21027),
      onPrimary: Color(0xFFFFFFFF),
      secondary: Color(0xFFB00F22),
      onSecondary: Color(0xFFFFFFFF),
      surface: Color(0xFFFFFFFF),
      onSurface: Color(0xFF10131C),
      error: Color(0xFFDC2626),
      onError: Color(0xFFFFFFFF),
    ),
  );

  static ThemeData dark({OccasionSkin? skin}) =>
      skin == null ? _darkCache : _skinned(skin, Brightness.dark);

  static ThemeData light({OccasionSkin? skin}) =>
      skin == null ? _lightCache : _skinned(skin, Brightness.light);

  static ThemeData _skinned(OccasionSkin skin, Brightness brightness) {
    final bool dark = brightness == Brightness.dark;
    final UmbrellaColors base = dark
        ? UmbrellaColors.dark
        : UmbrellaColors.light;
    final Color background = Color.lerp(
      base.background,
      skin.primary,
      dark ? 0.16 : 0.05,
    )!;
    final Color backgroundAlt = Color.lerp(
      base.backgroundAlt,
      skin.secondary,
      dark ? 0.14 : 0.06,
    )!;
    final Color surface = Color.lerp(
      base.surface,
      skin.primary,
      dark ? 0.12 : 0.04,
    )!;
    final Color surfaceHigh = Color.lerp(
      base.surfaceHigh,
      skin.secondary,
      dark ? 0.16 : 0.08,
    )!;
    final Color border = Color.lerp(
      base.border,
      skin.accent,
      dark ? 0.28 : 0.22,
    )!;
    final Color primary = _readableOn(
      skin.primary,
      surface,
      dark,
      maxLightness: dark ? 0.38 : null,
    );
    final Color secondary = _readableOn(
      skin.secondary,
      surface,
      dark,
      maxLightness: dark ? 0.38 : null,
    );
    final Color accent = skin.accent;
    final Color soft = dark
        ? Color.lerp(background, primary, 0.28)!
        : Color.lerp(Colors.white, primary, 0.12)!;
    final Color deep = Color.lerp(primary, Colors.black, dark ? 0.3 : 0.28)!;
    final UmbrellaColors palette = base.copyWith(
      background: background,
      backgroundAlt: backgroundAlt,
      surface: surface,
      surfaceHigh: surfaceHigh,
      border: border,
      textSecondary: _readableOn(
        base.textSecondary,
        surface,
        dark,
        ratio: 4.5,
      ),
      primary: primary,
      secondary: secondary,
      accent: accent,
      primarySoft: soft,
      primaryDeep: deep,
      info: _readableOn(
        skin.accent,
        surface,
        dark,
        maxLightness: dark ? 0.38 : null,
      ),
      onPrimary: _onSkinColor(primary),
    );
    final ColorScheme scheme = (dark ? _darkCache : _lightCache).colorScheme
        .copyWith(
          primary: primary,
          onPrimary: _onSkinColor(primary),
          secondary: secondary,
          onSecondary: _onSkinColor(secondary),
          tertiary: accent,
          onTertiary: _onSkinColor(accent),
          surface: surface,
          onSurface: palette.textPrimary,
        );
    return _base(palette: palette, brightness: brightness, scheme: scheme);
  }

  static double _contrast(Color a, Color b) {
    final double x = a.computeLuminance();
    final double y = b.computeLuminance();
    return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
  }

  static Color _readableOn(
    Color color,
    Color surface,
    bool dark, {
    double ratio = 4.5,
    double? maxLightness,
  }) {
    HSLColor hsl = HSLColor.fromColor(color);
    if (maxLightness != null && hsl.lightness > maxLightness) {
      hsl = hsl.withLightness(maxLightness);
    }
    for (int i = 0; i < 40 && _contrast(hsl.toColor(), surface) < ratio; i++) {
      double next = (hsl.lightness + (dark ? 0.03 : -0.03)).clamp(0.0, 1.0);
      if (maxLightness != null && next > maxLightness) next = maxLightness;
      if (next == hsl.lightness) break;
      hsl = hsl.withLightness(next);
    }
    return hsl.toColor();
  }

  static Color _onSkinColor(Color color) =>
      _contrast(Colors.white, color) >=
          _contrast(const Color(0xFF10131C), color)
      ? Colors.white
      : const Color(0xFF10131C);

  static ThemeData _base({
    required UmbrellaColors palette,
    required Brightness brightness,
    required ColorScheme scheme,
  }) {
    final TextTheme text = TextTheme(
      displayLarge: TextStyle(
        fontSize: AppMetrics.fontDisplayLarge,
        fontWeight: FontWeight.w900,
        color: palette.textPrimary,
        height: 1.25,
      ),
      displayMedium: TextStyle(
        fontSize: AppMetrics.fontDisplayMedium,
        fontWeight: FontWeight.w900,
        color: palette.textPrimary,
        height: 1.25,
      ),
      displaySmall: TextStyle(
        fontSize: AppMetrics.fontDisplaySmall,
        fontWeight: FontWeight.w800,
        color: palette.textPrimary,
        height: 1.3,
      ),
      headlineLarge: TextStyle(
        fontSize: AppMetrics.fontHeadlineLarge,
        fontWeight: FontWeight.w800,
        color: palette.textPrimary,
        height: 1.3,
      ),
      headlineMedium: TextStyle(
        fontSize: AppMetrics.fontHeadlineMedium,
        fontWeight: FontWeight.w800,
        color: palette.textPrimary,
        height: 1.35,
      ),
      headlineSmall: TextStyle(
        fontSize: AppMetrics.fontHeadlineSmall,
        fontWeight: FontWeight.w700,
        color: palette.textPrimary,
        height: 1.4,
      ),
      titleLarge: TextStyle(
        fontSize: AppMetrics.fontTitleLarge,
        fontWeight: FontWeight.w700,
        color: palette.textPrimary,
        height: 1.4,
      ),
      titleMedium: TextStyle(
        fontSize: AppMetrics.fontTitleMedium,
        fontWeight: FontWeight.w600,
        color: palette.textPrimary,
        height: 1.5,
      ),
      titleSmall: TextStyle(
        fontSize: AppMetrics.fontTitleSmall,
        fontWeight: FontWeight.w600,
        color: palette.textSecondary,
        height: 1.5,
      ),
      bodyLarge: TextStyle(
        fontSize: AppMetrics.fontBodyLarge,
        fontWeight: FontWeight.w500,
        color: palette.textPrimary,
        height: 1.7,
      ),
      bodyMedium: TextStyle(
        fontSize: AppMetrics.fontBody,
        fontWeight: FontWeight.w400,
        color: palette.textPrimary,
        height: 1.75,
      ),
      bodySmall: TextStyle(
        fontSize: AppMetrics.fontSmall,
        fontWeight: FontWeight.w400,
        color: palette.textSecondary,
        height: 1.7,
      ),
      labelLarge: TextStyle(
        fontSize: AppMetrics.fontLabelLarge,
        fontWeight: FontWeight.w700,
        color: palette.textPrimary,
        height: 1.4,
      ),
      labelMedium: TextStyle(
        fontSize: AppMetrics.fontLabelMedium,
        fontWeight: FontWeight.w600,
        color: palette.textSecondary,
        height: 1.4,
      ),
      labelSmall: TextStyle(
        fontSize: AppMetrics.fontLabelSmall,
        fontWeight: FontWeight.w500,
        color: palette.textSecondary,
        height: 1.4,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: fontFamily,
      fontFamilyFallback: const <String>[
        'Roboto',
        'Noto Sans Arabic',
        'sans-serif',
      ],
      colorScheme: scheme.copyWith(
        primaryContainer: palette.primarySoft,
        onPrimaryContainer: palette.textPrimary,
        secondaryContainer: palette.surfaceHigh,
        onSecondaryContainer: palette.textPrimary,
        surfaceContainerLowest: palette.background,
        surfaceContainerLow: palette.surface,
        surfaceContainer: palette.surface,
        surfaceContainerHigh: palette.surfaceHigh,
        surfaceContainerHighest: palette.surfaceHigh,
        onSurfaceVariant: palette.textSecondary,
        outline: palette.textSecondary,
        outlineVariant: palette.border,
        surfaceTint: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
          side: BorderSide(color: palette.border),
        ),
        titleTextStyle: text.titleLarge?.copyWith(
          fontFamily: fontFamily,
          fontSize: AppMetrics.fontTitle,
        ),
        contentTextStyle: text.bodyMedium?.copyWith(
          fontFamily: fontFamily,
          fontSize: AppMetrics.fontBody,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface,
        modalBackgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppMetrics.radiusXxl),
          ),
          side: BorderSide(color: palette.border),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shadowColor: palette.shadow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          side: BorderSide(color: palette.border),
        ),
        textStyle: TextStyle(
          fontFamily: fontFamily,
          color: palette.textPrimary,
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll<Color>(palette.surface),
          surfaceTintColor: const WidgetStatePropertyAll<Color>(
            Colors.transparent,
          ),
          shadowColor: WidgetStatePropertyAll<Color>(palette.shadow),
          elevation: const WidgetStatePropertyAll<double>(12),
          padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
            EdgeInsets.all(AppMetrics.space2),
          ),
          shape: WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
              side: BorderSide(color: palette.border),
            ),
          ),
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        backgroundColor: palette.surfaceHigh.withValues(alpha: 0.55),
        collapsedBackgroundColor: palette.surfaceHigh.withValues(alpha: 0.4),
        iconColor: palette.textSecondary,
        collapsedIconColor: palette.textSecondary,
        textColor: palette.textPrimary,
        collapsedTextColor: palette.textPrimary,
        tilePadding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.space4,
          vertical: AppMetrics.space1,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          side: BorderSide(color: palette.border),
        ),
        collapsedShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          side: BorderSide(color: palette.border),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: palette.primary,
        selectionColor: palette.primary.withValues(alpha: 0.25),
        selectionHandleColor: palette.primary,
      ),
      scaffoldBackgroundColor: palette.background,
      canvasColor: palette.background,
      focusColor: palette.primary.withValues(alpha: 0.28),
      hoverColor: palette.primary.withValues(alpha: 0.08),
      highlightColor: palette.primary.withValues(alpha: 0.16),
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
      extensions: <ThemeExtension<dynamic>>[palette],
      textTheme: text,
      dividerTheme: DividerThemeData(
        color: palette.border,
        thickness: 1,
        space: 1,
      ),
      iconTheme: IconThemeData(
        color: palette.textSecondary,
        size: AppMetrics.iconMd,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: palette.surfaceHigh,
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          border: Border.all(color: palette.border),
        ),
        textStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: AppMetrics.fontSmall,
          color: palette.textPrimary,
        ),
        waitDuration: const Duration(milliseconds: 400),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll<Color>(palette.border),
        radius: const Radius.circular(AppMetrics.radiusSm),
        thickness: const WidgetStatePropertyAll<double>(6),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surfaceHigh,
        isDense: true,
        hintStyle: TextStyle(
          color: palette.textSecondary,
          fontFamily: fontFamily,
        ),
        labelStyle: TextStyle(
          color: palette.textSecondary,
          fontFamily: fontFamily,
          fontSize: AppMetrics.fontBody,
        ),
        helperStyle: TextStyle(
          color: palette.textSecondary,
          fontFamily: fontFamily,
          fontSize: AppMetrics.fontCaption,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.space4,
          vertical: AppMetrics.space3,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(color: palette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(color: palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(color: palette.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(color: palette.danger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(color: palette.danger, width: 1.5),
        ),
        errorStyle: TextStyle(
          fontFamily: fontFamily,
          color: palette.danger,
          fontSize: AppMetrics.fontSmall,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color?>(
          (Set<WidgetState> states) => states.contains(WidgetState.selected)
              ? palette.onPrimary
              : palette.textSecondary,
        ),
        trackColor: WidgetStateProperty.resolveWith<Color?>(
          (Set<WidgetState> states) => states.contains(WidgetState.selected)
              ? palette.primary
              : palette.surfaceHigh,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith<Color?>(
          (Set<WidgetState> states) => states.contains(WidgetState.focused)
              ? palette.primary
              : palette.border,
        ),
        trackOutlineWidth: WidgetStateProperty.resolveWith<double?>(
          (Set<WidgetState> states) =>
              states.contains(WidgetState.focused) ? 2.5 : 1,
        ),
        overlayColor: WidgetStateProperty.resolveWith<Color?>(
          (Set<WidgetState> states) => states.contains(WidgetState.focused)
              ? palette.primary.withValues(alpha: 0.28)
              : null,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: palette.textSecondary,
          minimumSize: const Size(
            AppMetrics.minTouchTarget,
            AppMetrics.minTouchTarget,
          ),
        ).copyWith(
          side: WidgetStateProperty.resolveWith<BorderSide?>(
            (Set<WidgetState> states) => states.contains(WidgetState.focused)
                ? BorderSide(color: palette.primary, width: 2.5)
                : null,
          ),
          backgroundColor: WidgetStateProperty.resolveWith<Color?>(
            (Set<WidgetState> states) => states.contains(WidgetState.focused)
                ? palette.primary.withValues(alpha: 0.18)
                : null,
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          foregroundColor: palette.textPrimary,
          selectedForegroundColor: palette.onPrimary,
          selectedBackgroundColor: palette.primary,
        ).copyWith(
          side: WidgetStateProperty.resolveWith<BorderSide?>(
            (Set<WidgetState> states) => states.contains(WidgetState.focused)
                ? BorderSide(color: palette.primary, width: 2.5)
                : BorderSide(color: palette.border),
          ),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: palette.primary,
        inactiveTrackColor: palette.surfaceHigh,
        thumbColor: palette.primary,
        overlayColor: palette.primary.withValues(alpha: 0.16),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: palette.primary,
        linearTrackColor: palette.surfaceHigh,
        circularTrackColor: palette.surfaceHigh,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.surfaceHigh,
        contentTextStyle: TextStyle(
          fontFamily: fontFamily,
          color: palette.textPrimary,
        ),
        behavior: SnackBarBehavior.floating,
      ),
      cardTheme: CardThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
        shadowColor: palette.shadow,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
          side: BorderSide(color: palette.border),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: palette.textSecondary,
        textColor: palette.textPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) => states.contains(WidgetState.selected)
              ? palette.primary
              : Colors.transparent,
        ),
        checkColor: WidgetStatePropertyAll<Color>(palette.onPrimary),
        side: BorderSide(color: palette.border, width: 1.5),
        overlayColor: WidgetStateProperty.resolveWith<Color?>(
          (Set<WidgetState> states) => states.contains(WidgetState.focused)
              ? palette.primary.withValues(alpha: 0.28)
              : null,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.space1),
        ),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) => states.contains(WidgetState.selected)
              ? palette.primary
              : palette.textSecondary,
        ),
        overlayColor: WidgetStateProperty.resolveWith<Color?>(
          (Set<WidgetState> states) => states.contains(WidgetState.focused)
              ? palette.primary.withValues(alpha: 0.28)
              : null,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: palette.surfaceHigh,
        selectedColor: palette.primarySoft,
        disabledColor: palette.surfaceHigh.withValues(alpha: 0.5),
        side: BorderSide(color: palette.border),
        labelStyle: TextStyle(
          fontFamily: fontFamily,
          color: palette.textPrimary,
          fontSize: AppMetrics.fontSmall,
          fontWeight: FontWeight.w600,
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: fontFamily,
          color: palette.primary,
          fontSize: AppMetrics.fontSmall,
          fontWeight: FontWeight.w700,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        ),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        textStyle: TextStyle(
          fontFamily: fontFamily,
          color: palette.textPrimary,
          fontSize: AppMetrics.fontBody,
        ),
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll<Color>(palette.surface),
          surfaceTintColor: const WidgetStatePropertyAll<Color>(
            Colors.transparent,
          ),
          shadowColor: WidgetStatePropertyAll<Color>(palette.shadow),
          side: WidgetStatePropertyAll<BorderSide>(
            BorderSide(color: palette.border),
          ),
          shape: WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
            ),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: palette.primary,
          minimumSize: const Size(0, AppMetrics.minTouchTarget),
          tapTargetSize: MaterialTapTargetSize.padded,
          textStyle: TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w700,
          ),
        ).copyWith(
          side: WidgetStateProperty.resolveWith<BorderSide?>(
            (Set<WidgetState> states) => states.contains(WidgetState.focused)
                ? BorderSide(color: palette.primary, width: 2.5)
                : null,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: palette.primary,
          foregroundColor: palette.onPrimary,
          elevation: 0,
          minimumSize: const Size(0, AppMetrics.minTouchTarget),
          tapTargetSize: MaterialTapTargetSize.padded,
          textStyle: TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w700,
            fontSize: AppMetrics.fontBody,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          ),
        ).copyWith(
          side: WidgetStateProperty.resolveWith<BorderSide?>(
            (Set<WidgetState> states) => states.contains(WidgetState.focused)
                ? BorderSide(color: palette.textPrimary, width: 2.5)
                : null,
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: palette.primary,
          foregroundColor: palette.onPrimary,
          elevation: 0,
          minimumSize: const Size(0, AppMetrics.controlHeight),
          textStyle: TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w800,
            fontSize: AppMetrics.fontButton,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
          ),
        ).copyWith(
          side: WidgetStateProperty.resolveWith<BorderSide?>(
            (Set<WidgetState> states) => states.contains(WidgetState.focused)
                ? BorderSide(color: palette.textPrimary, width: 2.5)
                : null,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.textPrimary,
          side: BorderSide(color: palette.border),
          minimumSize: const Size(0, AppMetrics.minTouchTarget),
          tapTargetSize: MaterialTapTargetSize.padded,
          textStyle: TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w700,
            fontSize: AppMetrics.fontBody,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          ),
        ).copyWith(
          side: WidgetStateProperty.resolveWith<BorderSide?>(
            (Set<WidgetState> states) => states.contains(WidgetState.focused)
                ? BorderSide(color: palette.primary, width: 2.5)
                : BorderSide(color: palette.border),
          ),
        ),
      ),
    );
  }
}

class BrandAssets {
  const BrandAssets._();

  static const String logo = 'assets/images/logo.png';
  static const String iconRound = 'assets/icons/icon_round.png';

  static const String connected = 'assets/gifs/Connected.gif';
  static const String connecting = 'assets/gifs/Connecting.gif';
  static const String disconnected = 'assets/gifs/Disconnected.gif';
  static const String failed = 'assets/gifs/Failed.gif';
  static const String paused = 'assets/gifs/Paused.gif';
  static const String reconnecting = 'assets/gifs/Reconnecting.gif';
  static const String switching = 'assets/gifs/Switching-Server.gif';
  static const String noInternet = 'assets/gifs/No-Internet.gif';
  static const String turbo = 'assets/gifs/Turbo-Speed.gif';
  static const String weakSignal = 'assets/gifs/Weak-Signal.gif';
  static const String securityShield = 'assets/images/Security-Shield.png';
  static const String securityAlert = 'assets/images/Security-Alert.png';

  static const Set<String> occasionGifIds = <String>{
    'yalda',
    'christmas',
    'chaharshanbe_suri',
    'sizdah_bedar',
    'nowruz',
    'mehregan',
    'ramadan',
    'eid_fitr',
    'eid_adha',
    'laylat_qadr',
    'muharram',
    'arbaeen',
    'mothers_day',
    'fathers_day',
    'girls_day',
    'bahman22',
    'republic_day',
    'sadeh',
    'tirgan',
    'esfandegan',
    'halloween',
    'valentine',
    'new_year',
  };

  static String forOccasion(String base, String? occasionId) {
    if (occasionId == null || !occasionGifIds.contains(occasionId)) return base;
    final String stem = base.substring(
      base.lastIndexOf('/') + 1,
      base.lastIndexOf('.'),
    );
    return 'assets/gifs/$stem-$occasionId.gif';
  }

  static const List<String> connectionStates = <String>[
    connected,
    connecting,
    disconnected,
    failed,
    paused,
    reconnecting,
    switching,
    noInternet,
    turbo,
    weakSignal,
  ];

  static const List<String> all = <String>[
    ...connectionStates,
    securityShield,
    securityAlert,
  ];
}
