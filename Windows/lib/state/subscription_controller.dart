import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../core/app_config.dart';
import '../core/storage.dart';
import '../core/utils.dart';
import '../data/download_problem.dart';
import '../data/parsers.dart';
import '../data/emergency_feeds.dart';
import '../data/resilient_mirrors.dart';
import '../data/subscription_endpoints.dart';
import '../models/models.dart';
import '../platform/native.dart';
import '../platform/services.dart';
import '../vpn/core_fetch.dart';
import '../vpn/cores.dart';
import '../vpn/umbrella_core.dart';
import 'auth_controller.dart';
import '../vpn/anti_shutdown.dart';
import '../vpn/vpn_controller.dart';

class SourceState {
  SourceState({required this.source});

  final SubscriptionSource source;
  bool loading = false;
  bool loaded = false;
  String error = '';
  int count = 0;

  String body = '';

  SubscriptionMetadata? metadata;

  int lastStatus = 0;
  bool get unauthorized =>
      lastStatus == 401 || lastStatus == 403 || lastStatus == 404;
  DateTime? checkedAt;

  String get title => source.title;
  bool get personal => source.personal;
}

class SubscriptionController extends ChangeNotifier {
  SubscriptionController({
    required VpnController vpn,
    required AuthController auth,
    http.Client? client,
    bool? enableNativeTransport,
    CoreProvisioner? provisioner,
  }) : _vpn = vpn,
       _auth = auth,
       _injectedClient = client != null,
       _provisioner = provisioner,
       _enableNativeTransport =
           enableNativeTransport ?? (client == null && Platform.isWindows),
       _client = client ?? _createClient(direct: true),
       _proxyClient = client == null ? _createClient(direct: false) : null {
    _sources = <SourceState>[];
    _rebuildSources();
    _auth.addListener(_onAccountChanged);
    EmergencyFeeds.loadForFailover = loadEmergencyForFailover;
    scheduleMicrotask(_syncEmergencyFlag);
  }

  final CoreProvisioner? _provisioner;

  static http.Client _createClient({required bool direct}) {
    final HttpClient inner = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 15);
    inner.findProxy = direct
        ? (Uri _) => 'DIRECT'
        : HttpClient.findProxyFromEnvironment;
    return IOClient(inner);
  }

  final VpnController _vpn;
  final AuthController _auth;
  final bool _injectedClient;
  final bool _enableNativeTransport;
  final http.Client _client;
  final http.Client? _proxyClient;
  final AppLogger _log = AppLogger.instance;

  late List<SourceState> _sources;
  String _signature = '';
  String _lastAccountKey = '';

  String get _accountKey {
    final String uuid = _auth.account.uuid.trim();
    final String identity =
        uuid.isNotEmpty ? uuid : _auth.account.subscriptionUrl.trim();
    return AntiShutdown.ownerHash(identity);
  }
  String _personalFetchedFor = '';
  String _lastLoggedNodesSignature = '';
  Future<void>? _syncInFlight;
  String _syncSignature = '';
  bool _disposed = false;
  bool _emergencyEnabled = false;
  bool _emergencyLoading = false;
  int _emergencyGeneration = 0;
  String _emergencyError = '';
  int _emergencyUnavailableSources = 0;
  bool get emergencyEnabled => _auth.signedIn;
  DateTime? _emergencyFetchedAt;
  DateTime? _emergencyRefreshAttemptAt;
  Future<List<VpnNode>>? _emergencyInFlight;
  bool get emergencyLoading => _emergencyLoading;
  String get emergencyError => _emergencyError;
  int get emergencyUnavailableSources => _emergencyUnavailableSources;
  DateTime? get emergencyFetchedAt => _emergencyFetchedAt;
  List<VpnNode> get emergencyNodes => _vpn.emergencyNodes;

  void _syncEmergencyFlag() {
    if (_disposed) return;
    final bool enabled = emergencyEnabled;
    if (enabled == _emergencyEnabled) return;
    _emergencyEnabled = enabled;
    _emergencyGeneration++;
    _emergencyError = '';
    _emergencyUnavailableSources = 0;
    if (!enabled) {
      _emergencyLoading = false;
      _vpn.setEmergencyNodes(const <VpnNode>[], enabled: false);
      notifyListeners();
      return;
    }
    scheduleMicrotask(() => unawaited(loadEmergencyForFailover()));
    scheduleMicrotask(() => unawaited(refreshEmergencyIfStale()));
  }

  Future<List<VpnNode>> loadEmergencyForFailover() async {
    if (_disposed || !emergencyEnabled) return const <VpnNode>[];
    if (_vpn.emergencyNodes.isNotEmpty &&
        !ResilientMirrors.isStale(
          _emergencyFetchedAt,
          ResilientMirrors.emergencyCacheMaxAge,
        )) {
      return _vpn.emergencyNodes;
    }
    final ({List<VpnNode> nodes, DateTime? fetchedAt}) cached =
        _readStoredEmergency();
    if (cached.nodes.isNotEmpty &&
        !ResilientMirrors.isStale(
          cached.fetchedAt,
          ResilientMirrors.emergencyCacheMaxAge,
        )) {
      _emergencyFetchedAt = cached.fetchedAt;
      _emergencyError = '';
      _emergencyUnavailableSources = 0;
      _vpn.setEmergencyNodes(cached.nodes, enabled: true);
      notifyListeners();
      return cached.nodes;
    }
    final List<VpnNode> fetched = await _fetchEmergency();
    if (fetched.isNotEmpty) {
      return fetched;
    }
    if (cached.nodes.isNotEmpty) {
      _emergencyFetchedAt = cached.fetchedAt;
      _vpn.setEmergencyNodes(cached.nodes, enabled: true);
      notifyListeners();
      return cached.nodes;
    }
    return _vpn.emergencyNodes;
  }

  Future<void> refreshEmergencyIfStale() async {
    if (_disposed || !emergencyEnabled || _emergencyInFlight != null) {
      return;
    }
    final DateTime? fetchedAt =
        _emergencyFetchedAt ?? _readStoredEmergencyMeta().fetchedAt;
    if (!ResilientMirrors.isStale(
      fetchedAt,
      ResilientMirrors.emergencyCacheMaxAge,
    )) {
      return;
    }
    if (ResilientMirrors.isStale(
          _emergencyRefreshAttemptAt,
          ResilientMirrors.emergencyRefreshRetryInterval,
        ) ==
        false) {
      return;
    }
    await _fetchEmergency(refreshConfigFirst: true);
  }

  Future<List<VpnNode>> _fetchEmergency({
    bool refreshConfigFirst = false,
  }) {
    final Future<List<VpnNode>>? active = _emergencyInFlight;
    if (active != null) {
      return active;
    }
    final Future<List<VpnNode>> run = _performEmergencyFetch(
      refreshConfigFirst: refreshConfigFirst,
    );
    _emergencyInFlight = run;
    return run.whenComplete(() {
      if (identical(_emergencyInFlight, run)) {
        _emergencyInFlight = null;
      }
    });
  }

  Future<List<VpnNode>> _performEmergencyFetch({
    required bool refreshConfigFirst,
  }) async {
    if (_disposed || !emergencyEnabled) return const <VpnNode>[];
    final int generation = ++_emergencyGeneration;
    _emergencyRefreshAttemptAt = DateTime.now();
    _emergencyLoading = true;
    notifyListeners();
    if (refreshConfigFirst) {
      await _auth.gateway
          .fetchResilienceConfig()
          .catchError((Object _) => <String, dynamic>{});
    }
    if (_disposed || !emergencyEnabled) {
      _emergencyLoading = false;
      return const <VpnNode>[];
    }
    ResilienceConfig config = ResilientMirrors.loadPersisted();
    EmergencyFeedResult result = await EmergencyFeeds.fetchFirst(
      _client,
      configured: config.emergencyUrls,
    );
    if (result.nodes.isEmpty && !refreshConfigFirst && !_disposed) {
      await _auth.gateway
          .fetchResilienceConfig()
          .catchError((Object _) => <String, dynamic>{});
      config = ResilientMirrors.loadPersisted();
      if (config.emergencyUrls.isNotEmpty && emergencyEnabled) {
        result = await EmergencyFeeds.fetchFirst(
          _client,
          configured: config.emergencyUrls,
        );
      }
    }
    if (_disposed) return result.nodes;
    _emergencyLoading = false;
    if (generation != _emergencyGeneration || !emergencyEnabled) {
      notifyListeners();
      return _vpn.emergencyNodes;
    }
    _emergencyUnavailableSources = result.unavailableSources;
    if (result.nodes.isEmpty || result.body.isEmpty) {
      _emergencyError = result.error.isNotEmpty
          ? result.error
          : 'هیچ مسیر اضطراری سازگاری دریافت نشد.';
      notifyListeners();
      return const <VpnNode>[];
    }
    final List<VpnNode> nodes = _dedupeEmergencyNodes(result.nodes);
    final DateTime fetchedAt = DateTime.now();
    _emergencyFetchedAt = fetchedAt;
    _emergencyError = '';
    _vpn.setEmergencyNodes(nodes, enabled: true);
    _persistEmergency(body: result.body, sourceUrl: result.sourceUrl, at: fetchedAt);
    notifyListeners();
    return nodes;
  }

  static List<VpnNode> _dedupeEmergencyNodes(List<VpnNode> nodes) {
    final Set<String> seen = <String>{};
    final List<VpnNode> out = <VpnNode>[];
    for (final VpnNode node in nodes) {
      final String key = node.raw.trim();
      if (key.isEmpty || !seen.add(key)) {
        continue;
      }
      out.add(node);
      if (out.length >= 400) {
        break;
      }
    }
    return out;
  }

  static const String _emergencyMetaKey = 'emergency.feed.meta.v2';
  static const String _emergencyFileName = 'emergency-feed.v2.txt';
  static const String _emergencyLegacyVersionKey =
      'emergency.feed.version.v1';
  static const String _emergencyLegacyFileName = 'emergency-feed.v1.txt';

  ({DateTime? fetchedAt, String sourceUrl}) _readStoredEmergencyMeta() {
    final LocalStore store = LocalStore.instance;
    if (!store.isReady) {
      return (fetchedAt: null, sourceUrl: '');
    }
    final Map<String, dynamic> meta = store.readJson(_emergencyMetaKey);
    return (
      fetchedAt: JsonX.dateTime(meta['fetched_at']),
      sourceUrl: JsonX.text(meta['source_url']),
    );
  }

  ({List<VpnNode> nodes, DateTime? fetchedAt}) _readStoredEmergency() {
    final LocalStore store = LocalStore.instance;
    if (!store.isReady) {
      return (nodes: const <VpnNode>[], fetchedAt: null);
    }
    final String? text = store.readFileSync(_emergencyFileName);
    if (text != null && text.trim().isNotEmpty) {
      final List<VpnNode> nodes = _dedupeEmergencyNodes(
        EmergencyFeeds.parse(text, 0).nodes,
      );
      if (nodes.isNotEmpty) {
        return (nodes: nodes, fetchedAt: _readStoredEmergencyMeta().fetchedAt);
      }
    }
    final String? legacy = store.readFileSync(_emergencyLegacyFileName);
    if (legacy == null || legacy.trim().isEmpty) {
      return (nodes: const <VpnNode>[], fetchedAt: null);
    }
    final List<VpnNode> nodes = _dedupeEmergencyNodes(
      EmergencyFeeds.parse(legacy, 0).nodes,
    );
    return (nodes: nodes, fetchedAt: null);
  }

  void _persistEmergency({
    required String body,
    required String sourceUrl,
    required DateTime at,
  }) {
    final LocalStore store = LocalStore.instance;
    if (!store.isReady || body.trim().isEmpty) {
      return;
    }
    unawaited(
      store.writeFile(_emergencyFileName, body).then((_) async {
        await store.writeJson(_emergencyMetaKey, <String, dynamic>{
          'fetched_at': at.toUtc().toIso8601String(),
          'source_url': sourceUrl,
          'app_version': AppConfig.version,
        });
        await store.remove(_emergencyLegacyVersionKey);
        await store.deleteFile(_emergencyLegacyFileName);
      }),
    );
  }

  bool _needsLogin = false;
  bool get needsLogin => _needsLogin;

  List<SourceState> get sources => List<SourceState>.unmodifiable(_sources);

  List<SourceState> get personalSources =>
      _sources.where((SourceState item) => item.personal).toList();

  SourceState? get personalState {
    for (final SourceState state in personalSources) {
      if (state.source.format == SubscriptionFormat.xray) {
        return state;
      }
    }
    return personalSources.isEmpty ? null : personalSources.first;
  }

  bool get hasPersonal => personalSources.isNotEmpty;

  bool get personalLoading =>
      personalSources.any((SourceState item) => item.loading);

  int get totalNodes =>
      _sources.fold<int>(0, (int sum, SourceState item) => sum + item.count);

  bool _rebuildSources() {
    final List<SubscriptionSource> next = _auth.signedIn
        ? SubscriptionEndpoints.build(
            subscriptionUrl: _auth.account.subscriptionUrl,
            accountBase: _auth.account.accountBase,
            uuid: _auth.account.uuid,
          )
        : const <SubscriptionSource>[];
    final String signature = next
        .map((SubscriptionSource item) => '${item.id}|${item.url}')
        .join('\n');
    if (signature == _signature && _sources.length == next.length) {
      return false;
    }
    _signature = signature;
    _needsLogin = false;
    _personalFetchedFor = '';
    _lastLoggedNodesSignature = '';
    final Map<String, SourceState> previous = <String, SourceState>{
      for (final SourceState item in _sources) item.source.id: item,
    };
    _sources = next.map((SubscriptionSource source) {
      final SourceState? old = previous[source.id];
      if (old != null && old.source.url == source.url) {
        return old;
      }
      return SourceState(source: source);
    }).toList();
    return true;
  }

  void _onAccountChanged() {
    if (_disposed) {
      return;
    }
    final bool changed = _rebuildSources();
    _syncEmergencyFlag();
    if (!_auth.signedIn) {
      _lastAccountKey = '';
      unawaited(_vpn.clearLastGoodNodes());
      if (_vpn.nodes.isNotEmpty) {
        unawaited(_vpn.applyNodes(<VpnNode>[], measure: false));
      }
      if (changed) {
        notifyListeners();
      }
      return;
    }
    final String accountKey = _accountKey;
    _vpn.setCacheOwner(accountKey);
    if (changed) {
      final bool accountSwitched =
          _lastAccountKey.isNotEmpty && _lastAccountKey != accountKey;
      if (accountSwitched && _vpn.nodes.isNotEmpty) {
        unawaited(_vpn.applyNodes(<VpnNode>[], measure: false));
      }
      notifyListeners();
    }
    _lastAccountKey = accountKey;
    if (!hasPersonal || personalLoading) {
      return;
    }
    final String signature = personalSources
        .map((SourceState item) => item.source.url)
        .join('|');
    if (_personalFetchedFor == signature) {
      return;
    }
    _personalFetchedFor = signature;
    unawaited(syncPersonal());
  }

  Future<void> loadCached() async {
    await _vpn.bootstrap();
    if (!_auth.signedIn) {
      await _vpn.clearLastGoodNodes();
      if (_vpn.nodes.isNotEmpty) {
        await _vpn.applyNodes(<VpnNode>[], measure: false);
      }
      return;
    }
    _lastAccountKey = _accountKey;
    _vpn.setCacheOwner(_accountKey);
    if (_vpn.nodes.isEmpty) {
      await _vpn.restoreLastGoodNodes(_accountKey);
    }
    if (_vpn.nodes.isNotEmpty) {
      final Set<String> allowedIds = personalSources
          .map((SourceState item) => item.source.id)
          .toSet();
      final List<VpnNode> cleaned = _vpn.nodes
          .where((VpnNode node) => allowedIds.contains(node.sourceId))
          .map(
            (VpnNode node) =>
                node.disabled ? node.copyWith(disabled: false) : node,
          )
          .toList();
      if (cleaned.length != _vpn.nodes.length ||
          _vpn.nodes.any((VpnNode node) => node.disabled)) {
        await _vpn.applyNodes(cleaned, measure: false);
      }
      for (final SourceState state in personalSources) {
        final int count = _vpn.nodes
            .where((VpnNode node) => node.sourceId == state.source.id)
            .length;
        state.count = count;
        state.loaded = count > 0;
      }
      notifyListeners();
    }
  }

  Future<void> syncPersonal() {
    unawaited(refreshEmergencyIfStale());
    final Future<void>? active = _syncInFlight;
    if (active != null) {
      final String activeSignature = _syncSignature;
      return active.then((_) {
        if (!_disposed && _auth.signedIn && _signature != activeSignature) {
          return syncPersonal();
        }
      });
    }
    _syncSignature = _signature;
    final Future<void> run = _performSyncPersonal();
    _syncInFlight = run;
    return run.whenComplete(() {
      if (identical(_syncInFlight, run)) {
        _syncInFlight = null;
      }
    });
  }

  Future<void> _performSyncPersonal() async {
    if (!_auth.signedIn || _disposed) {
      return;
    }
    bool refreshedAccount = false;
    if (!hasPersonal) {
      await _auth.refreshAccount(silent: true);
      refreshedAccount = true;
      if (_rebuildSources() && !_disposed) {
        notifyListeners();
      }
    }
    List<SourceState> personal = personalSources;
    String syncSignature = _signature;
    if (personal.isEmpty) {
      _log.add(
        'برای این حساب هنوز نشانی اشتراک اختصاصی ثبت نشده است.',
        level: 'warning',
      );
      return;
    }

    _personalFetchedFor = personal
        .map((SourceState item) => item.source.url)
        .join('|');
    _BatchFetch batch = await _fetchMany(personal, logErrors: false);
    List<VpnNode> fetched = batch.nodes;

    if (!batch.settledSourceIds.contains(personal.first.source.id) &&
        _auth.signedIn &&
        !_disposed &&
        _signature == syncSignature) {
      final SourceState primary = personal.first;
      final List<VpnNode> viaGateway = await _tryFetchViaGateway(primary);
      if (viaGateway.isNotEmpty) {
        fetched = <VpnNode>[...fetched, ...viaGateway];
        batch.settledSourceIds.add(primary.source.id);
      }
    }

    if (fetched.isEmpty &&
        !refreshedAccount &&
        _auth.signedIn &&
        !_disposed &&
        _signature == syncSignature) {
      final String previousUrl = personal.first.source.url;
      await _auth.refreshAccount(silent: true);
      _rebuildSources();
      syncSignature = _signature;
      personal = personalSources;
      if (personal.isNotEmpty && personal.first.source.url != previousUrl) {
        _personalFetchedFor = personal
            .map((SourceState item) => item.source.url)
            .join('|');
        batch = await _fetchMany(personal, logErrors: false);
        fetched = batch.nodes;
        if (fetched.isEmpty && _auth.signedIn && !_disposed) {
          fetched = await _tryFetchViaGateway(personal.first);
        }
      }
    }

    if (_disposed || !_auth.signedIn || _signature != syncSignature) return;

    if (fetched.isEmpty) {
      if (_vpn.nodes.isEmpty) {
        await _vpn.restoreLastGoodNodes(_accountKey);
      }
      _needsLogin = personal.every((SourceState item) => item.unauthorized);
      final SourceState state = personal.first;
      if (!_auth.account.canConnect) {
        _log.add(
          'اشتراک به روز نشد: ${_auth.account.accessReason}',
          level: 'warning',
        );
      } else if (state.lastStatus == 404) {
        _log.add(
          'نشانی اشتراک این حساب در سرور پیدا نشد (کد ۴۰۴)؛ وضعیت بسته اشتراک را در حساب من بررسی کنید.',
          level: 'error',
        );
      } else if (state.lastStatus == 401 || state.lastStatus == 403) {
        _log.add(
          'دسترسی به نشانی اشتراک رد شد (کد ${Fa.num(state.lastStatus)}).',
          level: 'error',
        );
      } else if (state.lastStatus >= 200 && state.lastStatus < 300) {
        _log.add(
          'اشتراک شما هنوز سرور فعالی ندارد؛ در صورت نداشتن بسته فعال از بخش حساب من اشتراک تهیه کنید.',
          level: 'warning',
        );
      } else {
        final String detail = state.error.isNotEmpty
            ? state.error
            : 'سرور اشتراک پاسخ نداد.';
        _log.add(detail, level: 'error');
      }
      if (!_disposed) {
        notifyListeners();
      }
      return;
    }

    _needsLogin = false;
    _vpn.setCacheOwner(_accountKey);
    final int uniqueCount = await _applyNodes(
      fetched,
      refreshedSourceIds: batch.settledSourceIds,
    );
    if (!_disposed) {
      notifyListeners();
    }
    if (uniqueCount > 0) {
      final List<String> ids =
          _vpn.nodes.map((VpnNode item) => item.id).toList()..sort();
      final String nodesSignature = '$uniqueCount:${ids.join(',')}';
      if (nodesSignature != _lastLoggedNodesSignature) {
        _lastLoggedNodesSignature = nodesSignature;
        _log.add(
          'اشتراک کاربر به روز شد: ${Fa.num(uniqueCount)} مسیر آماده اتصال.',
        );
      }
    }
  }

  Future<List<VpnNode>> _tryFetchViaGateway(SourceState state) async {
    state.loading = true;
    if (!_disposed) {
      notifyListeners();
    }
    try {
      final String? content = await _auth.fetchSubscriptionViaGateway();
      if (content == null || content.trim().isEmpty) {
        state.loading = false;
        return const <VpnNode>[];
      }
      final ParseReport report = SubscriptionParser.parseAuto(
        content,
        state.source.id,
      );
      if (report.nodes.isEmpty) {
        state.loading = false;
        return const <VpnNode>[];
      }
      state
        ..loading = false
        ..loaded = true
        ..lastStatus = 200
        ..body = content
        ..count = report.count
        ..checkedAt = DateTime.now()
        ..error = '';
      return report.nodes;
    } on Object {
      state.loading = false;
      return const <VpnNode>[];
    }
  }

  Future<_BatchFetch> _fetchMany(
    List<SourceState> items, {
    int concurrency = 3,
    bool logErrors = true,
    void Function(int done, int total)? onProgress,
  }) async {
    if (items.isEmpty) {
      return const _BatchFetch(<VpnNode>[], <String>{});
    }
    final List<ParseReport?> reports = List<ParseReport?>.filled(
      items.length,
      null,
    );
    final Set<String> settled = <String>{};
    int cursor = 0;
    int done = 0;
    final int workers = concurrency.clamp(1, items.length);

    Future<void> worker() async {
      while (!_disposed) {
        final int index = cursor++;
        if (index >= items.length) {
          return;
        }
        final SourceState state = items[index];
        final ParseReport? report = await _fetch(state, logErrors: logErrors);
        reports[index] = report;
        if (report != null && report.nodes.isNotEmpty) {
          settled.add(state.source.id);
        }
        done++;
        onProgress?.call(done, items.length);
      }
    }

    await Future.wait<void>(<Future<void>>[
      for (int i = 0; i < workers; i++) worker(),
    ]);
    final List<VpnNode> combined = <VpnNode>[
      for (final ParseReport? report in reports)
        if (report != null) ...report.nodes,
    ];
    return _BatchFetch(combined, settled);
  }

  Future<int> _applyNodes(
    List<VpnNode> fetched, {
    Set<String> refreshedSourceIds = const <String>{},
  }) async {
    final Set<String> currentIds = _sources
        .map((SourceState item) => item.source.id)
        .toSet();
    final Set<String> fetchedIds = fetched
        .map((VpnNode node) => node.id)
        .toSet();
    final List<VpnNode> keep = _vpn.nodes
        .where(
          (VpnNode node) =>
              currentIds.contains(node.sourceId) &&
              !refreshedSourceIds.contains(node.sourceId) &&
              !fetchedIds.contains(node.id),
        )
        .toList();
    final Set<String> seenIds = <String>{};
    final List<VpnNode> nextNodes = deduplicateNodes(<VpnNode>[
      for (final VpnNode node in <VpnNode>[...fetched, ...keep])
        if (seenIds.add(node.id)) node,
    ]);
    if (nextNodes.isEmpty) {
      _log.add('هیچ مسیر فعالی از اشتراک دریافت نشد.', level: 'warning');
      return 0;
    }
    await _vpn.applyNodes(nextNodes);
    return nextNodes.length;
  }

  static List<VpnNode> deduplicateNodes(List<VpnNode> nodes) {
    if (nodes.length <= 1) {
      return List<VpnNode>.of(nodes);
    }
    final Map<String, int> indexByKey = <String, int>{};
    final List<VpnNode> result = <VpnNode>[];

    for (final VpnNode node in nodes) {
      final String key = endpointIdentity(node);
      final int? existingIndex = indexByKey[key];
      if (existingIndex == null) {
        indexByKey[key] = result.length;
        result.add(node);
        continue;
      }
      final VpnNode existing = result[existingIndex];
      final bool preferIncoming =
          !_hasNativeShareLink(existing) && _hasNativeShareLink(node);
      final VpnNode winner = preferIncoming ? node : existing;
      final VpnNode other = preferIncoming ? existing : node;
      final int bestPing = winner.hasPing && other.hasPing
          ? (winner.pingMs <= other.pingMs ? winner.pingMs : other.pingMs)
          : (winner.hasPing ? winner.pingMs : other.pingMs);
      result[existingIndex] = winner.copyWith(
        favorite: winner.favorite || other.favorite,
        disabled: winner.disabled && other.disabled,
        pingMs: bestPing,
      );
    }
    return result;
  }

  static bool _hasNativeShareLink(VpnNode node) =>
      node.raw.trim().contains('://');

  static String _identityHeaders(
    Map<String, dynamic> params,
    String streamHost,
    String sni,
  ) {
    final Object? raw = params['headers'];
    if (raw == null) {
      return '';
    }
    Map<String, dynamic> headers;
    if (raw is Map) {
      headers = JsonX.asMap(raw);
    } else {
      headers = JsonX.asMap(JsonX.text(raw));
    }
    if (headers.isEmpty) {
      return JsonX.text(raw).trim();
    }
    final Map<String, dynamic> rest = <String, dynamic>{};
    for (final MapEntry<String, dynamic> entry in headers.entries) {
      final String key = entry.key.toLowerCase();
      final String value = JsonX.text(entry.value).trim().toLowerCase();
      if (key == 'host' && (value == streamHost || value == sni)) {
        continue;
      }
      rest[key] = value;
    }
    if (rest.isEmpty) {
      return '';
    }
    final List<String> keys = rest.keys.toList()..sort();
    return jsonEncode(<String, dynamic>{
      for (final String key in keys) key: rest[key],
    });
  }

  static String endpointIdentity(VpnNode node) {
    final Map<String, dynamic> p = node.params;
    String norm(Object? value) => JsonX.text(value).trim();
    String normLower(Object? value) => norm(value).toLowerCase();
    String firstOf(List<String> keys) {
      for (final String key in keys) {
        final String value = norm(p[key]);
        if (value.isNotEmpty) {
          return value;
        }
      }
      return '';
    }

    String transport = normLower(p['network']);
    if (transport.isEmpty) {
      final String type = normLower(p['type']);
      transport =
          const <String>{
            'tcp',
            'ws',
            'grpc',
            'http',
            'h2',
            'quic',
            'httpupgrade',
            'xhttp',
            'splithttp',
            'kcp',
            'mkcp',
            'raw',
          }.contains(type)
          ? type
          : 'tcp';
    }
    if (transport == 'raw') {
      transport = 'tcp';
    } else if (transport == 'h2') {
      transport = 'http';
    } else if (transport == 'splithttp') {
      transport = 'xhttp';
    }
    String security = normLower(p['security']);
    if (node.protocol == NodeProtocol.vmess &&
        security.isNotEmpty &&
        security != 'tls' &&
        security != 'reality' &&
        security != 'none') {
      security = normLower(p['tls']) == 'tls' ? 'tls' : '';
    }
    if (security.isEmpty && JsonX.boolean(p['tls'])) {
      security = 'tls';
    }
    if (security.isEmpty &&
        norm(p['pbk']).isNotEmpty &&
        node.protocol == NodeProtocol.vless) {
      security = 'reality';
    }
    if (security.isEmpty &&
        const <NodeProtocol>{
          NodeProtocol.trojan,
          NodeProtocol.naive,
          NodeProtocol.anytls,
          NodeProtocol.hysteria2,
          NodeProtocol.tuic,
        }.contains(node.protocol)) {
      security = 'tls';
    }
    final String sni = normLower(firstOf(<String>['sni', 'servername']));
    String streamHost = normLower(p['host']);
    if (streamHost == sni) {
      streamHost = '';
    }
    String path = norm(p['path']);
    if (path == '/') {
      path = '';
    }
    String plugin = normLower(p['plugin']);
    if (plugin.isNotEmpty && !plugin.contains(';')) {
      final List<String> opts = <String>[];
      final String obfs = normLower(p['obfs']);
      final String obfsHost = normLower(
        firstOf(<String>['obfs-host', 'obfs_host']),
      );
      if (obfs.isNotEmpty) {
        opts.add('obfs=$obfs');
      }
      if (obfsHost.isNotEmpty) {
        opts.add('obfs-host=$obfsHost');
      }
      if (opts.isNotEmpty) {
        plugin = '$plugin;${opts.join(';')}';
      }
    }
    final String uotRaw = normLower(
      firstOf(<String>['uot', 'udp-over-tcp', 'udp_over_tcp']),
    );
    final String uot = uotRaw == '1' || uotRaw == 'true' ? '1' : '';
    final Object? rawExtra = p['extra'];
    final String extra = rawExtra == null
        ? ''
        : (rawExtra is String ? rawExtra.trim() : jsonEncode(rawExtra));
    final Object? bindings = p['portBindings'];
    final String address = JsonX.asList(p['address'])
        .map((Object? e) => norm(e))
        .where((String e) => e.isNotEmpty)
        .join(',');
    return <String>[
      node.protocol.name,
      node.host.trim().toLowerCase(),
      '${node.port}',
      firstOf(<String>['id', 'uuid']),
      norm(p['password']),
      firstOf(<String>['username', 'user']),
      firstOf(<String>['publicKey', 'peer_pk', 'peer_public_key']),
      firstOf(<String>['privateKey', 'pk', 'private_key', 'private-key']),
      firstOf(<String>['hostKey', 'hk', 'host_key', 'host-key']),
      normLower(firstOf(<String>['method', 'cipher'])),
      plugin,
      normLower(p['obfs']),
      normLower(p['obfs-password']),
      normLower(firstOf(<String>['obfs-host', 'obfs_host'])),
      firstOf(<String>['mport', 'ports']),
      transport,
      normLower(p['mode']),
      path,
      norm(p['serviceName']),
      streamHost,
      normLower(p['headerType']),
      security,
      sni,
      norm(p['pbk']),
      norm(p['sid']),
      norm(p['spx']),
      normLower(p['flow']),
      normLower(p['alpn']),
      norm(p['encryption']),
      norm(p['fragment']),
      extra,
      normLower(
        firstOf(<String>['congestion_control', 'congestion-controller']),
      ),
      normLower(firstOf(<String>['udp_relay_mode', 'udp-relay-mode'])),
      normLower(p['quic']),
      norm(p['hysteriaVersion']),
      p['transport'] is String &&
              !norm(p['transport']).startsWith('{')
          ? normLower(p['transport'])
          : '',
      bindings == null ? '' : jsonEncode(bindings),
      address,
      normLower(firstOf(<String>['allowedIps', 'allowed-ips', 'allowed_ips'])),
      norm(p['version']),
      uot,
      _identityHeaders(p, streamHost, sni),
      normLower(p['authority']),
      norm(p['downloadSettings']),
    ].join('\x1f');
  }

  bool _hostAllowed(Uri uri, {required bool personal}) {
    if (!personal) {
      return false;
    }
    final String host = uri.host.toLowerCase();
    if (host.isEmpty) {
      return false;
    }
    if (AppConfig.allowedSubscriptionHosts.contains(host)) {
      return true;
    }
    final String gateway =
        Uri.tryParse(_auth.gatewayBase)?.host.toLowerCase() ?? '';
    final String base =
        Uri.tryParse(_auth.account.accountBase)?.host.toLowerCase() ?? '';
    return host == gateway || (base.isNotEmpty && host == base);
  }

  Map<String, String> _subHeaders({String? userAgent}) => <String, String>{
    'Accept': 'text/plain, application/json, */*',
    'Cache-Control': 'no-cache',
    'User-Agent': userAgent ?? 'Umbrella-Windows/${AppConfig.version}',
  };

  Future<
    ({
      http.Response? response,
      bool tlsFailed,
      bool timedOut,
      DownloadProblem? problem,
    })
  >
  _downloadWithTransports(Uri uri, {String? userAgent}) async {
    final Map<String, String> headers = _subHeaders(userAgent: userAgent);
    if (_injectedClient) {
      try {
        final http.Response r = await _client
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 15));
        return (response: r, tlsFailed: false, timedOut: false, problem: null);
      } on TimeoutException {
        return (
          response: null,
          tlsFailed: false,
          timedOut: true,
          problem: DownloadProblem.fromStatusOrSignal(timedOut: true),
        );
      } on TlsException {
        return (
          response: null,
          tlsFailed: true,
          timedOut: false,
          problem: DownloadProblem.fromStatusOrSignal(tlsFailed: true),
        );
      } on SocketException catch (error) {
        return (
          response: null,
          tlsFailed: false,
          timedOut: false,
          problem: DownloadProblem.fromStatusOrSignal(error: error),
        );
      } on Object {
        return (
          response: null,
          tlsFailed: false,
          timedOut: false,
          problem: DownloadProblem.fromStatusOrSignal(),
        );
      }
    }

    bool sawTls = false;
    bool sawTimeout = false;
    DownloadProblem? detectedProblem;
    int attempts = 0;
    http.Response? fallbackError;

    final bool preferProxy = _vpn.status.active;
    if (_enableNativeTransport) {
      final List<bool> proxyOrder = preferProxy
          ? const <bool>[true, false]
          : const <bool>[false, true];
      for (final bool useProxy in proxyOrder) {
        attempts++;
        final NativeHttpResponse? native =
            await NativeBridge.performHttpRequest(
              method: 'GET',
              url: uri.toString(),
              headers: headers,
              timeoutMs: 15000,
              useProxy: useProxy,
            );
        if (native == null) {
          break;
        }
        if (!native.ok || native.statusCode <= 0) {
          if (native.winError == 12175) {
            sawTls = true;
          } else if (native.winError == 12002) {
            sawTimeout = true;
          }
          detectedProblem ??= DownloadProblem.fromStatusOrSignal(
            winError: native.winError,
          );
          continue;
        }
        final http.Response resp = http.Response.bytes(
          native.bodyBytes,
          native.statusCode,
        );
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          return (
            response: resp,
            tlsFailed: false,
            timedOut: false,
            problem: null,
          );
        }
        if (!useProxy || resp.statusCode != 407) {
          fallbackError ??= resp;
        }
        if (resp.statusCode == 401 || resp.statusCode == 404) {
          return (
            response: resp,
            tlsFailed: false,
            timedOut: false,
            problem: DownloadProblem.fromStatusOrSignal(
              statusCode: resp.statusCode,
            ),
          );
        }
      }
    }

    final http.Client? proxyClient = _proxyClient;
    final List<http.Client> dartClients = preferProxy && proxyClient != null
        ? <http.Client>[proxyClient, _client]
        : <http.Client>[_client, if (proxyClient != null) proxyClient];
    for (final http.Client client in dartClients) {
      attempts++;
      try {
        final http.Response resp = await client
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 14));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          return (
            response: resp,
            tlsFailed: false,
            timedOut: false,
            problem: null,
          );
        }
        if (!identical(client, proxyClient) || resp.statusCode != 407) {
          fallbackError ??= resp;
        }
        if (resp.statusCode == 401 || resp.statusCode == 404) {
          return (
            response: resp,
            tlsFailed: false,
            timedOut: false,
            problem: DownloadProblem.fromStatusOrSignal(
              statusCode: resp.statusCode,
            ),
          );
        }
      } on TimeoutException {
        sawTimeout = true;
        detectedProblem ??= DownloadProblem.fromStatusOrSignal(timedOut: true);
      } on TlsException {
        sawTls = true;
        detectedProblem ??= DownloadProblem.fromStatusOrSignal(tlsFailed: true);
      } on SocketException catch (error) {
        detectedProblem ??= DownloadProblem.fromStatusOrSignal(error: error);
      } on Object {}
    }

    final CoreProvisioner? provisioner = _provisioner;
    if (fallbackError == null && Platform.isWindows && provisioner != null) {
      final String? engineExe = await provisioner.locateBinary(
        UmbrellaCore.engineBinary,
      );
      if (engineExe != null) {
        attempts++;
        final String umbrellaDir =
            '${provisioner.bundledDir}${Platform.pathSeparator}umbrella';
        final String workDir = await Directory(umbrellaDir).exists()
            ? umbrellaDir
            : File(engineExe).parent.path;
        final CoreFetchResult? coreRes = await CoreFetchClient.fetchUrl(
          executable: engineExe,
          workDir: workDir,
          dataDir: provisioner.dataDir,
          uri: uri,
          userAgent: headers['User-Agent'] ?? '',
          timeout: const Duration(seconds: 15),
          onProcessStarted: (int pid) =>
              unawaited(NativeBridge().attachCoreJob(pid)),
        );
        if (coreRes != null) {
          if (coreRes.hasHttpResponse &&
              coreRes.statusCode >= 200 &&
              coreRes.statusCode < 300) {
            return (
              response: http.Response.bytes(
                coreRes.bodyBytes,
                coreRes.statusCode,
                headers: coreRes.headers,
              ),
              tlsFailed: false,
              timedOut: false,
              problem: null,
            );
          }
          if (coreRes.statusCode > 0) {
            fallbackError ??= http.Response.bytes(
              coreRes.bodyBytes,
              coreRes.statusCode,
              headers: coreRes.headers,
            );
          } else if (coreRes.fetchError > 0) {
            detectedProblem = DownloadProblem.fromCoreError(
              coreRes.fetchError,
              statusCode: coreRes.statusCode > 0 ? coreRes.statusCode : null,
            );
          }
        }
      }
    }

    final bool effectiveTls = sawTls && attempts > 0 && !sawTimeout;
    return (
      response: fallbackError,
      tlsFailed: effectiveTls,
      timedOut: sawTimeout,
      problem:
          detectedProblem ??
          DownloadProblem.fromStatusOrSignal(
            statusCode: fallbackError?.statusCode ?? 0,
            tlsFailed: effectiveTls,
            timedOut: sawTimeout,
          ),
    );
  }

  Future<ParseReport?> _fetch(
    SourceState state, {
    bool logErrors = true,
  }) async {
    state.loading = true;
    state.error = '';
    if (!_disposed) {
      notifyListeners();
    }
    try {
      final Uri uri = Uri.parse(state.source.url);
      if (!_hostAllowed(uri, personal: state.source.personal)) {
        state
          ..error = 'منبع اشتراک مجاز نیست.'
          ..loading = false;
        if (logErrors) {
          _log.add(
            'منبع اشتراک در فهرست مجاز نیست و خوانده نشد.',
            level: 'error',
          );
        }
        if (!_disposed) {
          notifyListeners();
        }
        return null;
      }

      final ({
        http.Response? response,
        bool tlsFailed,
        bool timedOut,
        DownloadProblem? problem,
      })
      result = await _downloadWithTransports(uri);
      final http.Response? response = result.response;

      if (response == null) {
        final DownloadProblem problem =
            result.problem ??
            DownloadProblem.fromStatusOrSignal(
              tlsFailed: result.tlsFailed,
              timedOut: result.timedOut,
            );
        final String message = problem.messageFa;
        state
          ..lastStatus = 0
          ..loading = false
          ..error = message;
        if (logErrors) {
          _log.add(message, level: 'error');
        }
        if (!_disposed) {
          notifyListeners();
        }
        return null;
      }

      state.lastStatus = response.statusCode;
      if (response.statusCode >= 300) {
        final DownloadProblem problem = DownloadProblem.fromStatusOrSignal(
          statusCode: response.statusCode,
        );
        final String message = problem.messageFa;
        state
          ..error = message
          ..loading = false;
        if (logErrors) {
          _log.add(message, level: 'error');
        }
        if (!_disposed) {
          notifyListeners();
        }
        return null;
      }

      String body =
          SubscriptionParser.decodeZipText(response.bodyBytes) ??
          utf8.decode(response.bodyBytes, allowMalformed: true);
      Map<String, String> responseHeaders = response.headers;
      if (SubscriptionParser.looksLikeHtml(body)) {
        final ({
          http.Response? response,
          bool tlsFailed,
          bool timedOut,
          DownloadProblem? problem,
        })
        alt = await _downloadWithTransports(uri, userAgent: 'SingBox/1.10.0');
        if (alt.response != null &&
            alt.response!.statusCode >= 200 &&
            alt.response!.statusCode < 300) {
          body =
              SubscriptionParser.decodeZipText(alt.response!.bodyBytes) ??
              utf8.decode(alt.response!.bodyBytes, allowMalformed: true);
          responseHeaders = alt.response!.headers;
        }
      }

      state.body = body;
      state.metadata = SubscriptionHeaders.parse(responseHeaders, body);
      final ParseReport report = SubscriptionParser.parseAuto(
        body,
        state.source.id,
      );
      state
        ..loading = false
        ..loaded = report.nodes.isNotEmpty
        ..count = report.count
        ..checkedAt = DateTime.now()
        ..error = report.nodes.isEmpty
            ? report.problems.take(2).join(' | ')
            : '';
      if (!_disposed) {
        notifyListeners();
      }
      return report;
    } on Object {
      const String message =
          'دریافت اشتراک اختصاصی ناموفق بود؛ اتصال اینترنت را بررسی کنید.';
      state
        ..loading = false
        ..error = message;
      if (logErrors) {
        _log.add(message, level: 'error');
      }
      if (!_disposed) {
        notifyListeners();
      }
      return null;
    }
  }

  Future<void> close() async {
    _client.close();
    _proxyClient?.close();
  }

  @override
  void dispose() {
    _disposed = true;
    _auth.removeListener(_onAccountChanged);
    unawaited(close());
    super.dispose();
  }
}

class _BatchFetch {
  const _BatchFetch(this.nodes, this.settledSourceIds);

  final List<VpnNode> nodes;
  final Set<String> settledSourceIds;
}
