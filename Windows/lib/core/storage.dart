import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/native.dart';

class LocalStore {
  LocalStore._();

  static final LocalStore instance = LocalStore._();
  late SharedPreferences _prefs;
  Directory? _directory;
  bool _ready = false;

  static const Set<String> secureKeys = <String>{
    StoreKeys.session,
    StoreKeys.settings,
  };
  static const String securePrefix = 'dpapi1:';
  final Map<String, String> _secureCache = <String, String>{};
  final NativeBridge _native = NativeBridge();
  bool _dpapiAvailable = false;
  bool get dpapiAvailable => _dpapiAvailable;

  bool get isReady => _ready;

  Future<void> init() async {
    if (_ready) {
      return;
    }
    _prefs = await SharedPreferences.getInstance();
    try {
      _directory = await getApplicationSupportDirectory();
    } on Exception {
      _directory = Directory.systemTemp;
    }
    for (final String key in secureKeys) {
      final String? raw = _prefs.getString(key);
      if (raw != null && raw.startsWith(securePrefix)) {
        final String? plain =
            await _native.dpapiUnprotect(raw.substring(securePrefix.length));
        if (plain != null) {
          _dpapiAvailable = true;
          _secureCache[key] = plain;
        }
      } else if (raw != null && raw.isNotEmpty) {
        _secureCache[key] = raw;
        final String? cipher = await _native.dpapiProtect(raw);
        if (cipher != null) {
          _dpapiAvailable = true;
          await _prefs.setString(key, '$securePrefix$cipher');
        }
      }
    }
    _ready = true;
  }

  String? read(String key) {
    if (secureKeys.contains(key)) {
      return _secureCache[key];
    }
    return _prefs.getString(key);
  }

  Future<void> write(String key, String? value) async {
    if (value == null) {
      _secureCache.remove(key);
      await _prefs.remove(key);
      return;
    }
    if (secureKeys.contains(key)) {
      _secureCache[key] = value;
      final String? cipher = await _native.dpapiProtect(value);
      if (cipher != null) {
        _dpapiAvailable = true;
        await _prefs.setString(key, '$securePrefix$cipher');
      }
      return;
    }
    await _prefs.setString(key, value);
  }

  bool readBool(String key, {bool fallback = false}) =>
      _prefs.getBool(key) ?? fallback;

  Future<void> writeBool(String key, bool value) => _prefs.setBool(key, value);

  int readInt(String key, {int fallback = 0}) => _prefs.getInt(key) ?? fallback;

  Future<void> writeInt(String key, int value) => _prefs.setInt(key, value);

  Map<String, dynamic> readJson(String key) {
    final String? raw = read(key);
    if (raw == null || raw.isEmpty) {
      return <String, dynamic>{};
    }
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return decoded.map<String, dynamic>(
          (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
        );
      }
    } on FormatException {
      return <String, dynamic>{};
    }
    return <String, dynamic>{};
  }

  Future<void> writeJson(String key, Map<String, dynamic> value) =>
      write(key, jsonEncode(value));

  List<dynamic> readJsonList(String key) {
    final String? raw = _prefs.getString(key);
    if (raw == null || raw.isEmpty) {
      return <dynamic>[];
    }
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is List<dynamic>) {
        return decoded;
      }
    } on FormatException {
      return <dynamic>[];
    }
    return <dynamic>[];
  }

  Future<void> writeJsonList(String key, List<dynamic> value) =>
      write(key, jsonEncode(value));

  Future<void> remove(String key) => _prefs.remove(key);

  Directory get directory => _directory ?? Directory.systemTemp;

  Future<File> file(String name) async {
    final Directory dir = Directory('${directory.path}${Platform.pathSeparator}umbrella');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}${Platform.pathSeparator}$name');
  }

  Future<String?> readFile(String name) async {
    try {
      final File target = await file(name);
      if (!await target.exists()) {
        return null;
      }
      final String content = await target.readAsString();
      return content;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> writeFile(String name, String content) async {
    File? tmp;
    try {
      final File target = await file(name);
      tmp = File('${target.path}.tmp');
      await tmp.writeAsString(content, flush: true);
      try {
        await tmp.rename(target.path);
      } on FileSystemException {
        await target.writeAsString(content, flush: true);
        if (await tmp.exists()) {
          await tmp.delete();
        }
      }
    } on FileSystemException {
      try {
        if (tmp != null && await tmp.exists()) {
          await tmp.delete();
        }
      } on FileSystemException {
      }
    }
  }

  Future<void> deleteFile(String name) async {
    try {
      final File target = await file(name);
      if (await target.exists()) {
        await target.delete();
      }
    } on FileSystemException {
    }
  }

  File fileSync(String name) {
    final Directory dir =
        Directory('${directory.path}${Platform.pathSeparator}umbrella');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return File('${dir.path}${Platform.pathSeparator}$name');
  }

  String? readFileSync(String name) {
    try {
      final File target = fileSync(name);
      if (!target.existsSync()) {
        return null;
      }
      return target.readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  void writeFileSync(String name, String content) {
    File? tmp;
    try {
      final File target = fileSync(name);
      tmp = File('${target.path}.tmp');
      tmp.writeAsStringSync(content, flush: true);
      try {
        tmp.renameSync(target.path);
      } on FileSystemException {
        target.writeAsStringSync(content, flush: true);
        if (tmp.existsSync()) {
          tmp.deleteSync();
        }
      }
    } on FileSystemException {
      try {
        if (tmp != null && tmp.existsSync()) {
          tmp.deleteSync();
        }
      } on FileSystemException {
      }
    }
  }
}

class StoreKeys {
  const StoreKeys._();

  static const String session = 'session.v1';
  static const String settings = 'settings.v1';
  static const String nodes = 'nodes.v1';
  static const String notifications = 'notifications.v1';
  static const String notificationsOwner = 'notifications.owner.v1';
  static const String landingSeen = 'landing.seen';
  static const String lastPhone = 'auth.lastPhone';
  static const String lastNode = 'vpn.lastNode';
  static const String filter = 'filter.v1';
  static const String deviceId = 'device.id';
  static const String deviceTrusted = 'device.trusted';
  static const String updateSkipped = 'update.skipped';
  static const String updateChannel = 'update.channel';
  static const String updateNoticedVersion = 'update.noticed_version';
  static const String telegramChannelPromptAt = 'telegram.channel.prompt.at';
  static const String appAnnouncementState = 'app.announcement.state.v1';
  static const String promoAnnouncementState = 'app.promo_announcement.state.v1';
  static const String securityScanCache = 'security.scan.cache.v1';
  static const String nodesCache = 'nodes-cache.json';

  static const String showCli = 'cli.show';

  static const String debugLogUntil = 'logs.debugUntil';

  static const String legacyPanelProfile = 'panel-profile.yml';
  static const String roundRobinCursor = 'vpn.roundRobinCursor';
}
