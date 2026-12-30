import 'dart:async';
import 'dart:io';

import '../core/app_config.dart';
import '../models/models.dart';
import 'anti_shutdown.dart';

class ProbeStep {
  const ProbeStep({
    required this.outcome,
    this.address = '',
    this.ms = 0,
    this.detail = '',
  });

  final String outcome;
  final String address;
  final int ms;
  final String detail;

  bool get ok => outcome == 'ok';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'outcome': outcome,
        if (address.isNotEmpty) 'address': address,
        if (ms > 0) 'ms': ms,
        if (detail.isNotEmpty) 'detail': detail,
      };
}

class ConnectEndpointCheck {
  const ConnectEndpointCheck({
    required this.label,
    required this.host,
    required this.port,
    required this.dns,
    required this.tcp,
    this.protocol = '',
  });

  final String label;
  final String host;
  final int port;
  final String protocol;
  final ProbeStep dns;
  final ProbeStep tcp;

  String get verdict {
    if (dns.outcome != 'ok') return 'dns_failed';
    if (tcp.ok) return 'tcp_open';
    switch (tcp.outcome) {
      case 'timeout':
      case 'reset':
        return 'tcp_blocked_suspect';
      case 'refused':
        return 'refused';
      default:
        return 'unreachable';
    }
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'label': label,
        'host': host,
        'port': port,
        if (protocol.isNotEmpty) 'protocol': protocol,
        'dns': dns.toJson(),
        'tcp': tcp.toJson(),
        'verdict': verdict,
      };
}

class ConnectProbeIo {
  const ConnectProbeIo();

  Future<List<InternetAddress>> lookup(String host, Duration timeout) =>
      InternetAddress.lookup(host).timeout(timeout);

  Future<void> connect(
    InternetAddress address,
    int port,
    Duration timeout,
  ) async {
    final Socket socket = await Socket.connect(address, port, timeout: timeout);
    socket.destroy();
  }
}

class _Endpoint {
  const _Endpoint({
    required this.label,
    required this.host,
    required this.port,
    this.protocol = '',
  });

  final String label;
  final String host;
  final int port;
  final String protocol;
}

class ConnectDiagnostics {
  ConnectDiagnostics._();

  static const int maxTargets = 4;
  static const Duration dnsTimeout = Duration(seconds: 5);
  static const Duration tcpTimeout = Duration(seconds: 5);
  static const int maxLastErrorLength = 300;

  static String classifyError(Object error) {
    if (error is TimeoutException) return 'timeout';
    if (error is TlsException) return 'error';
    if (error is SocketException) {
      final int code = error.osError?.errorCode ?? 0;
      final String text =
          '${error.message} ${error.osError?.message ?? ''}'.toLowerCase();
      if (const <int>{110, 10060}.contains(code) ||
          text.contains('timed out') ||
          text.contains('timeout')) {
        return 'timeout';
      }
      if (const <int>{104, 10054}.contains(code) || text.contains('reset')) {
        return 'reset';
      }
      if (const <int>{111, 10061}.contains(code) ||
          text.contains('refused')) {
        return 'refused';
      }
      if (const <int>{101, 113, 10051, 10065}.contains(code) ||
          text.contains('unreachable') ||
          text.contains('no route')) {
        return 'unreachable';
      }
      if (text.contains('failed host lookup') || text.contains('no address')) {
        return 'dns_failed';
      }
      return 'error';
    }
    return 'error';
  }

  static bool _isDomestic(ConnectEndpointCheck check) =>
      check.label.startsWith('domestic') || check.label == 'panel';

  static String overallVerdict(
    List<ConnectEndpointCheck> controls,
    List<ConnectEndpointCheck> targets, {
    bool deviceOnline = true,
  }) {
    final bool domesticOk =
        controls.where(_isDomestic).any((ConnectEndpointCheck c) => c.tcp.ok);
    final bool foreignOk = controls
        .where((ConnectEndpointCheck c) => !_isDomestic(c))
        .any((ConnectEndpointCheck c) => c.tcp.ok);
    if (targets.any((ConnectEndpointCheck t) => t.tcp.ok)) {
      return 'tcp_open_protocol_failed';
    }
    if (!deviceOnline ||
        (!domesticOk &&
            !foreignOk &&
            !targets.any((ConnectEndpointCheck t) => t.tcp.ok))) {
      return 'full_cut_suspect';
    }
    if (domesticOk && !foreignOk) return 'whitelist_suspect';
    if (!controls.any((ConnectEndpointCheck c) => c.tcp.ok)) {
      return 'no_internet';
    }
    if (targets.any((ConnectEndpointCheck t) => t.verdict == 'tcp_blocked_suspect')) {
      return 'likely_filtered';
    }
    if (targets.any((ConnectEndpointCheck t) => t.verdict == 'refused')) {
      return 'server_refused';
    }
    if (targets.any((ConnectEndpointCheck t) => t.verdict == 'dns_failed')) {
      return 'dns_issue';
    }
    return 'unknown';
  }

  static Future<Map<String, dynamic>> run({
    required List<VpnNode> nodes,
    required String lastError,
    required bool deviceOnline,
    ConnectProbeIo io = const ConnectProbeIo(),
  }) async {
    final List<_Endpoint> targets = _targetsFrom(nodes);
    final Future<List<ConnectEndpointCheck>> controlFuture = Future.wait(
      _controls().map((_Endpoint e) => _check(e, io)),
    );
    final Future<List<ConnectEndpointCheck>> targetFuture = Future.wait(
      targets.map((_Endpoint e) => _check(e, io)),
    );
    final Future<List<String>> dohFuture = AntiShutdown.resolveViaDoh(
      'example.com',
      timeout: const Duration(seconds: 3),
    );
    final List<ConnectEndpointCheck> controlChecks = await controlFuture;
    final List<ConnectEndpointCheck> targetChecks = await targetFuture;
    final List<String> dohAddresses = await dohFuture;
    final bool domesticOk =
        controlChecks.where(_isDomestic).any((ConnectEndpointCheck c) => c.tcp.ok);
    final bool foreignOk = controlChecks
        .where((ConnectEndpointCheck c) => !_isDomestic(c))
        .any((ConnectEndpointCheck c) => c.tcp.ok);
    final bool serverOk =
        targetChecks.any((ConnectEndpointCheck t) => t.tcp.ok);
    final ShutdownDiagnosis diagnosis = AntiShutdown.classify(
      interfaceOnline: deviceOnline,
      domesticOk: domesticOk,
      foreignOk: foreignOk,
      dnsOk: dohAddresses.isNotEmpty ||
          targetChecks.any(
            (ConnectEndpointCheck t) => t.dns.outcome == 'ok',
          ),
      serverOk: serverOk,
      attempted: nodes.length,
    );
    return <String, dynamic>{
      'version': 2,
      'verdict': overallVerdict(
        controlChecks,
        targetChecks,
        deviceOnline: deviceOnline,
      ),
      'shutdown_kind': diagnosis.kind.name,
      'shutdown_message_fa': diagnosis.messageFa,
      'domestic_ok': domesticOk,
      'foreign_ok': foreignOk,
      'dns_ok': diagnosis.dnsOk,
      'server_ok': serverOk,
      'device_online': deviceOnline,
      'node_count': nodes.length,
      'last_error': _short(lastError, maxLastErrorLength),
      'checked_at': DateTime.now().toUtc().toIso8601String(),
      'controls': controlChecks
          .map((ConnectEndpointCheck c) => c.toJson())
          .toList(growable: false),
      'targets': targetChecks
          .map((ConnectEndpointCheck t) => t.toJson())
          .toList(growable: false),
    };
  }

  static List<_Endpoint> _controls() {
    final List<_Endpoint> list = <_Endpoint>[
      const _Endpoint(label: 'cloudflare', host: '1.1.1.1', port: 443),
      const _Endpoint(label: 'google-dns', host: '8.8.8.8', port: 443),
      const _Endpoint(label: 'domestic-aparat', host: 'www.aparat.com', port: 443),
      const _Endpoint(label: 'domestic-digikala', host: 'www.digikala.com', port: 443),
    ];
    final String panelHost =
        Uri.tryParse(AppConfig.gatewayBase)?.host.toLowerCase() ?? '';
    if (panelHost.isNotEmpty) {
      list.add(_Endpoint(label: 'panel', host: panelHost, port: 443));
    }
    return list;
  }

  static List<_Endpoint> _targetsFrom(List<VpnNode> nodes) {
    final Set<String> seen = <String>{};
    final List<_Endpoint> out = <_Endpoint>[];
    for (final VpnNode node in nodes) {
      if (node.sourceId.startsWith('emergency-')) continue;
      final String host = node.host
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'^\[|\]$'), '');
      if (host.isEmpty || node.port <= 0 || node.port > 65535) continue;
      if (!seen.add('$host:${node.port}')) continue;
      out.add(
        _Endpoint(
          label: 'server',
          host: host,
          port: node.port,
          protocol: node.protocol.label,
        ),
      );
      if (out.length >= maxTargets) break;
    }
    return out;
  }

  static Future<ConnectEndpointCheck> _check(
    _Endpoint endpoint,
    ConnectProbeIo io,
  ) async {
    final ProbeStep dns;
    if (InternetAddress.tryParse(endpoint.host) != null) {
      dns = ProbeStep(outcome: 'ok', address: endpoint.host, detail: 'ip');
    } else {
      dns = await _lookup(endpoint.host, io);
    }
    final ProbeStep tcp;
    if (dns.outcome != 'ok' || dns.address.isEmpty) {
      tcp = const ProbeStep(outcome: 'skipped');
    } else {
      tcp = await _tcp(dns.address, endpoint.port, io);
    }
    return ConnectEndpointCheck(
      label: endpoint.label,
      host: endpoint.host,
      port: endpoint.port,
      protocol: endpoint.protocol,
      dns: dns,
      tcp: tcp,
    );
  }

  static Future<ProbeStep> _lookup(String host, ConnectProbeIo io) async {
    final Stopwatch watch = Stopwatch()..start();
    try {
      final List<InternetAddress> found = await io.lookup(host, dnsTimeout);
      watch.stop();
      if (found.isEmpty) {
        return ProbeStep(
          outcome: 'dns_failed',
          ms: watch.elapsedMilliseconds,
          detail: 'no_records',
        );
      }
      final InternetAddress first = found.firstWhere(
        (InternetAddress a) => a.type == InternetAddressType.IPv4,
        orElse: () => found.first,
      );
      return ProbeStep(
        outcome: 'ok',
        address: first.address,
        ms: watch.elapsedMilliseconds,
      );
    } catch (error) {
      watch.stop();
      final String kind = classifyError(error);
      return ProbeStep(
        outcome: kind == 'timeout' ? 'timeout' : 'dns_failed',
        ms: watch.elapsedMilliseconds,
        detail: _short(error.toString(), 160),
      );
    }
  }

  static Future<ProbeStep> _tcp(
    String address,
    int port,
    ConnectProbeIo io,
  ) async {
    final InternetAddress? target = InternetAddress.tryParse(address);
    if (target == null) {
      return const ProbeStep(outcome: 'error', detail: 'bad_address');
    }
    final Stopwatch watch = Stopwatch()..start();
    try {
      await io.connect(target, port, tcpTimeout);
      watch.stop();
      return ProbeStep(
        outcome: 'ok',
        address: address,
        ms: watch.elapsedMilliseconds,
      );
    } catch (error) {
      watch.stop();
      return ProbeStep(
        outcome: classifyError(error),
        address: address,
        ms: watch.elapsedMilliseconds,
        detail: _short(error.toString(), 160),
      );
    }
  }

  static String summaryFor(Map<String, dynamic> report) {
    final String shutdownMessage = '${report['shutdown_message_fa'] ?? ''}'.trim();
    if (shutdownMessage.isNotEmpty &&
        (report['verdict'] == 'whitelist_suspect' ||
            report['verdict'] == 'full_cut_suspect')) {
      return shutdownMessage;
    }
    switch (report['verdict']) {
      case 'whitelist_suspect':
        return 'به نظر می رسد اینترنت به فهرست سفید محدود شده است؛ سایت داخلی باز می شود ولی سرور خارجی آمبرلا در دسترس نیست و با یک سرور خارجی در این حالت اتصال ممکن نیست.';
      case 'full_cut_suspect':
        return 'به نظر می رسد اینترنت به طور کامل قطع است؛ با یک سرور خارجی در قطع کامل اتصال ممکن نیست.';
      case 'no_internet':
        return 'بررسی شبکه: اینترنت این دستگاه در دسترس نیست؛ مشکل از سرور نیست.';
      case 'likely_filtered':
        return 'بررسی شبکه: سرور از این شبکه پاسخ نمی دهد؛ احتمال دارد اپراتور نشانی سرور را مسدود کرده باشد.';
      case 'tcp_open_protocol_failed':
        return 'بررسی شبکه: سرور از این شبکه در دسترس است؛ احتمالاً خطا در پروتکل یا تنظیمات اتصال است.';
      case 'server_refused':
        return 'بررسی شبکه: سرور اتصال را رد می کند؛ احتمالاً سرور خاموش است یا پورت آن بسته است.';
      case 'dns_issue':
        return 'بررسی شبکه: نام سرور در این شبکه پاسخ نداد؛ احتمال دارد مشکل DNS باشد.';
      default:
        return 'بررسی شبکه: نتیجه ی مشخصی به دست نیامد.';
    }
  }

  static String _short(String text, int max) {
    final String clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return clean.length > max ? clean.substring(0, max) : clean;
  }
}
