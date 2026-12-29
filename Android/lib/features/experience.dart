library;

import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'feature_settings.dart';
import 'security_center.dart';


enum Season { spring, summer, autumn, winter }

class SeasonalTheme {
  const SeasonalTheme({
    required this.season,
    required this.label,
    required this.skin,
  });

  final Season season;
  final String label;
  final OccasionSkin skin;

  static Season seasonFor(DateTime date) {
    final int m = date.month;
    final int d = date.day;
    if ((m == 3 && d >= 20) || m == 4 || m == 5 || (m == 6 && d < 21)) {
      return Season.spring;
    }
    if ((m == 6 && d >= 21) || m == 7 || m == 8 || (m == 9 && d < 22)) {
      return Season.summer;
    }
    if ((m == 9 && d >= 22) || m == 10 || m == 11 || (m == 12 && d < 21)) {
      return Season.autumn;
    }
    return Season.winter;
  }

  static SeasonalTheme forDate(DateTime date) =>
      of(seasonFor(date));

  static SeasonalTheme of(Season season) => switch (season) {
        Season.spring => const SeasonalTheme(
            season: Season.spring,
            label: 'بهار',
            skin: OccasionSkin(
              primary: Color(0xFF2FBF71),
              secondary: Color(0xFF7ED957),
              accent: Color(0xFFFF7BAC),
            ),
          ),
        Season.summer => const SeasonalTheme(
            season: Season.summer,
            label: 'تابستان',
            skin: OccasionSkin(
              primary: Color(0xFFFF9F1C),
              secondary: Color(0xFF00B4D8),
              accent: Color(0xFFFFD60A),
            ),
          ),
        Season.autumn => const SeasonalTheme(
            season: Season.autumn,
            label: 'پاییز',
            skin: OccasionSkin(
              primary: Color(0xFFE76F51),
              secondary: Color(0xFFF4A261),
              accent: Color(0xFFBC6C25),
            ),
          ),
        Season.winter => const SeasonalTheme(
            season: Season.winter,
            label: 'زمستان',
            skin: OccasionSkin(
              primary: Color(0xFF4CC9F0),
              secondary: Color(0xFF90E0EF),
              accent: Color(0xFFB8F1FF),
            ),
          ),
      };
}

const Map<String, Color> accentChoices = <String, Color>{
  'بنفش آمبرلا': Color(0xFF7C5CFF),
  'آبی اقیانوس': Color(0xFF0096C7),
  'سبز زمردی': Color(0xFF06D6A0),
  'صورتی': Color(0xFFEF476F),
  'نارنجی': Color(0xFFFF8500),
  'طلایی': Color(0xFFFFC300),
};

OccasionSkin? resolveSkin({
  required FeatureSettings settings,
  required DateTime now,
  OccasionSkin? occasionSkin,
}) {
  final Color? accent = accentChoices[settings.accentName];
  if (accent != null) {
    return OccasionSkin(primary: accent, secondary: accent, accent: accent);
  }
  if (settings.seasonalTheme) return SeasonalTheme.forDate(now).skin;
  return occasionSkin;
}


class TutorialStep {
  const TutorialStep({
    required this.title,
    required this.body,
    required this.icon,
    this.actionLabel,
  });

  final String title;
  final String body;
  final IconData icon;
  final String? actionLabel;
}

class TutorialController extends ChangeNotifier {
  TutorialController({this.onFinished});

  void Function()? onFinished;
  int _index = 0;
  bool _active = false;

  static const List<TutorialStep> steps = <TutorialStep>[
    TutorialStep(
      title: 'به آمبرلا خوش آمدید',
      body: 'با یک لمس روی دکمه اتصال، به سریع‌ترین سرور وصل می‌شوید. '
          'انتخاب خودکار بر اساس سرعت دانلود واقعی انجام می‌شود، نه فقط پینگ.',
      icon: Icons.shield_rounded,
      actionLabel: 'شروع',
    ),
    TutorialStep(
      title: 'حالت‌های اتصال',
      body: 'حالت بازی پینگ را کم می‌کند، حالت تماشای ویدیو پهنای باند پایدار '
          'می‌دهد و حالت دانلود برای دانلود و اشتراک فایل بهینه است.',
      icon: Icons.sports_esports_rounded,
    ),
    TutorialStep(
      title: 'کیل‌سوییچ و نشتی',
      body: 'با کیل‌سوییچ، اگر تونل قطع شود ترافیک بیرون نمی‌رود. '
          'محافظت از نشتی DNS و WebRTC هم همیشه قابل فعال‌سازی است.',
      icon: Icons.lock_rounded,
    ),
    TutorialStep(
      title: 'خانواده و کودک',
      body: 'برای هر عضو خانواده پروفایل بسازید: دسته‌های مسدود، محدودیت '
          'زمانی برنامه‌ها و گزارش هفتگی کودک.',
      icon: Icons.family_restroom_rounded,
    ),
    TutorialStep(
      title: 'همه‌چیز در تنظیمات پیشرفته',
      body: 'سنجش سرعت با نمودار، اتصال دوگانه، وای‌فای ناشناس، قفل '
          'اثر انگشت و گزارش شفافیت در «امکانات پیشرفته» است.',
      icon: Icons.auto_awesome_rounded,
      actionLabel: 'تمام شد',
    ),
  ];

  bool get active => _active;
  int get index => _index;
  TutorialStep get current => steps[_index];
  bool get isLast => _index >= steps.length - 1;
  double get progress => (_index + 1) / steps.length;

  void start() {
    _active = true;
    _index = 0;
    notifyListeners();
  }

  bool next() {
    if (!_active) return false;
    if (isLast) {
      finish();
      return false;
    }
    _index++;
    notifyListeners();
    return true;
  }

  bool back() {
    if (_index == 0) return false;
    _index--;
    notifyListeners();
    return true;
  }

  void skip() => finish();

  void finish() {
    _active = false;
    _index = 0;
    notifyListeners();
    onFinished?.call();
  }
}


enum VoiceAction {
  connect,
  disconnect,
  fastest,
  gamingMode,
  streamingMode,
  downloadMode,
  speedTest,
  killSwitchOn,
  unknown,
}

class VoiceCommandParser {
  const VoiceCommandParser._();

  static const Map<VoiceAction, List<String>> _phrases =
      <VoiceAction, List<String>>{
    VoiceAction.disconnect: <String>[
      'قطع کن', 'قطعش کن', 'خاموش کن', 'disconnect', 'turn off', 'stop vpn',
    ],
    VoiceAction.gamingMode: <String>[
      'حالت بازی', 'گیمینگ', 'gaming', 'game mode',
    ],
    VoiceAction.streamingMode: <String>[
      'حالت ویدیو', 'حالت تماشا', 'استریم', 'streaming', 'movie mode',
    ],
    VoiceAction.downloadMode: <String>[
      'حالت دانلود', 'دانلود', 'download mode',
    ],
    VoiceAction.speedTest: <String>[
      'تست سرعت', 'سنجش سرعت', 'سرعت چنده', 'speed test',
    ],
    VoiceAction.killSwitchOn: <String>[
      'کیل سوییچ', 'کیل‌سوییچ', 'kill switch',
    ],
    VoiceAction.fastest: <String>[
      'سریع ترین', 'سریع‌ترین', 'بهترین سرور', 'fastest', 'best server',
    ],
    VoiceAction.connect: <String>[
      'وصل کن', 'وصلش کن', 'روشن کن', 'اتصال', 'connect', 'turn on',
      'start vpn',
    ],
  };

  static VoiceAction parse(String transcript) {
    final String text = transcript.trim().toLowerCase();
    if (text.isEmpty) return VoiceAction.unknown;
    for (final MapEntry<VoiceAction, List<String>> entry in _phrases.entries) {
      if (entry.value.any(text.contains)) return entry.key;
    }
    return VoiceAction.unknown;
  }

  static String labelFor(VoiceAction action) => switch (action) {
        VoiceAction.connect => 'اتصال',
        VoiceAction.disconnect => 'قطع اتصال',
        VoiceAction.fastest => 'اتصال به سریع‌ترین سرور',
        VoiceAction.gamingMode => 'حالت بازی',
        VoiceAction.streamingMode => 'حالت تماشای ویدیو',
        VoiceAction.downloadMode => 'حالت دانلود',
        VoiceAction.speedTest => 'سنجش سرعت',
        VoiceAction.killSwitchOn => 'فعال‌کردن کیل‌سوییچ',
        VoiceAction.unknown => 'فرمان شناخته نشد',
      };
}

class QuickShortcut {
  const QuickShortcut({required this.id, required this.label, required this.action});

  final String id;
  final String label;
  final VoiceAction action;

  static const List<QuickShortcut> all = <QuickShortcut>[
    QuickShortcut(id: 'umbrella_toggle', label: 'اتصال / قطع', action: VoiceAction.connect),
    QuickShortcut(id: 'umbrella_fastest', label: 'سریع‌ترین سرور', action: VoiceAction.fastest),
    QuickShortcut(id: 'umbrella_gaming', label: 'حالت بازی', action: VoiceAction.gamingMode),
    QuickShortcut(id: 'umbrella_speed', label: 'سنجش سرعت', action: VoiceAction.speedTest),
  ];
}


enum AppLockState { disabled, locked, unlocked }

class AppLockController {
  AppLockController({required this.enabled, required this.timeoutMinutes});

  bool enabled;
  int timeoutMinutes;
  DateTime? _unlockedAt;
  DateTime? _backgroundedAt;
  int failedAttempts = 0;

  AppLockState stateAt(DateTime now) {
    if (!enabled) return AppLockState.disabled;
    final DateTime? unlockedAt = _unlockedAt;
    if (unlockedAt == null) return AppLockState.locked;
    if (timeoutMinutes <= 0) {
      final DateTime? bg = _backgroundedAt;
      if (bg != null && bg.isAfter(unlockedAt)) return AppLockState.locked;
      return AppLockState.unlocked;
    }
    return now.difference(unlockedAt).inMinutes >= timeoutMinutes
        ? AppLockState.locked
        : AppLockState.unlocked;
  }

  bool get lockedNow => stateAt(DateTime.now()) == AppLockState.locked;

  void markUnlocked(DateTime now) {
    _unlockedAt = now;
    failedAttempts = 0;
  }

  void markFailed() => failedAttempts++;

  void markBackgrounded(DateTime now) => _backgroundedAt = now;

  void lockNow() => _unlockedAt = null;
}


enum WifiDecision { ignore, autoConnect, warnEvilTwin }

class WifiGuard {
  const WifiGuard._();

  static WifiDecision decide({
    required WifiSnapshot? current,
    required List<String> knownSsids,
    required bool autoConnectEnabled,
    required bool vpnConnected,
    required EvilTwinVerdict? evilTwin,
  }) {
    if (current == null || !current.isWifi || current.ssid.isEmpty) {
      return WifiDecision.ignore;
    }
    if (evilTwin != null && (evilTwin.suspected || evilTwin.dnsHijackSuspected)) {
      return WifiDecision.warnEvilTwin;
    }
    final bool known = knownSsids
        .any((String s) => s.trim().toLowerCase() == current.ssid.toLowerCase());
    if (!known && autoConnectEnabled && !vpnConnected) {
      return WifiDecision.autoConnect;
    }
    return WifiDecision.ignore;
  }
}
