import 'dart:io';
import '../core/malicious_link_guard.dart';

import '../core/app_config.dart';
import '../core/persian.dart';
import '../platform/native.dart';
import '../models/models.dart';
import 'anti_shutdown.dart';

class UmbrellaCore {
  const UmbrellaCore._();

  static String get cliBinary =>
      Platform.isWindows ? 'UmbrellaCli.exe' : 'UmbrellaCli';

  static String get engineBinary =>
      Platform.isWindows ? 'UmbrellaCoreEngine.exe' : 'UmbrellaCoreEngine';

  static String get adminBinary =>
      Platform.isWindows ? 'UmbrellaAdmin.exe' : 'UmbrellaAdmin';

  static const String id = 'hiddify';

  static String get cronetDll => Platform.isWindows
      ? 'libcronet.dll'
      : Platform.isMacOS
      ? 'libcronet.dylib'
      : 'libcronet.so';

  static String get coreDll => Platform.isWindows
      ? 'UmbrellaCore.dll'
      : Platform.isMacOS
      ? 'libUmbrellaCore.dylib'
      : 'libUmbrellaCore.so';

  static const int port = AppConfig.httpPortUmbrella;

  static List<String> args({
    required String links,
    required String runDir,
    int? port,
    bool tun = false,
    bool systemProxy = false,
    String logLevel = CoreLogLevel.defaultLevel,
    String settingsPath = '',
    String remoteDns = defaultRemoteDns,
    String directDns = defaultDns,
    bool disableColor = true,
  }) {
    return <String>[
      'run',
      '-c',
      links,
      '-D',
      runDir,
      if (settingsPath.isNotEmpty) ...<String>['-d', settingsPath],
      if (settingsPath.isEmpty) ...<String>['--in-proxy-port', '${port ?? UmbrellaCore.port}'],
      if (settingsPath.isEmpty && tun) '--tun',
      if (settingsPath.isEmpty && systemProxy && !tun) '--system-proxy',
      if (settingsPath.isEmpty) ...<String>['--dns-remote', remoteDns],
      if (settingsPath.isEmpty) ...<String>['--dns-direct', directDns],
      '--log-level',
      logLevel,
      if (disableColor) '--disable-color',
    ];
  }

  static const List<int> reservedPorts = <int>[
    AppConfig.coreGrpcPort,
    AppConfig.coreClashPort,
  ];

  static const List<int> appPorts = <int>[
    AppConfig.httpPortUmbrella,
    12335,
    12336,
    12337,
    12338,
  ];

  static const List<int> allPorts = <int>[...reservedPorts, ...appPorts];

  static Future<bool> inUse(int port) async {
    ServerSocket? socket;
    try {
      socket = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        port,
        shared: false,
      );
      return false;
    } on SocketException {
      return true;
    } finally {
      await socket?.close();
    }
  }

  static Map<String, String> ownerEnvironment([
    Map<String, String> extra = const <String, String>{},
  ]) =>
      <String, String>{
        ...extra,
        'UMBRELLA_OWNER_PID': '$pid',
      };

  static String describeWindowsExitCode(int code) {
    final int unsigned = code & 0xFFFFFFFF;
    if (unsigned == 0x40010004) {
      final String codeFa = Fa.num(unsigned);
      return 'هسته به دلیل خاموشی یا راه اندازی مجدد ویندوز بسته شد (کد $codeFa).';
    }
    if (unsigned < 0x80000000) {
      return '';
    }
    final String codeFa = Fa.num(unsigned);
    return switch (unsigned) {
      0xC000013A => 'هسته با سیگنال توقف بسته شد (کد $codeFa).',
      0xC0000135 =>
        'کتابخانه مورد نیاز هسته پیدا نشد (کد $codeFa)؛ برنامه را با فایل نصب رسمی دوباره نصب کنید.',
      0xC0000142 =>
        'راه اندازی کتابخانه هسته ناموفق بود (کد $codeFa)؛ پوشه نصب را در استثنای آنتی ویروس بگذارید.',
      0xC0000005 =>
        'خطای غیرمنتظره دسترسی حافظه در هسته (کد $codeFa)؛ جزئیات در بخش رویدادهای ویندوز ثبت شده است.',
      0xC0000409 =>
        'سرریز بافر محافظت شده در هسته (کد $codeFa)؛ دوباره متصل شوید.',
      0xC00000FD => 'سرریز پشته در هسته (کد $codeFa)؛ دوباره متصل شوید.',
      0xC0000374 => 'آسیب حافظه داخلی در هسته (کد $codeFa)؛ دوباره متصل شوید.',
      0xC0000017 => 'حافظه آزاد سیستم برای اجرای هسته کافی نبود (کد $codeFa).',
      0xC000001D => 'دستورالعمل پردازنده ناسازگار در هسته (کد $codeFa).',
      0xC000009A => 'منابع سیستمی کافی برای اجرای هسته در دسترس نبود (کد $codeFa).',
      0xC0000094 => 'خطای محاسباتی غیرمنتظره در هسته (کد $codeFa)؛ دوباره متصل شوید.',
      0xE06D7363 =>
        'خطای پردازش داخلی در کتابخانه هسته (کد $codeFa)؛ دوباره تلاش کنید.',
      _ => 'هسته به صورت غیرمنتظره متوقف شد (کد ویندوز $codeFa).',
    };
  }

  static const String _geoRuleSetBase =
      'https://raw.githubusercontent.com/$id/$id-geo/rule-set';

  static const String _localFilterRuleSetBase = 'https://local.umbrella';

  static const List<String> securityBlockRuleSetUrls = <String>[
    '$_geoRuleSetBase/block/geoip-phishing.srs',
    '$_geoRuleSetBase/block/geoip-malware.srs',
    '$_geoRuleSetBase/block/geosite-malware.srs',
    '$_geoRuleSetBase/block/geosite-phishing.srs',
    '$_geoRuleSetBase/block/geosite-cryptominers.srs',
  ];

  static const List<String> adBlockRuleSetUrls = <String>[
    '$_geoRuleSetBase/block/geosite-category-ads-all.srs',
  ];

  static List<String> regionalRuleSetUrls(String regionCode) => <String>[
        '$_geoRuleSetBase/country/geoip-$regionCode.srs',
        '$_geoRuleSetBase/country/geosite-$regionCode.srs',
      ];

  static List<Map<String, dynamic>> contentControlRules(
    FilterSettings? filter, {
    int startOrder = 0,
    bool includeRemoteRuleSets = true,
  }) {
    if (filter == null || !filter.enabled) {
      return const <Map<String, dynamic>>[];
    }
    final List<Map<String, dynamic>> rules = <Map<String, dynamic>>[];
    int order = startOrder;

    for (final String category in filter.activeBotCategories) {
      final _CategoryFilterSpec? spec = _categoryFilterSpecs[category];
      if (spec == null) continue;
      if (spec.suffixes.isNotEmpty) {
        rules.add(<String, dynamic>{
          'list_order': order++,
          'enabled': true,
          'name': 'umbrella-filter-$category',
          'outbound': 'block',
          'domain_suffix': spec.suffixes,
        });
      }
      if (spec.keywords.isNotEmpty) {
        rules.add(<String, dynamic>{
          'list_order': order++,
          'enabled': true,
          'name': 'umbrella-filter-$category',
          'outbound': 'block',
          'domain_keyword': spec.keywords,
        });
      }
      if (spec.regexes.isNotEmpty) {
        rules.add(<String, dynamic>{
          'list_order': order++,
          'enabled': true,
          'name': 'umbrella-filter-$category',
          'outbound': 'block',
          'domain_regex': spec.regexes,
        });
      }
      if (includeRemoteRuleSets && spec.ruleSets.isNotEmpty) {
        rules.add(<String, dynamic>{
          'list_order': order++,
          'enabled': true,
          'name': 'umbrella-filter-$category',
          'outbound': 'block',
          'rule_set': spec.ruleSets,
        });
      }
    }

    final List<String> custom = filter.normalizedCustomDomains;
    if (custom.isNotEmpty) {
      rules.add(<String, dynamic>{
        'list_order': order++,
        'enabled': true,
        'name': 'umbrella-filter-custom',
        'outbound': 'block',
        'domain_suffix': custom,
      });
    }
    return rules;
  }

  static final Map<String, RegExp> _regexCache = <String, RegExp>{};

  static bool _matchesRegexList(List<String> patterns, String probe) {
    for (final String pattern in patterns) {
      final RegExp re = _regexCache.putIfAbsent(
        pattern,
        () => RegExp(pattern, caseSensitive: false),
      );
      if (re.hasMatch(probe)) {
        return true;
      }
    }
    return false;
  }

  static List<String> regexesForCategory(String category) =>
      _categoryFilterSpecs[category]?.regexes ?? const <String>[];

  static bool matchesContentFilter(FilterSettings? filter, String rawHost) =>
      matchesContentFilterCategory(filter, rawHost) != null;

  static String? matchesContentFilterCategory(
    FilterSettings? filter,
    String rawHost,
  ) {
    if (filter == null || !filter.hasActiveRules) {
      return null;
    }
    final String? host = FilterSettings.normalizeDomainSuffix(rawHost);
    final String probe = (host ?? rawHost.trim().toLowerCase())
        .replaceFirst(RegExp(r'\.+$'), '');
    if (probe.isEmpty) {
      return null;
    }
    bool matchesSuffix(String suffix) =>
        probe == suffix || probe.endsWith('.$suffix');

    if (!filter.globalEnabled) {
      for (final String rawTarget in filter.bypassDomains) {
        final String? target = FilterSettings.normalizeBypassTarget(rawTarget);
        if (target != null &&
            !FilterSettings.isIpOrCidr(target) &&
            matchesSuffix(target)) {
          return null;
        }
      }
      if (filter.bypassIran && probe.endsWith('.ir')) {
        return null;
      }
    }

    for (final String custom in filter.normalizedCustomDomains) {
      if (matchesSuffix(custom)) {
        return 'custom';
      }
    }
    if (MaliciousLinkGuard.isTrustedInfraHost(probe)) {
      return null;
    }
    for (final String category in filter.activeBotCategories) {
      final _CategoryFilterSpec? spec = _categoryFilterSpecs[category];
      if (spec == null) continue;
      if (spec.suffixes.any(matchesSuffix)) {
        return category;
      }
      if (spec.keywords.any(probe.contains)) {
        return category;
      }
      if (_matchesRegexList(spec.regexes, probe)) {
        return category;
      }
    }
    return null;
  }

  static bool isPrimaryBlockSiteHost(String rawHost) {
    final String? host = FilterSettings.normalizeDomainSuffix(rawHost);
    final String probe = (host ?? rawHost.trim().toLowerCase())
        .replaceFirst(RegExp(r'\.+$'), '');
    if (probe.isEmpty) return false;
    bool matchesSuffix(String suffix) =>
        probe == suffix || probe.endsWith('.$suffix');
    for (final String category in const <String>['adult', 'gambling']) {
      final _CategoryFilterSpec? spec = _categoryFilterSpecs[category];
      if (spec == null) continue;
      if (spec.suffixes.any(matchesSuffix) ||
          spec.keywords.any(probe.contains) ||
          _matchesRegexList(spec.regexes, probe)) {
        return true;
      }
    }
    return false;
  }

  static bool matchesAdFilterHost(String rawHost) {
    final String? host = FilterSettings.normalizeDomainSuffix(rawHost);
    final String probe = (host ?? rawHost.trim().toLowerCase())
        .replaceFirst(RegExp(r'\.+$'), '');
    if (probe.isEmpty) return false;
    final _CategoryFilterSpec? adSpec = _categoryFilterSpecs['ads'];
    if (adSpec == null) return false;
    bool matchesSuffix(String suffix) =>
        probe == suffix || probe.endsWith('.$suffix');
    return adSpec.suffixes.any(matchesSuffix) ||
        adSpec.keywords.any(probe.contains) ||
        _matchesRegexList(adSpec.regexes, probe);
  }

  static const Map<String, _CategoryFilterSpec> _categoryFilterSpecs =
      <String, _CategoryFilterSpec>{
    'adult': _CategoryFilterSpec(
      ruleSets: <String>[
        '$_localFilterRuleSetBase/filter-adult.srs',
      ],
      suffixes: <String>[
        'xxx',
        'porn',
        'sex',
        'adult',
        'shahvani.com',
        'shahvani.online',
        'shahvani.ir',
        'shahvani.net',
        'shahvani.org',
        'shahvani.info',
        'shahvani.xyz',
        'shahvani.site',
        'shahvani.me',
        'shehwani.com',
        'takporn.com',
        'takporn.net',
        'takporn.org',
        'takporn.xyz',
        'takporn.site',
        'takporn.online',
        'looti.net',
        'looti.org',
        'looti.com',
        'looti.ir',
        'looti.xyz',
        'looti.site',
        'looti.online',
        'loti.ir',
        'loti.net',
        'loti.org',
        'loti.com',
        'loti.xyz',
        'shahvatnak.com',
        'shahvatnak.net',
        'shahvatnak.org',
        'shahvatnak.ir',
        'koskade.com',
        'koskade.net',
        'koskade.ir',
        'iransex.com',
        'iransex.net',
        'sexirani.com',
        'sexirani.net',
        'persianporn.com',
        'persianporn.net',
        'porniran.com',
        'porniran.net',
        'farsisex.com',
        'sexfarsi.com',
        'iranxxx.com',
        'xnxxiran.com',
        'avazin.com',
        'dastansexy.com',
        'dokhtarhashari.com',
        'filmsexy.com',
        'akssexy.com',
        'pornhub.com',
        'pornhub.org',
        'pornhubpremium.com',
        'phncdn.com',
        'xvideos.com',
        'xvideos2.com',
        'xvideos3.com',
        'xv-cdn.com',
        'xnxx.com',
        'xnxx2.com',
        'xnxx3.com',
        'xnxx-cdn.com',
        'xhamster.com',
        'xhamster.desi',
        'xhamster1.desi',
        'xhamster42.desi',
        'xhamsterlive.com',
        'xhcdn.com',
        'redtube.com',
        'rdtcdn.com',
        'youporn.com',
        'ypncdn.com',
        'spankbang.com',
        'sb-cd.com',
        'onlyfans.com',
        'fansly.com',
        'chaturbate.com',
        'chaturbate.eu',
        'highwebmedia.com',
        'mmcdn.com',
        'stripchat.com',
        'stripchat.global',
        'bongacams.com',
        'bongacams.org',
        'bngpt.com',
        'livejasmin.com',
        'myfreecams.com',
        'cam4.com',
        'camsoda.com',
        'cams.com',
        'jerkmate.com',
        'flirt4free.com',
        'imlive.com',
        'brazzers.com',
        'realitykings.com',
        'bangbros.com',
        'naughtyamerica.com',
        'mofos.com',
        'vixen.com',
        'tushy.com',
        'blacked.com',
        'eporner.com',
        'hqporner.com',
        'beeg.com',
        'tnaflix.com',
        'drtuber.com',
        'sunporno.com',
        'txxx.com',
        'upornia.com',
        'fuq.com',
        'tube8.com',
        'xtube.com',
        'motherless.com',
        'redgifs.com',
        'rule34.xxx',
        'rule34.paheal.net',
        'rule34video.com',
        'nhentai.net',
        'hanime.tv',
        'hanime1.me',
        'e-hentai.org',
        'gelbooru.com',
        'danbooru.donmai.us',
        'javhd.com',
        'jav.guru',
        'supjav.com',
        '18jav.tv',
        'missav.com',
        'missav.ws',
        'missav.ai',
        'jable.tv',
        'porn.com',
        'sex.com',
        'erome.com',
        'fapello.com',
        'fapello.su',
        'coomer.su',
        'coomer.party',
        'kemono.su',
        'kemono.party',
        'simpcity.su',
        'thothub.to',
        'bunkr.cr',
        'bunkr.si',
        'bunkr.sk',
        'youjizz.com',
        'daftsex.com',
        'vporn.com',
        'sxyprn.com',
        'ixxx.com',
        'tubegalore.com',
        'thumbzilla.com',
        'nuvid.com',
        'keezmovies.com',
        'extremetube.com',
        'gotporn.com',
        'empflix.com',
        'shameless.com',
        'porn300.com',
        'pornone.com',
        'porntrex.com',
        'yespornplease.sexy',
        'anyporn.com',
        'zbporn.com',
        'ok.xxx',
        'sexu.com',
        'clips4sale.com',
        'manyvids.com',
        'literotica.com',
      ],
      keywords: <String>[
        'shahvani',
        'shehwani',
        'shahvatnak',
        'takporn',
        'looti',
        'koskade',
        'iransex',
        'sexirani',
        'persianporn',
        'porniran',
        'farsisex',
        'sexfarsi',
        'iranxxx',
        'xnxxiran',
        'dokhtarhashari',
        'dastansexy',
        'onlyfans',
        'fansly',
        'stripchat',
        'livejasmin',
        'myfreecams',
        'camsoda',
        'pornhub',
        'xvideos',
        'xnxx',
        'xhamster',
        'redtube',
        'youporn',
        'spankbang',
        'chaturbate',
        'bongacams',
        'brazzers',
        'eporner',
        'hqporner',
        'nhentai',
        'rule34',
        'motherless',
        'missav',
        'youjizz',
        'daftsex',
        'sxyprn',
        'porntrex',
        'fapello',
        'simpcity',
        'thothub',
        'sexvid',
        'sexcam',
        'sextube',
        'hentai',
      ],
      regexes: <String>[
        r'(?:^|[.-])(?:shahvani|shehwani|shahvatnak|tak-?porn|looti|koskade|iransex|sexirani|persianporn|porniran|farsisex|sexfarsi|iranxxx|xnxxiran|dokhtarhashari|dastansexy|pornhub|xvideos|xnxx|xhamster|redtube|youporn|spankbang|chaturbate|bongacams|stripchat|brazzers|onlyfans|fansly|eporner|hqporner|nhentai|rule34|motherless|livejasmin|myfreecams|camsoda|youjizz|daftsex|sxyprn|porntrex|missav|javhd|fapello|erome|simpcity|thothub)[0-9a-z-]*\.[a-z]{2,}$',
        r'^(?:[a-z0-9-]+\.)*loti[0-9]*\.[a-z]{2,}$',
      ],
    ),
    'gambling': _CategoryFilterSpec(
      ruleSets: <String>[
        '$_localFilterRuleSetBase/filter-gambling.srs',
      ],
      suffixes: <String>[
        'bet',
        'casino',
        'poker',
        'bingo',
        'lotto',
        'betforward.com',
        'betfoorward.com',
        'betfoward.com',
        'betforwardbet.com',
        'bet90forward.com',
        'betforward.mobi',
        'betforwardkade.com',
        'forwardbet.com',
        'takbet.com',
        'takbetaddress.com',
        'takbetkade.com',
        'takbet90.com',
        'taktikbet.com',
        'tikbet.com',
        'hazarat.com',
        'hazaratbetwin.com',
        'hazarat90.com',
        'cannonbet.com',
        'jetbet.com',
        'jetbet90.com',
        'jetbet90.info',
        'hotbet.com',
        'abt90.com',
        'tinobet.com',
        'yasbet.com',
        'pinbahis.com',
        'shartbandi.com',
        'persianbet.com',
        'sezarbet.com',
        'betkade.com',
        'ramonabet.com',
        'pars90.com',
        'pishbini.com',
        'enfejar.com',
        'betfa.com',
        'betfa90.com',
        'betball90.com',
        'betboro.com',
        'wolfbet.com',
        'shetabbet.com',
        'iranbet.com',
        'bwin90.com',
        'as90.com',
        '60bet.com',
        'vanabet.com',
        'betmajic.com',
        'betchampions.com',
        'mondobet.com',
        'betcart.com',
        'betman90.com',
        'shabakebet.com',
        'parvazbet.com',
        'mahanbet.com',
        'fara90.com',
        'golbet90.com',
        'acebet.com',
        'royalbet90.com',
        'goldbet90.com',
        'doxbet.com',
        'taktazbet.com',
        'magicbet.com',
        'lionbet.com',
        'sky90.com',
        'bet365.com',
        '1xbet.com',
        '1xbet.mobi',
        '1xstavka.ru',
        '1xbit.com',
        '1xslot.com',
        '1win.com',
        '1win.pro',
        '1win.xyz',
        'melbet.com',
        'melbet.org',
        'mostbet.com',
        'mostbet.org',
        'linebet.com',
        'linebet.org',
        'megapari.com',
        '22bet.com',
        '22bet.ng',
        '20bet.com',
        'betwinner.com',
        'spinbetter.com',
        'pokerdom.com',
        'vbet.com',
        'betway.com',
        'betway.africa',
        'betfair.com',
        'pokerstars.com',
        'ggpoker.com',
        'partypoker.com',
        '888casino.com',
        '888poker.com',
        '888sport.com',
        'bwin.com',
        'unibet.com',
        'stake.com',
        'stake.bet',
        'stake.us',
        'stake.ac',
        'roobet.com',
        'roobet.fun',
        'rollbit.com',
        'rollbit.io',
        'duelbits.com',
        'gamdom.com',
        'bc.game',
        'bcgame.top',
        'bcgame.im',
        'parimatch.com',
        'williamhill.com',
        'ladbrokes.com',
        'coral.co.uk',
        'paddypower.com',
        'betvictor.com',
        'betano.com',
        'betsson.com',
        'leovegas.com',
        'pinnacle.com',
        'draftkings.com',
        'fanduel.com',
        'betmgm.com',
        'bovada.lv',
        'betonline.ag',
        'mybookie.ag',
        'dafabet.com',
        '188bet.com',
        'sbobet.com',
        'winamax.fr',
        'polymarket.com',
        'betnacional.com',
        'sportingbet.com',
        'marathonbet.com',
        'fonbet.com',
        'olimpbet.com',
      ],
      keywords: <String>[
        'takbet',
        'taktikbet',
        'tikbet',
        'betforward',
        'betfoorward',
        'betfoward',
        'bet90forward',
        'forwardbet',
        'cannonbet',
        'hazarat',
        'jetbet',
        'tinobet',
        'yasbet',
        'pinbahis',
        'shartbandi',
        'persianbet',
        'sezarbet',
        'betkade',
        'ramonabet',
        'betfa90',
        'betball90',
        'betboro',
        'wolfbet',
        'shetabbet',
        'iranbet',
        'bwin90',
        'vanabet',
        'betmajic',
        'betchampions',
        'betcart',
        'shabakebet',
        'parvazbet',
        'mahanbet',
        'taktazbet',
        '1xbet',
        '1xstavka',
        '1xslot',
        '1xbit',
        'melbet',
        'mostbet',
        'linebet',
        'megapari',
        'betwinner',
        'bet365',
        'pokerstars',
        'ggpoker',
        'partypoker',
        '888casino',
        '888poker',
        '888sport',
        'roobet',
        'rollbit',
        'duelbits',
        'gamdom',
        'bcgame',
        'spinbetter',
        'pokerdom',
        'polymarket',
        'draftkings',
        'fanduel',
        'betmgm',
        'williamhill',
        'ladbrokes',
        'paddypower',
        'betsson',
        'leovegas',
        'parimatch',
        'winamax',
        'dafabet',
        'sbobet',
        'betano',
        'betvictor',
        'unibet',
        'pinnacle',
        'casino',
        'betting',
      ],
      regexes: <String>[
        r'(?:^|[.-])(?:tak-?bet|taktik-?bet|tik-?bet|bet-?(?:[0-9]{1,4}-?)?f[o]{1,2}r?w[ae]rd|forward-?bet|hazarat|shartbandi|shart-?90|cannon-?bet|jet-?bet|hot-?bet|abt-?90|pars-?90|fara-?90|as-?90|bet-?ball|bet-?boro|wolf-?bet|shetab-?bet|iran-?bet|persian-?bet|sezar-?bet|ramona-?bet|bet-?kade|tinobet|yasbet|pinbahis|bwin-?90|vanabet|betmajic|betchampions|betcart|shabake-?bet|parvaz-?bet|mahan-?bet|taktaz-?bet|1x-?bet|1x-?slot|1x-?bit|mel-?bet|most-?bet|line-?bet|megapari|betwinner|bet365|1win|bc-?game|roobet|rollbit|duelbits|gamdom|spinbetter|pokerdom|polymarket|pokerstars|ggpoker)[0-9a-z-]*\.[a-z]{2,}$',
        r'(?:^|[.-])(?:pishbini(?:-?(?:bet|90|24|shart|win|kade)|[0-9]{1,4})?|enfejar(?:-?(?:bet|90|24|win|game|club)|[0-9]{1,4})?|bet-?fa(?:90|24|bet|ir)?)\.[a-z]{2,}$',
        r'^(?:[a-z0-9-]+\.)*bc\.game$',
      ],
    ),
    'ads': _CategoryFilterSpec(
      ruleSets: <String>[
        '$_localFilterRuleSetBase/filter-ads.srs',
        '$_localFilterRuleSetBase/filter-youtube-ads.srs',
      ],
      suffixes: <String>[
        'ads.youtube.com',
        'ad.youtube.com',
        's2.youtube.com',
        'adtrafficquality.google',
        'ep1.adtrafficquality.google',
        'ep2.adtrafficquality.google',
        'fundingchoicesmessages.google.com',
        'imasdk.googleapis.com',
        'doubleclick.net',
        'googlesyndication.com',
        'pagead2.googlesyndication.com',
        'tpc.googlesyndication.com',
        'googleadservices.com',
        'google-analytics.com',
        'googletagmanager.com',
        'googletagservices.com',
        'adservice.google.com',
        'adservice.google.de',
        'adservice.google.fr',
        'adservice.google.nl',
        'adservice.google.co.uk',
        'adservice.google.ca',
        'adservice.google.com.tr',
        'adservice.google.ae',
        'adservice.google.ir',
        'adservice.google.ru',
        'app-measurement.com',
        'app-analytics-services.com',
        'app-analytics-services-att.com',
        '2mdn.net',
        'adnxs.com',
        'adsrvr.org',
        'taboola.com',
        'outbrain.com',
        'criteo.com',
        'criteo.net',
        'pubmatic.com',
        'rubiconproject.com',
        'openx.net',
        'casalemedia.com',
        'indexww.com',
        'smartadserver.com',
        'advertising.com',
        'adform.net',
        'moatads.com',
        'doubleverify.com',
        'adsafeprotected.com',
        'integralads.com',
        'innovid.com',
        'fwmrm.net',
        'teads.tv',
        'scorecardresearch.com',
        'quantserve.com',
        'popads.net',
        'popcash.net',
        'propellerads.com',
        'adsterra.com',
        'exoclick.com',
        'exosrv.com',
        'juicyads.com',
        'trafficjunky.net',
        'trafficstars.com',
        'hilltopads.net',
        'clickadu.com',
        'mgid.com',
        'revcontent.com',
        'amazon-adsystem.com',
        'ads-twitter.com',
        'ads-api.twitter.com',
        'ads.x.com',
        'analytics.x.com',
        'ads.yahoo.com',
        'ads.linkedin.com',
        'ads.tiktok.com',
        'analytics.tiktok.com',
        'ads.reddit.com',
        'events.redditmedia.com',
        'ads.pinterest.com',
        'trk.pinterest.com',
        'ads.snapchat.com',
        'tr.snapchat.com',
        'bat.bing.com',
        'ads.microsoft.com',
        'pangleglobal.com',
        'pglstatp-toutiao.com',
        'smaato.net',
        'pubnative.net',
        'bidswitch.net',
        'sharethrough.com',
        'triplelift.com',
        'sovrn.com',
        'springserve.com',
        'flashtalking.com',
        'serving-sys.com',
        'an.facebook.com',
        'pixel.facebook.com',
        'adcolony.com',
        'unityads.unity3d.com',
        'applovin.com',
        'vungle.com',
        'ironsrc.com',
        'chartboost.com',
        'inmobi.com',
        'startappservice.com',
        'appsflyer.com',
        'adjust.com',
        'hotjar.com',
        'mouseflow.com',
        'clarity.ms',
        'mc.yandex.ru',
        'an.yandex.ru',
        'yektanet.com',
        'yektanet.ir',
        'tapsell.ir',
        'sabavision.com',
        'sabavision.ir',
        'mediaad.org',
        'mediaad.ir',
        'kaprila.com',
        'kaprila.ir',
        'adivery.com',
        'adivery.ir',
        'najva.com',
        'najva.ir',
        'deemanetwork.com',
        'deemanetwork.ir',
        'deema.ir',
        'raykaad.com',
        'raykaad.ir',
        'adnegah.com',
        'adnegah.net',
        'asanad.com',
        'sanjagh.com',
        'sanjagh.ir',
        'magnetad.com',
        'magnetad.ir',
        'chaapaar.ir',
        'poshtiban.com',
        'adro.ir',
        'adro.co',
        'anetwork.ir',
        'adtrace.io',
        'metrix.ir',
        'chabok.io',
        'adgozar.com',
        'clickyab.com',
        'clickyab.ir',
        'irpopup.ir',
        'popmaster.ir',
        'popupaval.com',
        'popups.ir',
        'hadeseh.simra.cloud',
        'hadeseh.telewebion.com',
        'adengine.telewebion.ir',
        'dsp.aparat.com',
        'arvanvads.ir',
        'adexo.ir',
        'adexofiles.ir',
        'ads.karzar.net',
        'adsc.beytoote.com',
        'adverge.ir',
        'affilio.ir',
        'aflo.ir',
        'analyt.ir',
        'analytics.bertina.ir',
        'analytics.football360.ir',
        'analytics.qalam.group',
        'analytics.zoomit.ir',
        'analyticsdaily.ir',
        'binoads.ir',
        'bl9.ir',
        'chavosh.org',
        'intrack.ir',
        'kntr.ir',
        'log.ahlolbait.com',
        'matomo.parto.media',
        'new-sentry.digikala.com',
        'on-click.ir',
        'onclick.ir',
        'ovrjkuavda.com',
        'jtoaxlbas.com',
        'pelikan-network.ir',
        'popupdl.ir',
        'pushe.co',
        'mediaad.co',
        'tapsell.com',
        'sabavision.net',
        'adnegah.ir',
        'pagead.l.doubleclick.net',
        'youtube.cleverads.vn',
        'browser-intake-datadoghq.com',
        'sentry-cdn.com',
        'segment.io',
        'mixpanel.com',
        'amplitude.com',
      ],
      keywords: <String>[
        'doubleclick',
        'googlesyndication',
        'googleadservices',
        'adtrafficquality',
        'app-measurement',
        'app-analytics-services',
        'doubleverify',
        'adsafeprotected',
        'popads',
        'propellerads',
        'adsterra',
        'exoclick',
        'yektanet',
        'tapsell',
        'sabavision',
        'adivery',
        'raykaad',
        'adnegah',
        'clickyab',
      ],
      regexes: <String>[
        r'^(?:[a-z0-9-]+\.)*adservice\.google\.[a-z.]{2,}$',
        r'^(?:[a-z0-9-]+\.)*adtrafficquality\.google$',
        r'^(?:[a-z0-9-]+\.)*(?:doubleclick\.net|googlesyndication\.com|googleadservices\.com)$',
        r'^(?:[a-z0-9-]+\.)*(?:yektanet|tapsell|sabavision|adivery|raykaad|adnegah)\.(?:com|ir|net|org)$',
        r'(?:^|\.)adserver[0-9]*\.[a-z0-9-]+(?:\.[a-z]{2,})?$',
      ],
    ),
  };

  static Future<List<int>> heldReservedPorts() async {
    final List<bool> states = await Future.wait<bool>(
      reservedPorts.map(inUse),
    );
    return <int>[
      for (int i = 0; i < reservedPorts.length; i++)
        if (states[i]) reservedPorts[i],
    ];
  }

  static Future<List<PortHolder>> holders(
    List<int> ports, {
    required NativeBridge native,
  }) async {
    final List<PortHolder> found = <PortHolder>[];
    for (final int port in ports) {
      for (final int pid in await native.pidsHoldingPort(port)) {
        if (found.any((PortHolder h) => h.pid == pid)) {
          found
              .firstWhere((PortHolder h) => h.pid == pid)
              .ports
              .add(port);
          continue;
        }
        final String name = await native.processNameOf(pid);
        final String path = await native.processPathOf(pid);
        found.add(
          PortHolder(pid: pid, name: name, path: path, ports: <int>[port]),
        );
      }
    }
    return found;
  }

  static Future<bool> killPid(
    int pid, {
    required NativeBridge native,
  }) async {
    if (pid <= 0) {
      return false;
    }
    return native.killPid(pid);
  }

  static const String defaultRemoteDns = NetworkDns.defaultRemote;
  static const String defaultDns = NetworkDns.defaultDirect;

  static String _toIpCidr(String value) {
    if (value.contains('/')) {
      return value;
    }
    final InternetAddress? addr = InternetAddress.tryParse(value);
    if (addr == null) {
      return value;
    }
    return addr.type == InternetAddressType.IPv6 ? '$value/128' : '$value/32';
  }

  static Map<String, dynamic> settingsJson({
    required bool tun,
    required bool systemProxy,
    required int port,
    String logLevel = CoreLogLevel.defaultLevel,
    String logFile = '',
    String remoteDns = defaultRemoteDns,
    String directDns = defaultDns,
    AppSettings? networkSettings,
    FilterSettings? contentFilter,
    bool isolatedProbe = false,
    bool batterySaving = false,
    bool includeFilterRuleSets = true,
  }) {
    final String normalizedLog =
        CoreLogLevel.normalize(networkSettings?.logLevel ?? logLevel);
    final bool timedDiagnostic =
        normalizedLog == 'debug' || normalizedLog == 'trace';
    final bool adFilterEnabled = !isolatedProbe &&
        (contentFilter?.hasActiveRules ?? false) &&
        (contentFilter?.activeBotCategories.contains('ads') ?? false);
    final List<Map<String, dynamic>> combinedRules = <Map<String, dynamic>>[];
    if (!isolatedProbe) {
      final List<Map<String, dynamic>> filterRules = contentControlRules(
        contentFilter,
        startOrder: 0,
        includeRemoteRuleSets: includeFilterRuleSets,
      );
      final List<Map<String, dynamic>> bypassRules =
          <Map<String, dynamic>>[];
      if (contentFilter != null && contentFilter.bypassDomains.isNotEmpty) {
        final List<String> directDomains = <String>[];
        final List<String> directCidrs = <String>[];
        for (final String rawTarget in contentFilter.bypassDomains) {
          final String? normalized =
              FilterSettings.normalizeBypassTarget(rawTarget);
          if (normalized == null) continue;
          if (FilterSettings.isIpOrCidr(normalized)) {
            final String cidr = _toIpCidr(normalized);
            if (!directCidrs.contains(cidr)) directCidrs.add(cidr);
          } else {
            if (!directDomains.contains(normalized)) {
              directDomains.add(normalized);
            }
          }
        }
        if (directDomains.isNotEmpty) {
          bypassRules.add(<String, dynamic>{
            'list_order': 0,
            'enabled': true,
            'name': 'umbrella-bypass-user',
            'outbound': 'direct',
            'domain_suffix': directDomains,
          });
        }
        if (directCidrs.isNotEmpty) {
          bypassRules.add(<String, dynamic>{
            'list_order': 0,
            'enabled': true,
            'name': 'umbrella-bypass-user-ip',
            'outbound': 'direct',
            'ip_cidr': directCidrs,
          });
        }
      }
      if (contentFilter?.bypassIran ?? false) {
        bypassRules.add(<String, dynamic>{
          'list_order': 0, 'enabled': true,
          'name': 'umbrella-bypass-iran', 'outbound': 'direct',
          'domain_suffix': <String>['.ir'],
        });
        if (includeFilterRuleSets) {
          for (final String url in regionalRuleSetUrls('ir')) {
            bypassRules.add(<String, dynamic>{
              'list_order': 0, 'enabled': true,
              'name': 'umbrella-bypass-iran-set', 'outbound': 'direct',
              'rule_set': <String>[url],
            });
          }
        }
      }

      if (networkSettings != null) {
        for (final AppRouteRule route in networkSettings.appRoutes) {
          final Map<String, dynamic> built =
              route.toCoreRule(combinedRules.length);
          if (route.enabled) {
            bypassRules.add(built);
          }
        }
      }

      if (contentFilter?.globalEnabled ?? false) {
        combinedRules
          ..addAll(filterRules)
          ..addAll(bypassRules);
      } else {
        combinedRules
          ..addAll(bypassRules)
          ..addAll(filterRules);
      }
      if (!isolatedProbe && includeFilterRuleSets) {
        combinedRules.add(<String, dynamic>{
          'list_order': combinedRules.length,
          'enabled': true,
          'name': 'umbrella-block-security',
          'outbound': 'block',
          'rule_set': securityBlockRuleSetUrls,
        });
        if (adFilterEnabled && adBlockRuleSetUrls.isNotEmpty) {
          combinedRules.add(<String, dynamic>{
            'list_order': combinedRules.length,
            'enabled': true,
            'name': 'umbrella-block-ads',
            'outbound': 'block',
            'rule_set': adBlockRuleSetUrls,
          });
        }
      }

    }
    if (!isolatedProbe && networkSettings != null) {
      final AppSettings net = networkSettings;
      void addRule(String name, String outbound,
          {List<String>? domains, List<String>? cidrs}) {
        if ((domains == null || domains.isEmpty) &&
            (cidrs == null || cidrs.isEmpty)) {
          return;
        }
        combinedRules.add(<String, dynamic>{
          'list_order': combinedRules.length,
          'enabled': true,
          'name': name,
          'outbound': outbound,
          if (domains != null && domains.isNotEmpty)
            'domain_suffix': domains,
          if (cidrs != null && cidrs.isNotEmpty) 'ip_cidr': cidrs,
        });
      }

      addRule('umbrella-split-block-sites', 'block',
          domains: net.splitBlockedSites);
      addRule('umbrella-split-block-ip', 'block',
          cidrs: net.splitBlockedCidrs);
      addRule('umbrella-split-direct-sites', 'direct',
          domains: net.splitDirectSites);
      addRule('umbrella-split-direct-ip', 'direct',
          cidrs: net.splitDirectCidrs);
      if (net.webrtcBlock) {
        addRule('umbrella-block-webrtc-stun', 'block', domains: const <String>[
          'stun.l.google.com',
          'stun1.l.google.com',
          'stun2.l.google.com',
          'stun3.l.google.com',
          'stun4.l.google.com',
          'stun.cloudflare.com',
          'stun.nextcloud.com',
          'stun.sipgate.net',
        ]);
      }
      if (net.dnsBlockTrackers && includeFilterRuleSets) {
        combinedRules.add(<String, dynamic>{
          'list_order': combinedRules.length,
          'enabled': true,
          'name': 'umbrella-dns-block-trackers',
          'outbound': 'block',
          'rule_set': <String>[
            ...adBlockRuleSetUrls,
            ...securityBlockRuleSetUrls,
          ],
        });
      }
    }
    for (int i = 0; i < combinedRules.length; i++) {
      combinedRules[i]['list_order'] = i;
    }
    final int validLanPort = networkSettings != null &&
            LanSharing.isValidPort(
              networkSettings.lanSharingPort,
              forbiddenPort: port,
            )
        ? networkSettings.lanSharingPort
        : (port == LanSharing.defaultLanPort
            ? LanSharing.defaultLanPort + 1
            : LanSharing.defaultLanPort);
    final bool lanShared =
        !isolatedProbe && (networkSettings?.allowConnectionFromLan ?? false);
    final String proxySecret =
        isolatedProbe ? '' : (networkSettings?.lanSharingPassword.trim() ?? '');
    final bool localAuth = !isolatedProbe &&
        !(systemProxy && !tun) &&
        (networkSettings?.localProxyAuth ?? false) &&
        proxySecret.isNotEmpty;
    final TlsTricksSettings tlsTricks =
        networkSettings?.tlsTricks ?? const TlsTricksSettings();
    return <String, dynamic>{
      'log-level': normalizedLog,
      if (timedDiagnostic) ...<String, dynamic>{
        'log-level-until': DateTime.now()
            .toUtc()
            .add(const Duration(minutes: 10))
            .toIso8601String(),
        'log-level-after': 'warn',
      },
      'log-file': logFile,
      'enable-tun': tun,
      'enable-tun-service': false,
      'set-system-proxy': systemProxy && !tun,
      'delegate-system-proxy': false,
      'mixed-port': port,
      'enable-mixed-port': true,
      'enable-tproxy-port': false,
      'enable-redirect-port': false,
      'enable-direct-port': false,
      'tproxy-port': 12335,
      'redirect-port': 12336,
      'direct-port': 12337,
      'lan-sharing-port': validLanPort,
      if (proxySecret.isNotEmpty) 'lan-sharing-password': proxySecret,
      'local-proxy-auth': localAuth,
      'local-proxy-in-vpn': networkSettings?.localProxyInVpn ?? true,
      'tun-implementation': networkSettings == null ||
              networkSettings.tunStack == TunStack.auto
          ? 'sing15'
          : networkSettings.tunStack.name,
      'mtu': (networkSettings?.mtu ?? AppConfig.defaultMtu).clamp(1280, 9000),
      'strict-route': (networkSettings?.strictRoute ?? true) ||
          (networkSettings?.leakProtection ?? false),
      'auto-redirect': true,
      'router-mode': false,
      'remote-dns-address': (networkSettings?.antiShutdownMode ?? false)
          ? AntiShutdown.remoteDoh
          : networkSettings == null
          ? remoteDns
          : NetworkDns.normalizeRemote(networkSettings.remoteDns),
      'direct-dns-address': (networkSettings?.antiShutdownMode ?? false)
          ? AntiShutdown.directDoh
          : networkSettings == null
          ? directDns
          : NetworkDns.normalizeDirect(networkSettings.directDns),
      'remote-dns-domain-strategy':
          (networkSettings?.remoteDnsStrategy ?? DnsDomainStrategy.asIs)
              .coreValue,
      'direct-dns-domain-strategy':
          (networkSettings?.directDnsStrategy ?? DnsDomainStrategy.asIs)
              .coreValue,
      'independent-dns-cache': false,
      'enable-fake-dns':
          !isolatedProbe && (networkSettings?.enableFakeDns ?? false),
      'region': RoutingRegion.other.coreValue,
      ...(networkSettings?.chain ?? const ChainSettings()).toCoreOptions(),
      if (combinedRules.isNotEmpty)
        'route-rule': <String, dynamic>{
          'rules': combinedRules,
        },
      'ipv6-mode': networkSettings == null
          ? 'ipv4_only'
          : (networkSettings.leakProtection &&
                  networkSettings.blockIpv6
              ? Ipv6RouteMode.ipv4Only.coreValue
              : networkSettings.ipv6RouteMode.coreValue),
      'resolve-destination': networkSettings?.resolveDestination ?? false,
      'bypass-lan': networkSettings?.bypassLan ?? false,
      'allow-connection-from-lan': lanShared,
      'block-quic': (networkSettings?.blockQuic ?? false) &&
          networkSettings?.connectionProfile != ConnectionProfile.gaming &&
          networkSettings?.connectionProfile != ConnectionProfile.p2p,
      'block-ads': (adFilterEnabled ||
              (networkSettings?.dnsBlockTrackers ?? false)) &&
          includeFilterRuleSets,
      'enable-full-config': false,
      'use-xray-core-when-possible': false,
      'enable-clash-api': true,
      'clash-api-port': AppConfig.coreClashPort,
      'web-secret': AppConfig.coreClashSecret,
      'connection-test-url': AppConfig.connectionTestUrls.first,
      'connection-test-urls': (networkSettings?.antiShutdownMode ?? false)
          ? <String>[
              'https://www.gstatic.com/generate_204',
              ...AppConfig.connectionTestUrls,
            ]
          : AppConfig.connectionTestUrls,
      'url-test-interval': (networkSettings?.antiShutdownMode ?? false)
          ? (batterySaving ? 180 : 60)
          : batterySaving
          ? 1800
          : (networkSettings?.connectionProfile ==
                      ConnectionProfile.gaming ||
                  (networkSettings?.dualConnection ?? false)
              ? 60
              : 600),
      'ipinfo-url': '',
      'keep-top': -1,
      'keep-top-quick': true,
      ..._selectionOptions(networkSettings?.selectionMode),
      'enable-ntp': true,
      'use-system-tls-engine': false,
      'mux': <String, dynamic>{
        'enable': false,
        'padding': true,
        'max-streams': 8,
        'protocol': 'h2mux',
      },
      'tls-tricks': tlsTricks.toCoreOptions(),
      'rules': <dynamic>[],
    };
  }

  static Map<String, dynamic> _selectionOptions(SelectionMode? mode) {
    switch (mode) {
      case SelectionMode.roundRobin:
        return const <String, dynamic>{
          'default-proxy': 'balance',
          'balancer-strategy': 'round-robin',
        };
      case SelectionMode.consistentHash:
        return const <String, dynamic>{
          'default-proxy': 'balance',
          'balancer-strategy': 'consistent-hashing',
        };
      case SelectionMode.stickySession:
        return const <String, dynamic>{
          'default-proxy': 'balance',
          'balancer-strategy': 'sticky-sessions',
        };
      case SelectionMode.loadBalance:
        return const <String, dynamic>{
          'default-proxy': 'balance',
          'balancer-strategy': 'round-robin',
        };
      case SelectionMode.defaultProxy:
        return const <String, dynamic>{
          'default-proxy': 'select',
        };
      case SelectionMode.fastest:
      case SelectionMode.mostStable:
      case SelectionMode.firstHealthy:
      case SelectionMode.gaming:
      case SelectionMode.streaming:
      case SelectionMode.auto:
      case SelectionMode.manual:
      case null:
        return const <String, dynamic>{
          'default-proxy': 'lowest',
        };
    }
  }

  static String _separatorOf(String path) =>
      path.contains(r'\') ? r'\' : Platform.pathSeparator;

  static String directoryOf(String appDir) {
    final String separator = _separatorOf(appDir);
    final String clean =
        appDir.endsWith(separator) || appDir.endsWith('/')
            ? appDir.substring(0, appDir.length - 1)
            : appDir;
    if (clean.endsWith('${separator}cores')) {
      return '$clean${separator}umbrella';
    }
    return '$clean${separator}cores${separator}umbrella';
  }

  static String rootOf(String appDir) {
    final String separator = _separatorOf(appDir);
    String clean = appDir.endsWith(separator) || appDir.endsWith('/')
        ? appDir.substring(0, appDir.length - 1)
        : appDir;
    if (clean.endsWith('${separator}umbrella')) {
      clean = clean.substring(0, clean.lastIndexOf(separator));
    }
    if (clean.endsWith('${separator}cores')) {
      clean = clean.substring(0, clean.lastIndexOf(separator));
    }
    return clean;
  }

  static bool installed(String appDir) {
    final String root = rootOf(appDir);
    final String dir = directoryOf(root);
    bool has(String base, String name) =>
        File('$base${Platform.pathSeparator}$name').existsSync();
    for (final String name in <String>[cliBinary, engineBinary, adminBinary]) {
      if (!has(root, name) && !has(dir, name)) {
        return false;
      }
    }
    if (!has(dir, coreDll) && !has(root, coreDll)) {
      return false;
    }
    if (Platform.isWindows && !has(dir, cronetDll) && !has(root, cronetDll)) {
      return false;
    }
    return true;
  }
}

class PortHolder {
  PortHolder({
    required this.pid,
    required this.name,
    required this.path,
    required this.ports,
  });

  final int pid;

  final String name;

  final String path;

  final List<int> ports;

  bool get isOurs => name.toLowerCase().startsWith('umbrella');

  bool get holdsPortAgainstUs {
    if (isOurs) {
      return false;
    }
    final String lowerPath = path.toLowerCase();
    final String lowerName = name.toLowerCase();
    if (lowerPath.isNotEmpty && lowerPath.contains('umbrella')) {
      return false;
    }
    if (lowerName.isNotEmpty &&
        (lowerName.contains('umbrella') || lowerName.contains('umb'))) {
      return false;
    }
    if (sameInstallerAsUs) {
      return false;
    }
    return isForeignCore;
  }

  bool get sameInstallerAsUs {
    final String lower = path.toLowerCase();
    if (lower.isEmpty) {
      return false;
    }
    for (final String folder in <String>['umbrella vpn', 'umbrella-vpn', '\\umbrella\\']) {
      if (lower.contains(folder)) {
        return true;
      }
    }
    return false;
  }

  bool get isForeignCore {
    if (isOurs) {
      return true;
    }
    final String lower = name.toLowerCase();
    if (lower.isEmpty) {
      return false;
    }
    return _coreNames.any(lower.startsWith);
  }

  static const List<String> _coreNames = <String>[
    'hiddify',
    'sing-box',
    'xray',
    'v2ray',
    'mihomo',
    'clash',
    'nekoray',
    'nekobox',
    'hysteria',
    'tuic',
    'wireguard',
    'amnezia',
    'awg',
    'mieru',
    'shadowsocks',
    'ss-local',
    'trojan',
    'naive',
    'openvpn',
    'outline',
    'psiphon',
    'warp',
    'tun2socks',
  ];

  String get label {
    if (name.isEmpty) {
      return 'پردازش با شناسه ${Fa.num(pid)}';
    }
    if (isForeignCore && !isOurs) {
      return 'یک هسته فیلترشکن دیگر';
    }
    return name;
  }
}

class _CategoryFilterSpec {
  const _CategoryFilterSpec({
    required this.suffixes,
    this.keywords = const <String>[],
    this.regexes = const <String>[],
    this.ruleSets = const <String>[],
  });

  final List<String> suffixes;
  final List<String> keywords;
  final List<String> regexes;
  final List<String> ruleSets;
}
