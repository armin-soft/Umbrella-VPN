import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../core/utils.dart';
import '../models/models.dart';
import '../platform/services.dart';

class CoreProvisioner {

  static List<CoreInfo> _catalog = <CoreInfo>[];
  static final Map<String, Uint8List> _bundledDataCache =
      <String, Uint8List>{};
  static const List<String> bundledDataFiles = <String>[
    'geoip-ir.srs',
    'geosite-ir.srs',
    'geoip-arvancloud.srs',
    'geoip-parspack.srs',
    'geoip-derakcloud.srs',
    'geoip-iranserver.srs',
    'filter-adult.srs',
    'filter-gambling.srs',
    'filter-ads.srs',
    'filter-youtube-ads.srs',
  ];

  String _dataDir = '';
  Map<String, String> _localRuleSetPaths = const <String, String>{};

  List<CoreInfo> get catalog => _catalog;

  String get dataDir => _dataDir;

  Map<String, String> get localRuleSetPaths => _localRuleSetPaths;

  String get binDir => '$bundledDir${Platform.pathSeparator}bin';

  String get appDir {
    final String exe = Platform.resolvedExecutable;
    return exe.substring(0, exe.lastIndexOf(Platform.pathSeparator));
  }

  String get bundledDir => '$appDir${Platform.pathSeparator}cores';

  Future<void> init() async {
    final String appData = Platform.environment['APPDATA'] ?? '';
    final String home = Platform.environment['HOME'] ?? '';
    if (Platform.isWindows && appData.isNotEmpty) {
      _dataDir = '$appData${Platform.pathSeparator}Umbrella';
    } else if (Platform.isLinux && home.isNotEmpty) {
      final String data = Platform.environment['XDG_DATA_HOME'] ??
          '$home/.local/share';
      _dataDir = '$data/Umbrella';
    } else if (Platform.isMacOS && home.isNotEmpty) {
      _dataDir = '$home/Library/Application Support/Umbrella';
    } else {
      final Directory dir = await getApplicationSupportDirectory();
      _dataDir = '${dir.path}${Platform.pathSeparator}Umbrella';
    }
    try {
      await Directory('$_dataDir${Platform.pathSeparator}run').create(
        recursive: true,
      );
    } on FileSystemException {
    }
    await ensureDataRuleSets(
      extraDataDir: '$_dataDir${Platform.pathSeparator}run${Platform.pathSeparator}data',
    );
    if (_catalog.isEmpty) {
      _catalog = await _loadCatalog();
    }
  }

  Future<Map<String, String>> ensureDataRuleSets({String? extraDataDir}) async {
    if (_dataDir.isEmpty) return _localRuleSetPaths;
    final String sep = Platform.pathSeparator;
    final String primaryDir = '$_dataDir${sep}data';
    final List<String> targets = <String>[
      primaryDir,
      if (extraDataDir != null && extraDataDir.isNotEmpty) extraDataDir,
    ].toSet().toList();

    await Future.wait(
      bundledDataFiles.map((String name) async {
        if (_bundledDataCache.containsKey(name)) return;
        try {
          final ByteData data = await rootBundle.load('assets/data/$name');
          _bundledDataCache[name] = data.buffer
              .asUint8List(data.offsetInBytes, data.lengthInBytes);
        } catch (_) {}
      }),
    );

    final Map<String, String> resolved = <String, String>{};
    await Future.wait(
      targets.map((String dirPath) async {
        try {
          await Directory(dirPath).create(recursive: true);
        } on FileSystemException {
          return;
        }
        await Future.wait(
          bundledDataFiles.map((String name) async {
            final File out = File('$dirPath$sep$name');
            final String tag = name.endsWith('.srs')
                ? name.substring(0, name.length - 4)
                : name;
            final Uint8List? bytes = _bundledDataCache[name];
            if (bytes != null) {
              try {
                bool upToDate = false;
                if (await out.exists() && await out.length() == bytes.length) {
                  final Uint8List existing = await out.readAsBytes();
                  upToDate = existing.length == bytes.length;
                  if (upToDate) {
                    for (int i = 0; i < bytes.length; i++) {
                      if (existing[i] != bytes[i]) {
                        upToDate = false;
                        break;
                      }
                    }
                  }
                }
                if (!upToDate) {
                  await out.writeAsBytes(bytes, flush: true);
                }
                if (dirPath == primaryDir || !resolved.containsKey(tag)) {
                  resolved[tag] = out.path;
                }
              } catch (_) {}
            } else {
              try {
                if (await out.exists() && await out.length() >= 32) {
                  if (dirPath == primaryDir || !resolved.containsKey(tag)) {
                    resolved[tag] = out.path;
                  }
                }
              } catch (_) {}
            }
          }),
        );
      }),
    );
    if (resolved.isNotEmpty) {
      _localRuleSetPaths = Map<String, String>.unmodifiable(resolved);
    }
    return _localRuleSetPaths;
  }

  Future<List<CoreInfo>> _loadCatalog() async {
    try {
      final String raw = await rootBundle.loadString('assets/cores/manifest.json');
      final Map<String, dynamic> json = JsonX.asMap(jsonDecode(raw));
      return JsonX.asList(json['cores'])
          .map((Object? item) => CoreInfo.fromJson(JsonX.asMap(item)))
          .toList();
    } on Exception {
      return <CoreInfo>[];
    }
  }

  CoreInfo? info(String id) {
    for (final CoreInfo core in _catalog) {
      if (core.id == id) {
        return core;
      }
    }
    return null;
  }

  Future<String?> locateBinary(String binary) async {
    if (!Platform.isWindows && binary.toLowerCase().endsWith('.exe')) {
      binary = binary.substring(0, binary.length - 4);
    }
    final List<String> candidates = <String>[
      '$appDir${Platform.pathSeparator}$binary',
      '$bundledDir${Platform.pathSeparator}$binary',
      '$bundledDir${Platform.pathSeparator}umbrella${Platform.pathSeparator}$binary',
      '$bundledDir${Platform.pathSeparator}bin${Platform.pathSeparator}$binary',
      '$binDir${Platform.pathSeparator}$binary',
    ];
    for (final String candidate in candidates) {
      if (await File(candidate).exists()) {
        if (!Platform.isWindows) {
          try {
            final FileStat stat = await File(candidate).stat();
            if (stat.mode & 0x49 == 0) {
              await Process.run('chmod', <String>['+x', candidate]);
            }
          } on Object {}
        }
        return candidate;
      }
    }
    return null;
  }

  Future<List<CoreInfo>> missingRequired() async {
    final List<CoreInfo> missing = <CoreInfo>[];
    for (final CoreInfo core in _catalog) {
      if (!core.requiredCore) {
        continue;
      }
      if ((await locateBinary(core.binary)) == null) {
        missing.add(core);
      }
    }
    return missing;
  }

  Future<bool> provision(CoreInfo core) async {
    final String? found = await locateBinary(core.binary);
    if (found != null) {
      return true;
    }
    AppLogger.instance.add(
      'هسته ${core.binary} در پوشه نصب پیدا نشد ($bundledDir); '
      'باید همراه نسخه نصب شده باشد.',
      level: 'error',
    );
    return false;
  }

}
