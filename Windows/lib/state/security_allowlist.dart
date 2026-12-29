import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

class SecurityAllowlist extends ChangeNotifier {
  SecurityAllowlist({bool? caseInsensitive})
      : _caseInsensitive = caseInsensitive ?? Platform.isWindows {
    _loading = _readPrefs();
  }

  static const String prefsKey = 'security_allowlist_paths';

  final bool _caseInsensitive;
  final List<String> _entries = <String>[];
  late final Future<void> _loading;

  Future<void> get ready => _loading;

  List<String> get paths => List<String>.unmodifiable(_entries);

  bool get isEmpty => _entries.isEmpty;

  String _clean(String raw) {
    String p = raw.trim().replaceAll('\\', '/');
    while (p.length > 1 && p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  String _key(String clean) => _caseInsensitive ? clean.toLowerCase() : clean;

  bool _covers(String entryKey, String targetKey) {
    if (targetKey == entryKey) return true;
    final String prefix = entryKey.endsWith('/') ? entryKey : '$entryKey/';
    return targetKey.startsWith(prefix);
  }

  bool allowsPath(String raw) {
    final String target = _key(_clean(raw));
    if (target.isEmpty) return false;
    for (final String entry in _entries) {
      if (_covers(_key(entry), target)) return true;
    }
    return false;
  }

  bool allows(SecurityThreat threat) =>
      allowsPath(threat.path) || allowsPath(threat.target);

  Future<bool> add(String raw) async {
    await ready;
    final String clean = _clean(raw);
    if (clean.isEmpty || allowsPath(clean)) return false;
    final String childPrefix = _key(clean).endsWith('/')
        ? _key(clean)
        : '${_key(clean)}/';
    _entries.removeWhere((String e) => _key(e).startsWith(childPrefix));
    _entries.add(clean);
    await _save();
    notifyListeners();
    return true;
  }

  Future<void> remove(String raw) async {
    await ready;
    final String target = _key(_clean(raw));
    final int before = _entries.length;
    _entries.removeWhere((String e) => _key(e) == target);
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
        final String clean = _clean(raw);
        if (clean.isEmpty) continue;
        final String key = _key(clean);
        if (_entries.any((String e) => _key(e) == key)) continue;
        _entries.add(clean);
      }
    } catch (_) {
    }
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(prefsKey, List<String>.from(_entries));
    } catch (_) {}
  }
}
