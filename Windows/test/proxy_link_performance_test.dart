import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/vpn/tunnel_probe.dart';

void main() {
  test('proxy response split across chunks and reused without polling', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    Socket? peer;
    var requests = 0;
    server.listen((socket) {
      peer = socket;
      socket.listen((_) async {
        requests++;
        socket.add(ascii.encode('HTTP/1.1 204 No Content\r\nX: y\r\n\r'));
        await socket.flush();
        await Future<void>.delayed(const Duration(milliseconds: 15));
        socket.add(ascii.encode('\n'));
        await socket.flush();
      });
    });
    final link = await TunnelProbe.openLink(server.port);
    expect(link, isNotNull);
    try {
      expect(await link!.fetch('http://example.test/a'), greaterThan(0));
      expect(await link.fetch('http://example.test/b'), greaterThan(0));
      expect(requests, 2);
    } finally {
      link?.close();
      peer?.destroy();
      await server.close();
    }
  });

  test('peer close immediately finishes an outstanding probe', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((socket) => socket.listen((_) => socket.destroy()));
    final link = await TunnelProbe.openLink(server.port);
    try {
      expect(await link!.fetch('http://example.test/').timeout(const Duration(seconds: 2)), -1);
      expect(link.alive, false);
    } finally {
      link?.close();
      await server.close();
    }
  });

  test('ProxyLink rejects 407/502 error statuses and closes stale connection', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final peers = <Socket>[];
    addTearDown(() async {
      for (final s in peers) {
        s.destroy();
      }
      await server.close();
    });
    var count = 0;
    server.listen((socket) {
      peers.add(socket);
      socket.listen((_) async {
        count++;
        final statusLine =
            count == 1 ? '407 Proxy Authentication Required' : '502 Bad Gateway';
        await Future<void>.delayed(const Duration(milliseconds: 10));
        socket.add(ascii.encode('HTTP/1.1 $statusLine\r\n\r\n'));
        await socket.flush();
      });
    });

    final first = await TunnelProbe.openLink(server.port);
    expect(first, isNotNull);
    expect(await first!.fetch('http://example.test/auth'), -1);
    expect(first.alive, isFalse);

    final second = await TunnelProbe.openLink(server.port);
    expect(second, isNotNull);
    expect(await second!.fetch('http://example.test/bad'), -1);
    expect(second.alive, isFalse);
  });

  test('ProxyLink and TunnelProbe.check send Basic Proxy-Authorization and guard body responses', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final peers = <Socket>[];
    addTearDown(() async {
      for (final s in peers) {
        s.destroy();
      }
      await server.close();
    });
    final String expectedAuth =
        'Proxy-Authorization: Basic ${base64Encode(utf8.encode('umbrella:secret123'))}';
    final List<String> capturedHeads = <String>[];
    var mode = '204';
    server.listen((socket) {
      peers.add(socket);
      socket.listen((chunk) async {
        final req = utf8.decode(chunk, allowMalformed: true);
        capturedHeads.add(req);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        if (!req.contains(expectedAuth)) {
          socket.add(ascii.encode('HTTP/1.1 407 Proxy Authentication Required\r\n\r\n'));
          await socket.flush();
          return;
        }
        if (mode == '200_body') {
          socket.add(ascii.encode('HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok'));
        } else {
          socket.add(ascii.encode('HTTP/1.1 204 No Content\r\nX: ok\r\n\r\n'));
        }
        await socket.flush();
      });
    });

    expect(
      await TunnelProbe.check(proxyPort: server.port, attempts: 1),
      isFalse,
    );
    expect(
      await TunnelProbe.check(
        proxyPort: server.port,
        attempts: 1,
        proxyUser: 'umbrella',
        proxyPassword: 'secret123',
      ),
      isTrue,
    );

    final authed = await TunnelProbe.openLink(
      server.port,
      proxyUser: 'umbrella',
      proxyPassword: 'secret123',
    );
    expect(authed, isNotNull);
    expect(await authed!.fetch('http://example.test/1'), greaterThan(0));
    expect(authed.alive, isTrue);

    mode = '200_body';
    expect(await authed.fetch('http://example.test/2'), greaterThan(0));
    expect(authed.alive, isFalse);
    expect(capturedHeads.any((h) => h.contains(expectedAuth)), isTrue);
  });
}
