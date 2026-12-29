library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../features/experience.dart';
import '../../features/feature_controller.dart';

class FeatureOverlays extends StatefulWidget {
  const FeatureOverlays({super.key, required this.controller});

  final FeatureController controller;

  @override
  State<FeatureOverlays> createState() => _FeatureOverlaysState();
}

class _FeatureOverlaysState extends State<FeatureOverlays>
    with WidgetsBindingObserver {
  bool _unlocking = false;
  bool _tutorialStarted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_onChanged);
    widget.controller.tutorial.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStartTutorial());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onChanged);
    widget.controller.tutorial.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
    _maybeStartTutorial();
  }

  void _maybeStartTutorial() {
    final FeatureController c = widget.controller;
    if (_tutorialStarted || !c.loaded || c.settings.tutorialSeen) return;
    if (c.appLock.lockedNow) return;
    _tutorialStarted = true;
    c.tutorial.start();
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      widget.controller.appLock.markBackgrounded(DateTime.now());
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed) {
      if (mounted) setState(() {});
    }
  }

  Future<void> _unlock() async {
    if (_unlocking) return;
    _unlocking = true;
    await widget.controller.unlockWithBiometric();
    _unlocking = false;
    if (mounted) setState(() {});
    _maybeStartTutorial();
  }

  @override
  Widget build(BuildContext context) {
    final FeatureController c = widget.controller;
    if (c.loaded && c.appLock.lockedNow) {
      return _LockScreen(
        biometricAvailable: c.biometricStatus == 'available',
        failedAttempts: c.appLock.failedAttempts,
        onUnlock: () => unawaited(_unlock()),
      );
    }
    if (c.tutorial.active) {
      return _TutorialCard(controller: c);
    }
    return const SizedBox.shrink();
  }
}

class _LockScreen extends StatelessWidget {
  const _LockScreen({
    required this.biometricAvailable,
    required this.failedAttempts,
    required this.onUnlock,
  });

  final bool biometricAvailable;
  final int failedAttempts;
  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return Material(
      color: colors.background,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppMetrics.space6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.fingerprint_rounded,
                    size: AppMetrics.overlayIcon, color: colors.primary),
                const SizedBox(height: AppMetrics.space4),
                Text(
                  'آمبرلا قفل است',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: AppMetrics.space2),
                Text(
                  biometricAvailable
                      ? 'با اثر انگشت یا رمز دستگاه باز کنید.'
                      : 'اثر انگشت روی این دستگاه تنظیم نشده است؛ با رمز دستگاه باز کنید.',
                  textAlign: TextAlign.center,
                ),
                if (failedAttempts > 0) ...<Widget>[
                  const SizedBox(height: AppMetrics.space2),
                  Text(
                    'تلاش ناموفق: $failedAttempts',
                    style: TextStyle(color: colors.danger),
                  ),
                ],
                const SizedBox(height: AppMetrics.space5),
                FilledButton.icon(
                  onPressed: onUnlock,
                  icon: const Icon(Icons.lock_open_rounded),
                  label: const Text('باز کردن قفل'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TutorialCard extends StatelessWidget {
  const _TutorialCard({required this.controller});

  final FeatureController controller;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final TutorialController tutorial = controller.tutorial;
    final TutorialStep step = tutorial.current;
    return Material(
      color: Colors.black54,
      child: SafeArea(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            margin: const EdgeInsets.all(AppMetrics.space4),
            padding: const EdgeInsets.all(AppMetrics.space5),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                LinearProgressIndicator(value: tutorial.progress),
                const SizedBox(height: AppMetrics.space4),
                Row(
                  children: <Widget>[
                    Icon(step.icon, color: colors.primary, size: 32),
                    const SizedBox(width: AppMetrics.space3),
                    Expanded(
                      child: Text(
                        step.title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppMetrics.space3),
                Text(step.body),
                const SizedBox(height: AppMetrics.space4),
                Row(
                  children: <Widget>[
                    TextButton(
                      onPressed: tutorial.skip,
                      child: const Text('رد کردن'),
                    ),
                    const Spacer(),
                    if (tutorial.index > 0)
                      TextButton(
                        onPressed: tutorial.back,
                        child: const Text('قبلی'),
                      ),
                    FilledButton(
                      onPressed: tutorial.next,
                      child: Text(step.actionLabel ??
                          (tutorial.isLast ? 'تمام شد' : 'بعدی')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
