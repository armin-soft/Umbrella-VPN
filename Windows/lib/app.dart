import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'core/app_config.dart';
import 'core/theme.dart';
import 'platform/services.dart';
import 'state/auth_controller.dart';
import 'state/settings_controller.dart';
import 'models/models.dart';
import 'state/toast_controller.dart';
import 'vpn/connection_profiles.dart';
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

    return ValueListenableBuilder<Occasion?>(
      valueListenable: OccasionService.instance.today,
      builder: (BuildContext context, Occasion? occasion, Widget? _) {
        final OccasionSkin? skin = _skinFor(occasion);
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
        ],
      ),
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
    return AppLockGate(child: AppShell(windowService: windowService));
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

class AppLockGate extends StatefulWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> {
  DateTime? _unlockedAt;
  final TextEditingController _pin = TextEditingController();
  String _error = '';

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.select<SettingsController, AppSettings>(
      (SettingsController s) => s.settings,
    );
    final bool locked = AppLock.shouldLock(
      enabled: settings.appLockEnabled && settings.appLockHash.isNotEmpty,
      lastUnlockedAt: _unlockedAt,
      now: DateTime.now(),
      timeout: Duration(minutes: settings.appLockTimeoutMinutes),
    );
    if (!locked) {
      return widget.child;
    }
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: AppMetrics.responsivePagePadding(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppMetrics.controlMaxWidth,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(
                  Icons.lock_rounded,
                  size: AppMetrics.iconBoxXl,
                ),
                const SizedBox(height: AppMetrics.space4),
                const Text(
                  'برنامه قفل است؛ رمز را وارد کنید.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppMetrics.space4),
                TextField(
                  controller: _pin,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'رمز برنامه',
                    errorText: _error.isEmpty ? null : _error,
                  ),
                  onSubmitted: (_) => _tryUnlock(settings),
                ),
                const SizedBox(height: AppMetrics.space4),
                FilledButton(
                  onPressed: () => _tryUnlock(settings),
                  child: const Text('باز کردن قفل'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _tryUnlock(AppSettings settings) {
    if (AppLock.verify(
      _pin.text.trim(),
      settings.appLockSalt,
      settings.appLockHash,
    )) {
      setState(() {
        _unlockedAt = DateTime.now();
        _error = '';
        _pin.clear();
      });
    } else {
      setState(() => _error = 'رمز درست نیست.');
    }
  }
}
