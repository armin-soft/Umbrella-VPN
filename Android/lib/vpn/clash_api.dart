import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/app_config.dart';

/// یک رکورد پارس شده از استریم زنده `/logs` هسته از طریق Clash API.
class CoreLogEntry {
  const CoreLogEntry({
    required this.level,
    required this.payload,
    this.connectionTag = '',
    this.host = '',
    this.port = 0,
    this.isBlockedEvent = false,
    this.isDnsRejection = false,
    this.matchedRuleHint = '',
  });

  final String level;
  final String payload;
  final String connectionTag;
  final String host;
  final int port;
  final bool isBlockedEvent;
  final bool isDnsRejection;
  final String matchedRuleHint;
}

/// Core connectivity states mirroring `hiddify-core v5.9.1`
/// (`v2/hcore/connectivity.go` + `hiddify-app` `ConnectionRepositoryImpl`):
///
/// * [offline] — loopback Clash controller has not started listening yet.
/// * [waiting] — core is up (`CoreStates_WAITING`), outbound URL tests running.
/// * [started] — `lowest` (or the active proxy leaf) has a fresh non-cached
///   URL-test ping (`0 < delay < 65000`) -> immediately `CoreStates_STARTED`.
/// * [noAvailableProxies] — every monitored proxy leaf timed out in this run
///   (`CoreStates_NO_AVAILABLE_PROXIES`).
enum CoreConnectivityState {
  offline,
  waiting,
  started,
  noAvailableProxies,
}

/// Live exit IP metadata populated by the core's built-in outbound monitoring
/// (`adapter.URLTestHistory.IpInfo` in `hiddify-sing-box`).
class CoreExitIpInfo {
  const CoreExitIpInfo({
    required this.ip,
    this.countryCode = '',
    this.region = '',
    this.city = '',
    this.org = '',
    this.asn = 0,
    this.fromCache = false,
  });

  final String ip;
  final String countryCode;
  final String region;
  final String city;
  final String org;
  final int asn;
  final bool fromCache;

  Map<String, dynamic> toGeoJson() => <String, dynamic>{
        'ip': ip,
        if (countryCode.isNotEmpty) 'country_code': countryCode,
        if (region.isNotEmpty) 'region': region,
        if (city.isNotEmpty) 'city': city,
        if (org.isNotEmpty) 'org': org,
        if (asn > 0) 'asn': 'AS$asn',
      };
}

/// Snapshot of the running core's outbound monitoring state via loopback Clash API.
class CoreProxySnapshot {
  const CoreProxySnapshot({
    required this.reachable,
    this.connectivity = CoreConnectivityState.offline,
    this.activeTag = '',
    this.activeDelayMs = 0,
    this.bestTag = '',
    this.bestDelayMs = 0,
    this.aliveCount = 0,
    this.failedCount = 0,
    this.untestedCount = 0,
    this.totalCount = 0,
    this.exitIpInfo,
  });

  static const CoreProxySnapshot offline = CoreProxySnapshot(
    reachable: false,
    connectivity: CoreConnectivityState.offline,
  );

  final bool reachable;
  final CoreConnectivityState connectivity;
  final String activeTag;
  final int activeDelayMs;
  final String bestTag;
  final int bestDelayMs;
  final int aliveCount;
  final int failedCount;
  final int untestedCount;
  final int totalCount;
  final CoreExitIpInfo? exitIpInfo;

  /// True once the running core has measured at least one responsive outbound
  /// in the active session (`CoreStates_STARTED` in `connectivity.go`).
  bool get hasLiveSelection =>
      connectivity == CoreConnectivityState.started ||
      activeDelayMs > 0 ||
      aliveCount > 0;

  /// True only when every single outbound in the pool was freshly tested in the
  /// current session and none of them answered (`CoreStates_NO_AVAILABLE_PROXIES`).
  bool get allTestedAndDead =>
      connectivity == CoreConnectivityState.noAvailableProxies ||
      (reachable &&
          totalCount > 0 &&
          aliveCount == 0 &&
          untestedCount == 0 &&
          failedCount >= totalCount);
}

/// Cumulative byte counters reported by the local core's `/connections` endpoint.
class CoreTrafficTotals {
  const CoreTrafficTotals({
    required this.rxBytes,
    required this.txBytes,
    required this.activeConnections,
  });

  final int rxBytes;
  final int txBytes;
  final int activeConnections;
}

/// نمونه اتصال شبکه از دید Clash؛ به تنهایی اثبات باز بودن برنامه یا صفحه نیست.
class CoreActivitySample {
  const CoreActivitySample({
    required this.id,
    this.host = '',
    this.process = '',
    this.destinationPort = 0,
    this.downBytes = 0,
    this.upBytes = 0,
  });

  final String id;
  final String host;
  final String process;
  final int destinationPort;
  final int downBytes;
  final int upBytes;
}

const int _minimumActivityBytesForMonitoring = 1024;

bool _isObservedWebPort(int port) =>
    port == 80 || port == 443 || port == 8080 || port == 8443;

class _BufferedActivity {
  int hits = 0;
  int down = 0;
  int up = 0;
}

/// بافر موقت برای تجمیع ترافیک برنامه پیش زمینه و دامنه های مرورگر.
class ActivityMonitorBuffer {
  ActivityMonitorBuffer();

  static final ActivityMonitorBuffer instance = ActivityMonitorBuffer();

  final Map<String, _BufferedActivity> _pending = <String, _BufferedActivity>{};
  final Map<String, ({int down, int up})> _watermarks =
      <String, ({int down, int up})>{};

  void recordConnections(
    List<CoreActivitySample> samples, {
    Map<String, String> resolvedLabels = const <String, String>{},
    bool browserSitesOnly = true,
    String foregroundProcess = '',
    bool requireForeground = true,
  }) {
    final String foregroundIdentity =
        ClashApi.processIdentity(foregroundProcess);
    for (final CoreActivitySample sample in samples) {
      final String appLabel = sample.process.isNotEmpty
          ? ClashApi.exactProcessLabel(
              sample.process,
              resolvedLabels: resolvedLabels,
            )
          : '';
      if (sample.process.isNotEmpty && appLabel.isEmpty) {
        continue;
      }

      final int sampleTotalBytes = sample.downBytes + sample.upBytes;
      final String processIdentity = ClashApi.processIdentity(sample.process);
      final bool foregroundMatches = !requireForeground ||
          (foregroundIdentity.isNotEmpty &&
              processIdentity.isNotEmpty &&
              processIdentity == foregroundIdentity);
      if (!foregroundMatches ||
          sampleTotalBytes < _minimumActivityBytesForMonitoring) {
        continue;
      }

      // Only advance a watermark after a sample is eligible for activity
      // recording. Otherwise background/tiny traffic could consume the first
      // connection hit before the app comes to the foreground or reaches 1 KiB.
      final String connId = sample.id.trim();
      int deltaDown = sample.downBytes;
      int deltaUp = sample.upBytes;
      bool isNew = true;
      if (connId.isNotEmpty) {
        final ({int down, int up})? prev = _watermarks[connId];
        if (prev != null) {
          isNew = false;
          deltaDown =
              sample.downBytes >= prev.down ? sample.downBytes - prev.down : 0;
          deltaUp = sample.upBytes >= prev.up ? sample.upBytes - prev.up : 0;
        }
        _watermarks[connId] = (down: sample.downBytes, up: sample.upBytes);
        if (_watermarks.length > 600) {
          final List<String> oldest =
              _watermarks.keys.take(_watermarks.length - 400).toList();
          for (final String k in oldest) {
            _watermarks.remove(k);
          }
        }
      }

      final bool allowSite =
          _isObservedWebPort(sample.destinationPort) &&
              (!browserSitesOnly ||
                  (ClashApi.isBrowserProcess(sample.process) && appLabel.isNotEmpty));
      if (allowSite && sample.host.isNotEmpty) {
        final String siteHost = ClashApi.normalizeObservedSite(sample.host);
        if (siteHost.isNotEmpty) {
          final _BufferedActivity site = _pending.putIfAbsent(
            'site\x00$siteHost',
            () => _BufferedActivity(),
          );
          if (isNew) site.hits += 1;
          site.down += deltaDown;
          site.up += deltaUp;
        }
      }

      if (appLabel.isNotEmpty) {
        final _BufferedActivity app = _pending.putIfAbsent(
          'app\x00$appLabel',
          () => _BufferedActivity(),
        );
        if (isNew) app.hits += 1;
        app.down += deltaDown;
        app.up += deltaUp;
      }
    }
    _trimOverflow();
  }

  List<Map<String, dynamic>> snapshotPayload({int maxItems = 50}) {
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
    for (final MapEntry<String, _BufferedActivity> item in _pending.entries) {
      if (out.length >= maxItems) break;
      final int sep = item.key.indexOf('\x00');
      if (sep <= 0) continue;
      final String category = item.key.substring(0, sep);
      if (category != 'site' && category != 'app') continue;
      final String target = item.key.substring(sep + 1);
      final _BufferedActivity v = item.value;
      if (v.hits <= 0 && v.down <= 0 && v.up <= 0) continue;
      out.add(<String, dynamic>{
        'category': category,
        'target': target,
        'hits': v.hits > 0 ? v.hits : 1,
        'down': v.down,
        'up': v.up,
      });
    }
    return out;
  }

  void confirmSent(List<Map<String, dynamic>> sentItems) {
    for (final Map<String, dynamic> item in sentItems) {
      final String cat = '${item['category'] ?? ''}';
      final String target = '${item['target'] ?? ''}';
      final String key = '$cat\x00$target';
      final _BufferedActivity? cur = _pending[key];
      if (cur == null) continue;
      cur.hits -= (item['hits'] as int?) ?? 0;
      cur.down -= (item['down'] as int?) ?? 0;
      cur.up -= (item['up'] as int?) ?? 0;
      if (cur.hits <= 0 && cur.down <= 0 && cur.up <= 0) {
        _pending.remove(key);
      } else {
        if (cur.hits < 0) cur.hits = 0;
        if (cur.down < 0) cur.down = 0;
        if (cur.up < 0) cur.up = 0;
      }
    }
  }

  void _trimOverflow() {
    if (_pending.length <= 160) return;
    final List<String> excess =
        _pending.keys.take(_pending.length - 120).toList();
    for (final String k in excess) {
      _pending.remove(k);
    }
  }

  void clear() {
    _pending.clear();
    _watermarks.clear();
  }
}

/// Loopback-only reader for the running core's Clash control port (`127.0.0.1`).
class ClashApi {
  const ClashApi._();

  /// Delays at or above this value represent timeout sentinels in sing-box
  /// (`monitoring.TimeoutDelay = 65535`, `connectivity.maxPing = 65000`).
  static const int maxValidDelayMs = 65000;

  static const Set<String> _nonProxyTags = <String>{
    'direct',
    'bypass',
    'block',
    'direct §hide§',
    'bypass §hide§',
    'direct-fragment §hide§',
  };

  static bool isAliveDelay(int delay) => delay > 0 && delay < maxValidDelayMs;

  static bool _isProxyTag(String tag, Map<String, dynamic> info) {
    if (tag.isEmpty ||
        tag == 'GLOBAL' ||
        _nonProxyTags.contains(tag) ||
        tag.contains('§hide§')) {
      return false;
    }
    final String type = '${info['type'] ?? ''}'.toLowerCase();
    return type != 'direct' && type != 'reject' && type != 'dns';
  }

  /// Pure parser for `GET /proxies` JSON payloads, implementing the exact
  /// `decideConnectivity` semantics of `hiddify-core v5.9.1/v2/hcore/connectivity.go`.
  static CoreProxySnapshot parseProxies(
    Map<String, dynamic> payload, {
    DateTime? since,
  }) {
    final Object? rawMap = payload['proxies'];
    if (rawMap is! Map) {
      return CoreProxySnapshot.offline;
    }
    final Map<String, Map<String, dynamic>> proxies =
        <String, Map<String, dynamic>>{};
    rawMap.forEach((Object? key, Object? value) {
      if (key is String && value is Map) {
        proxies[key] = value.map(
          (Object? k, Object? v) => MapEntry<String, dynamic>('$k', v),
        );
      }
    });
    if (proxies.isEmpty) {
      return const CoreProxySnapshot(
        reachable: true,
        connectivity: CoreConnectivityState.waiting,
      );
    }

    // Small 250ms clock skew allowance while rejecting stale cached histories.
    final DateTime? cutoff =
        since?.toUtc().subtract(const Duration(milliseconds: 250));

    bool isGroup(Map<String, dynamic> entry) => entry['all'] is List;

    Map<String, dynamic>? latestHistory(Map<String, dynamic> entry) {
      final Object? rawHistory = entry['history'];
      if (rawHistory is! List || rawHistory.isEmpty) {
        return null;
      }
      final Object? last = rawHistory.last;
      if (last is! Map) {
        return null;
      }
      return last.map(
        (Object? k, Object? v) => MapEntry<String, dynamic>('$k', v),
      );
    }

    /// Mirrors `connectivity.historyDelay`: returns positive ms when alive in
    /// the current run, `-1` when timed out in this run, or `0` when untested
    /// or loaded from `data/clash.db` (`from_cache == true`).
    int classifyDelay(Map<String, dynamic> entry) {
      final Map<String, dynamic>? last = latestHistory(entry);
      if (last == null) {
        return 0;
      }
      if (last['from_cache'] == true) {
        return 0;
      }
      if (cutoff != null) {
        final String rawTime = '${last['time'] ?? ''}';
        final DateTime? parsed = DateTime.tryParse(rawTime)?.toUtc();
        if (parsed != null && parsed.isBefore(cutoff)) {
          return 0;
        }
      }
      final Object? rawDelay = last['delay'];
      final int delay =
          rawDelay is num ? rawDelay.round() : int.tryParse('$rawDelay') ?? 0;
      if (isAliveDelay(delay)) {
        return delay;
      }
      // Both standard sing-box (`delay: 0`) and hiddify-sing-box
      // (`delay: 65535`) record a history entry only after a completed test;
      // untested outbounds have an empty `history` list (`last == null`).
      return -1;
    }

    CoreExitIpInfo? extractIpInfo(Map<String, dynamic> entry) {
      final Map<String, dynamic>? last = latestHistory(entry);
      if (last == null) return null;
      final Object? rawIpInfo = last['ipinfo'];
      if (rawIpInfo is! Map) return null;
      final String ip = '${rawIpInfo['ip'] ?? ''}'.trim();
      final String cc = '${rawIpInfo['country_code'] ?? ''}'.trim();
      if (ip.isEmpty || cc.toLowerCase() == 'ir') {
        return null;
      }
      final bool ipFromCache =
          last['ipinfo_from_cache'] == true || last['from_cache'] == true;
      if (since != null && ipFromCache) {
        return null;
      }
      final Object? rawAsn = rawIpInfo['asn'];
      final int asn = rawAsn is num ? rawAsn.toInt() : int.tryParse('$rawAsn') ?? 0;
      return CoreExitIpInfo(
        ip: ip,
        countryCode: cc,
        region: '${rawIpInfo['region'] ?? ''}'.trim(),
        city: '${rawIpInfo['city'] ?? ''}'.trim(),
        org: '${rawIpInfo['org'] ?? ''}'.trim(),
        asn: asn,
        fromCache: ipFromCache,
      );
    }

    String resolveLeaf(String startTag) {
      String current = startTag;
      final Set<String> visited = <String>{};
      while (current.isNotEmpty && visited.add(current)) {
        final Map<String, dynamic>? info = proxies[current];
        if (info == null || !isGroup(info)) {
          return current;
        }
        final String next = '${info['now'] ?? ''}';
        if (next.isEmpty) {
          return '';
        }
        current = next;
      }
      return '';
    }

    final Set<String> leafTags = <String>{};
    void collectLeaves(String tag, Set<String> visited) {
      if (tag.isEmpty || !visited.add(tag)) {
        return;
      }
      final Map<String, dynamic>? info = proxies[tag];
      if (info == null) {
        return;
      }
      if (!isGroup(info)) {
        if (_isProxyTag(tag, info)) {
          leafTags.add(tag);
        }
        return;
      }
      for (final dynamic item in info['all'] as List<dynamic>) {
        if (item is String) {
          collectLeaves(item, visited);
        }
      }
    }

    // Match `connectivity.proxiesConnectivity`: inspect `lowest` first when
    // built (multi-proxy profiles), falling back to `select` (1-proxy profiles).
    if (proxies.containsKey('lowest')) {
      collectLeaves('lowest', <String>{});
    }
    if (leafTags.isEmpty && proxies.containsKey('select')) {
      collectLeaves('select', <String>{});
    }
    if (leafTags.isEmpty) {
      for (final String tag in proxies.keys) {
        if (tag != 'GLOBAL') {
          collectLeaves(tag, <String>{});
        }
      }
    }

    final String root = proxies.containsKey('select')
        ? 'select'
        : (proxies.containsKey('lowest') ? 'lowest' : '');
    final String activeTag = root.isNotEmpty
        ? resolveLeaf(root)
        : (leafTags.length == 1 ? leafTags.first : '');
    final int activeState =
        activeTag.isNotEmpty && proxies.containsKey(activeTag)
            ? classifyDelay(proxies[activeTag]!)
            : 0;
    final int activeDelay = activeState > 0 ? activeState : 0;

    final int lowestGroupDelay = proxies.containsKey('lowest')
        ? classifyDelay(proxies['lowest']!)
        : 0;

    int alive = 0;
    int failed = 0;
    int untested = 0;
    String bestTag = '';
    int bestDelay = 0;

    for (final String tag in leafTags) {
      final Map<String, dynamic>? info = proxies[tag];
      if (info == null) {
        continue;
      }
      final int state = classifyDelay(info);
      if (state > 0) {
        alive++;
        if (bestDelay == 0 || state < bestDelay) {
          bestDelay = state;
          bestTag = tag;
        }
      } else if (state < 0) {
        failed++;
      } else {
        untested++;
      }
    }

    // Exact `decideConnectivity` rules from `hiddify-core/v2/hcore/connectivity.go`.
    final CoreConnectivityState connectivity;
    if (lowestGroupDelay > 0 || activeDelay > 0 || alive > 0) {
      connectivity = CoreConnectivityState.started;
    } else if (leafTags.isNotEmpty && untested == 0 && failed >= leafTags.length) {
      connectivity = CoreConnectivityState.noAvailableProxies;
    } else {
      connectivity = CoreConnectivityState.waiting;
    }

    CoreExitIpInfo? exitIpInfo;
    if (activeTag.isNotEmpty && proxies.containsKey(activeTag)) {
      exitIpInfo = extractIpInfo(proxies[activeTag]!);
    }
    if (exitIpInfo == null && bestTag.isNotEmpty && proxies.containsKey(bestTag)) {
      exitIpInfo = extractIpInfo(proxies[bestTag]!);
    }
    if (exitIpInfo == null && alive > 0) {
      for (final String tag in leafTags) {
        final Map<String, dynamic>? info = proxies[tag];
        if (info != null && classifyDelay(info) > 0) {
          exitIpInfo = extractIpInfo(info);
          if (exitIpInfo != null) break;
        }
      }
    }

    return CoreProxySnapshot(
      reachable: true,
      connectivity: connectivity,
      activeTag: activeTag,
      activeDelayMs: activeDelay,
      bestTag: bestTag,
      bestDelayMs: bestDelay,
      aliveCount: alive,
      failedCount: failed,
      untestedCount: untested,
      totalCount: leafTags.length,
      exitIpInfo: exitIpInfo,
    );
  }

  /// Queries `GET /proxies` on loopback.
  static Future<CoreProxySnapshot> status({
    int port = AppConfig.coreClashPort,
    String secret = AppConfig.coreClashSecret,
    Duration timeout = const Duration(milliseconds: 900),
    DateTime? since,
  }) async {
    final Map<String, dynamic>? json = await _getJson(
      path: '/proxies',
      port: port,
      secret: secret,
      timeout: timeout,
    );
    if (json == null) {
      return CoreProxySnapshot.offline;
    }
    return parseProxies(json, since: since);
  }

  /// Triggers an on-demand URL test on [tag] via `GET /proxies/{tag}/delay`.
  ///
  /// Inside the core this updates monitoring history and immediately notifies
  /// `lowest`/`balance` groups, allowing seamless failover without restarting
  /// the engine or dropping the TUN interface.
  static Future<int> testDelay(
    String tag, {
    int port = AppConfig.coreClashPort,
    String secret = AppConfig.coreClashSecret,
    String testUrl = 'http://connectivitycheck.gstatic.com/generate_204',
    Duration timeout = const Duration(milliseconds: 4000),
  }) async {
    if (tag.trim().isEmpty) {
      return -1;
    }
    final int ms = timeout.inMilliseconds.clamp(500, 15000);
    final String encodedTag = Uri.encodeComponent(tag);
    final String encodedUrl = Uri.encodeQueryComponent(testUrl);
    final Map<String, dynamic>? json = await _getJson(
      path: '/proxies/$encodedTag/delay?url=$encodedUrl&timeout=$ms',
      port: port,
      secret: secret,
      timeout: timeout + const Duration(milliseconds: 800),
    );
    if (json == null) {
      return -1;
    }
    final Object? raw = json['delay'];
    final int delay = raw is num ? raw.round() : int.tryParse('$raw') ?? -1;
    return isAliveDelay(delay) ? delay : -1;
  }

  /// Reads cumulative session traffic from `GET /connections` (used in system
  /// proxy mode where no virtual TUN adapter exists).
  static Future<CoreTrafficTotals?> trafficTotals({
    int port = AppConfig.coreClashPort,
    String secret = AppConfig.coreClashSecret,
    Duration timeout = const Duration(milliseconds: 900),
  }) async {
    final Map<String, dynamic>? json = await _getJson(
      path: '/connections',
      port: port,
      secret: secret,
      timeout: timeout,
    );
    if (json == null) {
      return null;
    }
    final Object? down = json['downloadTotal'];
    final Object? up = json['uploadTotal'];
    if (down is! num && up is! num) {
      return null;
    }
    final Object? conns = json['connections'];
    return CoreTrafficTotals(
      rxBytes: down is num ? down.toInt() : 0,
      txBytes: up is num ? up.toInt() : 0,
      activeConnections: conns is List ? conns.length : 0,
    );
  }

  /// استخراج نام میزبان و فرایند از `GET /connections`؛ این داده صفحه فعال را مشخص نمی کند.
  static List<CoreActivitySample> parseConnections(Map<String, dynamic> json) {
    final Object? rawList = json['connections'];
    if (rawList is! List) return const <CoreActivitySample>[];

    final List<CoreActivitySample> out = <CoreActivitySample>[];
    for (final Object? entry in rawList) {
      if (entry is! Map) continue;
      final Object? metaRaw = entry['metadata'];
      if (metaRaw is! Map) continue;

      final Object? rawChains = entry['chains'];
      if (rawChains is List &&
          rawChains.any((Object? c) {
            final String tag = '${c ?? ''}'.trim().toLowerCase();
            return tag == 'block' ||
                tag == 'reject' ||
                tag == 'block-page' ||
                tag == 'block-page-out' ||
                tag == 'dns' ||
                tag == 'dns-out';
          })) {
        continue;
      }

      final String rawPort = '${metaRaw['destinationPort'] ?? ''}'.trim();
      final int destPort = int.tryParse(rawPort) ?? 0;
      if (destPort == 53 ||
          destPort == 853 ||
          destPort == 123 ||
          destPort == 137 ||
          destPort == 138 ||
          destPort == 139 ||
          destPort == 445 ||
          destPort == 5353 ||
          destPort == 5355 ||
          destPort == 1900) {
        continue;
      }

      final String id = '${entry['id'] ?? ''}'.trim();
      final String rawHost = _firstNonEmptyMeta(metaRaw, const <String>[
        'host',
        'sniffHost',
      ]);
      String rawProcess = '';
      String process = '';
      for (final String key in const <String>[
        'packageName',
        'process',
        'processPath',
        'user',
      ]) {
        final Object? rawValue = metaRaw[key];
        if (rawValue == null) continue;
        final String candidate = '$rawValue'.trim();
        if (candidate.isEmpty) continue;
        if (rawProcess.isEmpty) rawProcess = candidate;
        final String cleanedCandidate = _cleanObservedProcess(candidate);
        if (cleanedCandidate.isNotEmpty) {
          rawProcess = candidate;
          process = cleanedCandidate;
          break;
        }
      }
      // اگر نام پردازش جزو هسته آمبرلا یا سرویس پس زمینه سیستم عامل باشد،
      // دامنه مرتبط با آن را وارد گزارش فعالیت نکن.
      if (rawProcess.isNotEmpty && process.isEmpty) {
        continue;
      }

      // Keep the sniffed host available to security inspection even when its
      // destination port is unknown/non-web. ActivityMonitorBuffer applies the
      // stricter web-port rule before recording a site.
      final String host = _cleanObservedHost(rawHost);
      if (host.isEmpty && process.isEmpty) continue;

      final Object? downRaw = entry['download'];
      final Object? upRaw = entry['upload'];
      final int downBytes =
          downRaw is num ? downRaw.toInt().clamp(0, 1 << 60) : 0;
      final int upBytes = upRaw is num ? upRaw.toInt().clamp(0, 1 << 60) : 0;
      if ((downRaw is num || upRaw is num) && (downBytes + upBytes) < 512) {
        continue;
      }

      out.add(CoreActivitySample(
        id: id,
        host: host,
        process: process,
        destinationPort: destPort,
        downBytes: downBytes,
        upBytes: upBytes,
      ));
    }
    return out;
  }

  static String _firstNonEmptyMeta(Map<dynamic, dynamic> meta, List<String> keys) {
    for (final String key in keys) {
      final Object? v = meta[key];
      if (v == null) continue;
      final String s = '$v'.trim();
      if (s.isNotEmpty) return s;
    }
    return '';
  }

  static Future<List<CoreActivitySample>> activeConnections({
    int port = AppConfig.coreClashPort,
    String secret = AppConfig.coreClashSecret,
    Duration timeout = const Duration(milliseconds: 800),
  }) async {
    final Map<String, dynamic>? json = await _getJson(
      path: '/connections',
      port: port,
      secret: secret,
      timeout: timeout,
    );
    if (json == null) return const <CoreActivitySample>[];
    return parseConnections(json);
  }

  static const Set<String> _ignoredObservedHosts = <String>{
    'localhost',
    'connectivitycheck.gstatic.com',
    'connectivitycheck.android.com',
    'captive.apple.com',
    'msftconnecttest.com',
    'msftncsi.com',
    'detectportal.firefox.com',
    'dns.google',
    'one.one.one.one',
    'cloudflare-dns.com',
    'cp.cloudflare.com',
    'dns.quad9.net',
    'dns.adguard.com',
    'dns.adguard-dns.com',
    'dns.nextdns.io',
    'doh.opendns.com',
    'dns.sb',
    'doh.cleanbrowsing.org',
    'api.ipify.org',
    'ipify.org',
    'ipwho.is',
    'ipinfo.io',
    'ipapi.co',
    'icanhazip.com',
    'ifconfig.me',
    'checkip.amazonaws.com',
    'pool.ntp.org',
    'time.windows.com',
    'time.google.com',
    'time.apple.com',
    'time.cloudflare.com',
    'ntp.msn.com',
    'assets.msn.com',
    'arc.msn.com',
    'api.msn.com',
    'browser.events.data.msn.com',
    'config.edge.skype.com',
    'c.bing.com',
    'th.bing.com',
    'api.bing.com',
    'bat.bing.com',
    'rewards.bing.com',
    'edge.microsoft.com',
    'smartscreen.microsoft.com',
    'nav.smartscreen.microsoft.com',
    'self.events.data.microsoft.com',
    'v10.events.data.microsoft.com',
    'settings-win.data.microsoft.com',
    'wdcp.microsoft.com',
    'ogs.google.com',
    'mtalk.google.com',
    'safebrowsing.google.com',
    'adservice.google.com',
    'dl.google.com',
    'tools.google.com',
    'android.clients.google.com',
    'play.googleapis.com',
    'accounts.youtube.com',
    'consent.youtube.com',
    'consent.google.com',
    'suggestqueries.google.com',
    'apis.google.com',
    'fundingchoicesmessages.google.com',
    'connect.facebook.net',
    'staticxx.facebook.com',
    'graph.facebook.com',
    'pixel.facebook.com',
    'an.facebook.com',
    'platform.twitter.com',
    'platform.linkedin.com',
    'sitecheck2.opera.com',
    'autoupdate.geo.opera.com',
    'weather.opera.com',
    'r.bing.com',
    'srtb.msn.com',
    'nmcheck.gnome.org',
    'networkcheck.kde.org',
    'trustseal.enamad.ir',
    'logo.samandehi.ir',
    'push.apple.com',
    'mesu.apple.com',
    'gdmf.apple.com',
    'ocsp.apple.com',
    'crl.apple.com',
    'metrics.icloud.com',
    'setup.icloud.com',
    'dns.alidns.com',
    'doh.pub',
    'dns.switch.ch',
    'dns.mullvad.net',
    'doh.mullvad.net',
    'dns.umbrella.com',
    'doh.umbrella.com',
  };

  static const Set<String> _ignoredObservedHostSuffixes = <String>{
    'googleapis.com',
    'gstatic.com',
    'googleusercontent.com',
    'gvt1.com',
    'gvt2.com',
    'gvt3.com',
    'ggpht.com',
    'ytimg.com',
    'googlevideo.com',
    'pki.goog',
    'doubleclick.net',
    'googlesyndication.com',
    'googleadservices.com',
    'google-analytics.com',
    'googletagmanager.com',
    'googletagservices.com',
    'ampproject.org',
    'ampproject.net',
    'data.microsoft.com',
    'telemetry.microsoft.com',
    'windowsupdate.com',
    'update.microsoft.com',
    'delivery.mp.microsoft.com',
    'crl.microsoft.com',
    'msocsp.com',
    'msecnd.net',
    'azureedge.net',
    'trafficmanager.net',
    'data.msn.com',
    'services.mozilla.com',
    'telemetry.mozilla.org',
    'cdn.mozilla.net',
    'getpocket.com',
    'bravesoftware.com',
    'opera-api.com',
    'opr.as',
    'lencr.org',
    'digicert.com',
    'sectigo.com',
    'comodoca.com',
    'usertrust.com',
    'globalsign.com',
    'entrust.net',
    'verisign.com',
    'symcb.com',
    'symcd.com',
    'identrust.com',
    'thawte.com',
    'geotrust.com',
    'rapidssl.com',
    'amazontrust.com',
    'clarity.ms',
    'hotjar.com',
    'hotjar.io',
    'sentry.io',
    'sentry-cdn.com',
    'bugsnag.com',
    'datadoghq.com',
    'newrelic.com',
    'nr-data.net',
    'segment.io',
    'segment.com',
    'mixpanel.com',
    'amplitude.com',
    'heap.io',
    'heapanalytics.com',
    'fullstory.com',
    'logrocket.com',
    'mouseflow.com',
    'crazyegg.com',
    'optimizely.com',
    'launchdarkly.com',
    'split.io',
    'statsig.com',
    'scorecardresearch.com',
    'quantserve.com',
    'chartbeat.com',
    'taboola.com',
    'outbrain.com',
    'criteo.com',
    'criteo.net',
    'adnxs.com',
    'pubmatic.com',
    'rubiconproject.com',
    'openx.net',
    'casalemedia.com',
    'omtrdc.net',
    'demdex.net',
    '2mdn.net',
    'adsrvr.org',
    'adform.net',
    'adsafeprotected.com',
    'moatads.com',
    'doubleverify.com',
    'fbcdn.net',
    'cdninstagram.com',
    'twimg.com',
    'licdn.com',
    'vimeocdn.com',
    'ads-twitter.com',
    'analytics.twitter.com',
    'analytics.tiktok.com',
    'byteoversea.com',
    'ibytedtos.com',
    'tiktokv.com',
    'tiktokcdn.com',
    'branch.io',
    'adjust.com',
    'appsflyer.com',
    'app-measurement.com',
    'crashlytics.com',
    'firebaseio.com',
    'onesignal.com',
    'pusher.com',
    'pusherapp.com',
    'pubnub.com',
    'intercom.io',
    'intercomcdn.com',
    'crisp.chat',
    'tawk.to',
    'freshchat.com',
    'zdassets.com',
    'recaptcha.net',
    'hcaptcha.com',
    'challenges.cloudflare.com',
    'cloudflareinsights.com',
    'cdnjs.cloudflare.com',
    'ajax.cloudflare.com',
    'jsdelivr.net',
    'unpkg.com',
    'bootstrapcdn.com',
    'fontawesome.com',
    'typekit.net',
    'gravatar.com',
    'akamaized.net',
    'akamaihd.net',
    'akamai.net',
    'cloudfront.net',
    'fastly.net',
    'fastlylb.net',
    'edgekey.net',
    'edgesuite.net',
    'edgecastcdn.net',
    'hwcdn.net',
    'stackpathdns.com',
    'bunnycdn.com',
    'b-cdn.net',
    'kxcdn.com',
    'steamstatic.com',
    'discordapp.net',
    'rbxcdn.com',
    'robloxcdn.com',
    'telegram-cdn.org',
    'telesco.pe',
    'githubassets.com',
    'scdn.co',
    'spotifycdn.com',
    'ttvnw.net',
    'jtvnw.net',
    'nflxvideo.net',
    'nflximg.net',
    'nflxext.com',
    'yektanet.com',
    'tapsell.ir',
    'najva.com',
    'mediaad.org',
    'sabavision.com',
    'adivery.ir',
    'kaprila.com',
    'sanjagh.com',
    'pushe.co',
    'chabok.io',
    'magnetadservices.com',
    'anetwork.ir',
    'adnegah.net',
    'clickyab.com',
    'metrix.ir',
    'raychat.io',
    'goftino.com',
    'imber.live',
  };

  static const Set<String> _ignoredSubdomainPrefixes = <String>{
    'ad',
    'ads',
    'adserver',
    'adservice',
    'analytics',
    'telemetry',
    'metrics',
    'metric',
    'stat',
    'stats',
    'tracking',
    'tracker',
    'track',
    'pixel',
    'pixels',
    'beacon',
    'beacons',
    'log',
    'logs',
    'logging',
    'crash',
    'crashlytics',
    'events',
    'event',
    'ocsp',
    'ocsp2',
    'crl',
    'aia',
    'pki',
    'safebrowsing',
    'safebrowsing-cache',
    'stun',
    'stun1',
    'stun2',
    'stun3',
    'stun4',
    'turn',
    'favicon',
    'favicons',
    'clients',
    'clients1',
    'clients2',
    'clients3',
    'clients4',
    'clients5',
    'clients6',
    'update',
    'updates',
    'updater',
    'autoupdate',
    'push',
    'fcm',
    'mtalk',
    'ntp',
    'tiles',
    'contile',
    'spocs',
    'detectportal',
    'captive',
    'connectivitycheck',
    'fonts',
    'font',
    'img',
    'imgs',
    'image',
    'images',
    'thumb',
    'thumbs',
    'avatar',
    'avatars',
    'static',
    'static1',
    'static2',
    'static3',
    'assets',
    'asset',
    'cdn',
    'cdn1',
    'cdn2',
    'cdn3',
    'cdn4',
    'api',
    'collector',
    'ingest',
    'reporting',
    'diag',
    'diagnostics',
  };

  static const Set<String> _preservedWebAppSubdomains = <String>{
    'mail.google.com',
    'docs.google.com',
    'drive.google.com',
    'translate.google.com',
    'maps.google.com',
    'gemini.google.com',
    'music.youtube.com',
    'studio.youtube.com',
    'web.telegram.org',
    'web.whatsapp.com',
    'web.eitaa.com',
    'web.shad.ir',
    'web.rubika.ir',
    'web.bale.ai',
    'gist.github.com',
  };

  static const Set<String> _multiPartSiteSuffixes = <String>{
    'co.uk',
    'org.uk',
    'ac.uk',
    'gov.uk',
    'co.ir',
    'ac.ir',
    'org.ir',
    'net.ir',
    'gov.ir',
    'sch.ir',
    'com.tr',
    'com.au',
    'com.br',
    'co.jp',
    'co.kr',
    'com.cn',
    'github.io',
    'pages.dev',
    'vercel.app',
    'netlify.app',
    'herokuapp.com',
    'workers.dev',
  };

  static final RegExp _domainLabelPattern = RegExp(
    r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$',
  );

  static bool _matchesHostSuffix(String host, String suffix) {
    return host == suffix || host.endsWith('.$suffix');
  }

  /// پاکسازی و نرمال سازی دامنه مشاهده شده؛ مسیر و query کامل URL در دسترس نیست.
  static String normalizeObservedSite(String raw) => _cleanObservedHost(raw);

  static String _cleanObservedHost(String raw) {
    String h = raw.trim().toLowerCase();
    if (h.isEmpty) return '';
    if (h.contains('://')) {
      h = Uri.tryParse(h)?.host.toLowerCase() ?? h;
    } else if (h.contains('/')) {
      h = h.split('/').first;
    }
    if (h.startsWith('[') && h.contains(']')) {
      h = h.substring(1, h.indexOf(']'));
    } else {
      h = h.replaceAll(RegExp(r':\d+$'), '');
    }
    h = h.replaceAll(RegExp(r'^\.+|\.+$'), '');
    if (h.startsWith('www.') && h.length > 5) {
      h = h.substring(4);
    }
    if (h.isEmpty ||
        _ignoredObservedHosts.contains(h) ||
        h.endsWith('.local') ||
        h.endsWith('.arpa') ||
        h.endsWith('.internal') ||
        h.endsWith('.lan')) {
      return '';
    }
    if (InternetAddress.tryParse(h) != null) {
      return '';
    }
    if (!_domainLabelPattern.hasMatch(h)) return '';
    for (final String suffix in _ignoredObservedHostSuffixes) {
      if (_matchesHostSuffix(h, suffix)) return '';
    }

    final List<String> parts = h.split('.');
    if (parts.length >= 3 && _ignoredSubdomainPrefixes.contains(parts.first)) {
      return '';
    }

    String normalized = h;
    if (!_preservedWebAppSubdomains.contains(h) && parts.length >= 3) {
      final String tail2 = '${parts[parts.length - 2]}.${parts.last}';
      if (_multiPartSiteSuffixes.contains(tail2)) {
        normalized = parts.length >= 4
            ? '${parts[parts.length - 3]}.$tail2'
            : h;
      } else {
        normalized = tail2;
      }
    }
    return normalized.length > 180 ? normalized.substring(0, 180) : normalized;
  }

  static const Set<String> _browserProcesses = <String>{
    'chrome.exe',
    'msedge.exe',
    'firefox.exe',
    'brave.exe',
    'opera.exe',
    'opera_gx.exe',
    'vivaldi.exe',
    'arc.exe',
    'yandex.exe',
    'browser.exe',
    'tor.exe',
    'waterfox.exe',
    'librewolf.exe',
    'floorp.exe',
    'zen.exe',
    'thorium.exe',
    'chromium.exe',
    'maxthon.exe',
    'whale.exe',
    'centbrowser.exe',
    'iron.exe',
    'palemoon.exe',
    'basilisk.exe',
    'seamonkey.exe',
    'iexplore.exe',
    'safari.exe',
    'duckduckgo.exe',
    'com.android.chrome',
    'com.chrome.beta',
    'com.chrome.dev',
    'com.chrome.canary',
    'org.mozilla.firefox',
    'org.mozilla.firefox_beta',
    'org.mozilla.fenix',
    'org.mozilla.focus',
    'org.mozilla.klar',
    'com.sec.android.app.sbrowser',
    'com.sec.android.app.sbrowser.beta',
    'com.microsoft.emmx',
    'com.microsoft.emmx.beta',
    'com.microsoft.emmx.canary',
    'com.brave.browser',
    'com.brave.browser_beta',
    'com.brave.browser_nightly',
    'com.opera.browser',
    'com.opera.browser.beta',
    'com.opera.mini.native',
    'com.opera.gx',
    'com.opera.touch',
    'com.vivaldi.browser',
    'com.duckduckgo.mobile.android',
    'com.kiwibrowser.browser',
    'com.yandex.browser',
    'org.torproject.torbrowser',
    'com.ucmobile.intl',
    'com.mi.globalbrowser',
    'com.android.browser',
    'com.huawei.browser',
    'com.heytap.browser',
    'com.vivo.browser',
    'com.coloros.browser',
    'mark.via.gp',
    'org.cromite.cromite',
    'app.vanadium.browser',
    'acr.browser.barebones',
    'com.ecosia.android',
    'com.qwant.liberty',
    'com.naver.whale',
    'com.mx.browser',
    'com.cloudmosa.puffinfree',
    'org.ungoogled.chromium.stable',
    'org.lineageos.jelly',
  };

  /// بررسی می کند پردازش مبدا مرورگر است تا دامنه گزارش فقط از اتصال های مرورگر بیاید.
  static bool isBrowserProcess(String raw) {
    final String cleaned = _cleanObservedProcess(raw);
    if (cleaned.isEmpty) return false;
    return _browserProcesses.contains(cleaned.toLowerCase());
  }

  static const Set<String> _ignoredSystemProcesses = <String>{
    'root',
    'system',
    'nobody',
    'shell',
    'radio',
    'media',
    'graphics',
    'bluetooth',
    'nfc',
    'wifi',
    'dns',
    'android',
    'svchost.exe',
    'svchost',
    'lsass.exe',
    'services.exe',
    'csrss.exe',
    'smss.exe',
    'wininit.exe',
    'spoolsv.exe',
    'dwm.exe',
    'fontdrvhost.exe',
    'audiodg.exe',
    'runtimebroker.exe',
    'searchhost.exe',
    'searchapp.exe',
    'searchindexer.exe',
    'searchprotocolhost.exe',
    'taskhostw.exe',
    'backgroundtaskhost.exe',
    'backgroundtransferhost.exe',
    'conhost.exe',
    'openconsole.exe',
    'compattelrunner.exe',
    'sihost.exe',
    'ctfmon.exe',
    'wmiprvse.exe',
    'trustedinstaller.exe',
    'tiworker.exe',
    'msiexec.exe',
    'smartscreen.exe',
    'winlogon.exe',
    'dashost.exe',
    'dllhost.exe',
    'werfault.exe',
    'wermgr.exe',
    'taskmgr.exe',
    'applicationframehost.exe',
    'shellexperiencehost.exe',
    'startmenuexperiencehost.exe',
    'textinputhost.exe',
    'lockapp.exe',
    'widgetservice.exe',
    'widgets.exe',
    'crossdeviceresume.exe',
    'phoneexperiencehost.exe',
    'yourphone.exe',
    'cortana.exe',
    'systemsettings.exe',
    'securityhealthsystray.exe',
    'securityhealthservice.exe',
    'msmpeng.exe',
    'nissrv.exe',
    'mpdefendercoreservice.exe',
    'sppsvc.exe',
    'vssvc.exe',
    'wuauclt.exe',
    'usoclient.exe',
    'musnotification.exe',
    'musnotificationux.exe',
    'mousocoreworker.exe',
    'waasmedicagent.exe',
    'consent.exe',
    'credentialuibroker.exe',
    'aggregatorhost.exe',
    'gamebar.exe',
    'gamebarftserver.exe',
    'gamingservices.exe',
    'gamingservicesnet.exe',
    'xboxpcappft.exe',
    'mdnsresponder.exe',
    'msedgewebview2.exe',
    'msedgeupdate.exe',
    'microsoftedgeupdate.exe',
    'googleupdate.exe',
    'googlecrashhandler.exe',
    'googlecrashhandler64.exe',
    'chrome_proxy.exe',
    'elevation_service.exe',
    'software_reporter_tool.exe',
    'crashpad_handler.exe',
    'crashhandler.exe',
    'officeclicktorun.exe',
    'officesvcmgr.exe',
    'sdxhelper.exe',
    'onedrive.sync.service.exe',
    'onedrivestandaloneupdater.exe',
    'filecoauth.exe',
    'dropboxupdate.exe',
    'adobearm.exe',
    'adobeipcbroker.exe',
    'acrotray.exe',
    'ccxprocess.exe',
    'coresync.exe',
    'cclibrary.exe',
    'nvtelemetrycontainer.exe',
    'nvdisplay.container.exe',
    'nvcontainer.exe',
    'rtkauduservice64.exe',
    'discordupdate.exe',
    'update.exe',
    'squirrel.exe',
    'steamservice.exe',
    'steamerrorreporter.exe',
    'epicwebhelper.exe',
    'unrealcefsubprocess.exe',
    'cefsharp.browsersubprocess.exe',
    'qtwebengineprocess.exe',
    'wscript.exe',
    'cscript.exe',
    'rundll32.exe',
    'regsvr32.exe',
    'bitsadmin.exe',
    'com.android.systemui',
    'com.android.settings',
    'com.android.keychain',
    'com.android.dynsystem',
    'com.android.inputdevices',
    'com.android.location.fused',
    'com.android.localtransport',
    'com.android.se',
    'com.android.server.telecom',
    'com.android.wallpaperbackup',
    'com.android.webview',
    'com.android.packageinstaller',
    'com.android.permissioncontroller',
    'com.google.android.gms',
    'com.google.android.gsf',
    'com.google.android.gsf.login',
    'com.google.android.webview',
    'com.google.android.trichromelibrary',
    'com.google.android.ext.services',
    'com.google.android.adservices.api',
    'com.google.android.ims',
    'com.google.android.configupdater',
    'com.google.android.partnersetup',
    'com.google.android.as',
    'com.google.android.as.oss',
    'com.google.android.apps.wellbeing',
    'com.google.android.tts',
    'com.google.android.setupwizard',
    'com.google.android.onetimeinitializer',
    'com.google.android.feedback',
    'com.google.android.projection.gearhead',
    'com.google.android.packageinstaller',
    'com.google.android.permissioncontroller',
    'com.android.providers.downloads',
    'com.android.providers.media',
    'com.android.providers.calendar',
    'com.android.providers.contacts',
    'com.android.networkstack',
    'com.android.networkstack.tethering',
    'com.android.captiveportallogin',
    'com.android.updater',
    'com.android.shell',
    'com.android.phone',
    'com.qualcomm.qti.telephonyservice',
    'com.miui.daemon',
    'com.samsung.android.mdx',
    'com.sec.spp.push',
    'com.wssyncmldm',
    'com.facebook.system',
    'com.facebook.appmanager',
    'com.facebook.services',
  };

  static const String ignoredProcessSentinel = '__UMBRELLA_IGNORE_PROCESS__';

  static const List<String> _ignoredSystemProcessPrefixes = <String>[
    'com.qualcomm.',
    'com.qti.',
    'com.mediatek.',
    'com.sprd.',
    'com.unisoc.',
    'com.android.internal.',
    'com.miui.',
    'com.xiaomi.joyose',
    'com.xiaomi.finddevice',
    'com.xiaomi.xmsf',
    'com.sec.android.',
    'com.samsung.android.',
    'com.huawei.android.',
    'com.heytap.mcs',
    'com.oplus.',
    'com.coloros.',
    'com.vivo.pushservice',
    'com.vivo.daemonservice',
  ];

  static const Map<String, String> _knownProcessNames = <String, String>{
    'chrome.exe': 'Google Chrome',
    'msedge.exe': 'Microsoft Edge',
    'firefox.exe': 'Mozilla Firefox',
    'brave.exe': 'Brave',
    'opera.exe': 'Opera',
    'opera_gx.exe': 'Opera GX',
    'vivaldi.exe': 'Vivaldi',
    'arc.exe': 'Arc Browser',
    'yandex.exe': 'Yandex Browser',
    'tor.exe': 'Tor Browser',
    'telegram.exe': 'Telegram',
    'unigram.exe': 'Unigram',
    'ayugram.exe': 'AyuGram',
    'kotatogram.exe': 'Kotatogram',
    'eitaa.exe': 'ایتا',
    'bale.exe': 'بله',
    'rubika.exe': 'روبیکا',
    'shad.exe': 'شاد',
    'soroush.exe': 'سروش پلاس',
    'igap.exe': 'آی گپ',
    'discord.exe': 'Discord',
    'whatsapp.exe': 'WhatsApp',
    'whatsapp.root.exe': 'WhatsApp',
    'signal.exe': 'Signal',
    'skype.exe': 'Skype',
    'ms-teams.exe': 'Microsoft Teams',
    'teams.exe': 'Microsoft Teams',
    'winstore.app.exe': 'Microsoft Store',
    'code.exe': 'Visual Studio Code',
    'vscodium.exe': 'VSCodium',
    'cursor.exe': 'Cursor',
    'windsurf.exe': 'Windsurf',
    'devenv.exe': 'Visual Studio',
    'idea64.exe': 'IntelliJ IDEA',
    'pycharm64.exe': 'PyCharm',
    'webstorm64.exe': 'WebStorm',
    'androidstudio64.exe': 'Android Studio',
    'studio64.exe': 'Android Studio',
    'git.exe': 'Git',
    'gh.exe': 'GitHub CLI',
    'docker desktop.exe': 'Docker Desktop',
    'com.docker.backend.exe': 'Docker Desktop',
    'chatgpt.exe': 'ChatGPT',
    'claude.exe': 'Claude',
    'spotify.exe': 'Spotify',
    'applemusic.exe': 'Apple Music',
    'itunes.exe': 'iTunes',
    'idman.exe': 'Internet Download Manager',
    'fdm.exe': 'Free Download Manager',
    'jdownloader2.exe': 'JDownloader 2',
    'steam.exe': 'Steam',
    'steamwebhelper.exe': 'Steam',
    'epicgameslauncher.exe': 'Epic Games',
    'battle.net.exe': 'Battle.net',
    'upc.exe': 'Ubisoft Connect',
    'eadesktop.exe': 'EA App',
    'riotclientservices.exe': 'Riot Client',
    'minecraft.exe': 'Minecraft',
    'robloxplayerbeta.exe': 'Roblox',
    'winrar.exe': 'WinRAR',
    '7zfm.exe': '7-Zip',
    'vlc.exe': 'VLC Media Player',
    'mpc-hc64.exe': 'MPC-HC',
    'potplayermini64.exe': 'PotPlayer',
    'obs64.exe': 'OBS Studio',
    'photoshop.exe': 'Adobe Photoshop',
    'illustrator.exe': 'Adobe Illustrator',
    'premiere pro.exe': 'Adobe Premiere Pro',
    'afterfx.exe': 'Adobe After Effects',
    'acrobat.exe': 'Adobe Acrobat',
    'winword.exe': 'Microsoft Word',
    'excel.exe': 'Microsoft Excel',
    'powerpnt.exe': 'Microsoft PowerPoint',
    'outlook.exe': 'Microsoft Outlook',
    'olk.exe': 'Microsoft Outlook',
    'onenote.exe': 'Microsoft OneNote',
    'onedrive.exe': 'Microsoft OneDrive',
    'googledrivefs.exe': 'Google Drive',
    'dropbox.exe': 'Dropbox',
    'anydesk.exe': 'AnyDesk',
    'teamviewer.exe': 'TeamViewer',
    'rustdesk.exe': 'RustDesk',
    'slack.exe': 'Slack',
    'zoom.exe': 'Zoom',
    'notion.exe': 'Notion',
    'obsidian.exe': 'Obsidian',
    'postman.exe': 'Postman',
    'insomnia.exe': 'Insomnia',
    'thunderbird.exe': 'Mozilla Thunderbird',
    'qbittorrent.exe': 'qBittorrent',
    'utorrent.exe': 'uTorrent',
    'winscp.exe': 'WinSCP',
    'putty.exe': 'PuTTY',
    'filezilla.exe': 'FileZilla',
    'bitwarden.exe': 'Bitwarden',
    '1password.exe': '1Password',
    'keepass.exe': 'KeePass',
    'keepassxc.exe': 'KeePassXC',
    'windowsterminal.exe': 'Windows Terminal',
    'wt.exe': 'Windows Terminal',
    'powershell.exe': 'PowerShell',
    'pwsh.exe': 'PowerShell',
    'explorer.exe': 'Windows Explorer',
    'com.instagram.android': 'Instagram',
    'com.instagram.lite': 'Instagram Lite',
    'org.telegram.messenger': 'Telegram',
    'org.telegram.messenger.web': 'Telegram',
    'org.thunderdog.challegram': 'Telegram X',
    'com.whatsapp': 'WhatsApp',
    'com.whatsapp.w4b': 'WhatsApp Business',
    'org.thoughtcrime.securesms': 'Signal',
    'com.android.chrome': 'Google Chrome',
    'org.mozilla.firefox': 'Mozilla Firefox',
    'com.brave.browser': 'Brave',
    'com.opera.browser': 'Opera',
    'com.opera.gx': 'Opera GX',
    'com.microsoft.emmx': 'Microsoft Edge',
    'com.duckduckgo.mobile.android': 'DuckDuckGo',
    'com.sec.android.app.sbrowser': 'Samsung Internet',
    'com.google.android.youtube': 'YouTube',
    'com.google.android.apps.youtube.music': 'YouTube Music',
    'com.spotify.music': 'Spotify',
    'com.zhiliaoapp.musically': 'TikTok',
    'com.ss.android.ugc.trill': 'TikTok',
    'com.discord': 'Discord',
    'com.linkedin.android': 'LinkedIn',
    'com.twitter.android': 'X',
    'com.reddit.frontpage': 'Reddit',
    'com.pinterest': 'Pinterest',
    'com.snapchat.android': 'Snapchat',
    'com.google.android.gm': 'Gmail',
    'com.google.android.apps.docs': 'Google Drive',
    'com.google.android.apps.photos': 'Google Photos',
    'com.google.android.apps.maps': 'Google Maps',
    'com.google.android.apps.translate': 'Google Translate',
    'com.openai.chatgpt': 'ChatGPT',
    'com.anthropic.claude': 'Claude',
    'com.google.android.apps.bard': 'Gemini',
    'com.android.vending': 'Google Play',
    'com.sec.android.app.samsungapps': 'Galaxy Store',
    'com.farsitel.bazaar': 'کافه بازار',
    'ir.mservices.market': 'مایکت',
    'ir.eitaa.messenger': 'ایتا',
    'ir.nasim': 'بله',
    'app.rbmain.a': 'روبیکا',
    'com.rubika.android': 'روبیکا',
    'ir.medu.shad': 'شاد',
    'ir.soroush.messenger': 'سروش پلاس',
    'net.igap.android': 'آی گپ',
    'ir.igap.android': 'آی گپ',
    'ir.gap.messenger': 'گپ',
    'ir.resaneh1.iptv': 'تلوبیون',
    'com.aparat': 'آپارات',
    'com.filimo.app': 'فیلیمو',
    'com.shatelland.namava': 'نماوا',
    'cab.snapp.passenger': 'اسنپ',
    'cab.snapp.driver': 'اسنپ رانندگان',
    'com.zoodfood.android': 'اسنپ فود',
    'ir.tapsi.passenger': 'تپسی',
    'tap30.passenger': 'تپسی',
    'org.rajman.neshan.traffic.tehran.navigator': 'نشان',
    'ir.balad': 'بلد',
    'ir.alibaba': 'علی بابا',
    'ir.mrbilit.app': 'مستر بلیط',
    'ir.divar': 'دیوار',
    'com.sheypoor.mobile': 'شیپور',
    'com.digikala': 'دیجی کالا',
    'com.basalam.app': 'باسلام',
    'ir.torob': 'ترب',
    'ir.blubank.app': 'بلوبانک',
    'com.fcp.up': 'آپ',
    'ir.asanpardakht.android': 'آسان پرداخت',
    'ir.nobitex.app': 'نوبیتکس',
    'ir.wallex.app': 'والکس',
    'ir.bitpin.app': 'بیت پین',
    'ir.mci.ecareapp': 'همراه من',
    'com.mtnirancell': 'ایرانسل من',
    'ir.taaghche': 'طاقچه',
    'com.fidibo': 'فیدیبو',
    'com.varzesh3': 'ورزش سه',
    'com.anydesk.anydeskandroid': 'AnyDesk',
    'com.carriez.flutter_hbb': 'RustDesk',
    'com.valvesoftware.android.steam.community': 'Steam',
    'com.supercell.clashroyale': 'Clash Royale',
    'com.supercell.clashofclans': 'Clash of Clans',
    'com.tencent.ig': 'PUBG Mobile',
    'com.activision.callofduty.shooter': 'Call of Duty Mobile',
  };

  static final RegExp _numericOnly = RegExp(r'^\d+$');
  static final RegExp _androidPkgPattern = RegExp(
    r'^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)+$',
    caseSensitive: false,
  );

  static String _androidPackageFromPath(String rawPath) {
    final String normalizedPath = rawPath.replaceAll('\\', '/');
    final String lowerPath = normalizedPath.toLowerCase();
    if (!lowerPath.endsWith('.apk') && !lowerPath.contains('/data/app/')) {
      return '';
    }
    final List<String> segments = normalizedPath.split('/');
    for (final String rawSegment in segments.reversed) {
      final String segment = rawSegment.trim();
      if (segment.isEmpty) continue;
      final String candidate = segment.replaceFirst(
        RegExp(r'-(?:[a-z0-9_=]{4,}|[0-9]+)$', caseSensitive: false),
        '',
      );
      if (const <String>{
        'base.apk',
        'split_config.apk',
        'app_process',
        'app_process32',
        'app_process64',
        'zygote',
        'zygote64',
      }.contains(candidate.toLowerCase())) {
        continue;
      }
      if (_androidPkgPattern.hasMatch(candidate.toLowerCase())) {
        return candidate;
      }
    }
    return '';
  }

  static String processIdentity(String raw) =>
      _cleanObservedProcess(raw).toLowerCase();

  static bool sameProcess(String first, String second) {
    final String firstId = processIdentity(first);
    final String secondId = processIdentity(second);
    return firstId.isNotEmpty && firstId == secondId;
  }

  /// هسته آمبرلا (مثل sing-box) بعد از مسیر یا نام بسته، نام کاربر یا شناسه
  /// کاربر را داخل پرانتز اضافه می کند: «com.app (com.app)» یا «C:\\x\\app.exe (User)».
  /// این پرانتز فقط برچسب است و نام واقعی را خراب می کند، پس قبل از پاک سازی حذف می شود.
  static final RegExp _trailingOwnerSuffix = RegExp(r'\s*\([^()]*\)\s*$');

  static String _stripOwnerSuffix(String raw) {
    final String stripped = raw.replaceFirst(_trailingOwnerSuffix, '').trim();
    return stripped.isEmpty ? raw.trim() : stripped;
  }

  static String _cleanObservedProcess(String raw) {
    String p = _stripOwnerSuffix(raw);
    if (p.isEmpty) return '';
    if (p.contains('\\') || p.contains('/')) {
      final String packageFromPath = _androidPackageFromPath(p);
      if (packageFromPath.isNotEmpty) {
        p = packageFromPath;
      } else {
        p = p.replaceAll('\\', '/').split('/').last;
      }
    }
    p = p.trim();
    if (p.isEmpty || _numericOnly.hasMatch(p)) return '';
    if (const <String>{
      'base.apk',
      'split_config.apk',
      'app_process',
      'app_process32',
      'app_process64',
      'zygote',
      'zygote64',
    }.contains(p.toLowerCase())) {
      return '';
    }
    if (InternetAddress.tryParse(p.replaceAll('[', '').replaceAll(']', '')) !=
        null) {
      return '';
    }
    if (p.contains(':') && !p.contains(' ')) {
      final int idx = p.indexOf(':');
      final String base = p.substring(0, idx).trim();
      if (base.contains('.')) {
        p = base;
      }
    }
    final String lower = p.toLowerCase();
    if (lower == 'sing-box' ||
        lower.startsWith('sing-box.') ||
        lower == 'umbrella' ||
        lower.startsWith('umbrella.') ||
        lower.startsWith('umbrellacore') ||
        lower.startsWith('umbrella_vpn') ||
        lower.startsWith('umbrella-vpn') ||
        lower.startsWith('hiddify') ||
        lower.startsWith('clash') ||
        lower.startsWith('mihomo') ||
        lower.startsWith('xray') ||
        lower == 'ir.umbrella.vpn' ||
        _ignoredSystemProcesses.contains(lower)) {
      return '';
    }
    if (!_knownProcessNames.containsKey(lower) &&
        !_browserProcesses.contains(lower) &&
        _ignoredSystemProcessPrefixes.any(lower.startsWith)) {
      return '';
    }
    return p.length > 120 ? p.substring(0, 120) : p;
  }

  /// نام دقیق برنامه برای رصد کاربران.
  ///
  /// فقط نامی برمی گرداند که از خود سیستم عامل خوانده شده یا در فهرست نام های
  /// شناخته شده آمده است. هیچ حدسی از روی نام پکیج یا نام فایل اجرایی ساخته
  /// نمی شود، چون ربات تلگرام نام پکیج خام را به عنوان نام برنامه نشان می داد.
  /// خروجی خالی یعنی نام دقیق معلوم نیست و آن مورد ثبت نمی شود.
  static String exactProcessLabel(
    String raw, {
    Map<String, String> resolvedLabels = const <String, String>{},
  }) {
    final String cleaned = _cleanObservedProcess(raw);
    if (cleaned.isEmpty) return '';
    final String lower = cleaned.toLowerCase();
    final String? resolved = resolvedLabels[cleaned] ?? resolvedLabels[lower];
    if (resolved != null) {
      final String candidate = resolved.trim();
      final String candLow = candidate.toLowerCase();
      if (candidate.isNotEmpty &&
          candidate != ignoredProcessSentinel &&
          candLow != lower &&
          !candLow.contains('webview2') &&
          !candLow.contains('telemetry') &&
          !candLow.contains('crashpad') &&
          !candLow.contains('software reporter')) {
        return candidate.length > 120 ? candidate.substring(0, 120) : candidate;
      }
    }
    return _knownProcessNames[lower] ?? '';
  }

  /// تبدیل نام خام فرایند یا شناسه بسته به نام خوانای نرم افزار یا اپلیکیشن.
  static String friendlyProcessName(
    String raw, {
    Map<String, String> resolvedLabels = const <String, String>{},
  }) {
    final String cleaned = _cleanObservedProcess(raw);
    if (cleaned.isEmpty) return '';
    final String lower = cleaned.toLowerCase();

    final String? directResolved =
        resolvedLabels[cleaned] ?? resolvedLabels[lower];
    if (directResolved != null && directResolved.trim().isNotEmpty) {
      final String candidate = directResolved.trim();
      final String candLow = candidate.toLowerCase();
      if (candidate == ignoredProcessSentinel ||
          candLow.contains('webview2') ||
          candLow.contains('telemetry') ||
          candLow.contains('crashpad') ||
          candLow.contains('software reporter')) {
        return '';
      }
      if (candLow != lower) {
        return candidate.length > 120 ? candidate.substring(0, 120) : candidate;
      }
    }

    final String? mapped = _knownProcessNames[lower];
    if (mapped != null) return mapped;

    if (lower.endsWith('.exe') && cleaned.length > 4) {
      final String base = cleaned.substring(0, cleaned.length - 4).trim();
      if (base.isEmpty || _numericOnly.hasMatch(base)) return '';
      final List<String> words = base
          .split(RegExp(r'[_\-]+'))
          .where((String w) => w.isNotEmpty)
          .map((String w) =>
              w.length == 1 ? w.toUpperCase() : '${w[0].toUpperCase()}${w.substring(1)}')
          .toList();
      final String title = words.join(' ');
      return title.length > 120 ? title.substring(0, 120) : title;
    }

    if (_androidPkgPattern.hasMatch(lower)) {
      const Set<String> skipTokens = <String>{
        'com',
        'org',
        'net',
        'ir',
        'io',
        'app',
        'me',
        'cab',
        'tv',
        'us',
        'co',
        'dev',
        'chat',
        'ai',
        'xyz',
        'pro',
        'android',
        'mobile',
        'messenger',
        'in',
        'uk',
        'de',
        'fr',
        'es',
        'it',
        'nl',
        'br',
        'ru',
        'cn',
        'jp',
        'kr',
        'au',
        'ca',
        'mx',
        'id',
        'sg',
        'tr',
        'pl',
        'se',
        'no',
        'dk',
        'fi',
        'ua',
        'za',
        'eu',
        'be',
        'at',
        'ch',
        'tw',
        'th',
        'vn',
        'ar',
        'cl',
        'client',
        'apps',
        'google',
      };
      final List<String> parts = lower
          .split('.')
          .where((String part) => part.isNotEmpty && !skipTokens.contains(part))
          .take(2)
          .map((String part) => part
              .split('_')
              .where((String w) => w.isNotEmpty)
              .map((String w) =>
                  w.length == 1 ? w.toUpperCase() : '${w[0].toUpperCase()}${w.substring(1)}')
              .join(' '))
          .where((String s) => s.isNotEmpty)
          .toList();
      if (parts.isNotEmpty) {
        final String label = parts.join(' ');
        return label.length > 120 ? label.substring(0, 120) : label;
      }
    }

    return cleaned;
  }

  /// انتخاب خروجی فعال یک گروه (`selector`) در رابط کلش هسته و بستن اتصال های
  /// قبلی روی مسیر کهنه تا تغییر `selectionMode` در لحظه اثر کند.
  static Future<bool> selectOutbound(
    String groupTag,
    String targetTag, {
    int port = AppConfig.coreClashPort,
    String secret = AppConfig.coreClashSecret,
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    if (port <= 0 ||
        port > 65535 ||
        groupTag.trim().isEmpty ||
        targetTag.trim().isEmpty) {
      return false;
    }
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    client.findProxy = (Uri _) => 'DIRECT';
    try {
      final String encoded = Uri.encodeComponent(groupTag);
      final Uri uri = Uri.parse('http://127.0.0.1:$port/proxies/$encoded');
      final HttpClientRequest request =
          await client.putUrl(uri).timeout(timeout);
      request.followRedirects = false;
      if (secret.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $secret');
      }
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(<String, String>{'name': targetTag})));
      final HttpClientResponse response =
          await request.close().timeout(timeout);
      await response.drain<void>().timeout(
            const Duration(milliseconds: 300),
            onTimeout: () {},
          );
      return response.statusCode == 204 || response.statusCode == 200;
    } on Exception {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// بستن یک اتصال خاص در هسته (برای قطع فوری لینک یا دامنه تروجانی).
  static Future<bool> closeConnection(
    String id, {
    int port = AppConfig.coreClashPort,
    String secret = AppConfig.coreClashSecret,
    Duration timeout = const Duration(milliseconds: 800),
  }) async {
    final String cleanId = id.trim();
    if (cleanId.isEmpty || port <= 0 || port > 65535) {
      return false;
    }
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    client.findProxy = (Uri _) => 'DIRECT';
    try {
      final Uri uri = Uri.parse(
        'http://127.0.0.1:$port/connections/${Uri.encodeComponent(cleanId)}',
      );
      final HttpClientRequest request =
          await client.deleteUrl(uri).timeout(timeout);
      request.followRedirects = false;
      if (secret.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $secret');
      }
      final HttpClientResponse response =
          await request.close().timeout(timeout);
      await response.drain<void>().timeout(
            const Duration(milliseconds: 300),
            onTimeout: () {},
          );
      return response.statusCode >= 200 && response.statusCode < 300;
    } on Exception {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// پارس خط JSON استریم `/logs` هسته (`sing-box` / `hiddify-core`) برای تشخیص
  /// لحظه ای اتصالات خروجی، مسدودسازی کنترل محتوا یا رد شدن DNS.
  static CoreLogEntry? parseCoreLogLine(String rawLine) {
    final String trimmed = rawLine.trim();
    if (trimmed.isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(trimmed);
      if (decoded is! Map) return null;
      final String level = '${decoded['type'] ?? ''}'.trim().toLowerCase();
      final String payload = '${decoded['payload'] ?? ''}'.trim();
      if (payload.isEmpty) return null;

      String connectionTag = '';
      final RegExpMatch? tagMatch =
          RegExp(r'^\[(\d+)\s+[^\]]+\]').firstMatch(payload);
      if (tagMatch != null) {
        connectionTag = tagMatch.group(1) ?? '';
      }

      String host = '';
      int port = 0;
      final RegExpMatch? connMatch = RegExp(
        r'connection to (?:https?://)?(\[[^\]]+\]|[a-zA-Z0-9._-]+)(?::(\d+))?',
        caseSensitive: false,
      ).firstMatch(payload);
      if (connMatch != null) {
        host = _cleanObservedHost(connMatch.group(1) ?? '');
        port = int.tryParse(connMatch.group(2) ?? '') ?? 0;
      }

      bool isDnsRejection = false;
      final String lower = payload.toLowerCase();
      if (lower.contains('dns:') &&
          (lower.contains('rejected') || lower.contains('refused'))) {
        isDnsRejection = true;
        if (host.isEmpty) {
          final RegExpMatch? dnsHostMatch = RegExp(
            r'\b([a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+)\.?(?:\s|$)',
          ).firstMatch(payload.split('dns:').last);
          if (dnsHostMatch != null) {
            host = _cleanObservedHost(dnsHostMatch.group(1) ?? '');
          }
        }
      }

      String matchedRuleHint = '';
      if (lower.contains('umbrella-filter-adult') ||
          lower.contains('filter-adult') ||
          lower.contains('category-porn')) {
        matchedRuleHint = 'adult';
      } else if (lower.contains('umbrella-filter-gambling') ||
          lower.contains('filter-gambling') ||
          lower.contains('category-betting')) {
        matchedRuleHint = 'gambling';
      } else if (lower.contains('umbrella-filter-custom')) {
        matchedRuleHint = 'custom';
      } else if (lower.contains('umbrella-filter-ads') ||
          lower.contains('filter-ads') ||
          lower.contains('filter-youtube-ads') ||
          lower.contains('category-ads')) {
        matchedRuleHint = 'ads';
      }

      final bool isBlockedEvent = isDnsRejection ||
          lower.contains('umbrella-block-page') ||
          lower.contains('-> reject') ||
          lower.contains('rejected:') ||
          lower.contains('outbound/block');

      return CoreLogEntry(
        level: level,
        payload: payload,
        connectionTag: connectionTag,
        host: host,
        port: port,
        isBlockedEvent: isBlockedEvent,
        isDnsRejection: isDnsRejection,
        matchedRuleHint: matchedRuleHint,
      );
    } on FormatException {
      return null;
    }
  }

  /// اتصال WebSocket به استریم `/logs` رابط کلش برای واکنش فوری به اتصالات
  /// تروجانی و کنترل محتوا روی لوکال بدون نوشتن لاگ روی دیسک.
  static Future<WebSocket?> openLogsStream({
    int port = AppConfig.coreClashPort,
    String secret = AppConfig.coreClashSecret,
    String level = 'info',
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (port <= 0 || port > 65535) return null;
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    client.findProxy = (Uri _) => 'DIRECT';
    try {
      final Uri uri = Uri(
        scheme: 'ws',
        host: '127.0.0.1',
        port: port,
        path: '/logs',
        queryParameters: <String, String>{'level': level},
      );
      final Map<String, dynamic> headers = <String, dynamic>{
        if (secret.isNotEmpty) 'Authorization': 'Bearer $secret',
      };
      final WebSocket socket = await WebSocket.connect(
        uri.toString(),
        headers: headers.isEmpty ? null : headers,
        customClient: client,
      ).timeout(timeout);
      client.close(force: false);
      return socket;
    } on Exception {
      client.close(force: true);
      return null;
    }
  }

  /// بستن تمام اتصال های باز در هسته تا قوانین تازه کنترل محتوا یا مسیریابی روی
  /// نشست های از قبل باز هم بی درنگ اعمال شوند.
  static Future<bool> closeAllConnections({
    int port = AppConfig.coreClashPort,
    String secret = AppConfig.coreClashSecret,
    Duration timeout = const Duration(milliseconds: 1000),
  }) async {
    if (port <= 0 || port > 65535) {
      return false;
    }
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    client.findProxy = (Uri _) => 'DIRECT';
    try {
      final Uri uri = Uri.parse('http://127.0.0.1:$port/connections');
      final HttpClientRequest request =
          await client.deleteUrl(uri).timeout(timeout);
      request.followRedirects = false;
      if (secret.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $secret');
      }
      final HttpClientResponse response =
          await request.close().timeout(timeout);
      await response.drain<void>().timeout(
            const Duration(milliseconds: 300),
            onTimeout: () {},
          );
      return response.statusCode >= 200 && response.statusCode < 300;
    } on Exception {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  static Future<Map<String, dynamic>?> _getJson({
    required String path,
    required int port,
    required String secret,
    required Duration timeout,
  }) async {
    if (port <= 0 || port > 65535) {
      return null;
    }
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    client.findProxy = (Uri _) => 'DIRECT';
    try {
      final Uri uri = Uri.parse('http://127.0.0.1:$port$path');
      final HttpClientRequest request =
          await client.getUrl(uri).timeout(timeout);
      request.followRedirects = false;
      if (secret.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $secret');
      }
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final HttpClientResponse response =
          await request.close().timeout(timeout);
      if (response.statusCode != 200) {
        await response.drain<void>().timeout(
              const Duration(milliseconds: 300),
              onTimeout: () {},
            );
        return null;
      }
      final List<int> bytes = <int>[];
      await for (final List<int> chunk in response.timeout(timeout)) {
        bytes.addAll(chunk);
        // Bound local control responses to 4 MB even for large subscriptions.
        if (bytes.length > 4 * 1024 * 1024) {
          return null;
        }
      }
      final Object? decoded = jsonDecode(
        utf8.decode(bytes, allowMalformed: true),
      );
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return decoded.map(
          (Object? k, Object? v) => MapEntry<String, dynamic>('$k', v),
        );
      }
      return null;
    } on Exception {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
