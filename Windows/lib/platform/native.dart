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

  bool get available => _available || _isPosix;

  static bool get _isPosix => Platform.isLinux || Platform.isMacOS;

  bool _trayReady = false;
  bool get trayReady => _trayReady;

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
      final List<String> args = Platform.isWindows
          ? <String>['-n', '1', '-w', '$timeoutMs', host]
          : Platform.isMacOS
              ? <String>['-c', '1', '-W', '$timeoutMs', host]
              : <String>[
                  '-c',
                  '1',
                  '-W',
                  '${(timeoutMs / 1000).ceil()}',
                  host,
                ];
      final ProcessResult result = await Process.run(
        'ping',
        args,
        runInShell: false,
      ).timeout(Duration(milliseconds: timeoutMs + 2000));
      final String text = _asciiDigits('${result.stdout}\n${result.stderr}');
      final RegExpMatch? match = RegExp(
        r'(?:time|زمان)\s*[=<]\s*([0-9]+(?:\.[0-9]+)?)\s*(?:ms|میلی)',
      ).firstMatch(text);
      if (match != null) {
        final double? parsed = double.tryParse(match.group(1) ?? '');
        final int? value = parsed == null ? null : (parsed < 1 ? 1 : parsed.round());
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

  static String _posixBaseName(String path) {
    String clean = path.trim();
    final int slash = clean.lastIndexOf('/');
    if (slash >= 0) {
      clean = clean.substring(slash + 1);
    }
    if (clean.toLowerCase().endsWith('.exe')) {
      clean = clean.substring(0, clean.length - 4);
    }
    return clean;
  }

  Future<List<({int pid, String name, String path})>> _posixProcesses() async {
    final List<({int pid, String name, String path})> out =
        <({int pid, String name, String path})>[];
    if (Platform.isLinux) {
      try {
        await for (final FileSystemEntity entity in Directory('/proc').list()) {
          final String base = _posixBaseName(entity.path);
          final int? pid = int.tryParse(base);
          if (pid == null || entity is! Directory) {
            continue;
          }
          String name = '';
          String path = '';
          try {
            name = (await File('${entity.path}/comm').readAsString()).trim();
          } on Object {}
          try {
            path = await Link('${entity.path}/exe').target();
          } on Object {}
          if (name.isEmpty && path.isNotEmpty) {
            name = _posixBaseName(path);
          }
          if (name.isNotEmpty) {
            out.add((pid: pid, name: name, path: path));
          }
        }
      } on Object {}
      return out;
    }
    if (Platform.isMacOS) {
      try {
        final ProcessResult result = await Process.run(
          'ps',
          <String>['-axo', 'pid=,comm='],
          runInShell: false,
        );
        for (final String line in '${result.stdout}'.split('\n')) {
          final RegExpMatch? match =
              RegExp(r'^\s*(\d+)\s+(.+)$').firstMatch(line);
          if (match == null) {
            continue;
          }
          final int pid = int.tryParse(match.group(1) ?? '') ?? 0;
          final String comm = (match.group(2) ?? '').trim();
          if (pid > 0 && comm.isNotEmpty) {
            out.add((pid: pid, name: _posixBaseName(comm), path: comm));
          }
        }
      } on Object {}
    }
    return out;
  }

  Future<int> _posixKillByName(String name) async {
    final String wanted = _posixBaseName(name).toLowerCase();
    if (wanted.isEmpty) {
      return 0;
    }
    int killed = 0;
    for (final proc in await _posixProcesses()) {
      if (proc.pid == pid || proc.name.toLowerCase() != wanted) {
        continue;
      }
      if (await _posixKillPid(proc.pid)) {
        killed++;
      }
    }
    return killed;
  }

  Future<bool> _posixKillPid(int targetPid) async {
    if (targetPid <= 0 || targetPid == pid) {
      return false;
    }
    if (!Process.killPid(targetPid, ProcessSignal.sigterm)) {
      return false;
    }
    for (int i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!_posixPidAlive(targetPid)) {
        return true;
      }
    }
    Process.killPid(targetPid, ProcessSignal.sigkill);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return !_posixPidAlive(targetPid);
  }

  bool _posixPidAlive(int targetPid) {
    if (Platform.isLinux) {
      return Directory('/proc/$targetPid').existsSync();
    }
    try {
      final ProcessResult result =
          Process.runSync('kill', <String>['-0', '$targetPid']);
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }

  Future<bool> _posixIsElevated() async {
    try {
      final ProcessResult result =
          await Process.run('id', <String>['-u'], runInShell: false);
      return '${result.stdout}'.trim() == '0';
    } on Object {
      return false;
    }
  }

  static String _shellQuote(String value) =>
      "'${value.replaceAll("'", "'\\''")}'";

  List<String> _posixPreservedEnv() {
    const List<String> keys = <String>[
      'HOME',
      'XDG_DATA_HOME',
      'XDG_CONFIG_HOME',
      'XDG_CACHE_HOME',
      'DISPLAY',
      'XAUTHORITY',
      'WAYLAND_DISPLAY',
      'XDG_RUNTIME_DIR',
      'DBUS_SESSION_BUS_ADDRESS',
      'LANG',
    ];
    return <String>[
      for (final String key in keys)
        if ((Platform.environment[key] ?? '').isNotEmpty)
          '$key=${Platform.environment[key]}',
    ];
  }

  Future<bool> _posixRelaunchElevated() async {
    final String exe = Platform.resolvedExecutable;
    try {
      if (Platform.isLinux) {
        final Process process = await Process.start(
          'pkexec',
          <String>['env', ..._posixPreservedEnv(), exe],
          runInShell: false,
          mode: ProcessStartMode.detachedWithStdio,
        );
        final int code = await process.exitCode.timeout(
          const Duration(milliseconds: 2500),
          onTimeout: () => -999,
        );
        return code == -999 || code == 0;
      }
      if (Platform.isMacOS) {
        final String env = _posixPreservedEnv()
            .map((String item) {
              final int eq = item.indexOf('=');
              return '${item.substring(0, eq)}='
                  '${_shellQuote(item.substring(eq + 1))}';
            })
            .join(' ');
        final String command =
            'nohup env $env ${_shellQuote(exe)} >/dev/null 2>&1 &';
        final ProcessResult result = await Process.run(
          'osascript',
          <String>[
            '-e',
            'do shell script "${_appleScriptQuote(command)}" '
                'with administrator privileges',
          ],
          runInShell: false,
        ).timeout(const Duration(seconds: 120));
        return result.exitCode == 0;
      }
    } on Object {
      return false;
    }
    return false;
  }

  static String _appleScriptQuote(String value) =>
      value.replaceAll('\\', '\\\\').replaceAll('"', '\\"');

  Future<bool> _posixRunElevated(String exe, String args) async {
    final List<String> split = args
        .split(RegExp(r'\s+'))
        .where((String part) => part.isNotEmpty)
        .map((String part) => part.replaceAll('"', ''))
        .toList();
    try {
      if (Platform.isLinux) {
        final ProcessResult result = await Process.run(
          'pkexec',
          <String>[exe, ...split],
          runInShell: false,
        ).timeout(const Duration(seconds: 120));
        return result.exitCode == 0;
      }
      if (Platform.isMacOS) {
        final String command = <String>[exe, ...split].map(_shellQuote).join(' ');
        final ProcessResult result = await Process.run(
          'osascript',
          <String>[
            '-e',
            'do shell script "${_appleScriptQuote(command)}" '
                'with administrator privileges',
          ],
          runInShell: false,
        ).timeout(const Duration(seconds: 120));
        return result.exitCode == 0;
      }
    } on Object {
      return false;
    }
    return false;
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
    if (_isPosix) {
      return _posixIsElevated();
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

  Future<bool> relaunchElevated() async {
    final bool? native = await _invoke<bool>('relaunchElevated');
    if (native != null) {
      return native;
    }
    if (_isPosix) {
      return _posixRelaunchElevated();
    }
    return false;
  }

  Future<bool> runElevated(String exe, {String args = ''}) async {
    final bool? ok = await _invoke<bool>('runElevated', <String, dynamic>{
      'exe': exe,
      'args': args,
    });
    if (ok != null) {
      return ok;
    }
    if (_isPosix) {
      return _posixRunElevated(exe, args);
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
      return _isPosix ? _posixPowerStatus() : null;
    } on PlatformException {
      return _isPosix ? _posixPowerStatus() : null;
    }
  }

  Future<BatteryPowerState?> _posixPowerStatus() async {
    try {
      if (Platform.isLinux) {
        final Directory base = Directory('/sys/class/power_supply');
        if (!await base.exists()) {
          return null;
        }
        bool hasBattery = false;
        bool onBattery = false;
        int percent = -1;
        await for (final FileSystemEntity entity in base.list()) {
          final String type = await _readTrimmed('${entity.path}/type');
          if (type == 'Battery') {
            hasBattery = true;
            percent =
                int.tryParse(await _readTrimmed('${entity.path}/capacity')) ??
                    -1;
            final String status =
                await _readTrimmed('${entity.path}/status');
            onBattery = status == 'Discharging';
          }
        }
        return BatteryPowerState(
          hasBattery: hasBattery,
          onBattery: onBattery,
          energySaver: false,
          isLaptop: hasBattery,
          batteryPercent: percent,
        );
      }
      if (Platform.isMacOS) {
        final ProcessResult result = await Process.run(
          'pmset',
          <String>['-g', 'batt'],
          runInShell: false,
        );
        final String text = '${result.stdout}';
        final RegExpMatch? match = RegExp(r'(\d+)%').firstMatch(text);
        final bool hasBattery = text.contains('InternalBattery');
        return BatteryPowerState(
          hasBattery: hasBattery,
          onBattery: text.contains('Battery Power'),
          energySaver: false,
          isLaptop: hasBattery,
          batteryPercent: int.tryParse(match?.group(1) ?? '') ?? -1,
        );
      }
    } on Object {
      return null;
    }
    return null;
  }

  static Future<String> _readTrimmed(String path) async {
    try {
      return (await File(path).readAsString()).trim();
    } on Object {
      return '';
    }
  }

  Future<int?> processCpuTimeMicros() async {
    try {
      final int? us = await _channel.invokeMethod<int>('processCpuTimeUs');
      if (us != null && us >= 0) {
        return us;
      }
    } on MissingPluginException {
    } on PlatformException {
    }
    if (Platform.isLinux) {
      try {
        final String stat = await File('/proc/self/stat').readAsString();
        final int close = stat.lastIndexOf(')');
        final List<String> fields =
            stat.substring(close + 2).split(RegExp(r'\s+'));
        final int ticks =
            (int.tryParse(fields[11]) ?? 0) + (int.tryParse(fields[12]) ?? 0);
        return ticks * 10000;
      } on Object {
        return null;
      }
    }
    return null;
  }

  Future<DeviceProfile> deviceInfo() async {
    final Map<Object?, Object?>? raw =
        await _invoke<Map<Object?, Object?>>('deviceInfo');
    if (raw != null && raw.isNotEmpty) {
      final Map<String, dynamic> map = Map<String, dynamic>.from(raw);
      if (_isPosix) {
        final Map<String, dynamic> fallback = await _posixDeviceInfo();
        fallback.forEach((String key, dynamic value) {
          final Object? current = map[key];
          if (current == null || current == '' || current == 0) {
            map[key] = value;
          }
        });
        map['elevated'] = await _posixIsElevated();
      }
      return DeviceProfile.fromNative(map);
    }
    if (_isPosix) {
      return DeviceProfile.fromNative(await _posixDeviceInfo());
    }
    return DeviceProfile.empty;
  }

  Future<Map<String, dynamic>> _posixDeviceInfo() async {
    final Map<String, dynamic> info = <String, dynamic>{
      'hostname': Platform.localHostname,
      'username': Platform.environment['USER'] ?? '',
      'os': Platform.isMacOS ? 'macOS' : 'Linux',
      'osDisplayVersion': Platform.operatingSystemVersion,
      'arch': Platform.version.contains('arm64') ? 'arm64' : 'x64',
      'cpuCores': Platform.numberOfProcessors,
      'elevated': await _posixIsElevated(),
      'localIp': await _posixLocalIp(),
      'adapterName': await _posixAdapterName(),
    };
    try {
      if (Platform.isLinux) {
        info['machineId'] = await _readTrimmed('/etc/machine-id');
        final String cpuinfo = await _readTrimmed('/proc/cpuinfo');
        final RegExpMatch? cpu =
            RegExp(r'model name\s*:\s*(.+)').firstMatch(cpuinfo);
        info['cpu'] = cpu?.group(1)?.trim() ?? '';
        final String meminfo = await _readTrimmed('/proc/meminfo');
        int kb(String key) =>
            int.tryParse(
              RegExp('$key:\\s*(\\d+)').firstMatch(meminfo)?.group(1) ?? '',
            ) ??
            0;
        final int totalKb = kb('MemTotal');
        final int availKb = kb('MemAvailable');
        if (totalKb > 0) {
          info['ramTotalMb'] = totalKb ~/ 1024;
          info['ramUsedMb'] = (totalKb - availKb) ~/ 1024;
          info['ramLoadPercent'] =
              (((totalKb - availKb) / totalKb) * 100).round();
        }
        final String osRelease = await _readTrimmed('/etc/os-release');
        final RegExpMatch? pretty =
            RegExp(r'PRETTY_NAME="?([^"\n]+)"?').firstMatch(osRelease);
        if (pretty != null) {
          info['osEdition'] = pretty.group(1)!.trim();
        }
        final String uptime = await _readTrimmed('/proc/uptime');
        info['uptimeSeconds'] =
            double.tryParse(uptime.split(' ').first)?.round() ?? 0;
        final String adapter = info['adapterName'] as String;
        if (adapter.isNotEmpty) {
          info['mac'] =
              await _readTrimmed('/sys/class/net/$adapter/address');
        }
      } else if (Platform.isMacOS) {
        Future<String> sysctl(String key) async {
          try {
            final ProcessResult r = await Process.run(
              'sysctl',
              <String>['-n', key],
              runInShell: false,
            );
            return '${r.stdout}'.trim();
          } on Object {
            return '';
          }
        }

        info['cpu'] = await sysctl('machdep.cpu.brand_string');
        final int memBytes = int.tryParse(await sysctl('hw.memsize')) ?? 0;
        if (memBytes > 0) {
          info['ramTotalMb'] = memBytes ~/ (1024 * 1024);
        }
        info['osDisplayVersion'] = await sysctl('kern.osproductversion');
        try {
          final ProcessResult r = await Process.run(
            'ioreg',
            <String>['-rd1', '-c', 'IOPlatformExpertDevice'],
            runInShell: false,
          );
          final RegExpMatch? uuid = RegExp(
            r'"IOPlatformUUID"\s*=\s*"([^"]+)"',
          ).firstMatch('${r.stdout}');
          info['machineId'] = uuid?.group(1) ?? '';
        } on Object {}
      }
      final ProcessResult df = await Process.run(
        'df',
        <String>['-k', Platform.environment['HOME'] ?? '/'],
        runInShell: false,
      );
      final List<String> lines = '${df.stdout}'.trim().split('\n');
      if (lines.length >= 2) {
        final List<String> cols = lines.last
            .trim()
            .split(RegExp(r'\s+'))
            .where((String c) => c.isNotEmpty)
            .toList();
        if (cols.length >= 4) {
          info['diskTotalMb'] = (int.tryParse(cols[1]) ?? 0) ~/ 1024;
          info['diskFreeMb'] = (int.tryParse(cols[3]) ?? 0) ~/ 1024;
        }
      }
      final BatteryPowerState? power = await _posixPowerStatus();
      if (power != null) {
        info['hasBattery'] = power.hasBattery;
        info['batteryPercent'] = power.batteryPercent;
        info['powerPlugged'] = !power.onBattery;
      }
    } on Object {}
    return info;
  }

  Future<({String adapter, String ip})> _posixPrimaryInterface() async {
    try {
      final List<NetworkInterface> interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final NetworkInterface iface in interfaces) {
        for (final InternetAddress address in iface.addresses) {
          if (!address.isLoopback && !address.isLinkLocal) {
            return (adapter: iface.name, ip: address.address);
          }
        }
      }
    } on Object {}
    return (adapter: '', ip: '');
  }

  Future<String> _posixLocalIp() async =>
      (await _posixPrimaryInterface()).ip;

  Future<String> _posixAdapterName() async =>
      (await _posixPrimaryInterface()).adapter;

  Future<String> localIp() async {
    final String? native = await _invoke<String>('localIp');
    if (native != null && native.isNotEmpty) {
      return native;
    }
    return _isPosix ? _posixLocalIp() : '';
  }

  Future<String> adapterName() async {
    final String? native = await _invoke<String>('adapterName');
    if (native != null && native.isNotEmpty) {
      return native;
    }
    return _isPosix ? _posixAdapterName() : '';
  }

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
      if (!_isPosix) {
        return null;
      }
    } on PlatformException {
      if (!_isPosix) {
        return null;
      }
    }
    final ({String adapter, String ip}) primary =
        await _posixPrimaryInterface();
    return (
      online: primary.ip.isNotEmpty,
      adapter: primary.adapter,
      ip: primary.ip,
      fingerprint: '${primary.adapter}|${primary.ip}',
    );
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

  Future<bool> attachCoreJob(int pid) async {
    if (pid <= 0) return false;
    final bool? native =
        await _invoke<bool>('attachCoreJob', <String, dynamic>{'pid': pid});
    if (native != null) {
      return native;
    }
    return _isPosix;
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
      'UmbrellaCli',
      'UmbrellaCoreEngine',
      'UmbrellaAdmin',
    ]) {
      killed += _isPosix
          ? await _posixKillByName(name)
          : await _dartKillByName(name);
    }
    await disableSystemProxy();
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
    if (_isPosix) {
      return _posixKillPid(pid);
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
    if (_isPosix) {
      return _posixKillByName(name);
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
    if (_isPosix) {
      return _posixPidsHoldingPort(port);
    }
    return _netstatPids(port);
  }

  Future<List<int>> _posixPidsHoldingPort(int port) async {
    final Set<int> pids = <int>{};
    try {
      if (Platform.isLinux) {
        final ProcessResult result = await Process.run(
          'ss',
          <String>['-tlnp', 'sport', '=', ':$port'],
          runInShell: false,
        );
        for (final RegExpMatch match
            in RegExp(r'pid=(\d+)').allMatches('${result.stdout}')) {
          final int? found = int.tryParse(match.group(1) ?? '');
          if (found != null && found > 0) {
            pids.add(found);
          }
        }
        if (pids.isNotEmpty) {
          return pids.toList();
        }
        final Set<String> inodes = <String>{};
        final String hexPort =
            port.toRadixString(16).toUpperCase().padLeft(4, '0');
        for (final String table in const <String>[
          '/proc/net/tcp',
          '/proc/net/tcp6',
        ]) {
          final String content = await _readTrimmed(table);
          for (final String line in content.split('\n').skip(1)) {
            final List<String> cols = line
                .trim()
                .split(RegExp(r'\s+'))
                .where((String c) => c.isNotEmpty)
                .toList();
            if (cols.length > 9 &&
                cols[1].toUpperCase().endsWith(':$hexPort') &&
                cols[3] == '0A') {
              inodes.add(cols[9]);
            }
          }
        }
        if (inodes.isEmpty) {
          return <int>[];
        }
        await for (final FileSystemEntity entity in Directory('/proc').list()) {
          final int? owner = int.tryParse(_posixBaseName(entity.path));
          if (owner == null) {
            continue;
          }
          try {
            await for (final FileSystemEntity fd
                in Directory('${entity.path}/fd').list()) {
              if (fd is Link) {
                final String target = await fd.target();
                final RegExpMatch? match =
                    RegExp(r'socket:\[(\d+)\]').firstMatch(target);
                if (match != null && inodes.contains(match.group(1))) {
                  pids.add(owner);
                  break;
                }
              }
            }
          } on Object {}
        }
        return pids.toList();
      }
      final ProcessResult result = await Process.run(
        'lsof',
        <String>['-nP', '-iTCP:$port', '-sTCP:LISTEN', '-t'],
        runInShell: false,
      );
      for (final String line in '${result.stdout}'.split('\n')) {
        final int? found = int.tryParse(line.trim());
        if (found != null && found > 0) {
          pids.add(found);
        }
      }
    } on Object {}
    return pids.toList();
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
    if (_isPosix) {
      for (final proc in await _posixProcesses()) {
        if (proc.pid == pid) {
          return proc.name;
        }
      }
      return '';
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
    if (_isPosix) {
      for (final proc in await _posixProcesses()) {
        if (proc.pid == pid) {
          return proc.path;
        }
      }
      return '';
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
    if (_isPosix) {
      final String wanted = _posixBaseName(name).toLowerCase();
      for (final proc in await _posixProcesses()) {
        if (proc.name.toLowerCase() == wanted) {
          return true;
        }
      }
      return false;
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
      'xray',
      'mihomo',
      'clash-meta',
      'v2ray',
      'sing-box',
      'hysteria',
      'tuic',
    ];
    if (_isPosix) {
      final Set<String> found = <String>{};
      for (final proc in await _posixProcesses()) {
        final String lower = proc.name.toLowerCase();
        if (known.contains(lower)) {
          found.add(lower);
        }
      }
      return found.toList();
    }
    final List<String> names = await _taskList();
    return names
        .map((String item) => item.replaceAll('.exe', ''))
        .where((String item) => known.contains(item))
        .toList();
  }

  Future<int> closeConflictingVpns({
    List<String> excludeDirs = const <String>[],
    List<int> excludePids = const <int>[],
  }) async {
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
    if (_isPosix) {
      const Set<String> foreign = <String>{
        'xray',
        'mihomo',
        'clash-meta',
        'clash',
        'v2ray',
        'sing-box',
        'hysteria',
        'tuic',
        'openvpn',
        'wireguard-go',
        'psiphon',
      };
      int killed = 0;
      for (final proc in await _posixProcesses()) {
        if (proc.pid == pid || excludePids.contains(proc.pid)) {
          continue;
        }
        if (!foreign.contains(proc.name.toLowerCase())) {
          continue;
        }
        if (excludeDirs.any(
          (String dir) => dir.isNotEmpty && proc.path.startsWith(dir),
        )) {
          continue;
        }
        if (await _posixKillPid(proc.pid)) {
          killed++;
        }
      }
      if (killed > 0) {
        await disableSystemProxy();
      }
      return killed;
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
    if (_isPosix) {
      return _posixDisableSystemProxy();
    }
    return _dartDisableSystemProxy();
  }

  Future<bool> systemProxyEnabled() async {
    final bool? native = await _invoke<bool>('systemProxyEnabled');
    if (native != null) {
      return native;
    }
    if (_isPosix) {
      final ({bool enabled, String host}) proxy = await _posixSystemProxy();
      return proxy.enabled && isLoopbackProxyServer(proxy.host);
    }
    return false;
  }

  Future<({bool enabled, String host})> _posixSystemProxy() async {
    try {
      if (Platform.isLinux) {
        final ProcessResult mode = await Process.run(
          'gsettings',
          <String>['get', 'org.gnome.system.proxy', 'mode'],
          runInShell: false,
        );
        if (mode.exitCode != 0 || !'${mode.stdout}'.contains('manual')) {
          return (enabled: false, host: '');
        }
        final ProcessResult host = await Process.run(
          'gsettings',
          <String>['get', 'org.gnome.system.proxy.http', 'host'],
          runInShell: false,
        );
        final ProcessResult port = await Process.run(
          'gsettings',
          <String>['get', 'org.gnome.system.proxy.http', 'port'],
          runInShell: false,
        );
        final String cleanHost =
            '${host.stdout}'.trim().replaceAll("'", '');
        return (
          enabled: cleanHost.isNotEmpty,
          host: '$cleanHost:${'${port.stdout}'.trim()}',
        );
      }
      if (Platform.isMacOS) {
        for (final String service in await _macNetworkServices()) {
          final ProcessResult result = await Process.run(
            'networksetup',
            <String>['-getwebproxy', service],
            runInShell: false,
          );
          final String text = '${result.stdout}';
          if (!text.contains('Enabled: Yes')) {
            continue;
          }
          final String server =
              RegExp(r'Server:\s*(\S+)').firstMatch(text)?.group(1) ?? '';
          final String port =
              RegExp(r'Port:\s*(\d+)').firstMatch(text)?.group(1) ?? '';
          return (enabled: server.isNotEmpty, host: '$server:$port');
        }
      }
    } on Object {}
    return (enabled: false, host: '');
  }

  Future<List<String>> _macNetworkServices() async {
    try {
      final ProcessResult result = await Process.run(
        'networksetup',
        <String>['-listallnetworkservices'],
        runInShell: false,
      );
      return '${result.stdout}'
          .split('\n')
          .map((String line) => line.trim())
          .where(
            (String line) =>
                line.isNotEmpty &&
                !line.startsWith('An asterisk') &&
                !line.startsWith('*'),
          )
          .toList();
    } on Object {
      return <String>[];
    }
  }

  Future<bool> _posixDisableSystemProxy() async {
    final ({bool enabled, String host}) proxy = await _posixSystemProxy();
    if (!proxy.enabled || !isLoopbackProxyServer(proxy.host)) {
      return true;
    }
    try {
      if (Platform.isLinux) {
        final ProcessResult result = await Process.run(
          'gsettings',
          <String>['set', 'org.gnome.system.proxy', 'mode', 'none'],
          runInShell: false,
        );
        return result.exitCode == 0;
      }
      if (Platform.isMacOS) {
        bool ok = true;
        for (final String service in await _macNetworkServices()) {
          for (final String kind in const <String>[
            '-setwebproxystate',
            '-setsecurewebproxystate',
            '-setsocksfirewallproxystate',
          ]) {
            final ProcessResult result = await Process.run(
              'networksetup',
              <String>[kind, service, 'off'],
              runInShell: false,
            );
            ok = ok && result.exitCode == 0;
          }
        }
        return ok;
      }
    } on Object {
      return false;
    }
    return false;
  }

  Future<bool> flushDns() async {
    if (Platform.isLinux) {
      return await _run('resolvectl', <String>['flush-caches']) ||
          await _run('systemd-resolve', <String>['--flush-caches']);
    }
    if (Platform.isMacOS) {
      final bool ok = await _run('dscacheutil', <String>['-flushcache']);
      await _run('killall', <String>['-HUP', 'mDNSResponder']);
      return ok;
    }
    return _run('ipconfig', <String>['/flushdns']);
  }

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
      if (_isPosix) {
        return _posixTunnelStats(hint);
      }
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

  Future<TunnelStats> _posixTunnelStats(String hint) async {
    try {
      if (Platform.isLinux) {
        final String dev = await _readTrimmed('/proc/net/dev');
        for (final String line in dev.split('\n').skip(2)) {
          final int colon = line.indexOf(':');
          if (colon < 0) {
            continue;
          }
          final String iface = line.substring(0, colon).trim();
          final String lower = iface.toLowerCase();
          if (!lower.startsWith('tun') &&
              !lower.startsWith('tap') &&
              !lower.contains(hint.toLowerCase())) {
            continue;
          }
          final List<String> cols = line
              .substring(colon + 1)
              .trim()
              .split(RegExp(r'\s+'))
              .where((String c) => c.isNotEmpty)
              .toList();
          if (cols.length >= 9) {
            return TunnelStats(
              rx: int.tryParse(cols[0]) ?? 0,
              tx: int.tryParse(cols[8]) ?? 0,
              available: true,
              adapter: iface,
            );
          }
        }
        return TunnelStats.empty;
      }
      if (Platform.isMacOS) {
        final ProcessResult result = await Process.run(
          'netstat',
          <String>['-ib'],
          runInShell: false,
        );
        for (final String line in '${result.stdout}'.split('\n')) {
          final List<String> cols = line
              .trim()
              .split(RegExp(r'\s+'))
              .where((String c) => c.isNotEmpty)
              .toList();
          if (cols.length < 10 || !cols[0].startsWith('utun')) {
            continue;
          }
          final int? rx = int.tryParse(cols[6]);
          final int? tx = int.tryParse(cols[9]);
          if (rx != null && tx != null && (rx > 0 || tx > 0)) {
            return TunnelStats(
              rx: rx,
              tx: tx,
              available: true,
              adapter: cols[0],
            );
          }
        }
      }
    } on Object {}
    return TunnelStats.empty;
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
    if (_isPosix) {
      return _posixSetAutostart(enabled);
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
    if (_isPosix) {
      final File? file = _posixAutostartFile();
      return file != null && await file.exists();
    }
    if (!Platform.isWindows) {
      return false;
    }
    return _reg(<String>['query', _runKey, '/v', appName]);
  }

  File? _posixAutostartFile() {
    final String home = Platform.environment['HOME'] ?? '';
    if (home.isEmpty) {
      return null;
    }
    if (Platform.isLinux) {
      final String config = Platform.environment['XDG_CONFIG_HOME'] ??
          '$home/.config';
      return File('$config/autostart/ir.umbrella.vpn.desktop');
    }
    if (Platform.isMacOS) {
      return File('$home/Library/LaunchAgents/ir.umbrella.vpn.plist');
    }
    return null;
  }

  Future<bool> _posixSetAutostart(bool enabled) async {
    final File? file = _posixAutostartFile();
    if (file == null) {
      return false;
    }
    try {
      if (!enabled) {
        if (Platform.isMacOS) {
          await _run('launchctl', <String>['unload', file.path]);
        }
        if (await file.exists()) {
          await file.delete();
        }
        return true;
      }
      await file.parent.create(recursive: true);
      final String exe = Platform.resolvedExecutable;
      if (Platform.isLinux) {
        await file.writeAsString(
          '[Desktop Entry]\n'
          'Type=Application\n'
          'Name=UmbrellaVPN\n'
          'Exec="$exe" --autostart --minimized\n'
          'Icon=ir.umbrella.vpn\n'
          'Terminal=false\n'
          'Categories=Network;Security;\n'
          'X-GNOME-Autostart-enabled=true\n',
          flush: true,
        );
        return true;
      }
      await file.writeAsString(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
        '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
        '<plist version="1.0">\n<dict>\n'
        '<key>Label</key><string>ir.umbrella.vpn</string>\n'
        '<key>ProgramArguments</key><array>'
        '<string>$exe</string><string>--autostart</string>'
        '<string>--minimized</string></array>\n'
        '<key>RunAtLoad</key><true/>\n'
        '</dict>\n</plist>\n',
        flush: true,
      );
      await _run('launchctl', <String>['load', file.path]);
      return true;
    } on Object {
      return false;
    }
  }

  Future<String> exePath() async {
    final String? path = await _invoke<String>('exePath');
    if (path != null && path.isNotEmpty) {
      return path;
    }
    return Platform.resolvedExecutable;
  }

  Future<String> dataDir() async {
    final String? native = await _invoke<String>('dataDir');
    if (native != null && native.isNotEmpty) {
      return native;
    }
    final String home = Platform.environment['HOME'] ?? '';
    if (Platform.isLinux && home.isNotEmpty) {
      final String data = Platform.environment['XDG_DATA_HOME'] ??
          '$home/.local/share';
      return '$data/Umbrella';
    }
    if (Platform.isMacOS && home.isNotEmpty) {
      return '$home/Library/Application Support/Umbrella';
    }
    return '';
  }

  Future<bool> restoreNetworkDefaults() async {
    final bool proxy = await disableSystemProxy();
    await flushDns();
    return proxy;
  }

  Future<bool> trayInit() async {
    _trayReady = await _invoke<bool>('trayInit') ?? false;
    return _trayReady;
  }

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

  Future<bool> trayDestroy() async {
    final bool ok = await _invoke<bool>('trayDestroy') ?? false;
    _trayReady = false;
    return ok;
  }

  Future<List<InstalledAppInfo>> installedApps() async {
    final List<Object?>? raw = await _invoke<List<Object?>>('getInstalledApps');
    if (raw != null) {
      return raw
          .map((Object? item) =>
              InstalledAppInfo.fromMap(JsonX.asMap(item)))
          .where((InstalledAppInfo app) => app.ruleTarget.isNotEmpty)
          .toList();
    }
    if (_isPosix) {
      return _posixInstalledApps();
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

  Future<List<InstalledAppInfo>> _posixInstalledApps() async {
    final Set<String> runningNames = <String>{
      for (final proc in await _posixProcesses()) proc.name.toLowerCase(),
    };
    final List<InstalledAppInfo> out = <InstalledAppInfo>[];
    final Set<String> seen = <String>{};
    void add(String name, String processName, String path) {
      final String key = processName.toLowerCase();
      if (name.isEmpty || processName.isEmpty || !seen.add(key)) {
        return;
      }
      if (key.startsWith('umbrella')) {
        return;
      }
      out.add(
        InstalledAppInfo(
          name: name,
          processName: processName,
          path: path,
          running: runningNames.contains(key),
        ),
      );
    }

    try {
      if (Platform.isLinux) {
        final String home = Platform.environment['HOME'] ?? '';
        for (final String dir in <String>[
          '/usr/share/applications',
          '/usr/local/share/applications',
          if (home.isNotEmpty) '$home/.local/share/applications',
        ]) {
          final Directory directory = Directory(dir);
          if (!await directory.exists()) {
            continue;
          }
          await for (final FileSystemEntity entity in directory.list()) {
            if (entity is! File || !entity.path.endsWith('.desktop')) {
              continue;
            }
            final String content = await _readTrimmed(entity.path);
            final String name =
                RegExp(r'^Name=(.+)$', multiLine: true)
                        .firstMatch(content)
                        ?.group(1)
                        ?.trim() ??
                    '';
            String exec =
                RegExp(r'^Exec=(.+)$', multiLine: true)
                        .firstMatch(content)
                        ?.group(1)
                        ?.trim() ??
                    '';
            exec = exec.split(RegExp(r'\s+')).first.replaceAll('"', '');
            add(name, _posixBaseName(exec), exec);
          }
        }
      } else if (Platform.isMacOS) {
        for (final String dir in const <String>[
          '/Applications',
          '/System/Applications',
        ]) {
          final Directory directory = Directory(dir);
          if (!await directory.exists()) {
            continue;
          }
          await for (final FileSystemEntity entity in directory.list()) {
            if (!entity.path.endsWith('.app')) {
              continue;
            }
            final String name = _posixBaseName(entity.path)
                .replaceAll('.app', '');
            add(name, name, entity.path);
          }
        }
      }
    } on Object {}
    out.sort(
      (InstalledAppInfo a, InstalledAppInfo b) => a.name.compareTo(b.name),
    );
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
    if (_isPosix) {
      return _posixScanDeviceSecurity();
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

  Future<SecurityScanResult> _posixScanDeviceSecurity() async {
    final List<({int pid, String name, String path})> processes =
        await _posixProcesses();
    if (processes.isEmpty) {
      return SecurityScanResult(
        clean: false,
        scannedProcesses: 0,
        scannedAtMs: DateTime.now().millisecondsSinceEpoch,
        storageAccessGranted: false,
      );
    }
    const Map<String, String> conflicting = <String, String>{
      'psiphon': 'Psiphon (فیلترشکن ناسازگار)',
      'xray': 'Xray (هسته فیلترشکن دیگر)',
      'mihomo': 'Mihomo (هسته فیلترشکن دیگر)',
      'clash-meta': 'Clash Meta (هسته فیلترشکن دیگر)',
      'clash': 'Clash (هسته فیلترشکن دیگر)',
      'v2ray': 'V2Ray (هسته فیلترشکن دیگر)',
      'sing-box': 'sing-box (هسته فیلترشکن دیگر)',
      'hysteria': 'Hysteria (هسته فیلترشکن دیگر)',
      'tuic': 'TUIC (هسته فیلترشکن دیگر)',
      'openvpn': 'OpenVPN (وی پی ان دیگر)',
      'wireguard-go': 'WireGuard (وی پی ان دیگر)',
    };
    final List<SecurityThreat> found = <SecurityThreat>[];
    final Set<String> reported = <String>{};
    for (final proc in processes) {
      if (proc.pid == pid) {
        continue;
      }
      final String lower = proc.name.toLowerCase();
      if (lower.startsWith('umbrella')) {
        continue;
      }
      if (lower.contains('jumpjump') || lower.contains('jump-jump')) {
        if (reported.add('malware:jumpjump')) {
          found.add(
            SecurityThreat(
              key: 'malware:jumpjump',
              name: 'جامپ جامپ (بدافزار مخرب)',
              category: 'malware',
              severity: 'critical',
              target: proc.name,
              detail: 'نرم افزار مخرب جامپ جامپ در حال اجرا شناسایی شد.',
              remediationKind: 'process',
              processName: proc.name,
              path: proc.path,
              active: true,
            ),
          );
        }
        continue;
      }
      final String? label = conflicting[lower];
      if (label != null && reported.add('vpn:$lower')) {
        found.add(
          SecurityThreat(
            key: 'vpn:$lower',
            name: label,
            category: 'conflicting_vpn',
            severity: 'high',
            target: proc.name,
            detail: 'این فیلترشکن در حال اجرا است و با آمبرلا تداخل دارد.',
            remediationKind: 'process',
            processName: proc.name,
            path: proc.path,
            active: true,
          ),
        );
      }
    }
    return SecurityScanResult(
      clean: found.isEmpty,
      scannedProcesses: processes.length,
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
      final int killed = _isPosix
          ? await _posixKillByName(threat.processName)
          : await _dartKillByName(threat.processName);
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
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return false;
    }
    if (_isPosix) {
      try {
        if (Platform.isMacOS) {
          final ProcessResult res = await Process.run(
            'security',
            <String>['find-certificate', '-Z', '-a'],
            runInShell: false,
          );
          return '${res.stdout}'.toLowerCase().contains(clean);
        }
        final ProcessResult res = await Process.run(
          'trust',
          <String>['list', '--filter=ca-anchors'],
          runInShell: false,
        );
        return res.exitCode == 0 &&
            '${res.stdout}'.toLowerCase().contains(clean);
      } on Object {
        return false;
      }
    }
    if (!Platform.isWindows) {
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
            ? 'گواهی محلی آمبرلا در سیستم نصب و تایید شد.'
            : 'نصب گواهی لغو شد یا ناموفق بود.',
      );
    }
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return (
        ok: false,
        needsManualConfirm: true,
        message: 'دسترسی به مخزن گواهی سیستم برقرار نشد.',
      );
    }
    if (_isPosix) {
      try {
        final ProcessResult res = Platform.isMacOS
            ? await Process.run(
                'security',
                <String>[
                  'add-trusted-cert',
                  '-r',
                  'trustRoot',
                  '-k',
                  '${Platform.environment['HOME'] ?? ''}'
                      '/Library/Keychains/login.keychain-db',
                  certPath,
                ],
                runInShell: false,
              )
            : await Process.run(
                'trust',
                <String>['anchor', '--user', certPath],
                runInShell: false,
              );
        final bool ok = res.exitCode == 0;
        return (
          ok: ok,
          needsManualConfirm: !ok,
          message: ok
              ? 'گواهی محلی آمبرلا در سیستم نصب و تایید شد.'
              : 'نصب گواهی لغو شد یا ابزار اعتماد سیستم در دسترس نیست.',
        );
      } on Object {
        return (
          ok: false,
          needsManualConfirm: true,
          message: 'اجرای نصب گواهی با خطا روبرو شد.',
        );
      }
    }
    if (!Platform.isWindows) {
      return (
        ok: false,
        needsManualConfirm: true,
        message: 'دسترسی به مخزن گواهی سیستم برقرار نشد.',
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
            ? 'گواهی محلی آمبرلا در سیستم نصب شد.'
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
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return false;
    }
    if (Platform.isMacOS) {
      try {
        final ProcessResult res = await Process.run(
          'security',
          <String>['delete-certificate', '-Z', clean.toUpperCase()],
          runInShell: false,
        );
        return res.exitCode == 0;
      } on Object {
        return false;
      }
    }
    if (!Platform.isWindows) {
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
