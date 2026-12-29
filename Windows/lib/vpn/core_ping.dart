import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/app_config.dart';
import '../models/models.dart';
import 'core_runtime.dart';
import 'cores.dart';
import 'umbrella_core.dart';
import 'link_preparation.dart';
import 'vpn_controller.dart';
import 'connection_profiles.dart';
import 'speed_test.dart';
import 'tunnel_probe.dart';
import 'verified_probe.dart';

class CorePinger {
  CorePinger(this._provisioner);

  final CoreProvisioner _provisioner;

  final List<Process> _running = <Process>[];

  bool _stopped = false;

  bool get busy => _running.isNotEmpty;

  Future<void> stopAll() async {
    _stopped = true;
    final List<Process> running = List<Process>.of(_running);
    _running.clear();
    if (running.isEmpty) {
      return;
    }
    await Future.wait(
      running.map((Process process) async {
        try {
          process.kill();
          await process.exitCode.timeout(
            const Duration(milliseconds: 500),
            onTimeout: () => -1,
          );
        } on Exception {
        }
      }),
    );
  }

  static const int _firstPort = 19200;

  static const int _maxNodes = 24;

  static bool supports(VpnNode node) => node.protocol != NodeProtocol.clash;

  Future<Map<String, int>> measure(
    List<VpnNode> nodes, {
    required AppSettings settings,
    int concurrency = 1,
    Duration budget = const Duration(seconds: 70),
    int maxNodes = _maxNodes,
  }) async {
    final Map<String, int> delays = <String, int>{};
    _stopped = false;
    final String? exe =
        await _provisioner.locateBinary(UmbrellaCore.engineBinary) ??
            await _provisioner.locateBinary(VpnController.umbrellaCliBinary);
    if (exe == null || exe.isEmpty) {
      return delays;
    }

    final List<VpnNode> ordered = nodes
        .where((VpnNode node) =>
            supports(node) &&
            VpnController.usable(node) &&
            node.host.isNotEmpty &&
            node.port > 0)
        .toList()
      ..sort((VpnNode a, VpnNode b) {
        if (a.hasPing != b.hasPing) {
          return a.hasPing ? -1 : 1;
        }
        return a.pingMs.compareTo(b.pingMs);
      });
    if (ordered.isEmpty) {
      return delays;
    }
    final int limit = maxNodes < 1 ? _maxNodes : maxNodes;
    final List<VpnNode> targets =
        ordered.length > limit ? ordered.sublist(0, limit) : ordered;

    final Directory runDir = Directory(
      '${_provisioner.dataDir}${Platform.pathSeparator}run',
    );
    await runDir.create(recursive: true);
    final String workDir = File(exe).parent.path;

    final DateTime deadline = DateTime.now().add(budget);
    int cursor = 0;
    final int workers = concurrency < 1
        ? 1
        : (concurrency > targets.length ? targets.length : concurrency);

    Future<void> worker(int slot) async {
      final int port = _firstPort + slot;
      while (true) {
        if (_stopped || DateTime.now().isAfter(deadline)) {
          return;
        }
        final int index = cursor++;
        if (index >= targets.length) {
          return;
        }
        final VpnNode node = targets[index];
        final int ms = await _measureOne(
          exe: exe,
          workDir: workDir,
          runDir: runDir,
          node: node,
          settings: settings,
          port: port,
          slot: slot,
        );
        if (ms >= 5) {
          delays[node.id] = ms;
        }
      }
    }

    await Future.wait(<Future<void>>[
      for (int slot = 0; slot < workers; slot++) worker(slot),
    ]);
    return delays;
  }

  Future<Map<String, EntryBenchmark>> benchmarkEntries(
    List<VpnNode> nodes, {
    required AppSettings settings,
    int maxNodes = 12,
    int downloadLimit = 1000000,
    int uploadLimit = 500000,
    void Function(String phase)? onPhase,
  }) async {
    final Map<String, EntryBenchmark> results =
        <String, EntryBenchmark>{};
    _stopped = false;
    final String? exe =
        await _provisioner.locateBinary(UmbrellaCore.engineBinary) ??
            await _provisioner.locateBinary(VpnController.umbrellaCliBinary);
    if (exe == null || exe.isEmpty) {
      return results;
    }
    final List<VpnNode> targets = nodes
        .where((VpnNode node) =>
            supports(node) &&
            VpnController.usable(node) &&
            node.host.isNotEmpty &&
            node.port > 0)
        .take(maxNodes < 1 ? 1 : maxNodes)
        .toList();
    final Directory runDir = Directory(
      '${_provisioner.dataDir}${Platform.pathSeparator}run',
    );
    await runDir.create(recursive: true);
    final String workDir = File(exe).parent.path;
    for (final VpnNode node in targets) {
      if (_stopped) {
        break;
      }
      onPhase?.call(node.name);
      final EntryBenchmark? bench = await _benchmarkOne(
        exe: exe,
        workDir: workDir,
        runDir: runDir,
        node: node,
        settings: settings,
        port: _firstPort + 40,
        downloadLimit: downloadLimit,
        uploadLimit: uploadLimit,
      );
      if (bench != null) {
        results[node.id] = bench;
      }
    }
    return results;
  }

  Future<EntryBenchmark?> _benchmarkOne({
    required String exe,
    required String workDir,
    required Directory runDir,
    required VpnNode node,
    required AppSettings settings,
    required int port,
    required int downloadLimit,
    required int uploadLimit,
  }) async {
    final String link = VpnController.linkFor(node);
    if (link.isEmpty) {
      return null;
    }
    final Directory slotDir = Directory(
      '${runDir.path}${Platform.pathSeparator}bench',
    );
    final File config = File(
      '${slotDir.path}${Platform.pathSeparator}bench.txt',
    );
    final File settingsFile = File(
      '${slotDir.path}${Platform.pathSeparator}${AppConfig.coreSettingsFile}',
    );
    Process? process;
    try {
      await slotDir.create(recursive: true);
      final PreparedLinks prepared = await LinkPreparation.prepare(
        <String>[link],
        resolveEndpoints: false,
      );
      await config.writeAsString('${prepared.links.single}\n', flush: true);
      await settingsFile.writeAsString(
        jsonEncode(
          UmbrellaCore.settingsJson(
            tun: false,
            systemProxy: false,
            port: port,
            networkSettings: settings,
            isolatedProbe: true,
          ),
        ),
        flush: true,
      );
      final File runtime = await CoreRuntime.compile(
        executable: exe,
        workDir: workDir,
        runDir: slotDir.path,
        linksPath: config.path,
        settingsPath: settingsFile.path,
        clashApiPort: 0,
        cancelled: () => _stopped,
        onStarted: _running.add,
        onFinished: _running.remove,
      );
      process = await Process.start(
        exe,
        <String>['srun', '-c', runtime.path, '-D', slotDir.path],
        workingDirectory: workDir,
        environment: UmbrellaCore.ownerEnvironment(),
        runInShell: false,
      );
      _running.add(process);
      process.stdout.listen((List<int> _) {}, onError: (Object _) {});
      process.stderr.listen((List<int> _) {}, onError: (Object _) {});
      if (!await _waitForPort(port, const Duration(seconds: 5))) {
        return null;
      }
      if (!await VerifiedProbe.check(
        proxyPort: port,
        timeout: const Duration(seconds: 5),
      )) {
        return null;
      }
      final List<int> probes = <int>[];
      for (int i = 0; i < 5 && !_stopped; i++) {
        probes.add(
          await TunnelProbe.latency(
            proxyPort: port,
            timeout: const Duration(seconds: 3),
          ),
        );
      }
      final stats = EntryBenchmark.probeStats(probes);
      final SpeedTestRunner runner = SpeedTestRunner();
      try {
        final SpeedTestResult speed = await runner.run(
          proxyPort: port,
          downloadLimit: downloadLimit,
          uploadLimit: uploadLimit,
          timeout: const Duration(seconds: 25),
        );
        return EntryBenchmark(
          nodeId: node.id,
          downloadMbps: speed.download.megabitsPerSecond,
          uploadMbps: speed.upload.megabitsPerSecond,
          latencyMs: stats.latencyMs,
          jitterMs: stats.jitterMs,
          lossPercent: stats.lossPercent,
          measuredAt: DateTime.now(),
          samples: <double>[
            for (final SpeedSample sample in speed.downloadSamples)
              sample.megabitsPerSecond,
          ],
        );
      } finally {
        runner.cancel();
      }
    } catch (_) {
      return null;
    } finally {
      if (process != null) {
        process.kill();
        await process.exitCode.timeout(
          const Duration(seconds: 2),
          onTimeout: () => -1,
        );
        _running.remove(process);
      }
    }
  }

  Future<int> _measureOne({
    required String exe,
    required String workDir,
    required Directory runDir,
    required VpnNode node,
    required AppSettings settings,
    required int port,
    required int slot,
  }) async {
    final String link = VpnController.linkFor(node);
    if (link.isEmpty) {
      return -1;
    }
    final Directory slotDir = Directory(
      '${runDir.path}${Platform.pathSeparator}ping-$slot',
    );
    final File config = File(
      '${slotDir.path}${Platform.pathSeparator}ping-$slot.txt',
    );
    final File settingsFile = File(
      '${slotDir.path}${Platform.pathSeparator}${AppConfig.coreSettingsFile}',
    );
    Process? process;
    IOSink? sink;
    StreamSubscription<List<int>>? stdoutSub;
    StreamSubscription<List<int>>? stderrSub;
    bool sinkClosed = false;
    try {
      await slotDir.create(recursive: true);
      final PreparedLinks prepared = await LinkPreparation.prepare(
        <String>[link],
        resolveEndpoints: false,
      );
      if (_stopped) {
        return -1;
      }
      await config.writeAsString('${prepared.links.single}\n', flush: true);
      await settingsFile.writeAsString(
        jsonEncode(
          UmbrellaCore.settingsJson(
            tun: false,
            systemProxy: false,
            port: port,
            networkSettings: settings,
            isolatedProbe: true,
          ),
        ),
        flush: true,
      );
      if (_stopped) {
        return -1;
      }
      final File runtime = await CoreRuntime.compile(
        executable: exe,
        workDir: workDir,
        runDir: slotDir.path,
        linksPath: config.path,
        settingsPath: settingsFile.path,
        clashApiPort: 0,
        cancelled: () => _stopped,
        onStarted: _running.add,
        onFinished: _running.remove,
      );
      if (_stopped) {
        return -1;
      }
      process = await Process.start(
        exe,
        <String>['srun', '-c', runtime.path, '-D', slotDir.path],
        workingDirectory: workDir,
        environment: UmbrellaCore.ownerEnvironment(),
        runInShell: false,
      );
      _running.add(process);
      sink = File(
        '${runDir.path}${Platform.pathSeparator}ping-$slot.log',
      ).openWrite(mode: FileMode.write);
      final IOSink activeSink = sink;
      void writePingBytes(List<int> data) {
        if (!sinkClosed) {
          try {
            activeSink.add(data);
          } catch (_) {}
        }
      }

      stdoutSub = process.stdout.listen(
        writePingBytes,
        onError: (Object _) {},
      );
      stderrSub = process.stderr.listen(
        writePingBytes,
        onError: (Object _) {},
      );

      if (!await _waitForPort(port, const Duration(milliseconds: 5000))) {
        return -1;
      }
      if (!await VerifiedProbe.check(
            proxyPort: port,
            timeout: Duration(seconds: settings.chain.enabled ? 30 : 5),
          ) ||
          _stopped) {
        return -1;
      }
      return await TunnelProbe.latency(
        proxyPort: port,
        timeout: const Duration(seconds: 4),
      );
    } catch (_) {
      return -1;
    } finally {
      if (process != null) {
        process.kill();
        await process.exitCode.timeout(
          const Duration(seconds: 2),
          onTimeout: () => -1,
        );
        _running.remove(process);
      }
      sinkClosed = true;
      try {
        await stdoutSub?.cancel();
      } catch (_) {}
      try {
        await stderrSub?.cancel();
      } catch (_) {}
      if (sink != null) {
        try {
          await sink.flush();
        } catch (_) {}
        try {
          await sink.close();
        } catch (_) {}
      }
    }
  }

  Future<bool> _waitForPort(int port, Duration timeout) async {
    final DateTime deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      try {
        final Socket socket = await Socket.connect(
          '127.0.0.1',
          port,
          timeout: const Duration(milliseconds: 300),
        );
        socket.destroy();
        return true;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }
    return false;
  }

  Future<String> lastError() async {
    try {
      final File log = File(
        '${_provisioner.dataDir}${Platform.pathSeparator}run'
        '${Platform.pathSeparator}ping-0.log',
      );
      if (!await log.exists()) {
        return '';
      }
      final List<String> lines = await log.readAsLines();
      final Iterable<String> errors = lines
          .where((String line) => line.contains('ERROR') || line.contains('FATAL'))
          .take(2);
      return errors.join(' | ');
    } catch (_) {
      return '';
    }
  }
}
