import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lan_touch_pad/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pc = PcDevice('工作电脑', '192.168.2.10', controlPort);
  const hello = {
    'name': '工作电脑',
    'app': 'LanTouchPad',
    'protocol': 1,
    'port': controlPort,
  };
  Map<String, String>? saved;

  setUp(() {
    saved = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, (call) async {
          if (call.method == 'setLastDevice') {
            saved = Map<String, String>.from(call.arguments as Map);
          }
          if (call.method == 'getLastDevice') return saved;
          return null;
        });
  });

  test(
    'manual IP stores the name from the first successful handshake',
    () async {
      final remote = RemoteConnection(
        const PcDevice('192.168.2.10', '192.168.2.10', controlPort),
      );
      expect(await PcDevice.lastConnected(), isNull);
      expect(remote.acceptHello({...hello, 'protocol': 2}), isFalse);
      expect(await PcDevice.lastConnected(), isNull);
      expect(remote.acceptHello(hello), isTrue);
      final restored = await PcDevice.lastConnected();
      expect(restored?.name, pc.name);
      expect(restored?.ip, pc.ip);
      expect(restored?.port, controlPort);
      remote.dispose();
    },
  );

  test('a reassigned address cannot replace the last PC', () async {
    await pc.remember();
    final remote = RemoteConnection(pc)..expectedName = pc.name;
    expect(remote.acceptHello({...hello, 'name': '另一台电脑'}), isFalse);
    expect(remote.connected, isFalse);
    expect((await PcDevice.lastConnected())?.name, pc.name);
    expect(remote.acceptHello(hello), isTrue);
    remote.dispose();
  });

  test('only remembered LAN addresses can open automatically', () async {
    for (final ip in [
      '8.8.8.8',
      '127.0.0.1',
      '224.0.0.1',
      '::1',
      'invalid',
      '172.32.0.1',
    ]) {
      saved = {'name': 'pc', 'ip': ip};
      expect(await PcDevice.lastConnected(), isNull);
    }
    for (final ip in ['10.0.0.1', '172.16.8.1', '192.168.1.5', '169.254.4.1']) {
      saved = {'name': 'pc', 'ip': ip};
      expect((await PcDevice.lastConnected())?.ip, ip);
    }
  });

  testWidgets(
    'startup restores once and times out to discovery without looping',
    (tester) async {
      await pc.remember();
      await tester.pumpWidget(const MaterialApp(home: DevicePage()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final control = tester.widget<ControlPage>(find.byType(ControlPage));
      expect(control.automatic, isTrue);
      expect(control.device.name, pc.name);
      await tester.pump(const Duration(seconds: 5));
      // Wait for the page transition, not the continuously animated scan indicator.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(seconds: 6));
      expect(find.byType(ControlPage), findsNothing);
      expect(find.byType(DevicePage), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a slow preference read never interrupts manual entry', (
    tester,
  ) async {
    final loading = Completer<Map<String, String>>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(platform, (
      call,
    ) async {
      if (call.method == 'getLastDevice') return loading.future;
      return null;
    });
    await tester.pumpWidget(const MaterialApp(home: DevicePage()));
    await tester.tap(find.byTooltip('连接 IP'));
    loading.complete({'name': pc.name, 'ip': pc.ip});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('连接电脑 IP'), findsOneWidget);
    expect(find.byType(ControlPage), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
