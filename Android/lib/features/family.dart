library;

enum ContentCategory { gambling, adult, violence, social, games, streaming }

extension ContentCategoryX on ContentCategory {
  String get label => switch (this) {
        ContentCategory.gambling => 'قمار و شرط‌بندی',
        ContentCategory.adult => 'محتوای بزرگسال',
        ContentCategory.violence => 'خشونت',
        ContentCategory.social => 'شبکه‌های اجتماعی',
        ContentCategory.games => 'بازی‌ها',
        ContentCategory.streaming => 'پخش ویدیو و استریم',
      };

  List<String> get domainSuffixes => switch (this) {
        ContentCategory.gambling => const <String>[
            'bet365.com', '1xbet.com', 'stake.com', 'pokerstars.com',
            'bwin.com', 'williamhill.com', 'betway.com', '888casino.com',
            'unibet.com', 'paddypower.com', 'draftkings.com', 'fanduel.com',
          ],
        ContentCategory.adult => const <String>[
            'pornhub.com', 'xvideos.com', 'xnxx.com', 'xhamster.com',
            'redtube.com', 'youporn.com', 'onlyfans.com', 'chaturbate.com',
          ],
        ContentCategory.violence => const <String>[
            'liveleak.com', 'bestgore.com', 'kaotic.com', 'documentingreality.com',
            'theync.com', 'goregrish.com',
          ],
        ContentCategory.social => const <String>[
            'instagram.com', 'facebook.com', 'twitter.com', 'x.com',
            'tiktok.com', 'snapchat.com', 'telegram.org', 'whatsapp.com',
            'discord.com', 'reddit.com', 'threads.net', 'pinterest.com',
          ],
        ContentCategory.games => const <String>[
            'roblox.com', 'minecraft.net', 'epicgames.com', 'steampowered.com',
            'ea.com', 'ubisoft.com', 'riotgames.com', 'playstation.com',
            'xbox.com', 'nintendo.com', 'miniclip.com', 'poki.com',
            'crazygames.com', 'friv.com',
          ],
        ContentCategory.streaming => const <String>[
            'youtube.com', 'netflix.com', 'twitch.tv', 'hulu.com',
            'disneyplus.com', 'primevideo.com', 'aparat.com', 'filimo.com',
            'namava.ir', 'spotify.com', 'soundcloud.com',
          ],
      };
}

enum MemberRole { parent, child, guest }

class FamilyProfile {
  const FamilyProfile({
    required this.id,
    required this.name,
    this.role = MemberRole.child,
    this.blockedCategories = const <ContentCategory>{},
    this.allowedApps = const <String>[],
    this.blockedApps = const <String>[],
    this.allowedSites = const <String>[],
    this.blockedSites = const <String>[],
    this.dailyAppLimitsMinutes = const <String, int>{},
    this.dailyTotalLimitMinutes = 0,
    this.schoolWorkAllowedApps = const <String>[],
    this.schoolWorkAllowedSites = const <String>[],
  });

  final String id;
  final String name;
  final MemberRole role;
  final Set<ContentCategory> blockedCategories;

  final List<String> allowedApps;
  final List<String> blockedApps;

  final List<String> allowedSites;
  final List<String> blockedSites;

  final Map<String, int> dailyAppLimitsMinutes;

  final int dailyTotalLimitMinutes;

  final List<String> schoolWorkAllowedApps;
  final List<String> schoolWorkAllowedSites;

  FamilyProfile copyWith({
    String? name,
    MemberRole? role,
    Set<ContentCategory>? blockedCategories,
    List<String>? allowedApps,
    List<String>? blockedApps,
    List<String>? allowedSites,
    List<String>? blockedSites,
    Map<String, int>? dailyAppLimitsMinutes,
    int? dailyTotalLimitMinutes,
    List<String>? schoolWorkAllowedApps,
    List<String>? schoolWorkAllowedSites,
  }) {
    return FamilyProfile(
      id: id,
      name: name ?? this.name,
      role: role ?? this.role,
      blockedCategories: blockedCategories ?? this.blockedCategories,
      allowedApps: allowedApps ?? this.allowedApps,
      blockedApps: blockedApps ?? this.blockedApps,
      allowedSites: allowedSites ?? this.allowedSites,
      blockedSites: blockedSites ?? this.blockedSites,
      dailyAppLimitsMinutes:
          dailyAppLimitsMinutes ?? this.dailyAppLimitsMinutes,
      dailyTotalLimitMinutes:
          dailyTotalLimitMinutes ?? this.dailyTotalLimitMinutes,
      schoolWorkAllowedApps:
          schoolWorkAllowedApps ?? this.schoolWorkAllowedApps,
      schoolWorkAllowedSites:
          schoolWorkAllowedSites ?? this.schoolWorkAllowedSites,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'role': role.name,
        'blockedCategories':
            blockedCategories.map((ContentCategory c) => c.name).toList(),
        'allowedApps': allowedApps,
        'blockedApps': blockedApps,
        'allowedSites': allowedSites,
        'blockedSites': blockedSites,
        'dailyAppLimitsMinutes': dailyAppLimitsMinutes,
        'dailyTotalLimitMinutes': dailyTotalLimitMinutes,
        'schoolWorkAllowedApps': schoolWorkAllowedApps,
        'schoolWorkAllowedSites': schoolWorkAllowedSites,
      };

  static FamilyProfile? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final String id = '${raw['id'] ?? ''}';
    if (id.isEmpty) return null;
    List<String> strings(String key) => <String>[
          for (final Object? v in (raw[key] as List<dynamic>? ?? const []))
            if ('$v'.trim().isNotEmpty) '$v'.trim(),
        ];
    final Map<String, int> limits = <String, int>{};
    final Object? rawLimits = raw['dailyAppLimitsMinutes'];
    if (rawLimits is Map) {
      rawLimits.forEach((Object? k, Object? v) {
        final int minutes = (v as num?)?.toInt() ?? 0;
        if (minutes > 0) limits['$k'] = minutes;
      });
    }
    return FamilyProfile(
      id: id,
      name: '${raw['name'] ?? ''}',
      role: MemberRole.values.firstWhere(
        (MemberRole r) => r.name == '${raw['role'] ?? ''}',
        orElse: () => MemberRole.child,
      ),
      blockedCategories: <ContentCategory>{
        for (final Object? v
            in (raw['blockedCategories'] as List<dynamic>? ?? const []))
          ...ContentCategory.values.where((ContentCategory c) => c.name == '$v'),
      },
      allowedApps: strings('allowedApps'),
      blockedApps: strings('blockedApps'),
      allowedSites: strings('allowedSites'),
      blockedSites: strings('blockedSites'),
      dailyAppLimitsMinutes: limits,
      dailyTotalLimitMinutes:
          (raw['dailyTotalLimitMinutes'] as num?)?.toInt() ?? 0,
      schoolWorkAllowedApps: strings('schoolWorkAllowedApps'),
      schoolWorkAllowedSites: strings('schoolWorkAllowedSites'),
    );
  }
}

enum AccessDecision { allowed, blockedByCategory, blockedByList, blockedByTimeLimit, blockedBySchoolWork }

class FamilyPolicy {
  const FamilyPolicy._();

  static bool _suffixMatch(String host, List<String> suffixes) {
    final String h = host.toLowerCase();
    return suffixes.any((String s) {
      final String suffix = s.toLowerCase();
      return h == suffix || h.endsWith('.$suffix');
    });
  }

  static ContentCategory? categoryOf(String host) {
    for (final ContentCategory category in ContentCategory.values) {
      if (_suffixMatch(host, category.domainSuffixes)) return category;
    }
    return null;
  }

  static AccessDecision decideSite(
    FamilyProfile profile,
    String host, {
    bool schoolWorkMode = false,
  }) {
    if (schoolWorkMode) {
      return _suffixMatch(host, profile.schoolWorkAllowedSites)
          ? AccessDecision.allowed
          : AccessDecision.blockedBySchoolWork;
    }
    if (_suffixMatch(host, profile.allowedSites)) {
      return AccessDecision.allowed;
    }
    if (_suffixMatch(host, profile.blockedSites)) {
      return AccessDecision.blockedByList;
    }
    final ContentCategory? category = categoryOf(host);
    if (category != null && profile.blockedCategories.contains(category)) {
      return AccessDecision.blockedByCategory;
    }
    return AccessDecision.allowed;
  }

  static AccessDecision decideApp(
    FamilyProfile profile,
    String packageName, {
    bool schoolWorkMode = false,
    Map<String, int> usageMinutesToday = const <String, int>{},
  }) {
    if (schoolWorkMode) {
      return profile.schoolWorkAllowedApps.contains(packageName)
          ? AccessDecision.allowed
          : AccessDecision.blockedBySchoolWork;
    }
    if (profile.allowedApps.contains(packageName)) {
      return AccessDecision.allowed;
    }
    if (profile.blockedApps.contains(packageName)) {
      return AccessDecision.blockedByList;
    }
    final int? limit = profile.dailyAppLimitsMinutes[packageName];
    if (limit != null && (usageMinutesToday[packageName] ?? 0) >= limit) {
      return AccessDecision.blockedByTimeLimit;
    }
    if (profile.dailyTotalLimitMinutes > 0) {
      final int total =
          usageMinutesToday.values.fold(0, (int a, int b) => a + b);
      if (total >= profile.dailyTotalLimitMinutes) {
        return AccessDecision.blockedByTimeLimit;
      }
    }
    return AccessDecision.allowed;
  }

  static List<String> exhaustedApps(
    FamilyProfile profile,
    Map<String, int> usageMinutesToday,
  ) {
    return <String>[
      for (final MapEntry<String, int> entry
          in profile.dailyAppLimitsMinutes.entries)
        if ((usageMinutesToday[entry.key] ?? 0) >= entry.value) entry.key,
    ];
  }
}

class ChildDayRecord {
  const ChildDayRecord({
    required this.day,
    this.blockedAttempts = 0,
    this.blockedByCategory = const <String, int>{},
    this.usageMinutes = 0,
    this.topApps = const <String, int>{},
  });

  final String day;
  final int blockedAttempts;
  final Map<String, int> blockedByCategory;
  final int usageMinutes;

  final Map<String, int> topApps;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'day': day,
        'blockedAttempts': blockedAttempts,
        'blockedByCategory': blockedByCategory,
        'usageMinutes': usageMinutes,
        'topApps': topApps,
      };

  static ChildDayRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    Map<String, int> intMap(Object? v) {
      final Map<String, int> out = <String, int>{};
      if (v is Map) {
        v.forEach((Object? k, Object? value) =>
            out['$k'] = (value as num?)?.toInt() ?? 0);
      }
      return out;
    }

    return ChildDayRecord(
      day: '${raw['day'] ?? ''}',
      blockedAttempts: (raw['blockedAttempts'] as num?)?.toInt() ?? 0,
      blockedByCategory: intMap(raw['blockedByCategory']),
      usageMinutes: (raw['usageMinutes'] as num?)?.toInt() ?? 0,
      topApps: intMap(raw['topApps']),
    );
  }
}

class WeeklyChildReport {
  const WeeklyChildReport({
    required this.profileName,
    required this.totalBlocked,
    required this.blockedByCategory,
    required this.totalUsageMinutes,
    required this.averageDailyMinutes,
    required this.topApps,
    required this.days,
  });

  final String profileName;
  final int totalBlocked;
  final Map<String, int> blockedByCategory;
  final int totalUsageMinutes;
  final int averageDailyMinutes;

  final List<MapEntry<String, int>> topApps;
  final List<ChildDayRecord> days;

  String toPersianText() {
    final StringBuffer out = StringBuffer()
      ..writeln('گزارش هفتگی $profileName')
      ..writeln('تلاش‌های مسدودشده: $totalBlocked')
      ..writeln('مجموع استفاده: $totalUsageMinutes دقیقه '
          '(میانگین روزانه $averageDailyMinutes دقیقه)');
    if (blockedByCategory.isNotEmpty) {
      out.writeln('مسدودی بر اساس دسته:');
      blockedByCategory.forEach((String k, int v) {
        final ContentCategory? category = ContentCategory.values
            .where((ContentCategory c) => c.name == k)
            .firstOrNull;
        out.writeln('- ${category?.label ?? k}: $v');
      });
    }
    if (topApps.isNotEmpty) {
      out.writeln('پرمصرف‌ترین برنامه‌ها:');
      for (final MapEntry<String, int> app in topApps.take(5)) {
        out.writeln('- ${app.key}: ${app.value} دقیقه');
      }
    }
    return out.toString().trim();
  }
}

WeeklyChildReport buildWeeklyChildReport(
  FamilyProfile profile,
  List<ChildDayRecord> records, {
  required DateTime now,
}) {
  final DateTime cutoff = now.subtract(const Duration(days: 7));
  final List<ChildDayRecord> days = records.where((ChildDayRecord r) {
    final DateTime? day = DateTime.tryParse(r.day);
    return day != null && !day.isBefore(cutoff) && !day.isAfter(now);
  }).toList()
    ..sort((ChildDayRecord a, ChildDayRecord b) => a.day.compareTo(b.day));
  final Map<String, int> byCategory = <String, int>{};
  final Map<String, int> apps = <String, int>{};
  int blocked = 0;
  int usage = 0;
  for (final ChildDayRecord day in days) {
    blocked += day.blockedAttempts;
    usage += day.usageMinutes;
    day.blockedByCategory.forEach(
        (String k, int v) => byCategory[k] = (byCategory[k] ?? 0) + v);
    day.topApps
        .forEach((String k, int v) => apps[k] = (apps[k] ?? 0) + v);
  }
  final List<MapEntry<String, int>> topApps = apps.entries.toList()
    ..sort((MapEntry<String, int> a, MapEntry<String, int> b) =>
        b.value.compareTo(a.value));
  return WeeklyChildReport(
    profileName: profile.name,
    totalBlocked: blocked,
    blockedByCategory: byCategory,
    totalUsageMinutes: usage,
    averageDailyMinutes: days.isEmpty ? 0 : usage ~/ days.length,
    topApps: topApps,
    days: days,
  );
}
