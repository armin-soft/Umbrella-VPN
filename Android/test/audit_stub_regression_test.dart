import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/core/app_config.dart';
import 'package:umbrella_vpn/platform/native.dart';
import 'package:umbrella_vpn/platform/services.dart';

class _RecordingNative extends NativeBridge {
  final List<({String title, String body, bool alert})> connected =
      <({String title, String body, bool alert})>[];

  @override
  Future<void> updateConnectedNotification({
    required String title,
    required String body,
    bool alert = false,
  }) async {
    connected.add((title: title, body: body, alert: alert));
  }
}

void main() {
  test('processCpuTimeMicros reads real CPU time from /proc', () async {
    if (!Platform.isLinux && !Platform.isAndroid) return;
    final NativeBridge native = NativeBridge();
    final int? first = await native.processCpuTimeMicros();
    expect(first, isNotNull);
    expect(first!, greaterThanOrEqualTo(0));
    final int? second = await native.processCpuTimeMicros();
    expect(second, isNotNull);
    expect(second!, greaterThanOrEqualTo(first));
  });

  test('TrayService.update forwards connected speed to notification',
      () async {
    final _RecordingNative native = _RecordingNative();
    final TrayService tray = TrayService(native);
    await tray.update(
      state: 'connected',
      tooltip: '${AppConfig.appName} - 1.2 MB/s / 300 KB/s',
      connected: true,
    );
    expect(native.connected, hasLength(1));
    expect(native.connected.single.body, contains('MB/s'));
    expect(native.connected.single.alert, isFalse);

    await tray.update(
      state: 'disconnected',
      tooltip: '${AppConfig.appName} - قطع',
      connected: false,
    );
    expect(native.connected, hasLength(1));
  });
}
