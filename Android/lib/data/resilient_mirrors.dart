import 'dart:convert';

import '../core/app_config.dart';
import '../core/storage.dart';
import '../core/utils.dart';
import '../models/models.dart';

class ResilienceConfig {
  const ResilienceConfig({
    this.emergencyUrls = const <String>[],
    this.assetMirrorTemplates = const <String>[],
    this.metadataUrls = const <String>[],
    this.updatedAt,
  });

  final List<String> emergencyUrls;
  final List<String> assetMirrorTemplates;
  final List<String> metadataUrls;
  final DateTime? updatedAt;

  bool get isEmpty =>
      emergencyUrls.isEmpty &&
      assetMirrorTemplates.isEmpty &&
      metadataUrls.isEmpty;

  factory ResilienceConfig.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> root = ResilientMirrors.configRoot(json);
    return ResilienceConfig(
      emergencyUrls: ResilientMirrors.sanitizeHttpsUrls(
        JsonX.asList(root['emergency_urls']),
      ),
      assetMirrorTemplates: ResilientMirrors.sanitizeHttpsUrls(
        JsonX.asList(root['asset_mirror_templates']),
        allowTemplates: true,
      ),
      metadataUrls: ResilientMirrors.sanitizeHttpsUrls(
        JsonX.asList(root['metadata_urls']),
      ),
      updatedAt: JsonX.dateTime(root['updated_at']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'emergency_urls': emergencyUrls,
    'asset_mirror_templates': assetMirrorTemplates,
    'metadata_urls': metadataUrls,
    if (updatedAt != null) 'updated_at': updatedAt!.toUtc().toIso8601String(),
  };
}

class ResilientMirrors {
  const ResilientMirrors._();

  static const String configStoreKey = 'resilience.config.v1';
  static const Duration emergencyCacheMaxAge = Duration(hours: 6);
  static const Duration emergencyRefreshRetryInterval = Duration(minutes: 30);

  static const List<String> builtinEmergencyUrls = <String>[
    'https://raw.githubusercontent.com/armin-soft/Umbrella-Emergency/main/All.txt',
    'https://cdn.jsdelivr.net/gh/armin-soft/Umbrella-Emergency@main/All.txt',
    'https://cdn.statically.io/gh/armin-soft/Umbrella-Emergency/main/All.txt',
  ];

  static const String iranianEmergencyMirrorUrl = '';

  static const String iranianAssetMirrorTemplate = '';

  static const String iranianMetadataUrl = '';

  static const List<String> builtinMetadataUrls = <String>[
    'https://cdn.jsdelivr.net/gh/armin-soft/Umbrella-Emergency@main/update.json',
    'https://cdn.statically.io/gh/armin-soft/Umbrella-Emergency/main/update.json',
    'https://raw.githubusercontent.com/armin-soft/Umbrella-Emergency/main/update.json',
  ];

  static const String releasesAtomUrl =
      'https://github.com/armin-soft/Umbrella-VPN-Releases/releases.atom';

  static bool isStale(DateTime? at, Duration maxAge, {DateTime? now}) {
    if (at == null) {
      return true;
    }
    final DateTime reference = now ?? DateTime.now();
    return reference.difference(at) >= maxAge || at.isAfter(reference);
  }

  static List<String> sanitizeHttpsUrls(
    Iterable<Object?> raw, {
    bool allowTemplates = false,
    int maxCount = 12,
  }) {
    final List<String> out = <String>[];
    for (final Object? item in raw) {
      final String value = item?.toString().trim() ?? '';
      if (value.isEmpty || value.length > 2048 || out.contains(value)) {
        continue;
      }
      final String probe = allowTemplates
          ? value
                .replaceAll('{tag}', 'v0.0.0')
                .replaceAll('{version}', '0.0.0')
                .replaceAll('{asset}', 'asset.bin')
          : value;
      final Uri? uri = Uri.tryParse(probe);
      if (uri == null ||
          uri.scheme.toLowerCase() != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        continue;
      }
      out.add(value);
      if (out.length >= maxCount) {
        break;
      }
    }
    return List<String>.unmodifiable(out);
  }

  static List<String> emergencyUrls({
    List<String> configured = const <String>[],
  }) {
    return sanitizeHttpsUrls(<Object?>[
      ...builtinEmergencyUrls,
      iranianEmergencyMirrorUrl,
      ...configured,
    ]);
  }

  static List<String> metadataUrls({
    List<String> configured = const <String>[],
  }) {
    return sanitizeHttpsUrls(<Object?>[
      ...configured,
      iranianMetadataUrl,
      ...builtinMetadataUrls,
    ]);
  }

  static Map<String, dynamic> configRoot(Map<String, dynamic> json) {
    final Map<String, dynamic> resilience = JsonX.asMap(json['resilience']);
    if (resilience.isNotEmpty) {
      return resilience;
    }
    final Map<String, dynamic> mirrors = JsonX.asMap(json['mirrors']);
    if (mirrors.isNotEmpty) {
      return mirrors;
    }
    return json;
  }

  static ResilienceConfig loadPersisted() {
    final LocalStore store = LocalStore.instance;
    if (!store.isReady) {
      return const ResilienceConfig();
    }
    final Map<String, dynamic> json = store.readJson(configStoreKey);
    if (json.isEmpty) {
      return const ResilienceConfig();
    }
    return ResilienceConfig.fromJson(json);
  }

  static Future<ResilienceConfig> applyConfigJson(
    Map<String, dynamic> json,
  ) async {
    final ResilienceConfig parsed = ResilienceConfig.fromJson(json);
    if (parsed.isEmpty) {
      return loadPersisted();
    }
    final ResilienceConfig stamped = ResilienceConfig(
      emergencyUrls: parsed.emergencyUrls,
      assetMirrorTemplates: parsed.assetMirrorTemplates,
      metadataUrls: parsed.metadataUrls,
      updatedAt: parsed.updatedAt ?? DateTime.now(),
    );
    final LocalStore store = LocalStore.instance;
    if (store.isReady) {
      await store.writeJson(configStoreKey, stamped.toJson());
    }
    return stamped;
  }

  static Uri gatewayResilienceUri() {
    String base = AppConfig.gatewayBase;
    final LocalStore store = LocalStore.instance;
    if (store.isReady) {
      final String stored = (store.read(AppConfig.gatewayStoreKey) ?? '')
          .trim();
      final Uri? storedUri = Uri.tryParse(stored);
      if (storedUri != null &&
          storedUri.scheme.toLowerCase() == 'https' &&
          storedUri.host.isNotEmpty) {
        base = stored;
      }
    }
    final String clean = base.trim().replaceAll(RegExp(r'/+$'), '');
    if (clean.contains('?')) {
      final Uri parsed = Uri.parse(clean);
      return parsed.replace(
        queryParameters: <String, String>{
          ...parsed.queryParameters,
          'AppApi': 'app/resilience',
        },
      );
    }
    return Uri.parse('$clean/app/resilience');
  }

  static String expandTemplate(
    String template, {
    required String tag,
    required String version,
    required String assetName,
  }) {
    return template
        .replaceAll('{tag}', Uri.encodeComponent(tag))
        .replaceAll('{version}', Uri.encodeComponent(version))
        .replaceAll('{asset}', Uri.encodeComponent(assetName));
  }

  static List<String> assetUrls({
    required String primaryUrl,
    required String tag,
    required String version,
    required String assetName,
    List<String> templates = const <String>[],
  }) {
    final List<String> allTemplates = sanitizeHttpsUrls(<Object?>[
      iranianAssetMirrorTemplate,
      ...templates,
    ], allowTemplates: true);
    return sanitizeHttpsUrls(<Object?>[
      primaryUrl,
      for (final String template in allTemplates)
        expandTemplate(
          template,
          tag: tag.isNotEmpty ? tag : version,
          version: version,
          assetName: assetName,
        ),
    ]);
  }

  static List<String> sha256SumsUrls({
    required String tag,
    required String version,
    List<String> templates = const <String>[],
  }) {
    final String cleanTag = tag.isNotEmpty ? tag : version;
    return assetUrls(
      primaryUrl:
          'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/'
          '${Uri.encodeComponent(cleanTag)}/SHA256SUMS.txt',
      tag: cleanTag,
      version: version,
      assetName: 'SHA256SUMS.txt',
      templates: templates,
    );
  }

  static List<UpdateInfo> parseMetadataPayload(
    Map<String, dynamic> json, {
    required String platform,
    required bool includePreReleases,
    String preferredAbi = '',
  }) {
    final Map<String, dynamic> root = configRoot(json);
    final List<UpdateInfo> out = <UpdateInfo>[];

    void add(UpdateInfo? info) {
      if (info == null || info.version.isEmpty || info.url.isEmpty) {
        return;
      }
      if (info.preRelease && !includePreReleases) {
        return;
      }
      if (out.any((UpdateInfo item) => item.version == info.version)) {
        return;
      }
      out.add(info);
    }

    final Map<String, dynamic> releases = JsonX.asMap(root['releases']);
    final Map<String, dynamic> platformMap = JsonX.asMap(releases[platform]);
    if (platformMap.isNotEmpty) {
      for (final String channel in <String>['stable', 'beta']) {
        add(
          _releaseEntry(
            JsonX.asMap(platformMap[channel]),
            platform: platform,
            preferredAbi: preferredAbi,
          ),
        );
      }
    }

    for (final Object? entry in JsonX.asList(root['releases_list'])) {
      add(
        _releaseEntry(
          JsonX.asMap(entry),
          platform: platform,
          preferredAbi: preferredAbi,
        ),
      );
    }

    final Map<String, dynamic> update = JsonX.asMap(root['update']);
    if (update.isNotEmpty) {
      final Map<String, dynamic> scoped = JsonX.asMap(update[platform]);
      add(
        _releaseEntry(
          scoped.isNotEmpty ? scoped : update,
          platform: platform,
          preferredAbi: preferredAbi,
        ),
      );
    }

    if (out.isEmpty && JsonX.text(root['version']).isNotEmpty) {
      add(_releaseEntry(root, platform: platform, preferredAbi: preferredAbi));
    }

    out.sort(
      (UpdateInfo a, UpdateInfo b) =>
          UpdateInfo.compareVersions(b.version, a.version),
    );
    return out;
  }

  static UpdateInfo? _releaseEntry(
    Map<String, dynamic> json, {
    required String platform,
    String preferredAbi = '',
  }) {
    if (json.isEmpty || JsonX.boolean(json['draft'])) {
      return null;
    }
    final String tag = JsonX.text(
      json['tag_name'],
      JsonX.text(json['tag'], JsonX.text(json['version'])),
    );
    final String version = UpdateInfo.normalizeVersion(
      JsonX.text(json['version'], tag),
    );
    if (!RegExp(r'^\d+\.\d+\.\d+').hasMatch(version)) {
      return null;
    }
    final bool preRelease =
        JsonX.boolean(json['prerelease']) ||
        JsonX.text(json['channel']).toLowerCase() == 'beta' ||
        UpdateInfo.isPreReleaseTag(tag);

    String url = JsonX.text(json['url']);
    String assetName = JsonX.text(json['asset_name']);
    String sha = _cleanSha(JsonX.text(json['sha256']));
    int size = JsonX.integer(json['size']);

    final List<Map<String, dynamic>> assets = JsonX.asList(json['assets'])
        .map(JsonX.asMap)
        .where((Map<String, dynamic> item) => item.isNotEmpty)
        .toList();
    if (assets.isNotEmpty) {
      final Map<String, dynamic>? picked = _pickAsset(
        assets,
        platform: platform,
        preferredAbi: preferredAbi,
      );
      if (picked == null) {
        return null;
      }
      url = JsonX.text(
        picked['browser_download_url'],
        JsonX.text(picked['url'], url),
      );
      assetName = JsonX.text(picked['name'], assetName);
      size = JsonX.integer(picked['size'], size);
      final String assetSha = _cleanSha(
        JsonX.text(picked['sha256'], JsonX.text(picked['digest'])),
      );
      if (assetSha.isNotEmpty) {
        sha = assetSha;
      }
    }
    if (url.isEmpty || Uri.tryParse(url)?.scheme.toLowerCase() != 'https') {
      return null;
    }
    return UpdateInfo(
      version: version,
      url: url,
      sha256: sha,
      notes: JsonX.text(json['notes'], JsonX.text(json['body'])),
      mandatory: JsonX.boolean(json['mandatory']),
      sizeBytes: size,
      publishedAt: JsonX.dateTime(json['published_at']),
      preRelease: preRelease,
      tagName: tag,
      assetName: assetName,
    );
  }

  static Map<String, dynamic>? _pickAsset(
    List<Map<String, dynamic>> assets, {
    required String platform,
    String preferredAbi = '',
  }) {
    Map<String, dynamic>? fallback;
    for (final Map<String, dynamic> asset in assets) {
      final String name = JsonX.text(asset['name']).toLowerCase();
      final String url = JsonX.text(
        asset['browser_download_url'],
        JsonX.text(asset['url']),
      );
      if (url.isEmpty) {
        continue;
      }
      if (platform == 'android') {
        if (!name.endsWith('.apk')) {
          continue;
        }
        final String abi = preferredAbi.toLowerCase();
        if (abi.isNotEmpty &&
            RegExp('(^|[-_])${RegExp.escape(abi)}([-_.]|\$)').hasMatch(name) &&
            !(abi == 'x86' && name.contains('x86_64'))) {
          return asset;
        }
        if (name.contains('universal')) {
          fallback ??= asset;
        }
      } else {
        if (name.contains('arm64') ||
            name.contains('-x86') ||
            name.contains('_x86') ||
            name.contains('win32') ||
            name.contains('uninstall')) {
          continue;
        }
        if (name.endsWith('.exe') &&
            name.contains('umbrella') &&
            name.contains('setup')) {
          return asset;
        }
        if (name.contains('umbrella') &&
            (name.endsWith('.exe') || name.endsWith('.msi'))) {
          fallback ??= asset;
        }
      }
    }
    return fallback;
  }

  static String _cleanSha(String raw) {
    final RegExpMatch? match = RegExp(r'^(?:sha256:)?([0-9a-fA-F]{64})$')
        .firstMatch(raw.trim());
    return match?.group(1)?.toLowerCase() ?? '';
  }

  static List<UpdateInfo> parseAtomReleases(
    String xml, {
    required String platform,
    required bool includePreReleases,
  }) {
    final List<UpdateInfo> out = <UpdateInfo>[];
    final RegExp entryPattern = RegExp(
      r'<entry>(.*?)</entry>',
      dotAll: true,
      caseSensitive: false,
    );
    for (final RegExpMatch entry in entryPattern.allMatches(xml)) {
      final String block = entry.group(1) ?? '';
      final String link =
          RegExp(
            r'<link[^>]*href="([^"]*/releases/tag/[^"]+)"',
            caseSensitive: false,
          ).firstMatch(block)?.group(1) ??
          '';
      final String decodedLink = _xmlUnescape(link);
      final int tagIndex = decodedLink.lastIndexOf('/releases/tag/');
      if (tagIndex < 0) {
        continue;
      }
      final String tag = Uri.decodeComponent(
        decodedLink.substring(tagIndex + '/releases/tag/'.length),
      ).trim();
      final String version = UpdateInfo.normalizeVersion(tag);
      if (!RegExp(r'^\d+\.\d+\.\d+').hasMatch(version)) {
        continue;
      }
      final bool preRelease = UpdateInfo.isPreReleaseTag(tag);
      if (preRelease && !includePreReleases) {
        continue;
      }
      final String coreVersion =
          RegExp(r'^\d+\.\d+\.\d+').firstMatch(version)?.group(0) ?? version;
      final String assetName = platform == 'android'
          ? 'UmbrellaVPN-$coreVersion-universal.apk'
          : 'UmbrellaVPN-Setup-$coreVersion-x64.exe';
      final String updated =
          RegExp(
            r'<updated>([^<]+)</updated>',
            caseSensitive: false,
          ).firstMatch(block)?.group(1) ??
          '';
      final String content =
          RegExp(
            r'<content[^>]*>(.*?)</content>',
            dotAll: true,
            caseSensitive: false,
          ).firstMatch(block)?.group(1) ??
          '';
      final String notes = _xmlUnescape(content)
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      out.add(
        UpdateInfo(
          version: version,
          url:
              'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/'
              '${Uri.encodeComponent(tag)}/$assetName',
          notes: notes.length > 4000 ? notes.substring(0, 4000) : notes,
          publishedAt: DateTime.tryParse(updated.trim()),
          preRelease: preRelease,
          tagName: tag,
          assetName: assetName,
        ),
      );
    }
    out.sort(
      (UpdateInfo a, UpdateInfo b) =>
          UpdateInfo.compareVersions(b.version, a.version),
    );
    return out;
  }

  static String _xmlUnescape(String value) {
    return value
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAllMapped(
          RegExp(r'&#(\d+);'),
          (Match match) =>
              String.fromCharCode(int.tryParse(match.group(1) ?? '') ?? 32),
        )
        .replaceAll('&amp;', '&');
  }

  static Map<String, dynamic>? tryDecodeJsonMap(String body) {
    String cleaned = body.trim();
    if (cleaned.startsWith('\uFEFF')) {
      cleaned = cleaned.substring(1).trimLeft();
    }
    if (cleaned.isEmpty) {
      return null;
    }
    try {
      final Object? decoded = jsonDecode(cleaned);
      if (decoded is Map) {
        return JsonX.asMap(decoded);
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}
