import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lan_touch_pad/main.dart';
import 'package:lan_touch_pad/keyboard_input.dart';

class KeyboardConnection extends RemoteConnection {
  KeyboardConnection()
    : super(const PcDevice('Test PC', '127.0.0.1', controlPort)) {
    connected = true;
  }
  final commands = <String>[];
  final messages = <Map<String, dynamic>>[];
  final acknowledgements = <Completer<bool>>[];
  bool hold = false;
  @override
  Future<void> connect() async {}
  @override
  bool send(Map<String, dynamic> data) {
    messages.add(data);
    commands.add('key:${data['key']}');
    return connected;
  }

  @override
  Future<bool> sendText(String text) {
    commands.add('text:$text');
    if (!hold) return Future.value(true);
    final result = Completer<bool>();
    acknowledgements.add(result);
    return result.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, (_) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });
  Future<KeyboardConnection> mount(
    WidgetTester tester, {
    bool openKeyboard = true,
  }) async {
    final remote = KeyboardConnection();
    await tester.pumpWidget(
      MaterialApp(
        home: ControlPage(device: remote.device, connection: remote),
      ),
    );
    await tester.pump();
    if (openKeyboard) {
      await tester.tap(find.byTooltip('文字输入'));
      await tester.pump();
    }
    return remote;
  }

  Future<void> native(
    WidgetTester tester,
    String method, [
    Object? arguments,
  ]) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'online.yuxiboy.lantouchpad/keyboard',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(method, arguments),
      ),
      (_) {},
    );
    await tester.pump();
  }

  TextEditingController draft(WidgetTester tester) =>
      tester.widget<KeyboardInput>(find.byType(KeyboardInput)).controller;

  Future<void> reopenKeyboard(WidgetTester tester) async {
    expect(find.byType(KeyboardInput), findsNothing);
    await tester.tap(find.byTooltip('文字输入'));
    await tester.pump();
    expect(draft(tester).text, isEmpty);
  }

  testWidgets('fill types only, send waits for acknowledgement before Enter', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final remote = (await mount(tester))..hold = true;
    await tester.tap(find.text('填入'));
    expect(remote.commands, isEmpty);
    await tester.enterText(find.byType(TextField), '填入草稿');
    await tester.pump();
    await tester.tap(find.text('填入'));
    await tester.pump();
    expect(draft(tester).text, isEmpty);
    remote.acknowledgements.first.complete(true);
    await tester.pump();
    expect(remote.commands, ['text:填入草稿']);
    await reopenKeyboard(tester);
    await tester.enterText(find.byType(TextField), '发送文字');
    await tester.tap(find.text('发送'));
    await tester.pump();
    expect(remote.commands, ['text:填入草稿', 'text:发送文字']);
    await tester.tap(find.text('发送'));
    remote.acknowledgements.last.complete(true);
    await tester.pump();
    expect(remote.commands, ['text:填入草稿', 'text:发送文字', 'key:enter']);
    await reopenKeyboard(tester);
    await tester.tap(find.text('发送'));
    await tester.pump();
    expect(find.byType(KeyboardInput), findsNothing);
    expect(remote.commands.last, 'key:enter');
    expect(remote.commands.length, 4);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('acknowledgement does not hide the next draft', (tester) async {
    final remote = (await mount(tester))..hold = true;
    await tester.enterText(find.byType(TextField), '第一条');
    await tester.tap(find.text('发送'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '下一条草稿');
    remote.acknowledgements.single.complete(true);
    await tester.pump();
    expect(remote.commands, ['text:第一条', 'key:enter']);
    expect(draft(tester).text, '下一条草稿');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'failed Enter keeps keyboard open without replaying accepted text',
    (tester) async {
      final remote = (await mount(tester))..hold = true;
      await tester.enterText(find.byType(TextField), '已经填入');
      await tester.tap(find.text('发送'));
      remote.connected = false;
      remote.acknowledgements.single.complete(true);
      await tester.pump();
      expect(draft(tester).text, isEmpty);
      expect(find.textContaining('按键发送失败'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('failed send button restores text without Enter', (tester) async {
    final remote = (await mount(tester))..hold = true;
    await tester.enterText(find.byType(TextField), '暂存');
    await tester.tap(find.text('发送'));
    remote.acknowledgements.single.complete(false);
    await tester.pump();
    expect(remote.commands, ['text:暂存']);
    expect(draft(tester).text, '暂存');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('long press appends dictation to draft without sending', (
    tester,
  ) async {
    final remote = await mount(tester);
    await tester.enterText(find.byType(TextField), '已有');
    final result = Completer<String?>();
    int requests = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(platform, (
      call,
    ) async {
      if (call.method != 'voiceInput') return null;
      requests++;
      return result.future;
    });
    await tester.longPress(find.byTooltip('文字输入'));
    await tester.pump();
    expect(requests, 1);
    expect(find.text('正在整理文字…'), findsOneWidget);
    await tester.tap(find.byTooltip('文字输入'));
    await tester.pump();
    expect(draft(tester).text, '已有');
    result.complete('语音草稿');
    await tester.pumpAndSettle();
    expect(draft(tester).text, '已有语音草稿');
    expect(remote.commands, isEmpty);
    await tester.tap(find.text('填入'));
    await tester.pump();
    expect(remote.commands, ['text:已有语音草稿']);
    expect(find.byType(KeyboardInput), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Doubao setup stays separate from the PC and keeps the draft', (
    tester,
  ) async {
    final remote = await mount(tester);
    await tester.enterText(find.byType(TextField), '原有草稿');
    String? saved;
    var consoleOpened = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(platform, (
      call,
    ) async {
      if (call.method == 'hasDoubaoKey') return saved != null;
      if (call.method == 'setDoubaoKey') saved = call.arguments as String?;
      if (call.method == 'openDoubaoConsole') consoleOpened = true;
      return null;
    });
    Future<void> settings() async {
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('豆包语音'));
      await tester.pumpAndSettle();
      expect(find.byType(KeyboardInput), findsNothing);
    }

    await settings();
    await tester.tap(find.text('打开豆包语音控制台'));
    await tester.pumpAndSettle();
    expect(consoleOpened, isTrue);
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).obscureText, isTrue);
    await tester.enterText(field, 'invalid key');
    await tester.tap(find.text('保存并启用豆包'));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    expect(find.textContaining('请只粘贴'), findsOneWidget);
    await tester.enterText(field, ' test-credential ');
    await tester.tap(find.text('保存并启用豆包'));
    await tester.pumpAndSettle();
    expect(saved, 'test-credential');
    expect(find.text('键盘 · 按住说话（豆包）'), findsOneWidget);
    await tester.tap(find.byTooltip('文字输入'));
    await tester.pumpAndSettle();
    expect(draft(tester).text, '原有草稿');
    await settings();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    await tester.tap(find.text('移除密钥，切回离线识别'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除'));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    expect(find.text('键盘 · 按住说话'), findsOneWidget);
    expect(remote.commands, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  for (final code in ['doubao_auth', 'doubao_network', 'doubao_timeout']) {
    testWidgets('$code keeps the original draft and provides voice settings', (
      tester,
    ) async {
      final remote = await mount(tester);
      await tester.enterText(find.byType(TextField), '原文');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(platform, (
        call,
      ) async {
        if (call.method == 'voiceInput') throw PlatformException(code: code);
        if (call.method == 'hasDoubaoKey') return true;
        return null;
      });
      await tester.longPress(find.byTooltip('文字输入'));
      await tester.pumpAndSettle();
      expect(draft(tester).text, '原文');
      expect(remote.commands, isEmpty);
      await tester.tap(find.text('语音设置'));
      await tester.pumpAndSettle();
      expect(find.text('正在使用豆包语音'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('keyboard hold spans pauses, then commits one draft on release', (
    tester,
  ) async {
    final remote = await mount(tester, openKeyboard: false);
    final result = Completer<String?>();
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(platform, (
      call,
    ) async {
      calls.add(call.method);
      if (call.method == 'voiceInput') return result.future;
      if (call.method == 'stopVoiceInput') {
        expect(call.arguments, false);
        result.complete('第一句话，第二句话');
      }
      return null;
    });
    final finger = await tester.startGesture(
      tester.getCenter(find.byTooltip('文字输入')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(calls, ['voiceInput']);
    expect(find.text('松手结束'), findsOneWidget);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      platform.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('voicePreview', '第一句话'),
      ),
      (_) {},
    );
    await tester.pump(const Duration(seconds: 15));
    expect(find.text('第一句话'), findsOneWidget);
    expect(find.byType(KeyboardInput), findsNothing);
    expect(calls, ['voiceInput']);
    await finger.moveBy(const Offset(0, -100));
    await finger.up();
    await tester.pumpAndSettle();
    expect(calls, ['voiceInput', 'stopVoiceInput']);
    expect(draft(tester).text, '第一句话，第二句话');
    expect(remote.commands, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('canceling a keyboard hold discards only that recording', (
    tester,
  ) async {
    final remote = await mount(tester);
    await tester.enterText(find.byType(TextField), '已有');
    final result = Completer<String?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(platform, (
      call,
    ) async {
      if (call.method == 'voiceInput') return result.future;
      if (call.method == 'stopVoiceInput') {
        expect(call.arguments, true);
        result.complete('不追加');
      }
      return null;
    });
    final finger = await tester.startGesture(
      tester.getCenter(find.byTooltip('文字输入')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await finger.cancel();
    await tester.pumpAndSettle();
    expect(result.isCompleted, isTrue);
    expect(draft(tester).text, '已有');
    expect(remote.commands, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('holding the touchpad still right-clicks without dictation', (
    tester,
  ) async {
    final remote = await mount(tester, openKeyboard: false);
    await tester.longPress(find.byType(TouchSurface));
    await tester.pump();
    expect(remote.messages, [
      {'type': 'click', 'button': 'right'},
    ]);
    expect(find.byType(KeyboardInput), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'long dictation is split for the PC without breaking emoji or sending extra Enter',
    (tester) async {
      final remote = await mount(tester);
      final prefix = '语' * 3999;
      await tester.enterText(find.byType(TextField), '$prefix😀尾句');
      await tester.tap(find.text('发送'));
      await tester.pumpAndSettle();
      expect(remote.commands, ['text:$prefix', 'text:😀尾句', 'key:enter']);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'dictation opens a hidden keyboard and waits for the user to send',
    (tester) async {
      final remote = await mount(tester, openKeyboard: false);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        platform,
        (call) async => call.method == 'voiceInput' ? '语音文字' : null,
      );
      await tester.longPress(find.byTooltip('文字输入'));
      await tester.pumpAndSettle();
      expect(draft(tester).text, '语音文字');
      expect(remote.commands, isEmpty);
      await tester.tap(find.text('发送'));
      await tester.pump();
      expect(remote.commands, ['text:语音文字', 'key:enter']);
      expect(find.byType(KeyboardInput), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'App permission prompt keeps draft and only opens settings on tap',
    (tester) async {
      final remote = await mount(tester);
      await tester.enterText(find.byType(TextField), '原有草稿');
      var opened = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(platform, (
        call,
      ) async {
        if (call.method == 'voiceInput') {
          throw PlatformException(code: 'voice_microphone_denied');
        }
        if (call.method == 'openVoiceSettings') opened = true;
        return null;
      });
      await tester.longPress(find.byTooltip('文字输入'));
      await tester.pumpAndSettle();
      expect(opened, isFalse);
      expect(draft(tester).text, '原有草稿');
      expect(remote.commands, isEmpty);
      await tester.tap(find.text('去设置'));
      await tester.pump();
      expect(opened, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final unavailable in [false, true]) {
    testWidgets(
      'voice ${unavailable ? "unavailable" : "canceled"} preserves draft',
      (tester) async {
        final remote = await mount(tester);
        await tester.enterText(find.byType(TextField), '保留草稿');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          platform,
          (call) async {
            if (call.method == 'voiceInput' && unavailable) {
              throw PlatformException(code: 'unavailable');
            }
            return null;
          },
        );
        await tester.longPress(find.byTooltip('文字输入'));
        await tester.pumpAndSettle();
        expect(draft(tester).text, '保留草稿');
        expect(remote.commands, isEmpty);
        expect(
          find.textContaining('麦克风'),
          unavailable ? findsOneWidget : findsNothing,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('keyboard starts hidden and button opens focused input', (
    tester,
  ) async {
    final remote = await mount(tester, openKeyboard: false);
    expect(find.byType(KeyboardInput), findsNothing);
    expect(find.byType(MouseButton), findsNothing);
    final keyboardButton = tester.getRect(find.byTooltip('文字输入'));
    expect(
      keyboardButton.width,
      tester.getSize(find.byType(TouchSurface)).width,
    );
    expect(keyboardButton.height, 96);
    await tester.tapAt(
      Offset(keyboardButton.left + 12, keyboardButton.center.dy),
    );
    await tester.pump();
    expect(find.byType(KeyboardInput), findsOneWidget);
    await tester.enterText(find.byType(TextField), '你好');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(remote.commands, ['text:你好', 'key:enter']);
    expect(find.byType(KeyboardInput), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('editor back keeps the draft and restores the touchpad', (
    tester,
  ) async {
    final remote = await mount(tester);
    await tester.enterText(find.byType(TextField), '未发送的草稿');
    expect(find.byType(TouchSurface), findsNothing);
    await tester.tap(find.byTooltip('返回触控板'));
    await tester.pump();
    expect(find.byType(KeyboardInput), findsNothing);
    expect(remote.messages, isEmpty);
    await tester.tapAt(tester.getCenter(find.byType(TouchSurface)));
    await tester.pump();
    expect(remote.messages.single, {'type': 'click', 'button': 'left'});
    await tester.tap(find.byTooltip('文字输入'));
    await tester.pump();
    expect(draft(tester).text, '未发送的草稿');
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    await tester.tap(find.byTooltip('文字输入'));
    await tester.pump();
    expect(find.byType(KeyboardInput), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('system back closes the editor without leaving the connection', (
    tester,
  ) async {
    final remote = await mount(tester);
    await tester.enterText(find.byType(TextField), '待编辑');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TouchSurface), findsOneWidget);
    await tester.tap(find.byTooltip('文字输入'));
    await tester.pump();
    expect(draft(tester).text, '待编辑');
    expect(remote.messages, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'large multiline draft and two equally wide actions stay above the IME',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 873);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final remote = await mount(tester);
      final field = find.byType(KeyboardInput);
      expect(tester.getSize(field).height, greaterThan(550));
      final original = draft(tester);
      final longText = '第一行\n第二行\n' * 50;
      await tester.enterText(find.byType(TextField), longText);
      for (final (width, height, bottom) in [
        (393.0, 873.0, 410.0),
        (320.0, 640.0, 300.0),
        (640.0, 360.0, 175.0),
      ]) {
        tester.view.physicalSize = Size(width, height);
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(draft(tester), same(original));
        expect(original.text, longText);
        final input = tester.getRect(field);
        Rect bounds(String label) => tester.getRect(
          find.ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate(
              (widget) => widget is FilledButton,
            ),
          ),
        );
        final fill = bounds('填入');
        final send = bounds('发送');
        expect(input.left, fill.left);
        expect(input.right, send.right);
        expect(input.bottom, lessThan(fill.top));
        expect(input.height, greaterThanOrEqualTo(width < height ? 150 : 50));
        expect(fill.height, greaterThanOrEqualTo(width < height ? 60 : 48));
        expect(fill.top, send.top);
        expect(fill.width, send.width);
        expect(fill.right, lessThan(send.left));
        expect(height - bottom - send.bottom, inInclusiveRange(0, 16));
      }
      await tester.tap(find.text('填入'));
      await tester.pumpAndSettle();
      expect(remote.commands, ['text:$longText']);
      expect(find.byType(TouchSurface), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('opening the editor during a drag releases without copying', (
    tester,
  ) async {
    final remote = await mount(tester, openKeyboard: false);
    final finger = await tester.startGesture(
      tester.getCenter(find.byType(TouchSurface)),
      pointer: 11,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await finger.moveBy(const Offset(20, 0));
    await tester.tap(find.byTooltip('文字输入'));
    await tester.pump();
    await finger.up();
    await tester.pump();
    expect(find.byType(KeyboardInput), findsOneWidget);
    expect(remote.messages, [
      {'type': 'button', 'button': 'left', 'down': true},
      {'type': 'button', 'button': 'left', 'down': false, 'copy': false},
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('native return sends once and empty draft delete reaches PC', (
    tester,
  ) async {
    final remote = await mount(tester);
    await native(tester, 'changed', '输入法文字');
    await native(tester, 'submit');
    await reopenKeyboard(tester);
    await native(tester, 'key', 'backspace');
    await native(tester, 'key', 'delete');
    expect(remote.commands, [
      'text:输入法文字',
      'key:enter',
      'key:backspace',
      'key:delete',
    ]);
    expect(draft(tester).text, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('rapid returns and delete preserve command order', (
    tester,
  ) async {
    final remote = (await mount(tester))..hold = true;
    await native(tester, 'changed', '第一条');
    await native(tester, 'submit');
    await native(tester, 'changed', '第二条');
    await native(tester, 'submit');
    await native(tester, 'key', 'backspace');
    expect(remote.commands, ['text:第一条']);
    remote.acknowledgements[0].complete(true);
    await tester.pump();
    expect(remote.commands, ['text:第一条', 'key:enter', 'text:第二条']);
    remote.acknowledgements[1].complete(true);
    await tester.pump();
    expect(remote.commands, [
      'text:第一条',
      'key:enter',
      'text:第二条',
      'key:enter',
      'key:backspace',
    ]);
    expect(find.byType(KeyboardInput), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'failed send restores queued drafts and does not replay deletion',
    (tester) async {
      final remote = (await mount(tester))..hold = true;
      await native(tester, 'changed', '第一条');
      await native(tester, 'submit');
      await native(tester, 'changed', '第二条');
      await native(tester, 'submit');
      await native(tester, 'key', 'backspace');
      remote.acknowledgements[0].complete(false);
      await tester.pump();
      expect(remote.commands, ['text:第一条']);
      expect(draft(tester).text, '第一条第二条');
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('IME action on empty draft sends Enter once', (tester) async {
    final remote = await mount(tester);
    await native(tester, 'submit');
    expect(remote.commands, ['key:enter']);
    expect(find.byType(KeyboardInput), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
