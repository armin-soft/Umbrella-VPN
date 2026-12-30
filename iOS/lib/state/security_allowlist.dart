import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

class SecurityAllowlistEntry {
  const SecurityAllowlistEntry({required this.path, required this.sha256});

  final String path;
  final String sha256;

  String encode() => jsonEncode(<String, String>{
        'path': path,
        'sha256': sha256,
      });

  static SecurityAllowlistEntry? decode(String raw) {
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map) {
        final String path = '${decoded['path'] ?? ''}'.trim();
        final String hash = '${decoded['sha256'] ?? ''}'.trim().toLowerCase();
        if (path.isNotEmpty && RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
          return SecurityAllowlistEntry(path: path, sha256: hash);
        }
      }
    } catch (_) {}
    return null;
  }
}

class SecurityAllowlist extends ChangeNotifier {
  SecurityAllowlist({bool? caseInsensitive})
      : _caseInsensitive = caseInsensitive ?? Platform.isWindows {
    _loading = _readPrefs();
  }

  static const String legacyPrefsKey = 'security_allowlist_paths';
  static const String prefsKey = 'security_allowlist_sha256_v2';

  final bool _caseInsensitive;
  final List<SecurityAllowlistEntry> _entries = <SecurityAllowlistEntry>[];
  late final Future<void> _loading;

  Future<void> get ready => _loading;

  List<String> get paths =>
      List<String>.unmodifiable(_entries.map((e) => e.path));

  List<SecurityAllowlistEntry> get entries =>
      List<SecurityAllowlistEntry>.unmodifiable(_entries);

  bool get isEmpty => _entries.isEmpty;

  String _clean(String raw) {
    String p = raw.trim().replaceAll('\\', '/');
    while (p.length > 1 && p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  String _key(String clean) => _caseInsensitive ? clean.toLowerCase() : clean;

  static Future<String?> hashFile(String path) async {
    try {
      final File file = File(path);
      if (!await file.exists()) return null;
      final Digest digest = await sha256.bind(file.openRead()).first;
      return digest.toString();
    } catch (_) {
      return null;
    }
  }

  static String? hashFileSync(String path) {
    RandomAccessFile? raf;
    try {
      final File file = File(path);
      if (!file.existsSync()) return null;
      raf = file.openSync();
      final _DigestSink sink = _DigestSink();
      final ByteConversionSink input = sha256.startChunkedConversion(sink);
      final List<int> buffer = List<int>.filled(64 * 1024, 0);
      while (true) {
        final int read = raf.readIntoSync(buffer);
        if (read <= 0) break;
        input.add(buffer.sublist(0, read));
      }
      input.close();
      return sink.digest?.toString();
    } catch (_) {
      return null;
    } finally {
      try {
        raf?.closeSync();
      } catch (_) {}
    }
  }

  bool allowsPath(String raw, {String? knownSha256}) {
    final String target = _key(_clean(raw));
    if (target.isEmpty) return false;
    for (final SecurityAllowlistEntry entry in _entries) {
      if (_key(entry.path) != target) continue;
      final String? hash =
          (knownSha256 != null && knownSha256.isNotEmpty)
              ? knownSha256.toLowerCase()
              : hashFileSync(_clean(raw));
      return hash != null && hash == entry.sha256;
    }
    return false;
  }

  bool allows(SecurityThreat threat) =>
      allowsPath(threat.path, knownSha256: threat.sha256) ||
      allowsPath(threat.target, knownSha256: threat.sha256);

  Future<bool> add(String raw) async {
    await ready;
    final String clean = _clean(raw);
    if (clean.isEmpty) return false;

    final FileSystemEntityType type =
        await FileSystemEntity.type(clean, followLinks: false);
    final List<SecurityAllowlistEntry> next = <SecurityAllowlistEntry>[];
    if (type == FileSystemEntityType.file) {
      final String? hash = await hashFile(clean);
      if (hash == null) return false;
      next.add(SecurityAllowlistEntry(path: clean, sha256: hash));
    } else if (type == FileSystemEntityType.directory) {
      int scanned = 0;
      await for (final FileSystemEntity entity
          in Directory(clean).list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        if (++scanned > 500) break;
        final String? hash = await hashFile(entity.path);
        if (hash != null) {
          next.add(
            SecurityAllowlistEntry(path: _clean(entity.path), sha256: hash),
          );
        }
      }
      if (next.isEmpty) return false;
    } else {
      return false;
    }

    bool changed = false;
    for (final SecurityAllowlistEntry entry in next) {
      final int existing = _entries
          .indexWhere((e) => _key(e.path) == _key(entry.path));
      if (existing >= 0) {
        if (_entries[existing].sha256 != entry.sha256) {
          _entries[existing] = entry;
          changed = true;
        }
      } else {
        _entries.add(entry);
        changed = true;
      }
    }
    if (!changed) return false;
    await _save();
    notifyListeners();
    return true;
  }

  Future<void> remove(String raw) async {
    await ready;
    final String target = _key(_clean(raw));
    final int before = _entries.length;
    _entries.removeWhere((e) {
      final String key = _key(e.path);
      return key == target || key.startsWith('$target/');
    });
    if (_entries.length == before) return;
    await _save();
    notifyListeners();
  }

  Future<void> _readPrefs() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final List<String> stored =
          prefs.getStringList(prefsKey) ?? const <String>[];
      for (final String raw in stored) {
        final SecurityAllowlistEntry? entry =
            SecurityAllowlistEntry.decode(raw);
        if (entry == null) continue;
        final String clean = _clean(entry.path);
        if (_entries.any((e) => _key(e.path) == _key(clean))) continue;
        _entries.add(
          SecurityAllowlistEntry(path: clean, sha256: entry.sha256),
        );
      }
      if (prefs.containsKey(legacyPrefsKey)) {
        await prefs.remove(legacyPrefsKey);
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        prefsKey,
        _entries.map((e) => e.encode()).toList(),
      );
    } catch (_) {}
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
}
