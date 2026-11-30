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
import 'tunnel_probe.dart';
import 'verified_probe.dart';

/// سنجش تاخیر واقعی هر سرور با موتور هسته.
///
/// برای هر سرور یک نمونه کوتاه از همان هسته اجرا می شود: هسته از یک لینک،
/// پروکسی محلی می سازد و همان درخواست
/// کوچک از داخلش رد می شود. عددی که به دست می آید تاخیر واقعی همان پروتکل
/// است و چون خود هسته پیکربندی را می سازد، برای xhttp و همه انتقال های دیگر
/// هم درست کار می کند.
class CorePinger {
  CorePinger(this._provisioner);

  final CoreProvisioner _provisioner;

  /// نمونه های در حال اجرا.
  ///
  /// `Future.timeout` آینده را رها می کند ولی کار را متوقف نمی کند؛ پیش از
  /// این هر سنجش، هسته ای زنده می گذاشت که پورت ثابت ۱۷۰۷۸ را می گرفت و
  /// اتصال کاربر را با «پورت در اختیار برنامه دیگری است» می کشت (گزارش ۱٫۰۷).
  final List<Process> _running = <Process>[];

  /// آیا سنجش جاری باید متوقف شود؟
  bool _stopped = false;

  /// آیا نمونه ای در حال اجراست؟
  bool get busy => _running.isNotEmpty;

  /// بستن همه نمونه های در حال اجرا؛ سنجش جاری هم ادامه نمی دهد.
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
          // فرایند از قبل بسته شده است.
        }
      }),
    );
  }

  /// پورت های سنجش، یکی برای هر نمونه همزمان.
  static const int _firstPort = 19200;

  /// بیشتر از این تعداد سرور در یک دور سنجیده نمی شود تا زمان معقول بماند.
  static const int _maxNodes = 24;

  /// هسته همه این پروتکل ها را برای تست تاخیر می شناسد.
  static bool supports(VpnNode node) => node.protocol != NodeProtocol.clash;

  /// تاخیر هر سرور بر حسب میلی ثانیه. سرورهایی که جواب ندهند در نقشه نیستند.
  Future<Map<String, int>> measure(
    List<VpnNode> nodes, {
    required AppSettings settings,
    // یک نمونه در هر لحظه. هسته دو پورت ثابت (۱۷۰۷۸ و ۱۶۷۵۶) می خواهد؛ با
    // چند نمونه همزمان، هر کدام پورت دیگری را می گرفت و یا نمونه دیگری را
    // می کشت و سنجش بی نتیجه می ماند («۰ سرور» در گزارش ۱٫۰٫۶).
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

    // اول سرورهایی که تا حالا پینگ خوبی داشته اند، بعد بقیه.
    //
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
        // تاخیر کمتر از ۵ میلی ثانیه برای یک سرور بیرونی معنی ندارد.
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
    // پوشه کاملاً جدا در مسیر داده کاربر (نه پوشه نصب برنامه و نه پوشه جلسه
    // اصلی)، و اجرای `srun` بدون پورت های ثابت ۱۷۰۷۸/۱۶۷۵۶ تا هیچ وقت با
    // اتصال اصلی تداخل نکند یا کش پایش را پاک نکند.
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
      final IOSink activeSink = sink!;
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

  /// خلاصه ای از فایل گزارش آخرین سنجش، برای عیب یابی در صفحه گزارش ها.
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
