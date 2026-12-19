import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lan_touch_pad/transfer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  const id = '0123456789ABCDEF';
  const page = MaterialApp(
    home: TransferPage(pc: '测试电脑', host: '192.168.1.2'),
  );
  var paired = true;
  String? copied;

  setUp(() {
    paired = true;
    copied = null;
    calls.clear();
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    messenger.setMockMethodCallHandler(transferChannel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'status':
          return jsonEncode({'id': id, 'paired': paired});
        case 'pair':
          expect(call.arguments['id'], id);
          return '{"paired":true}';
        case 'clipboard':
          return '{"text":"测试📱"}';
        case 'put':
          return '{"name":"原图.jpg","count":1}';
        case 'list':
          final root = call.arguments['path'] == '';
          return jsonEncode({
            'items': [
              {'folder': root, 'name': root ? 'D:' : '图片.jpg', 'size': 66},
            ],
            'more': false,
          });
        case 'get':
          return '{"name":"图片.jpg","downloads":true}';
      }
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(transferChannel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('pair before showing actions, no automatic clipboard read', (
    tester,
  ) async {
    paired = false;
    await tester.pumpWidget(page);
    await tester.pumpAndSettle();
    expect(find.text('发文件'), findsNothing);
    expect(find.textContaining('0123456789AB'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.pump();
    await tester.tap(find.text('配对'));
    await tester.pumpAndSettle();
    expect(find.text('发文件'), findsOneWidget);
    expect(calls.map((c) => c.method), ['status', 'pair']);
    expect(copied, isNull);
  });

  testWidgets('photo and document pickers, manual clipboard', (tester) async {
    await tester.pumpWidget(page);
    await tester.pumpAndSettle();
    for (final label in ['发图片', '发文件', '复制电脑剪贴板']) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(
      calls.where((c) => c.method == 'put').map((c) => c.arguments['images']),
      [true, false],
    );
    expect(copied, '测试📱');
  });

  testWidgets('browse drive, confirm download and go back', (tester) async {
    await tester.pumpWidget(page);
    await tester.pumpAndSettle();
    for (final label in ['从电脑下载', 'D:', '图片.jpg', '下载']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(calls.last.method, 'get');
    expect(calls.last.arguments['path'], 'D:/图片.jpg');
    expect(find.textContaining('已下载'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('D:'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('发文件'), findsOneWidget);
  });

  test('leaving touchpad discards a late clipboard response', () async {
    final started = Completer<void>();
    final reply = Completer<String>();
    messenger.setMockMethodCallHandler(transferChannel, (call) async {
      if (call.method == 'syncId') return id;
      if (call.method == 'watch') {
        started.complete();
        return reply.future;
      }
      return null;
    });
    final states = <bool>[];
    final sync = ClipboardSync('192.168.1.2', states.add);
    final task = sync.start('测试电脑');
    await started.future;
    sync.stop();
    reply.complete('{"sequence":3,"text":"已离开"}');
    await task;
    expect(copied, isNull);
    expect(states, [true, false]);
  });
}
