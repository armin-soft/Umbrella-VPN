import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'runtime_config.dart';

class CoreRuntime {
  const CoreRuntime._();

  static const String cacheSchemaVersion = 'umbrella-runtime-v10';

  static String runtimeCacheKey({
    required List<String> preparedLinks,
    required Map<String, dynamic> fullSettings,
    required int stickyMinutes,
    required bool hasBlockPage,
    bool hasHttpsFilter = false,
    bool httpsFilterBroadMode = false,
    Map<String, String>? localRuleSetPaths,
    String coreVersion = '',
    String ruleSetContentHash = '',
  }) {
    final List<String> localKeys =
        (localRuleSetPaths ?? const <String, String>{}).keys.toList()..sort();
    return sha256
        .convert(utf8.encode(jsonEncode(<String, dynamic>{
          'v': cacheSchemaVersion,
          'sticky': stickyMinutes,
          'blockPage': hasBlockPage,
          'httpsFilter': hasHttpsFilter,
          'httpsBroad': httpsFilterBroadMode,
          'links': preparedLinks,
          'settings': fullSettings,
          'local': localKeys,
          'coreVersion': coreVersion,
          'ruleSetHash': ruleSetContentHash,
        })))
        .toString();
  }

  static int _nonce = 0;

  static Future<File> compile({
    required String executable,
    required String workDir,
    required String runDir,
    required String linksPath,
    required String settingsPath,
    required bool Function() cancelled,
    void Function(Process)? onStarted,
    void Function(Process)? onFinished,
    int? clashApiPort,
    int? blockPagePort,
    int? httpsFilterPort,
    int? httpsFilterEgressPort,
    String? httpsFilterSecret,
    bool httpsFilterBroadMode = false,
    int stickyMinutes = 15,
    bool useCache = true,
    Map<String, String>? localRuleSetPaths,
  }) async {
    final String sep = Platform.pathSeparator;
    await Directory('$runDir${sep}data').create(recursive: true);
    if (cancelled()) throw const FormatException('Core preparation cancelled');

    final File parsedFile = File('$runDir${sep}parsed.json');
    final File parsedStampFile = File('$runDir${sep}parsed.cache.sha256');
    final File runtimeFile = File('$runDir${sep}runtime.json');
    final File runtimeStampFile = File('$runDir${sep}runtime.cache.sha256');

    final String engineStamp = await _engineStamp(executable, workDir);
    final List<int> linkBytes = await File(linksPath).readAsBytes();
    final List<int> settingsBytes = await File(settingsPath).readAsBytes();
    final String parsedKey = _sha256(<List<int>>[
      utf8.encode('$cacheSchemaVersion|parse|$engineStamp|'),
      linkBytes,
    ]);
    final List<String> localKeys = (localRuleSetPaths ?? const <String, String>{})
        .keys
        .map((String k) => k.trim().toLowerCase())
        .where((String k) => k.isNotEmpty)
        .toList()
      ..sort();
    final String ruleSetHash = await _ruleSetContentHash(localRuleSetPaths);
    final String secretDigest = (httpsFilterSecret != null &&
            httpsFilterSecret.isNotEmpty)
        ? sha256.convert(utf8.encode(httpsFilterSecret)).toString()
        : '';
    final String runtimeKey = _sha256(<List<int>>[
      utf8.encode(
        '$cacheSchemaVersion|runtime|$parsedKey|clash=${clashApiPort ?? 'default'}|block=${blockPagePort ?? 'none'}|https=${httpsFilterPort ?? 'none'}|egress=${httpsFilterEgressPort ?? 'none'}|sec=$secretDigest|broad=$httpsFilterBroadMode|sticky=$stickyMinutes|local=${localKeys.join(',')}|rulesets=$ruleSetHash|',
      ),
      _canonicalSettingsBytes(settingsBytes),
    ]);

    if (useCache &&
        await _stampMatches(runtimeStampFile, runtimeKey) &&
        await _validRuntimeFile(
          runtimeFile,
          clashApiPort: clashApiPort,
          blockPagePort: blockPagePort,
          httpsFilterPort: httpsFilterPort,
          httpsFilterEgressPort: httpsFilterEgressPort,
        )) {
      if (cancelled()) throw const FormatException('Core preparation cancelled');
      return runtimeFile;
    }

    final int buildId = ++_nonce;

    Future<File> command(List<String> args, String output) async {
      final File file = File('$runDir$sep$output');
      if (await file.exists()) await file.delete();
      if (cancelled()) throw const FormatException('Core preparation cancelled');
      final Process process = await Process.start(
        executable,
        <String>[...args, '-D', runDir],
        workingDirectory: workDir,
        environment: <String, String>{'UMBRELLA_OWNER_PID': '$pid'},
        runInShell: false,
      );
      onStarted?.call(process);
      final Future<void> stdout = process.stdout.drain<void>();
      final Future<void> stderr = process.stderr.drain<void>();
      try {
        if (cancelled()) process.kill();
        final int code =
            await process.exitCode.timeout(const Duration(seconds: 30));
        await Future.wait(<Future<void>>[stdout, stderr]);
        if (cancelled()) {
          throw const FormatException('Core preparation cancelled');
        }
        if (code != 0 || !await file.exists()) {
          throw FormatException(
            'Core ${args.first} did not produce a configuration (exit $code)',
          );
        }
        return file;
      } finally {
        process.kill();
        await process.exitCode
            .timeout(const Duration(seconds: 3), onTimeout: () => -1);
        onFinished?.call(process);
      }
    }

    Set<String>? tags;
    if (useCache && await _stampMatches(parsedStampFile, parsedKey)) {
      tags = await _readProfileTags(parsedFile);
    }
    if (tags == null) {
      final String tempParsedName = 'parsed.$buildId.tmp.json';
      final File tempParsed = await command(
        <String>['parse', linksPath, '-o', tempParsedName],
        tempParsedName,
      );
      try {
        final Set<String>? extracted = await _readProfileTags(tempParsed);
        if (extracted == null) {
          throw const FormatException('Parsed profile has no outbound list');
        }
        await _replaceFile(tempParsed, parsedFile);
        if (useCache) {
          await _writeTextSafe(parsedStampFile, parsedKey);
        }
        tags = extracted;
      } finally {
        await _deleteSafe(tempParsed);
      }
    }

    final String tempRuntimeName = 'runtime.$buildId.tmp.json';
    final File tempBuilt = await command(
      <String>[
        'build', '-c', parsedFile.path, '-d', settingsPath, '-o', tempRuntimeName,
      ],
      tempRuntimeName,
    );
    try {
      final Map<String, dynamic> config =
          jsonDecode(await tempBuilt.readAsString()) as Map<String, dynamic>;
      Map<String, dynamic>? decodedSettings;
      try {
        final Object? parsedSettings = jsonDecode(utf8.decode(settingsBytes));
        if (parsedSettings is Map<String, dynamic>) {
          decodedSettings = parsedSettings;
        }
      } on Object {
        decodedSettings = null;
      }
      RuntimeConfig.finalize(
        config,
        profileTags: tags,
        clashApiPort: clashApiPort,
        coreSettings: decodedSettings,
        stickyMinutes: stickyMinutes,
        blockPagePort: blockPagePort,
        httpsFilterPort: httpsFilterPort,
        httpsFilterEgressPort: httpsFilterEgressPort,
        httpsFilterSecret: httpsFilterSecret,
        httpsFilterBroadMode: httpsFilterBroadMode,
        localRuleSetPaths: localRuleSetPaths,
        localDataDir: '$runDir${sep}data',
      );
      if (cancelled()) {
        throw const FormatException('Core preparation cancelled');
      }
      await tempBuilt.writeAsString(jsonEncode(config), flush: true);
      await _replaceFile(tempBuilt, runtimeFile);
      if (useCache) {
        await _writeTextSafe(runtimeStampFile, runtimeKey);
      }
      return runtimeFile;
    } finally {
      await _deleteSafe(tempBuilt);
    }
  }

  static List<int> _canonicalSettingsBytes(List<int> raw) {
    try {
      final Object? decoded = jsonDecode(utf8.decode(raw));
      if (decoded is Map<String, dynamic>) {
        final Map<String, dynamic> copy = Map<String, dynamic>.of(decoded)
          ..remove('log-file')
          ..remove('log-level-until');
        final List<String> keys = copy.keys.toList()..sort();
        return utf8.encode(
          jsonEncode(<String, dynamic>{
            for (final String k in keys) k: copy[k],
          }),
        );
      }
    } on Object {
    }
    return raw;
  }

  static Future<String> _ruleSetContentHash(
    Map<String, String>? localRuleSetPaths,
  ) async {
    final List<MapEntry<String, String>> entries =
        (localRuleSetPaths ?? const <String, String>{}).entries.toList()
          ..sort((MapEntry<String, String> a, MapEntry<String, String> b) =>
              a.key.compareTo(b.key));
    final List<String> parts = <String>[];
    for (final MapEntry<String, String> e in entries) {
      try {
        final List<int> bytes = await File(e.value).readAsBytes();
        parts.add('${e.key.trim().toLowerCase()}=${sha256.convert(bytes)}');
      } catch (_) {
        parts.add('${e.key.trim().toLowerCase()}=missing');
      }
    }
    return sha256.convert(utf8.encode(parts.join('|'))).toString();
  }

  static Future<String> _engineStamp(String executable, String workDir) async {
    final StringBuffer buffer = StringBuffer(executable);
    final String sep = Platform.pathSeparator;
    for (final String path in <String>[
      executable,
      '$workDir${sep}UmbrellaCore.dll',
      '$workDir${sep}cores${sep}umbrella${sep}UmbrellaCore.dll',
    ]) {
      try {
        final FileStat stat = await File(path).stat();
        if (stat.type == FileSystemEntityType.file) {
          buffer.write(
            '|$path:${stat.size}:${stat.modified.millisecondsSinceEpoch}',
          );
        }
      } on FileSystemException {
      }
    }
    return buffer.toString();
  }

  static String _sha256(List<List<int>> chunks) {
    final BytesBuilder builder = BytesBuilder(copy: false);
    for (final List<int> chunk in chunks) {
      builder.add(chunk);
    }
    return sha256.convert(builder.takeBytes()).toString();
  }

  static Future<bool> _stampMatches(File stampFile, String expected) async {
    try {
      if (!await stampFile.exists()) return false;
      return (await stampFile.readAsString()).trim() == expected;
    } on FileSystemException {
      return false;
    }
  }

  static Future<Set<String>?> _readProfileTags(File parsed) async {
    try {
      if (!await parsed.exists()) return null;
      final Object? decoded = jsonDecode(await parsed.readAsString());
      if (decoded is! Map<String, dynamic> ||
          (decoded['outbounds'] is! List && decoded['endpoints'] is! List)) {
        return null;
      }
      return <String>{
        for (final dynamic outbound in <dynamic>[
          if (decoded['outbounds'] is List) ...decoded['outbounds'] as List,
          if (decoded['endpoints'] is List) ...decoded['endpoints'] as List,
        ])
          if (outbound is Map && outbound['tag'] is String)
            outbound['tag'] as String,
      };
    } on Object {
      return null;
    }
  }

  static Future<bool> _validRuntimeFile(
    File runtime, {
    required int? clashApiPort,
    int? blockPagePort,
    int? httpsFilterPort,
    int? httpsFilterEgressPort,
  }) async {
    try {
      if (!await runtime.exists()) return false;
      final Object? decoded = jsonDecode(await runtime.readAsString());
      if (decoded is! Map<String, dynamic>) return false;
      final Object? outbounds = decoded['outbounds'];
      final Object? experimental = decoded['experimental'];
      if (outbounds is! List || outbounds.isEmpty || experimental is! Map) {
        return false;
      }
      if (experimental['monitoring'] is! Map) return false;
      if (clashApiPort != null && clashApiPort <= 0) {
        return !experimental.containsKey('clash_api');
      }
      if (blockPagePort != null && blockPagePort > 0) {
        final bool hasBlockOutbound = outbounds.any(
          (dynamic o) =>
              o is Map &&
              o['tag'] == RuntimeConfig.blockPageOutboundTag &&
              o['server_port'] == blockPagePort,
        );
        if (!hasBlockOutbound) return false;
      }
      if (httpsFilterPort != null && httpsFilterPort > 0) {
        final bool hasHttpsOutbound = outbounds.any(
          (dynamic o) =>
              o is Map &&
              o['tag'] == RuntimeConfig.httpsFilterOutboundTag &&
              o['server_port'] == httpsFilterPort,
        );
        final Object? inbounds = decoded['inbounds'];
        final bool hasEgressInbound = httpsFilterEgressPort == null ||
            httpsFilterEgressPort <= 0 ||
            (inbounds is List &&
                inbounds.any(
                  (dynamic i) =>
                      i is Map &&
                      i['tag'] == RuntimeConfig.httpsFilterEgressInboundTag &&
                      i['listen_port'] == httpsFilterEgressPort,
                ));
        if (!hasHttpsOutbound || !hasEgressInbound) return false;
      }
      return true;
    } on Object {
      return false;
    }
  }

  static Future<void> _replaceFile(File source, File target) async {
    try {
      await source.rename(target.path);
    } on FileSystemException {
      await source.copy(target.path);
      await _deleteSafe(source);
    }
  }

  static Future<void> _writeTextSafe(File file, String content) async {
    try {
      await file.writeAsString(content, flush: true);
    } on FileSystemException {
    }
  }

  static Future<void> _deleteSafe(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
    }
  }
}
