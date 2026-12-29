library;

enum ConnectionMode { balanced, gaming, streaming, download }

extension ConnectionModeX on ConnectionMode {
  String get label => switch (this) {
        ConnectionMode.balanced => 'متعادل',
        ConnectionMode.gaming => 'بازی (پینگ کم)',
        ConnectionMode.streaming => 'تماشای ویدیو',
        ConnectionMode.download => 'دانلود و اشتراک فایل',
      };
}

enum ObfuscationLevel { off, httpsLike, strong }

extension ObfuscationLevelX on ObfuscationLevel {
  String get label => switch (this) {
        ObfuscationLevel.off => 'خاموش',
        ObfuscationLevel.httpsLike => 'شبیه HTTPS (پورت ۴۴۳ و اثر انگشت مرورگر)',
        ObfuscationLevel.strong => 'قوی (تکه‌تکه‌سازی و پدینگ TLS)',
      };
}

enum DnsTransport { system, doh, dot }

extension DnsTransportX on DnsTransport {
  String get label => switch (this) {
        DnsTransport.system => 'پیش‌فرض هسته',
        DnsTransport.doh => 'DoH (DNS روی HTTPS)',
        DnsTransport.dot => 'DoT (DNS روی TLS)',
      };
}

enum SplitAction { proxy, direct, block }

class SplitRule {
  const SplitRule({required this.kind, required this.value, required this.action});

  final String kind;
  final String value;
  final SplitAction action;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'kind': kind,
        'value': value,
        'action': action.name,
      };

  static SplitRule? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final String kind = '${raw['kind'] ?? ''}';
    final String value = '${raw['value'] ?? ''}'.trim();
    if (!const <String>{'app', 'site', 'ip'}.contains(kind) || value.isEmpty) {
      return null;
    }
    final SplitAction action = SplitAction.values.firstWhere(
      (SplitAction a) => a.name == '${raw['action'] ?? ''}',
      orElse: () => SplitAction.proxy,
    );
    return SplitRule(kind: kind, value: value, action: action);
  }

  @override
  bool operator ==(Object other) =>
      other is SplitRule &&
      other.kind == kind &&
      other.value == value &&
      other.action == action;

  @override
  int get hashCode => Object.hash(kind, value, action);
}

class FeatureSettings {
  const FeatureSettings({
    this.speedAwareSelection = true,
    this.dualConnection = false,
    this.mode = ConnectionMode.balanced,
    this.autoConnectUnknownWifi = false,
    this.knownWifiSsids = const <String>[],
    this.killSwitch = false,
    this.leakProtection = true,
    this.appLock = false,
    this.appLockTimeoutMinutes = 5,
    this.weeklySecurityReport = true,
    this.dnsTrackerBlocking = false,
    this.dnsMalwareBlocking = true,
    this.whitelistApps = const <String>[],
    this.blacklistApps = const <String>[],
    this.whitelistSites = const <String>[],
    this.blacklistSites = const <String>[],
    this.voiceCommands = false,
    this.seasonalTheme = true,
    this.accentName = '',
    this.fontScale = 1.0,
    this.cornerRadiusScale = 1.0,
    this.tutorialSeen = false,
    this.obfuscation = ObfuscationLevel.off,
    this.splitRules = const <SplitRule>[],
    this.ipv6Enabled = false,
    this.dnsTransport = DnsTransport.doh,
    this.dnsServer = '1.1.1.1',
    this.ispFilterGuard = true,
    this.evilTwinGuard = true,
    this.linkScan = true,
    this.bankPhishingGuard = true,
    this.activeProfileId = '',
    this.schoolWorkMode = false,
  });

  final bool speedAwareSelection;

  final bool dualConnection;
  final ConnectionMode mode;
  final bool autoConnectUnknownWifi;
  final List<String> knownWifiSsids;

  final bool killSwitch;

  final bool leakProtection;
  final bool appLock;
  final int appLockTimeoutMinutes;
  final bool weeklySecurityReport;
  final bool dnsTrackerBlocking;
  final bool dnsMalwareBlocking;

  final List<String> whitelistApps;
  final List<String> blacklistApps;
  final List<String> whitelistSites;
  final List<String> blacklistSites;
  final bool voiceCommands;
  final bool seasonalTheme;

  final String accentName;
  final double fontScale;
  final double cornerRadiusScale;
  final bool tutorialSeen;
  final ObfuscationLevel obfuscation;
  final List<SplitRule> splitRules;
  final bool ipv6Enabled;
  final DnsTransport dnsTransport;
  final String dnsServer;

  final bool ispFilterGuard;

  final bool evilTwinGuard;
  final bool linkScan;
  final bool bankPhishingGuard;

  final String activeProfileId;

  final bool schoolWorkMode;

  FeatureSettings copyWith({
    bool? speedAwareSelection,
    bool? dualConnection,
    ConnectionMode? mode,
    bool? autoConnectUnknownWifi,
    List<String>? knownWifiSsids,
    bool? killSwitch,
    bool? leakProtection,
    bool? appLock,
    int? appLockTimeoutMinutes,
    bool? weeklySecurityReport,
    bool? dnsTrackerBlocking,
    bool? dnsMalwareBlocking,
    List<String>? whitelistApps,
    List<String>? blacklistApps,
    List<String>? whitelistSites,
    List<String>? blacklistSites,
    bool? voiceCommands,
    bool? seasonalTheme,
    String? accentName,
    double? fontScale,
    double? cornerRadiusScale,
    bool? tutorialSeen,
    ObfuscationLevel? obfuscation,
    List<SplitRule>? splitRules,
    bool? ipv6Enabled,
    DnsTransport? dnsTransport,
    String? dnsServer,
    bool? ispFilterGuard,
    bool? evilTwinGuard,
    bool? linkScan,
    bool? bankPhishingGuard,
    String? activeProfileId,
    bool? schoolWorkMode,
  }) {
    return FeatureSettings(
      speedAwareSelection: speedAwareSelection ?? this.speedAwareSelection,
      dualConnection: dualConnection ?? this.dualConnection,
      mode: mode ?? this.mode,
      autoConnectUnknownWifi:
          autoConnectUnknownWifi ?? this.autoConnectUnknownWifi,
      knownWifiSsids: knownWifiSsids ?? this.knownWifiSsids,
      killSwitch: killSwitch ?? this.killSwitch,
      leakProtection: leakProtection ?? this.leakProtection,
      appLock: appLock ?? this.appLock,
      appLockTimeoutMinutes:
          appLockTimeoutMinutes ?? this.appLockTimeoutMinutes,
      weeklySecurityReport: weeklySecurityReport ?? this.weeklySecurityReport,
      dnsTrackerBlocking: dnsTrackerBlocking ?? this.dnsTrackerBlocking,
      dnsMalwareBlocking: dnsMalwareBlocking ?? this.dnsMalwareBlocking,
      whitelistApps: whitelistApps ?? this.whitelistApps,
      blacklistApps: blacklistApps ?? this.blacklistApps,
      whitelistSites: whitelistSites ?? this.whitelistSites,
      blacklistSites: blacklistSites ?? this.blacklistSites,
      voiceCommands: voiceCommands ?? this.voiceCommands,
      seasonalTheme: seasonalTheme ?? this.seasonalTheme,
      accentName: accentName ?? this.accentName,
      fontScale: fontScale ?? this.fontScale,
      cornerRadiusScale: cornerRadiusScale ?? this.cornerRadiusScale,
      tutorialSeen: tutorialSeen ?? this.tutorialSeen,
      obfuscation: obfuscation ?? this.obfuscation,
      splitRules: splitRules ?? this.splitRules,
      ipv6Enabled: ipv6Enabled ?? this.ipv6Enabled,
      dnsTransport: dnsTransport ?? this.dnsTransport,
      dnsServer: dnsServer ?? this.dnsServer,
      ispFilterGuard: ispFilterGuard ?? this.ispFilterGuard,
      evilTwinGuard: evilTwinGuard ?? this.evilTwinGuard,
      linkScan: linkScan ?? this.linkScan,
      bankPhishingGuard: bankPhishingGuard ?? this.bankPhishingGuard,
      activeProfileId: activeProfileId ?? this.activeProfileId,
      schoolWorkMode: schoolWorkMode ?? this.schoolWorkMode,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'speedAwareSelection': speedAwareSelection,
        'dualConnection': dualConnection,
        'mode': mode.name,
        'autoConnectUnknownWifi': autoConnectUnknownWifi,
        'knownWifiSsids': knownWifiSsids,
        'killSwitch': killSwitch,
        'leakProtection': leakProtection,
        'appLock': appLock,
        'appLockTimeoutMinutes': appLockTimeoutMinutes,
        'weeklySecurityReport': weeklySecurityReport,
        'dnsTrackerBlocking': dnsTrackerBlocking,
        'dnsMalwareBlocking': dnsMalwareBlocking,
        'whitelistApps': whitelistApps,
        'blacklistApps': blacklistApps,
        'whitelistSites': whitelistSites,
        'blacklistSites': blacklistSites,
        'voiceCommands': voiceCommands,
        'seasonalTheme': seasonalTheme,
        'accentName': accentName,
        'fontScale': fontScale,
        'cornerRadiusScale': cornerRadiusScale,
        'tutorialSeen': tutorialSeen,
        'obfuscation': obfuscation.name,
        'splitRules': splitRules.map((SplitRule r) => r.toJson()).toList(),
        'ipv6Enabled': ipv6Enabled,
        'dnsTransport': dnsTransport.name,
        'dnsServer': dnsServer,
        'ispFilterGuard': ispFilterGuard,
        'evilTwinGuard': evilTwinGuard,
        'linkScan': linkScan,
        'bankPhishingGuard': bankPhishingGuard,
        'activeProfileId': activeProfileId,
        'schoolWorkMode': schoolWorkMode,
      };

  factory FeatureSettings.fromJson(Map<String, dynamic> json) {
    bool b(String key, bool fallback) =>
        json[key] is bool ? json[key] as bool : fallback;
    List<String> strings(String key) => <String>[
          for (final Object? v in (json[key] as List<dynamic>? ?? const []))
            if ('$v'.trim().isNotEmpty) '$v'.trim(),
        ];
    T pick<T extends Enum>(List<T> values, String key, T fallback) =>
        values.firstWhere((T v) => v.name == '${json[key] ?? ''}',
            orElse: () => fallback);
    const FeatureSettings d = FeatureSettings();
    return FeatureSettings(
      speedAwareSelection: b('speedAwareSelection', d.speedAwareSelection),
      dualConnection: b('dualConnection', d.dualConnection),
      mode: pick(ConnectionMode.values, 'mode', d.mode),
      autoConnectUnknownWifi:
          b('autoConnectUnknownWifi', d.autoConnectUnknownWifi),
      knownWifiSsids: strings('knownWifiSsids'),
      killSwitch: b('killSwitch', d.killSwitch),
      leakProtection: b('leakProtection', d.leakProtection),
      appLock: b('appLock', d.appLock),
      appLockTimeoutMinutes:
          (json['appLockTimeoutMinutes'] as num?)?.toInt().clamp(0, 120) ??
              d.appLockTimeoutMinutes,
      weeklySecurityReport: b('weeklySecurityReport', d.weeklySecurityReport),
      dnsTrackerBlocking: b('dnsTrackerBlocking', d.dnsTrackerBlocking),
      dnsMalwareBlocking: b('dnsMalwareBlocking', d.dnsMalwareBlocking),
      whitelistApps: strings('whitelistApps'),
      blacklistApps: strings('blacklistApps'),
      whitelistSites: strings('whitelistSites'),
      blacklistSites: strings('blacklistSites'),
      voiceCommands: b('voiceCommands', d.voiceCommands),
      seasonalTheme: b('seasonalTheme', d.seasonalTheme),
      accentName: '${json['accentName'] ?? ''}',
      fontScale:
          ((json['fontScale'] as num?)?.toDouble() ?? 1.0).clamp(0.85, 1.4),
      cornerRadiusScale:
          ((json['cornerRadiusScale'] as num?)?.toDouble() ?? 1.0)
              .clamp(0.5, 1.8),
      tutorialSeen: b('tutorialSeen', d.tutorialSeen),
      obfuscation: pick(ObfuscationLevel.values, 'obfuscation', d.obfuscation),
      splitRules: <SplitRule>[
        for (final Object? v in (json['splitRules'] as List<dynamic>? ?? const []))
          if (SplitRule.fromJson(v) case final SplitRule rule) rule,
      ],
      ipv6Enabled: b('ipv6Enabled', d.ipv6Enabled),
      dnsTransport: pick(DnsTransport.values, 'dnsTransport', d.dnsTransport),
      dnsServer: '${json['dnsServer'] ?? d.dnsServer}',
      ispFilterGuard: b('ispFilterGuard', d.ispFilterGuard),
      evilTwinGuard: b('evilTwinGuard', d.evilTwinGuard),
      linkScan: b('linkScan', d.linkScan),
      bankPhishingGuard: b('bankPhishingGuard', d.bankPhishingGuard),
      activeProfileId: '${json['activeProfileId'] ?? ''}',
      schoolWorkMode: b('schoolWorkMode', d.schoolWorkMode),
    );
  }
}
