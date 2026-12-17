import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/vpn/connect_diagnostics.dart';

VpnNode _node(String id, String host, int port, {String source = 'sub-1'}) {
  return VpnNode(
    id: id,
    name: id,
    protocol: NodeProtocol.vless,
    host: host,
    port: port,
    sourceId: source,
    params: const <String, dynamic>{},
  );
}

/// شبکه ساختگی: مجموعه ای از میزبان ها DNS ندارند و مجموعه ای از
/// نشانی:پورت ها خطای TCP مشخص برمی گردانند.
class _FakeIo extends ConnectProbeIo {
  _FakeIo({
    this.dnsFails = const <String>{},
    this.tcpErrors = const <String, Object>{},
  });

  final Set<String> dnsFails;
  final Map<String, Object> tcpErrors;

  @override
  Future<List<InternetAddress>> lookup(String host, Duration timeout) async {
    if (dnsFails.contains(host)) {
      throw SocketException('Failed host lookup: "$host"');
    }
    return <InternetAddress>[InternetAddress('203.0.113.10')];
  }

  @override
  Future<void> connect(
    InternetAddress address,
    int port,
    Duration timeout,
  ) async {
    final Object? error = tcpErrors['${address.address}:$port'];
    if (error != null) throw error;
  }
}

ConnectEndpointCheck _check(String host, ProbeStep dns, ProbeStep tcp) {
  return ConnectEndpointCheck(
    label: 'x',
    host: host,
    port: 443,
    dns: dns,
    tcp: tcp,
  );
}

const ProbeStep _dnsOk = ProbeStep(outcome: 'ok', address: '203.0.113.10');
const ProbeStep _tcpOk = ProbeStep(outcome: 'ok', address: '203.0.113.10');
const ProbeStep _tcpTimeout =
    ProbeStep(outcome: 'timeout', address: '203.0.113.10');

void main() {
  group('classifyError', () {
    test('timeouts map to timeout', () {
      expect(
        ConnectDiagnostics.classifyError(TimeoutException('slow')),
        'timeout',
      );
      expect(
        ConnectDiagnostics.classifyError(
          const SocketException('Connection timed out',
              osError: OSError('timed out', 10060)),
        ),
        'timeout',
      );
      expect(
        ConnectDiagnostics.classifyError(
          const SocketException('x', osError: OSError('', 110)),
        ),
        'timeout',
      );
    });

    test('resets, refusals and unreachable networks are separated', () {
      expect(
        ConnectDiagnostics.classifyError(
          const SocketException('x', osError: OSError('', 10054)),
        ),
        'reset',
      );
      expect(
        ConnectDiagnostics.classifyError(
          const SocketException('x', osError: OSError('', 111)),
        ),
        'refused',
      );
      expect(
        ConnectDiagnostics.classifyError(
          const SocketException('x', osError: OSError('', 10051)),
        ),
        'unreachable',
      );
    });

    test('failed lookups are dns_failed', () {
      expect(
        ConnectDiagnostics.classifyError(
          const SocketException('Failed host lookup: "a.example"'),
        ),
        'dns_failed',
      );
    });
  });

  group('overallVerdict', () {
    test('no control reachable means the device has no internet', () {
      final List<ConnectEndpointCheck> controls = <ConnectEndpointCheck>[
        _check('1.1.1.1', _dnsOk, _tcpTimeout),
        _check('8.8.8.8', _dnsOk, _tcpTimeout),
      ];
      final List<ConnectEndpointCheck> targets = <ConnectEndpointCheck>[
        _check('a.example', _dnsOk, _tcpOk),
      ];
      expect(ConnectDiagnostics.overallVerdict(controls, targets), 'no_internet');
    });

    test('server times out while controls work is a likely filter', () {
      final List<ConnectEndpointCheck> controls = <ConnectEndpointCheck>[
        _check('1.1.1.1', _dnsOk, _tcpOk),
      ];
      final List<ConnectEndpointCheck> targets = <ConnectEndpointCheck>[
        _check('a.example', _dnsOk, _tcpTimeout),
      ];
      expect(
        ConnectDiagnostics.overallVerdict(controls, targets),
        'likely_filtered',
      );
    });

    test('open TCP with failed protocol is not called a filter', () {
      final List<ConnectEndpointCheck> controls = <ConnectEndpointCheck>[
        _check('1.1.1.1', _dnsOk, _tcpOk),
      ];
      final List<ConnectEndpointCheck> targets = <ConnectEndpointCheck>[
        _check('a.example', _dnsOk, _tcpOk),
      ];
      expect(
        ConnectDiagnostics.overallVerdict(controls, targets),
        'tcp_open_protocol_failed',
      );
    });

    test('refused and dns failures get their own verdicts', () {
      final List<ConnectEndpointCheck> controls = <ConnectEndpointCheck>[
        _check('1.1.1.1', _dnsOk, _tcpOk),
      ];
      expect(
        ConnectDiagnostics.overallVerdict(controls, <ConnectEndpointCheck>[
          _check(
            'a.example',
            _dnsOk,
            const ProbeStep(outcome: 'refused', address: '203.0.113.10'),
          ),
        ]),
        'server_refused',
      );
      expect(
        ConnectDiagnostics.overallVerdict(controls, <ConnectEndpointCheck>[
          _check(
            'b.example',
            const ProbeStep(outcome: 'dns_failed'),
            const ProbeStep(outcome: 'skipped'),
          ),
        ]),
        'dns_issue',
      );
    });
  });

  group('run', () {
    test('reports blocked servers and skips emergency nodes', () async {
      final Map<String, dynamic> report = await ConnectDiagnostics.run(
        nodes: <VpnNode>[
          _node('n1', 'a.example', 443),
          _node('n2', '198.51.100.7', 8443),
          _node('em', 'emergency.example', 443, source: 'emergency-1'),
        ],
        lastError: 'سروری که با این نسخه کار کند در اشتراک شما نیست.',
        deviceOnline: true,
        io: _FakeIo(
          tcpErrors: <String, Object>{
            '203.0.113.10:443': const SocketException(
              'Connection timed out',
              osError: OSError('timed out', 10060),
            ),
            '198.51.100.7:8443': const SocketException(
              'Connection timed out',
              osError: OSError('timed out', 10060),
            ),
          },
        ),
      );

      expect(report['version'], 1);
      expect(report['verdict'], 'likely_filtered');
      expect(report['device_online'], true);
      final List<dynamic> targets = report['targets'] as List<dynamic>;
      expect(targets.length, 2);
      expect(
        targets.every(
          (dynamic t) => (t as Map<String, dynamic>)['host'] != 'emergency.example',
        ),
        isTrue,
      );
      final Map<String, dynamic> first = targets.first as Map<String, dynamic>;
      expect(first['verdict'], 'tcp_blocked_suspect');
    });

    test('a dead DNS name is reported as dns_issue', () async {
      final Map<String, dynamic> report = await ConnectDiagnostics.run(
        nodes: <VpnNode>[_node('n1', 'gone.example', 443)],
        lastError: 'x',
        deviceOnline: true,
        io: _FakeIo(dnsFails: <String>{'gone.example'}),
      );
      expect(report['verdict'], 'dns_issue');
    });

    test('nodes are deduplicated and capped', () async {
      final List<VpnNode> nodes = <VpnNode>[
        for (int i = 0; i < 10; i++) _node('n$i', 'h$i.example', 443),
        _node('dup', 'h0.example', 443),
      ];
      final Map<String, dynamic> report = await ConnectDiagnostics.run(
        nodes: nodes,
        lastError: 'x',
        deviceOnline: false,
        io: _FakeIo(),
      );
      expect(
        (report['targets'] as List<dynamic>).length,
        ConnectDiagnostics.maxTargets,
      );
    });

    test('the report never contains node parameters', () async {
      final VpnNode secret = VpnNode(
        id: 'secret',
        name: 'secret',
        protocol: NodeProtocol.vless,
        host: 'a.example',
        port: 443,
        sourceId: 'sub-1',
        params: const <String, dynamic>{'uuid': 'SECRET-UUID-VALUE'},
        raw: 'vless://SECRET-UUID-VALUE@a.example:443',
      );
      final Map<String, dynamic> report = await ConnectDiagnostics.run(
        nodes: <VpnNode>[secret],
        lastError: 'x',
        deviceOnline: true,
        io: _FakeIo(),
      );
      expect(report.toString().contains('SECRET-UUID-VALUE'), isFalse);
    });
  });
  group('خلاصه و اتصال به منطق اضطراری', () {
    test('هر نتیجه یک متن فارسی بدون نیم فاصله دارد', () {
      for (final String verdict in <String>[
        'no_internet',
        'likely_filtered',
        'tcp_open_protocol_failed',
        'server_refused',
        'dns_issue',
        'unknown',
      ]) {
        final String text =
            ConnectDiagnostics.summaryFor(<String, dynamic>{'verdict': verdict});
        expect(text.startsWith('بررسی شبکه:'), isTrue, reason: verdict);
        expect(text.contains('\u200c'), isFalse, reason: verdict);
      }
    });

    test('مسدود بودن نشانی سرور در متن نتیجه دیده می شود', () {
      expect(
        ConnectDiagnostics.summaryFor(<String, dynamic>{'verdict': 'likely_filtered'}),
        contains('اپراتور'),
      );
    });

    test('پس از شکست سرور اشتراک، بقیه ی اشتراک ها و بعد اضطراری امتحان می شود', () {
      final String src = File('lib/vpn/vpn_controller.dart').readAsStringSync();
      expect(src, isNot(contains('emergencyOnlyNow')));
      expect(src, contains('String get hostCheckSummary => _hostCheckSummary;'));
      final int emergencyAt = src.indexOf('final List<VpnNode> emPool = emergencyNodes');
      final int directAt = src.indexOf('stages\n        ..addAll(pinnedDirect)');
      expect(emergencyAt, greaterThan(0));
      expect(directAt, greaterThan(0));
      expect(directAt, lessThan(emergencyAt));
    });
  });
}
