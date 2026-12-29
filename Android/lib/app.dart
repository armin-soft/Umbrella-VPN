import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'core/app_config.dart';
import 'core/theme.dart';
import 'features/experience.dart';
import 'features/feature_controller.dart';
import 'ui/widgets/feature_overlays.dart';
import 'platform/services.dart';
import 'state/auth_controller.dart';
import 'state/settings_controller.dart';
import 'state/toast_controller.dart';
import 'ui/pages/landing_page.dart';
import 'ui/pages/login_page.dart';
import 'ui/shell/app_shell.dart';
import 'ui/widgets/shell_widgets.dart';

class UmbrellaApp extends StatelessWidget {
  const UmbrellaApp({super.key, required this.windowService});

  final WindowService windowService;

  @override
  Widget build(BuildContext context) {
    final ThemeMode themeMode = context.select<SettingsController, ThemeMode>(
      (SettingsController s) => s.themeMode,
    );
    final ToastController toasts = context.read<ToastController>();

    final FeatureController? features =
        Provider.of<FeatureController?>(context, listen: false);
    return ValueListenableBuilder<Occasion?>(
      valueListenable: OccasionService.instance.today,
      builder: (BuildContext context, Occasion? occasion, Widget? _) {
        return ListenableBuilder(
          listenable: features ?? _NoopListenable.instance,
          builder: (BuildContext context, Widget? _) {
        final OccasionSkin? skin = features == null
            ? _skinFor(occasion)
            : resolveSkin(
                settings: features.settings,
                now: DateTime.now(),
                occasionSkin: _skinFor(occasion),
              );
        return MaterialApp(
          title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
          theme: AppTheme.light(skin: skin),
          darkTheme: AppTheme.dark(skin: skin),
      themeMode: themeMode,
      themeAnimationDuration: Duration.zero,
      locale: const Locale('fa'),
      supportedLocales: const <Locale>[Locale('fa'), Locale('en')],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      scrollBehavior: const _UmbrellaScrollBehavior(),
      builder: (BuildContext context, Widget? child) {
        windowService.syncBrightness(Theme.of(context).brightness);
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: Stack(
        children: <Widget>[
          RootGate(windowService: windowService),
          ToastOverlay(controller: toasts),
          if (features != null) FeatureOverlays(controller: features),
        ],
      ),
    );
          },
        );
      },
    );
  }
}

OccasionSkin? _skinFor(Occasion? occasion) {
  if (occasion == null) return null;
  return OccasionSkin(
    primary: Color(occasion.tint),
    secondary: Color(occasion.secondaryTint ?? occasion.tint),
    accent: Color(occasion.accentTint ?? occasion.tint),
  );
}

class RootGate extends StatelessWidget {
  const RootGate({super.key, required this.windowService});

  final WindowService windowService;

  @override
  Widget build(BuildContext context) {
    final bool landingSeen = context.select<SettingsController, bool>(
      (SettingsController s) => s.landingSeen,
    );
    final bool signedIn = context.select<AuthController, bool>(
      (AuthController a) => a.signedIn,
    );

    if (!landingSeen) {
      return LandingPage(
        onStart: context.read<SettingsController>().markLandingSeen,
      );
    }
    if (!signedIn) {
      return const LoginPage();
    }
    return AppShell(windowService: windowService);
  }
}

class _UmbrellaScrollBehavior extends MaterialScrollBehavior {
  const _UmbrellaScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => <PointerDeviceKind>{
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

class _NoopListenable extends ChangeNotifier {
  static final _NoopListenable instance = _NoopListenable();
}
