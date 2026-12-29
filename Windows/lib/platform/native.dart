import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/utils.dart';
import '../models/models.dart';

class NativeHttpResponse {
  const NativeHttpResponse({
    required this.ok,
    required this.statusCode,
    required this.bodyBytes,
    this.contentType = '',
    this.winError = 0,
    this.error = '',
  });

  final bool ok;
  final int statusCode;
  final Uint8List bodyBytes;
  final String contentType;
  final int winError;
  final String error;
}

class BatteryPowerState {
  const BatteryPowerState({
    required this.hasBattery,
    required this.onBattery,
    required this.energySaver,
    this.isLaptop,
    this.powerKnown = true,
    this.batteryPercent = -1,
  });
  final bool hasBattery;
  final bool onBattery;
  final bool energySaver;
  final bool? isLaptop;
  final bool powerKnown;
  final int batteryPercent;
  bool get isCriticallyLowBattery =>
      powerKnown &&
      hasBattery &&
      onBattery &&
      batteryPercent >= 0 &&
      batteryPercent < 5;
  bool get shouldOptimize => isLaptop == true && powerKnown && hasBattery &&
      (onBattery || energySaver);
}

class NativeBridge {
  NativeBridge();

  static const MethodChannel _channel = MethodChannel('ir.umbrella.app/native');
  static const EventChannel _trayChannel = EventChannel('ir.umbrella.app/tray');

  bool _available = true;
  bool get available => _available;

  String _lastError = '';
  String get lastError => _lastError;

  Future<T?> _invoke<T>(String method, [Map<String, dynamic>? args]) async {
    if (!_available) {
      return null;
    }
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException catch (error) {
      _available = false;
      _lastError = 'MissingPluginException: ${error.message ?? method}';
      return null;
    } on PlatformException catch (error) {
      _lastError = '${error.code}: ${error.message ?? method}';
      return null;
    }
  }

  Future<int> _dartTcpPing(String host, int port, int timeoutMs) async {
    final Stopwatch watch = Stopwatch()..start();
    try {
      final Socket socket = await Socket.connect(
        host,
        port,
        timeout: Duration(milliseconds: timeoutMs),
      );
      socket.destroy();
      return watch.elapsedMilliseconds;
    } on Object {
      return -1;
    }
  }

  Future<int> _dartPing(String host, int timeoutMs) async {
    try {
      final ProcessResult result = await Process.run(
        'ping',
        <String>['-n', '1', '-w', '$timeoutMs', host],
        runInShell: false,
      );
      final String text = _asciiDigits('${result.stdout}\n${result.stderr}');
      final RegExpMatch? match =
          RegExp(r'(?:time|زمان)\s*[=<]\s*([0-9]+)\s*(?:ms|میلی)').firstMatch(text);
      if (match != null) {
        final int? value = int.tryParse(match.group(1) ?? '');
        if (value != null) {
          return value;
        }
      }
    } on Object {
      return -1;
    }
    return -1;
  }

  static String _asciiDigits(String text) {
    const String persian = '۰۱۲۳۴۵۶۷۸۹';
    const String arabic = '٠١٢٣٤٥٦٧٨٩';
    final StringBuffer buffer = StringBuffer();
    for (final int code in text.runes) {
      final String char = String.fromCharCode(code);
      final int persianIndex = persian.indexOf(char);
      if (persianIndex >= 0) {
        buffer.write(persianIndex);
        continue;
      }
      final int arabicIndex = arabic.indexOf(char);
      if (arabicIndex >= 0) {
        buffer.write(arabicIndex);
        continue;
      }
      buffer.write(char);
    }
    return buffer.toString();
  }

  static const String _inetKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';

  Future<bool> _reg(List<String> args) async {
    try {
      final ProcessResult result = await Process.run('reg', args, runInShell: false);
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }

  Future<bool> _dartDisableSystemProxy() async {
    final String? server = await _regQueryString('ProxyServer');
    if (server == null || !isLoopbackProxyServer(server)) {
      return true;
    }
    final bool ok = await _reg(<String>[
      'add', _inetKey, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d', '0', '/f',
    ]);
    if (ok) {
      await _reg(<String>['delete', _inetKey, '/v', 'ProxyOverride', '/f']);
    }
    return ok;
  }

  static bool isLoopbackProxyServer(String server) {
    final String lower = server.toLowerCase();
    return lower.contains('127.0.0.1:') || lower.contains('localhost:') ||
        lower.contains('[::1]:');
  }

  Future<String?> _regQueryString(String valueName) async {
    try {
      final ProcessResult result = await Process.run(
        'reg',
        <String>['query', _inetKey, '/v', valueName],
        runInShell: false,
      );
      if (result.exitCode != 0) return null;
      for (final String line in '${result.stdout}'.split(RegExp(r'\r?\n'))) {
        final RegExpMatch? match = RegExp(
          r'^\s*' + RegExp.escape(valueName) + r'\s+REG_(?:SZ|EXPAND_SZ)\s+(.*)$',
        ).firstMatch(line);
        if (match != null) return match.group(1)?.trim();
      }
      return null;
    } on Object {
      return null;
    }
  }

  Future<List<String>> _taskList() async {
    try {
      final ProcessResult result = await Process.run(
        'tasklist',
        <String>['/FO', 'CSV', '/NH'],
        runInShell: false,
      );
      final String text = '${result.stdout}';
      final List<String> names = <String>[];
      for (final String line in text.split(RegExp(r'\r?\n'))) {
        final int start = line.indexOf('"');
        if (start < 0) {
          continue;
        }
        final int end = line.indexOf('"', start + 1);
        if (end <= start) {
          continue;
        }
        names.add(line.substring(start + 1, end).toLowerCase());
      }
      return names;
    } on Object {
      return <String>[];
    }
  }

  Future<int> _dartKillByName(String name) async {
    if (!isSafeImageName(name)) {
      return 0;
    }
    final String image = name.toLowerCase().endsWith('.exe')
        ? name.toLowerCase()
        : '${name.toLowerCase()}.exe';
    try {
      final ProcessResult result = await Process.run(
        'taskkill',
        <String>['/F', '/IM', image],
        runInShell: false,
      );
      return result.exitCode == 0 ? 1 : 0;
    } on Object {
      return 0;
    }
  }

  Stream<String> get trayEvents {
    if (!_available) {
      return const Stream<String>.empty();
    }
    return _trayChannel
        .receiveBroadcastStream()
        .map((Object? event) => event?.toString() ?? '')
        .handleError((Object error) => '');
  }

  Future<bool> isElevated() async {
    final bool? elevated = await _invoke<bool>('isElevated');
    if (elevated != null) {
      return elevated;
    }
    try {
      final ProcessResult result = await Process.run(
        'net',
        <String>['session'],
        runInShell: false,
      );
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }

  Future<bool> relaunchElevated() async =>
      await _invoke<bool>('relaunchElevated') ?? false;

  Future<bool> runElevated(String exe, {String args = ''}) async {
    final bool? ok = await _invoke<bool>('runElevated', <String, dynamic>{
      'exe': exe,
      'args': args,
    });
    if (ok != null) {
      return ok;
    }
    try {
      String psQuote(String v) => "'${v.replaceAll("'", "''")}'";
      final String dir = File(exe).parent.path;
      final String argClause = args.trim().isEmpty
          ? ''
          : ' -ArgumentList ${psQuote(args.trim())}';
      final String script =
          "\$ErrorActionPreference='Stop'; try { "
          'Start-Process -FilePath ${psQuote(exe)}'
          ' -WorkingDirectory ${psQuote(dir)}'
          '$argClause -Verb RunAs'
          ' } catch { exit 1 }';
      final ProcessResult result = await Process.run(
        'powershell',
        <String>[
          '-NoProfile',
          '-NonInteractive',
          '-WindowStyle',
          'Hidden',
          '-Command',
          script,
        ],
        runInShell: false,
      ).timeout(const Duration(seconds: 120));
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }

  Future<Size?> primaryWorkArea() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('primaryWorkArea');
      final width = raw?['width'];
      final height = raw?['height'];
      if (width is! num || height is! num || !width.isFinite ||
          !height.isFinite || width <= 0 || height <= 0) return null;
      return Size(width.toDouble(), height.toDouble());
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<BatteryPowerState?> powerStatus() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('powerStatus');
      if (raw == null) return null;
      final bool? laptop = raw['isLaptop'] is bool ? raw['isLaptop'] as bool : null;
      final bool known = raw['known'] == true && raw['hasBattery'] is bool &&
          raw['onBattery'] is bool && raw['energySaver'] is bool;
      if (!known && laptop == null) return null;
      return BatteryPowerState(
        isLaptop: laptop,
        powerKnown: known,
        hasBattery: known && raw['hasBattery'] == true,
        onBattery: known && raw['onBattery'] == true,
        energySaver: known && raw['energySaver'] == true,
        batteryPercent: raw['batteryPercent'] is int
            ? raw['batteryPercent'] as int
            : -1,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<int?> processCpuTimeMicros() async {
    try {
      final int? us = await _channel.invokeMethod<int>('processCpuTimeUs');
      return us != null && us >= 0 ? us : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<DeviceProfile> deviceInfo() async {
    final Map<Object?, Object?>? raw =
        await _invoke<Map<Object?, Object?>>('deviceInfo');
    if (raw == null || raw.isEmpty) {
      return DeviceProfile.empty;
    }
    return DeviceProfile.fromNative(Map<String, dynamic>.from(raw));
  }

  Future<String> localIp() async => await _invoke<String>('localIp') ?? '';

  Future<String> adapterName() async =>
      await _invoke<String>('adapterName') ?? '';

  Future<({bool online, String adapter, String ip, String fingerprint})?>
      networkState() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('networkState');
      if (raw == null) return null;
      return (
        online: raw['online'] == true,
        adapter: raw['adapter']?.toString() ?? '',
        ip: raw['ip']?.toString() ?? '',
        fingerprint: raw['fingerprint']?.toString() ?? '',
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<String> foregroundProcess() async {
    try {
      return await _invoke<String>('foregroundProcess') ?? '';
    } on Object {
      return '';
    }
  }

  Future<Map<String, String>> resolveProcessLabels(List<String> names) async {
    if (names.isEmpty) return const <String, String>{};
    try {
      final Map<Object?, Object?>? raw =
          await _invoke<Map<Object?, Object?>>(
        'resolveProcessLabels',
        <String, dynamic>{'names': names},
      );
      if (raw == null || raw.isEmpty) return const <String, String>{};
      final Map<String, String> out = <String, String>{};
      raw.forEach((Object? k, Object? v) {
        final String key = k?.toString().trim() ?? '';
        final String val = v?.toString().trim() ?? '';
        if (key.isNotEmpty && val.isNotEmpty) {
          out[key] = val;
        }
      });
      return out;
    } on Object {
      return const <String, String>{};
    }
  }

  static bool isSafePingHost(String host) {
    final String clean = host.trim();
    if (clean.isEmpty || clean.length > 253 || clean.startsWith('-')) {
      return false;
    }
    return RegExp(r'^[A-Za-z0-9._:\[\]-]+$').hasMatch(clean);
  }

  static bool isSafeImageName(String name) {
    final String clean = name.trim();
    if (clean.isEmpty || clean.length > 128) return false;
    if (clean.contains('\\') || clean.contains('/') ||
        clean.contains('*') || clean.contains('?') ||
        clean.contains('"') || clean.startsWith('-')) {
      return false;
    }
    return RegExp(r'^[A-Za-z0-9][A-Za-z0-9 ._()-]*$').hasMatch(clean);
  }

  static bool isValidSha1Hex(String value) =>
      RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(value.trim());

  Future<int> ping(String host, {int timeoutMs = 1500}) =>
      isSafePingHost(host) ? _dartPing(host.trim(), timeoutMs) : Future<int>.value(-1);

  Future<int> tcpPing(String host, int port, {int timeoutMs = 1500}) =>
      _dartTcpPing(host, port, timeoutMs);

  Future<int> spawn({
    required String exe,
    String args = '',
    String workDir = '',
    bool hidden = true,
    String logPath = '',
  }) async =>
      await _invoke<int>('spawn', <String, dynamic>{
        'exe': exe,
        'args': args,
        'workDir': workDir,
        'hidden': hidden,
        'logPath': logPath,
      }) ??
      -1;

  Future<String> lastSpawnError() async =>
      await _invoke<String>('lastSpawnError') ?? '';

  Future<bool> attachCoreJob(int pid) async {
    if (pid <= 0) return false;
    return await _invoke<bool>('attachCoreJob', <String, dynamic>{'pid': pid}) ??
        false;
  }

  static bool _winHttpAvailable = true;

  static void resetHttpAvailabilityForTest() {
    _winHttpAvailable = true;
  }

  static Future<NativeHttpResponse?> performHttpRequest({
    required String method,
    required String url,
    Map<String, String> headers = const <String, String>{},
    String body = '',
    int timeoutMs = 15000,
    bool useProxy = false,
  }) async {
    if (!Platform.isWindows || !_winHttpAvailable) {
      return null;
    }
    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMethod<Map<Object?, Object?>>(
        'httpRequest',
        <String, dynamic>{
          'method': method,
          'url': url,
          'headers': headers,
          'body': body,
          'timeoutMs': timeoutMs,
          'useProxy': useProxy,
        },
      ).timeout(Duration(milliseconds: timeoutMs + 3000));
      if (raw == null) {
        return null;
      }
      final Object? rawBytes = raw['bodyBytes'];
      final Uint8List bytes;
      if (rawBytes is Uint8List) {
        bytes = rawBytes;
      } else if (rawBytes is List<int>) {
        bytes = Uint8List.fromList(rawBytes);
      } else {
        bytes = Uint8List(0);
      }
      return NativeHttpResponse(
        ok: raw['ok'] == true,
        statusCode: JsonX.integer(raw['statusCode']),
        bodyBytes: bytes,
        contentType: raw['contentType']?.toString() ?? '',
        winError: JsonX.integer(raw['winError']),
        error: raw['error']?.toString() ?? '',
      );
    } on MissingPluginException {
      _winHttpAvailable = false;
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return NativeHttpResponse(
        ok: false,
        statusCode: 0,
        bodyBytes: Uint8List(0),
        winError: 12002,
        error: 'channel_timeout',
      );
    } on Object {
      return null;
    }
  }

  Future<int> shutdownCores({bool skipIfClean = false}) async {
    final int? count = await _invoke<int>(
      'shutdownCores',
      <String, dynamic>{'skipIfClean': skipIfClean},
    );
    if (count != null) {
      return count;
    }
    int killed = 0;
    for (final String name in const <String>[
      'UmbrellaCli.exe',
      'UmbrellaCoreEngine.exe',
      'UmbrellaAdmin.exe',
    ]) {
      killed += await _dartKillByName(name);
    }
    await _dartDisableSystemProxy();
    return killed;
  }

  Future<bool> killPid(int pid) async {
    if (pid <= 0) {
      return false;
    }
    final bool? ok =
        await _invoke<bool>('killPid', <String, dynamic>{'pid': pid});
    if (ok != null) {
      return ok;
    }
    try {
      final ProcessResult result = await Process.run(
        'taskkill',
        <String>['/F', '/PID', '$pid'],
        runInShell: false,
      );
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }

  Future<int> killByName(String name) async {
    if (!isSafeImageName(name)) {
      return 0;
    }
    final String image = name.trim().toLowerCase().endsWith('.exe')
        ? name.trim()
        : '${name.trim()}.exe';
    final int? count =
        await _invoke<int>('killByName', <String, dynamic>{'name': image});
    if (count != null) {
      return count;
    }
    return _dartKillByName(image);
  }

  Future<List<int>> pidsHoldingPort(int port) async {
    final List<Object?>? raw =
        await _invoke<List<Object?>>('pidsHoldingPort', <String, dynamic>{
      'port': port,
    });
    if (raw != null && raw.isNotEmpty) {
      return raw
          .map((Object? item) => int.tryParse('$item') ?? 0)
          .where((int pid) => pid > 0)
          .toList();
    }
    return _netstatPids(port);
  }

  Future<List<int>> _netstatPids(int port) async {
    final List<int> pids = <int>[];
    try {
      final ProcessResult result = await Process.run(
        'netstat',
        <String>['-ano', '-p', 'tcp'],
        runInShell: false,
      );
      for (final String row in '${result.stdout}'.split(RegExp(r'\r?\n'))) {
        final List<String> cols = row
            .trim()
            .split(RegExp(r'\s+'))
            .where((String part) => part.isNotEmpty)
            .toList();
        if (cols.length < 5 || !cols[0].toUpperCase().startsWith('TCP')) {
          continue;
        }
        if (!cols[1].endsWith(':$port')) {
          continue;
        }
        if (cols.length < 5 || cols[3].toUpperCase() != 'LISTENING') {
          continue;
        }
        final int? pid = int.tryParse(cols[4]);
        if (pid != null && pid > 0 && !pids.contains(pid)) {
          pids.add(pid);
        }
      }
    } on Object {
      return <int>[];
    }
    return pids;
  }

  Future<String> processNameOf(int pid) async {
    final String? name =
        await _invoke<String>('processNameOf', <String, dynamic>{'pid': pid});
    if (name != null && name.isNotEmpty) {
      return name;
    }
    try {
      final ProcessResult result = await Process.run(
        'tasklist',
        <String>['/FI', 'PID eq $pid', '/FO', 'CSV', '/NH'],
        runInShell: false,
      );
      final String out = '${result.stdout}'.trim();
      if (out.isEmpty || out.startsWith('INFO')) {
        return '';
      }
      final List<String> cols = out
          .split(',')
          .map((String part) => part.replaceAll('"', '').trim())
          .toList();
      return cols.isEmpty ? '' : cols.first;
    } on Object {
      return '';
    }
  }

  Future<String> processPathOf(int pid) async {
    final String? path =
        await _invoke<String>('processPathOf', <String, dynamic>{'pid': pid});
    if (path != null && path.isNotEmpty) {
      return path;
    }
    try {
      final ProcessResult result = await Process.run(
        'powershell',
        <String>[
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          '(Get-Process -Id $pid -ErrorAction SilentlyContinue).Path',
        ],
        runInShell: false,
      );
      return '${result.stdout}'.trim();
    } on Object {
      return '';
    }
  }

  Future<bool> isRunning(String name) async {
    final bool? running =
        await _invoke<bool>('isRunning', <String, dynamic>{'name': name});
    if (running == true) {
      return true;
    }
    final String image = name.toLowerCase().endsWith('.exe')
        ? name.toLowerCase()
        : '${name.toLowerCase()}.exe';
    final List<String> names = await _taskList();
    return names.contains(image);
  }

  Future<List<String>> runningCores() async {
    final List<Object?>? raw =
        await _invoke<List<Object?>>('runningCores');
    if (raw != null) {
      return raw.map((Object? item) => item.toString()).toList();
    }
    const List<String> known = <String>[
      'xray.exe',
      'mihomo.exe',
      'clash-meta.exe',
      'v2ray.exe',
      'sing-box.exe',
      'hysteria.exe',
      'tuic.exe',
    ];
    final List<String> names = await _taskList();
    return names
        .where((String item) => known.contains(item))
        .map((String item) => item.replaceAll('.exe', ''))
        .toList();
  }

  Future<int> closeConflictingVpns({
    List<String> excludeDirs = const <String>[],
    List<int> excludePids = const <int>[],
  }) async {
    if (!available) {
      return 0;
    }
    final int? count = await _invoke<int>(
      'terminateForeignVpns',
      <String, dynamic>{
        'excludeDirs': excludeDirs,
        'excludePids': excludePids,
      },
    );
    if (count != null) {
      return count;
    }
    if (!Platform.isWindows) {
      return 0;
    }
    int killed = 0;
    for (final String core in await runningCores()) {
      killed += await _dartKillByName(core);
    }
    await _dartDisableSystemProxy();
    return killed;
  }

  Future<bool> disableSystemProxy() async {
    final bool? ok = await _invoke<bool>('disableSystemProxy');
    if (ok != null) {
      return ok;
    }
    return _dartDisableSystemProxy();
  }

  Future<bool> systemProxyEnabled() async =>
      await _invoke<bool>('systemProxyEnabled') ?? false;

  Future<bool> flushDns() => _run('ipconfig', <String>['/flushdns']);

  Future<bool> _run(String exe, List<String> args) async {
    try {
      final ProcessResult result = await Process.run(exe, args, runInShell: false);
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }

  Future<TunnelStats> tunnelStats({String hint = 'sing-box'}) async {
    final Map<Object?, Object?>? raw = await _invoke<Map<Object?, Object?>>(
      'tunnelStats',
      <String, dynamic>{'hint': hint},
    );
    if (raw == null) {
      return TunnelStats.empty;
    }
    final Map<String, dynamic> map = Map<String, dynamic>.from(raw);
    return TunnelStats(
      rx: JsonX.integer(map['rx']),
      tx: JsonX.integer(map['tx']),
      available: JsonX.boolean(map['available']),
      adapter: JsonX.text(map['adapter']),
    );
  }

  static const String _runKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';

  Future<bool> setAutostart(
    bool enabled, {
    String appName = 'UmbrellaVPN',
  }) async {
    final bool? nativeResult = await _invoke<bool>(
      'autostart',
      <String, dynamic>{
        'enabled': enabled,
        'appName': appName,
      },
    );
    if (nativeResult == true) {
      return true;
    }
    if (!Platform.isWindows) {
      return false;
    }
    if (!enabled) {
      final bool existed = await autostartEnabled(appName: appName);
      if (!existed) {
        return true;
      }
      return _reg(<String>['delete', _runKey, '/v', appName, '/f']);
    }
    final String exe = await exePath();
    if (exe.isEmpty) {
      return false;
    }
    return _reg(<String>[
      'add',
      _runKey,
      '/v',
      appName,
      '/t',
      'REG_SZ',
      '/d',
      '"$exe" --autostart --minimized',
      '/f',
    ]);
  }

  Future<bool> autostartEnabled({String appName = 'UmbrellaVPN'}) async {
    final bool? nativeResult = await _invoke<bool>(
      'autostartEnabled',
      <String, dynamic>{'appName': appName},
    );
    if (nativeResult != null) {
      return nativeResult;
    }
    if (!Platform.isWindows) {
      return false;
    }
    return _reg(<String>['query', _runKey, '/v', appName]);
  }

  Future<String> exePath() async {
    final String? path = await _invoke<String>('exePath');
    if (path != null && path.isNotEmpty) {
      return path;
    }
    return Platform.resolvedExecutable;
  }

  Future<String> dataDir() async => await _invoke<String>('dataDir') ?? '';

  Future<bool> restoreNetworkDefaults() async {
    final bool proxy = await disableSystemProxy();
    await flushDns();
    return proxy;
  }

  Future<bool> trayInit() async => await _invoke<bool>('trayInit') ?? false;

  Future<bool> trayIcon(String path) async =>
      await _invoke<bool>('trayIcon', <String, dynamic>{'path': path}) ?? false;

  Future<bool> trayTooltip(String text) async =>
      await _invoke<bool>('trayTooltip', <String, dynamic>{'text': text}) ??
      false;

  Future<bool> trayMenu({
    required String connectLabel,
    required String disconnectLabel,
    required bool connected,
  }) async =>
      await _invoke<bool>('trayMenu', <String, dynamic>{
        'connectLabel': connectLabel,
        'disconnectLabel': disconnectLabel,
        'connected': connected,
      }) ??
      false;

  Future<bool> trayBalloon({
    required String title,
    required String body,
    bool warning = false,
  }) async =>
      await _invoke<bool>('trayBalloon', <String, dynamic>{
        'title': title,
        'body': body,
        'warning': warning,
      }) ??
      false;

  Future<bool> trayDestroy() async => await _invoke<bool>('trayDestroy') ?? false;

  Future<List<InstalledAppInfo>> installedApps() async {
    final List<Object?>? raw = await _invoke<List<Object?>>('getInstalledApps');
    if (raw != null) {
      return raw
          .map((Object? item) =>
              InstalledAppInfo.fromMap(JsonX.asMap(item)))
          .where((InstalledAppInfo app) => app.ruleTarget.isNotEmpty)
          .toList();
    }
    final List<String> running = await _taskList();
    final Set<String> seen = <String>{};
    final List<InstalledAppInfo> out = <InstalledAppInfo>[];
    for (final String proc in running) {
      if (proc.isEmpty ||
          proc == 'umbrellavpn.exe' ||
          proc == 'umbrellacli.exe' ||
          !seen.add(proc)) {
        continue;
      }
      out.add(InstalledAppInfo(name: proc, processName: proc, running: true));
    }
    out.sort((InstalledAppInfo a, InstalledAppInfo b) =>
        a.name.compareTo(b.name));
    return out;
  }

  Future<String?> pickExecutableFile() async {
    final String? path = await _invoke<String>('pickExecutableFile');
    if (path == null || path.trim().isEmpty) return null;
    return path.trim();
  }

  static Future<SecurityScanResult?> quickScanDeviceSecurity(
    NativeBridge bridge,
  ) async {
    if (bridge.runtimeType != NativeBridge || !bridge.available) {
      return null;
    }
    final Map<Object?, Object?>? raw =
        await bridge._invoke<Map<Object?, Object?>>(
      'scanDeviceSecurity',
      const <String, dynamic>{'quick': true},
    );
    if (raw == null) {
      return null;
    }
    return SecurityScanResult.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<SecurityScanResult> scanDeviceSecurity() async {
    final Map<Object?, Object?>? raw =
        await _invoke<Map<Object?, Object?>>('scanDeviceSecurity');
    if (raw != null) {
      return SecurityScanResult.fromJson(Map<String, dynamic>.from(raw));
    }
    final List<String> names = await _taskList();
    final List<SecurityThreat> found = <SecurityThreat>[];
    for (final String n in names) {
      if (n.contains('jumpjump') || n.contains('jump-jump')) {
        found.add(SecurityThreat(
          key: 'malware:jumpjump',
          name: 'جامپ جامپ (بدافزار مخرب)',
          category: 'malware',
          severity: 'critical',
          target: n,
          detail: 'نرم افزار مخرب جامپ جامپ در حال اجرا شناسایی شد.',
          remediationKind: 'process',
          processName: n,
          active: true,
        ));
      } else if (n.contains('psiphon')) {
        found.add(SecurityThreat(
          key: 'vpn:psiphon',
          name: 'Psiphon (فیلترشکن ناسازگار)',
          category: 'conflicting_vpn',
          severity: 'high',
          target: n,
          detail: 'فیلترشکن سایفون در حال اجرا است و با آمبرلا تداخل دارد.',
          remediationKind: 'process',
          processName: n,
          active: true,
        ));
      }
    }
    return SecurityScanResult(
      clean: found.isEmpty,
      scannedProcesses: names.length,
      scannedAtMs: DateTime.now().millisecondsSinceEpoch,
      threats: found,
    );
  }

  Future<RemediationResult> remediateSecurityThreat(SecurityThreat threat) async {
    final Map<Object?, Object?>? raw = await _invoke<Map<Object?, Object?>>(
      'remediateSecurityThreat',
      threat.toNativePayload(),
    );
    if (raw != null) {
      return RemediationResult.fromJson(Map<String, dynamic>.from(raw));
    }
    if (threat.processName.isNotEmpty) {
      final int killed = await _dartKillByName(threat.processName);
      if (killed > 0) {
        return const RemediationResult(
          ok: true,
          actionTaken: true,
          stillPresent: false,
          message: 'فرآیند با موفقیت متوقف شد.',
        );
      }
    }
    return const RemediationResult(
      ok: false,
      actionTaken: false,
      stillPresent: true,
      message: 'حذف خودکار نیازمند دسترسی کامل سیستم است.',
    );
  }

  Future<bool> isHttpsCaTrusted({required String sha1Hex}) async {
    final String clean = sha1Hex.trim().toLowerCase();
    if (!isValidSha1Hex(clean)) return false;
    final bool? nativeRes = await _invoke<bool>(
      'isHttpsCaTrusted',
      <String, dynamic>{'sha1Hex': clean},
    );
    if (nativeRes != null) return nativeRes;
    if (!Platform.isWindows ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return false;
    }
    try {
      final ProcessResult res = await Process.run(
        'certutil',
        <String>['-user', '-verifystore', 'Root', clean],
        runInShell: false,
      );
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<({bool ok, bool needsManualConfirm, String message})> installHttpsCa({
    required String certPath,
    required String certPem,
  }) async {
    final bool? nativeRes = await _invoke<bool>(
      'installHttpsCa',
      <String, dynamic>{
        'certPem': certPem,
        'certPath': certPath,
      },
    );
    if (nativeRes != null) {
      return (
        ok: nativeRes,
        needsManualConfirm: false,
        message: nativeRes
            ? 'گواهی محلی آمبرلا در ویندوز نصب و تایید شد.'
            : 'نصب گواهی در ویندوز لغو شد یا ناموفق بود.',
      );
    }
    if (!Platform.isWindows ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return (
        ok: false,
        needsManualConfirm: true,
        message: 'دسترسی به مخزن گواهی ویندوز برقرار نشد.',
      );
    }
    try {
      final ProcessResult res = await Process.run(
        'certutil',
        <String>['-user', '-addstore', '-f', 'Root', certPath],
        runInShell: false,
      );
      final bool ok = res.exitCode == 0;
      return (
        ok: ok,
        needsManualConfirm: false,
        message: ok
            ? 'گواهی محلی آمبرلا در ویندوز نصب شد.'
            : 'کاربر نصب گواهی را تایید نکرد.',
      );
    } catch (_) {
      return (
        ok: false,
        needsManualConfirm: true,
        message: 'اجرای نصب گواهی با خطا روبرو شد.',
      );
    }
  }

  Future<bool> removeHttpsCa({required String sha1Hex}) async {
    final String clean = sha1Hex.trim().toLowerCase();
    if (!isValidSha1Hex(clean)) return false;
    final bool? nativeRes = await _invoke<bool>(
      'removeHttpsCa',
      <String, dynamic>{'sha1Hex': clean},
    );
    if (nativeRes != null) return nativeRes;
    if (!Platform.isWindows ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return false;
    }
    try {
      final ProcessResult res = await Process.run(
        'certutil',
        <String>['-user', '-delstore', 'Root', clean],
        runInShell: false,
      );
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<String?> dpapiProtect(String plain) async {
    final String? out = await _invoke<String>(
      'dpapiProtect',
      <String, dynamic>{'plain': plain},
    );
    return out == null || out.isEmpty ? null : out;
  }

  Future<String?> dpapiUnprotect(String cipher) async {
    final String? out = await _invoke<String>(
      'dpapiUnprotect',
      <String, dynamic>{'cipher': cipher},
    );
    return out == null || out.isEmpty ? null : out;
  }

  Future<bool> killSwitchEnable(List<String> allowedPrograms) async =>
      await _invoke<bool>('killSwitchEnable', <String, dynamic>{
        'programs': allowedPrograms,
      }) ??
      false;

  Future<bool> killSwitchDisable() async =>
      await _invoke<bool>('killSwitchDisable') ?? false;

  Future<bool> killSwitchActive() async =>
      await _invoke<bool>('killSwitchActive') ?? false;
}
