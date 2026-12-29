import 'dart:convert';
import 'dart:io';

import '../core/storage.dart';
import '../core/utils.dart';
import '../models/models.dart';
import 'umbrella_core.dart';

class CliSession {
  CliSession._();

  static final CliSession instance = CliSession._();

  Process? _process;
  bool _windowOpened = false;

  bool get running => _process != null || _windowOpened;

  void adopt(Process process, {bool detachedWindow = false}) {
    _process = process;
    if (detachedWindow) {
      _windowOpened = true;
    }
    process.exitCode.whenComplete(() {
      if (identical(_process, process)) {
        _process = null;
      }
    });
  }

  void dropForShutdown() {
    final Process? process = _process;
    _process = null;
    _windowOpened = false;
    if (process != null) {
      try {
        process.kill();
      } on Object {
      }
    }
  }

  Future<void> close() async {
    final Process? process = _process;
    final bool hadWindow = _windowOpened;
    _process = null;
    _windowOpened = false;
    if (process != null) {
      try {
        process.kill();
      } on ProcessException {
      }
    }
    if (hadWindow && Platform.isWindows) {
      try {
        await Process.run(
          'taskkill',
          <String>['/F', '/T', '/IM', UmbrellaCore.cliBinary],
          runInShell: false,
        );
      } on Exception {
      }
    }
  }

  static Future<String> writeSession(
    CliSessionFile file,
    String runDir,
  ) async {
    await Directory(runDir).create(recursive: true);
    final String path =
        '$runDir${Platform.pathSeparator}umbrella-cli.json';
    await File(path)
        .writeAsString(jsonEncode(file.toJson()), flush: true);
    return path;
  }

  static Future<bool> openWindow({
    required String session,
    required String title,
  }) async {
    final CliSessionFile? file = CliSessionFile.parse(
      await File(session).readAsString(),
    );
    if (file == null || file.exe.isEmpty || !File(file.exe).existsSync()) {
      return false;
    }
    if (!isSafeForCmdStart(<String>[title, file.exe, file.workDir, ...file.args])) {
      return false;
    }
    final List<String> command = <String>[
      '/c',
      'start',
      title,
      if (file.workDir.isNotEmpty) ...<String>['/D', file.workDir],
      file.exe,
      ...file.args,
    ];
    try {
      final Process shell = await Process.start(
        'cmd.exe',
        command,
        environment: UmbrellaCore.ownerEnvironment(file.env),
        mode: ProcessStartMode.detached,
      );
      instance.adopt(shell, detachedWindow: true);
      return true;
    } on ProcessException {
      return false;
    }
  }

  static bool isSafeForCmdStart(List<String> values) {
    for (final String value in values) {
      if (value.contains(RegExp(r'[&|<>^%"\r\n]'))) {
        return false;
      }
    }
    return true;
  }

  static String get connectionTitle => 'Umbrella CLI — تونل کامل';

  static bool wanted(AppSettings settings) => settings.showCli;

  static const String storeKey = StoreKeys.showCli;
}

class CliSessionFile {
  const CliSessionFile({
    required this.exe,
    required this.args,
    required this.workDir,
    required this.coreName,
    required this.logPath,
    required this.title,
    this.env = const <String, String>{},
  });

  final String exe;
  final List<String> args;
  final String workDir;
  final String coreName;
  final String logPath;
  final String title;
  final Map<String, String> env;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'exe': exe,
        'args': args,
        'workDir': workDir,
        'core': coreName,
        'log': logPath,
        'title': title,
        'env': env,
      };

  static CliSessionFile fromJson(Map<String, dynamic> json) {
    return CliSessionFile(
      exe: JsonX.text(json['exe']),
      args: JsonX.asList(json['args'])
          .map((Object? item) => item.toString())
          .toList(),
      workDir: JsonX.text(json['workDir']),
      coreName: JsonX.text(json['core']),
      logPath: JsonX.text(json['log']),
      title: JsonX.text(json['title'], UmbrellaCli.title),
      env: JsonX.asMap(json['env']).map<String, String>(
        (String key, Object? value) => MapEntry<String, String>(key, '$value'),
      ),
    );
  }

  static CliSessionFile? parse(String raw) {
    if (raw.trim().isEmpty) {
      return null;
    }
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return null;
      }
      final CliSessionFile file = CliSessionFile.fromJson(JsonX.asMap(decoded));
      if (file.exe.isEmpty) {
        return null;
      }
      return file;
    } on FormatException {
      return null;
    }
  }
}

class UmbrellaCli {
  const UmbrellaCli._();

  static const String title = 'Umbrella CLI';

  static const String readyPrefix = 'UMBRELLA_CORE_READY ';

  static const String errorPrefix = 'UMBRELLA_CORE_ERROR ';
}
