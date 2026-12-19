import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_update.dart';
import 'doubao_settings.dart';
import 'keyboard_input.dart';
import 'transfer.dart';

const discoveryPort = 45831, controlPort = 45832;
const platform = MethodChannel('online.yuxiboy.lantouchpad/device');
const defaultScrollSpeed = 2.0;

Future<bool?> configureDoubao(BuildContext context) => Navigator.push<bool>(
  context,
  MaterialPageRoute(builder: (_) => const DoubaoSettings(device: platform)),
);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TouchPadApp());
}

class TouchPadApp extends StatelessWidget {
  const TouchPadApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LanTouchPad',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff087f6c)),
      scaffoldBackgroundColor: const Color(0xfff5f7f8),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xfff5f7f8),
        surfaceTintColor: Colors.transparent,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
      ),
    ),
    home: const DevicePage(),
  );
}

class PcDevice {
  const PcDevice(this.name, this.ip, this.port);
  final String name, ip;
  final int port;

  bool get isLan {
    final address = InternetAddress.tryParse(ip);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final bytes = address.rawAddress;
    return bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168) ||
        address.isLinkLocal;
  }

  static Future<PcDevice?> lastConnected() async {
    try {
      final saved = await platform.invokeMapMethod<String, String>(
        'getLastDevice',
      );
      final name = saved?['name'] ?? '';
      final ip = saved?['ip'] ?? '';
      final device = PcDevice(name, ip, controlPort);
      if (name.trim().isNotEmpty && device.isLan) return device;
    } on PlatformException {
      // Discovery is still available if preferences cannot be read.
    } on MissingPluginException {
      // No Android preferences on this platform.
    }
    return null;
  }

  Future<void> remember() async {
    if (!isLan || port != controlPort) return;
    try {
      await platform.invokeMethod<void>('setLastDevice', {
        'name': name,
        'ip': ip,
      });
    } on PlatformException {
      // Saving preferences must never break an established connection.
    } on MissingPluginException {
      // No Android preferences on this platform.
    }
  }
}

class DevicePage extends StatefulWidget {
  const DevicePage({super.key});
  @override
  State<DevicePage> createState() => _DevicePageState();
}

class _DevicePageState extends State<DevicePage> with WidgetsBindingObserver {
  final Map<String, PcDevice> devices = {};
  RawDatagramSocket? socket;
  Timer? scanTimer;
  int generation = 0;
  bool scanning = false;
  bool restorePending = true;
  bool wasBackgrounded = false;
  String? error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    scan();
    restoreConnection();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      wasBackgrounded = ModalRoute.of(context)?.isCurrent == true;
      restorePending = false;
    } else if (state == AppLifecycleState.resumed && wasBackgrounded) {
      wasBackgrounded = false;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      restorePending = true;
      scan();
      restoreConnection();
    }
  }

  Future<void> restoreConnection() async {
    final attempt = generation;
    final saved = await PcDevice.lastConnected();
    if (!mounted ||
        generation != attempt ||
        !restorePending ||
        saved == null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    open(saved, automatic: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    generation++;
    socket?.close();
    scanTimer?.cancel();
    super.dispose();
  }

  Future<void> scan() async {
    final attempt = ++generation;
    socket?.close();
    scanTimer?.cancel();
    setState(() {
      scanning = true;
      error = null;
      devices.clear();
    });
    try {
      final next = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      if (!mounted || attempt != generation) {
        next.close();
        return;
      }
      socket = next;
      next.broadcastEnabled = true;
      next.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          Datagram? packet;
          while ((packet = next.receive()) != null) {
            try {
              final data = jsonDecode(utf8.decode(packet!.data));
              if (data['app'] != 'LanTouchPad' ||
                  data['protocol'] != 1 ||
                  data['port'] != controlPort) {
                continue;
              }
              final ip = packet.address.address;
              if (mounted && attempt == generation) {
                setState(
                  () => devices[ip] = PcDevice(
                    data['name'] as String,
                    ip,
                    data['port'] as int,
                  ),
                );
              }
            } catch (_) {
              /* Ignore unrelated LAN datagrams. */
            }
          }
        },
        onError: (Object e) {
          if (mounted && attempt == generation) {
            setState(() => error = '扫描失败：$e');
          }
        },
      );
      final targets = <String>{'255.255.255.255'};
      for (final interface in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      )) {
        for (final address in interface.addresses) {
          final octets = address.address.split('.');
          if (octets.length == 4 && !address.isLoopback) {
            targets.add('${octets.take(3).join('.')}.255');
          }
        }
      }
      if (!mounted || attempt != generation) return;
      void broadcast() {
        for (final target in targets) {
          try {
            next.send(
              utf8.encode('LANTOUCHPAD_DISCOVER_V1'),
              InternetAddress(target),
              discoveryPort,
            );
          } catch (_) {}
        }
      }

      broadcast();
      int count = 0;
      scanTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (++count >= 4) {
          timer.cancel();
          next.close();
          if (mounted && attempt == generation) {
            setState(() => scanning = false);
          }
        } else {
          broadcast();
        }
      });
    } catch (e) {
      if (mounted && attempt == generation) {
        setState(() {
          scanning = false;
          error = '无法访问局域网：$e';
        });
      }
    }
  }

  Future<void> manual() async {
    restorePending = false;
    final input = TextEditingController();
    final ip = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('连接电脑 IP'),
        content: TextField(
          controller: input,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'IPv4 地址',
            hintText: '192.168.1.10',
          ),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, input.text),
            child: const Text('连接'),
          ),
        ],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    input.dispose();
    if (ip == null || !mounted) return;
    final address = InternetAddress.tryParse(ip.trim());
    if (address == null || address.type != InternetAddressType.IPv4) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请输入有效的 IPv4 地址')));
      return;
    }
    open(PcDevice(address.address, address.address, controlPort));
  }

  Future<void> open(PcDevice device, {bool automatic = false}) async {
    restorePending = false;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ControlPage(device: device, automatic: automatic),
      ),
    );
    if (mounted) scan();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('LanTouchPad'),
      actions: [
        IconButton(
          tooltip: '豆包语音',
          onPressed: () {
            restorePending = false;
            configureDoubao(context);
          },
          icon: const Icon(Icons.mic_none),
        ),
        IconButton(
          tooltip: '连接 IP',
          onPressed: manual,
          icon: const Icon(Icons.add_link),
        ),
        IconButton(
          tooltip: '重新扫描',
          onPressed: scanning ? null : scan,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '局域网电脑',
                    style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700),
                  ),
                ),
                if (scanning)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
          ),
          if (Platform.isAndroid && kReleaseMode) const AppUpdatePanel(),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(
            child: devices.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          scanning ? Icons.wifi_find : Icons.computer,
                          size: 64,
                          color: const Color(0xff71848a),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          scanning ? '正在寻找电脑…' : '暂无可连接的电脑',
                          style: const TextStyle(fontSize: 18),
                        ),
                        if (!scanning)
                          Padding(
                            padding: const EdgeInsets.only(top: 18),
                            child: FilledButton.icon(
                              onPressed: scan,
                              icon: const Icon(Icons.refresh),
                              label: const Text('重新扫描'),
                            ),
                          ),
                      ],
                    ),
                  )
                : ListView.separated(
                    itemCount: devices.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, indent: 24, endIndent: 24),
                    itemBuilder: (context, index) {
                      final device = devices.values.elementAt(index);
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 10,
                        ),
                        leading: const Icon(
                          Icons.desktop_windows,
                          color: Color(0xff087f6c),
                        ),
                        title: Text(device.name),
                        subtitle: Text(device.ip),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => open(device),
                      );
                    },
                  ),
          ),
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              '局域网 · 免验证连接',
              style: TextStyle(color: Color(0xff71848a)),
            ),
          ),
        ],
      ),
    ),
  );
}

class RemoteConnection extends ChangeNotifier {
  RemoteConnection(this.device);
  final PcDevice device;
  WebSocket? socket;
  Timer? heartbeat, retry;
  DateTime lastPong = DateTime.now();
  bool connected = false, closed = false, suspended = false;
  bool supportsTransferSignal = false;
  int generation = 0, sequence = 0;
  String status = '正在连接…';
  String? expectedName;
  void Function(String)? onError;
  final Map<String, Completer<bool>> pending = {};

  bool acceptHello(Map<String, dynamic> data) {
    final name = data['name'];
    if (data['app'] != 'LanTouchPad' ||
        data['protocol'] != 1 ||
        data['port'] != device.port ||
        name is! String ||
        name.trim().isEmpty ||
        (expectedName != null && name != expectedName)) {
      return false;
    }
    // The IP may have been reassigned. Pin the name returned by the PC,
    // including when the user originally entered an IP manually.
    expectedName = name;
    supportsTransferSignal = data['transfer'] == 1;
    connected = true;
    status = '已连接';
    unawaited(PcDevice(name, device.ip, device.port).remember());
    platform.invokeMethod<void>('keepAwake', true);
    notifyListeners();
    return true;
  }

  Future<void> connect() async {
    if (closed || suspended) return;
    final attempt = ++generation;
    status = '正在连接…';
    notifyListeners();
    try {
      final next = await WebSocket.connect(
        'ws://${device.ip}:${device.port}/ws',
      ).timeout(const Duration(seconds: 4));
      if (closed || attempt != generation) {
        next.close();
        return;
      }
      socket = next;
      next.pingInterval = const Duration(seconds: 3);
      lastPong = DateTime.now();
      next.listen(
        (event) {
          if (closed || attempt != generation) return;
          try {
            final data = jsonDecode(event as String);
            if (!connected) {
              if (!acceptHello(data as Map<String, dynamic>)) lost(attempt);
            } else if (data['type'] == 'pong') {
              lastPong = DateTime.now();
            } else if (data['type'] == 'textAck') {
              pending.remove(data['id'])?.complete(true);
            } else if (data['type'] == 'error') {
              for (final item in pending.values) {
                item.complete(false);
              }
              pending.clear();
              onError?.call(data['message'] as String);
            }
          } catch (_) {
            lost(attempt);
          }
        },
        onError: (Object _) => lost(attempt),
        onDone: () => lost(attempt),
      );
      heartbeat?.cancel();
      heartbeat = Timer.periodic(const Duration(seconds: 2), (_) {
        if (DateTime.now().difference(lastPong).inSeconds > 8) {
          lost(attempt);
        } else {
          next.add(jsonEncode({'type': 'ping'}));
        }
      });
    } catch (_) {
      if (!closed && attempt == generation) lost(attempt);
    }
  }

  void lost(int attempt) {
    if (closed || attempt != generation) return;
    generation++;
    connected = false;
    heartbeat?.cancel();
    socket?.close();
    socket = null;
    for (final item in pending.values) {
      item.complete(false);
    }
    pending.clear();
    platform.invokeMethod<void>('keepAwake', false);
    status = suspended ? '已暂停连接' : '连接中断，正在重连…';
    notifyListeners();
    retry?.cancel();
    if (!suspended) retry = Timer(const Duration(seconds: 2), connect);
  }

  bool send(Map<String, dynamic> data) {
    if (!connected || socket == null) return false;
    try {
      socket!.add(jsonEncode(data));
      return true;
    } catch (_) {
      lost(generation);
      return false;
    }
  }

  Future<bool> sendText(String text) async {
    final id = '${++sequence}';
    final result = Completer<bool>();
    pending[id] = result;
    if (!send({'type': 'text', 'text': text, 'id': id})) {
      pending.remove(id);
      return false;
    }
    try {
      return await result.future.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      return false;
    } finally {
      pending.remove(id);
    }
  }

  @override
  void dispose() {
    closed = true;
    generation++;
    retry?.cancel();
    heartbeat?.cancel();
    if (connected) socket?.add(jsonEncode({'type': 'release'}));
    socket?.close();
    for (final item in pending.values) {
      item.complete(false);
    }
    pending.clear();
    platform.invokeMethod<void>('keepAwake', false);
    super.dispose();
  }
}

class ControlPage extends StatefulWidget {
  const ControlPage({
    super.key,
    required this.device,
    this.connection,
    this.automatic = false,
  });
  final PcDevice device;
  final RemoteConnection? connection;
  final bool automatic;
  @override
  State<ControlPage> createState() => _ControlPageState();
}

class _ControlPageState extends State<ControlPage> with WidgetsBindingObserver {
  late final RemoteConnection remote;
  late final ClipboardSync clipboardSync;
  bool transferring = false;
  Timer? restoreTimeout;
  final draft = TextEditingController();
  static final textActionStyle = FilledButton.styleFrom(
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    padding: const EdgeInsets.symmetric(horizontal: 8),
    textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
  );
  bool keyboard = false, sending = false;
  String? voiceCaption;
  bool voiceCanceled = false;
  bool voiceFinishing = false;
  bool doubaoEnabled = false;
  final List<({String? text, String? key})> outgoing = [];
  double sensitivity = 1.6;
  double scrollSpeed = defaultScrollSpeed;
  bool scrollSpeedEdited = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    platform.setMethodCallHandler((call) async {
      if (call.method == 'voicePreview' &&
          mounted &&
          voiceCaption != null &&
          !voiceFinishing &&
          !voiceCanceled) {
        final words = call.arguments as String;
        setState(
          () => voiceCaption = words.isEmpty
              ? (doubaoEnabled ? '豆包正在听…' : '正在听…')
              : words,
        );
      }
    });
    remote = (widget.connection ?? RemoteConnection(widget.device))
      ..onError = showError;
    clipboardSync = ClipboardSync(widget.device.ip, signalTransfer);
    if (widget.automatic) {
      remote.expectedName = widget.device.name;
      restoreTimeout = Timer(const Duration(seconds: 5), () {
        if (mounted &&
            !remote.connected &&
            ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(context);
        }
      });
    }
    remote.addListener(update);
    remote.connect();
    loadScrollSpeed();
    loadVoiceMode();
  }

  Future<void> loadVoiceMode() async {
    try {
      final enabled = await platform.invokeMethod<bool>('hasDoubaoKey');
      if (mounted) setState(() => doubaoEnabled = enabled == true);
    } on PlatformException {
      // The native engine rechecks the key before recording.
    } on MissingPluginException {
      // There is no Android voice engine on other platforms.
    }
  }

  Future<void> voiceSettings() async {
    if (voiceCaption != null) return;
    hideKeyboard();
    final enabled = await configureDoubao(context);
    if (enabled == null || !mounted) return;
    setState(() => doubaoEnabled = enabled);
  }

  Future<void> loadScrollSpeed() async {
    try {
      final saved = await platform.invokeMethod<num>('getScrollSpeed');
      if (mounted &&
          !scrollSpeedEdited &&
          saved != null &&
          saved.isFinite &&
          saved >= .5 &&
          saved <= 5) {
        setState(() => scrollSpeed = saved.toDouble());
      }
    } on PlatformException {
      // Keep the default if local preferences cannot be read.
    } on MissingPluginException {
      // Other platforms can use the default without Android preferences.
    }
  }

  Future<void> saveScrollSpeed(double value) async {
    try {
      await platform.invokeMethod<void>('setScrollSpeed', value);
    } on PlatformException {
      showError('滚轮速度保存失败，请重试');
    } on MissingPluginException {
      showError('当前平台不支持保存滚轮速度');
    }
  }

  void signalTransfer(bool active) {
    if (remote.connected && remote.supportsTransferSignal) {
      remote.send({'type': 'transfer', 'active': active});
    }
  }

  String get pcName => remote.expectedName ?? widget.device.name;

  Future<void> transfers() async {
    clipboardSync.stop();
    transferring = true;
    signalTransfer(true);
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => TransferPage(pc: pcName, host: widget.device.ip),
      ),
    );
    if (!mounted) return;
    transferring = false;
    signalTransfer(false);
    if (remote.connected) unawaited(clipboardSync.start(pcName));
  }

  void update() {
    if (!remote.connected) {
      clipboardSync.stop();
    } else if (transferring) {
      signalTransfer(true);
    } else {
      unawaited(clipboardSync.start(pcName));
    }
    if (remote.connected) restoreTimeout?.cancel();
    if (!remote.connected) endVoice(true);
    if (mounted) setState(() {});
  }

  void showError(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) endVoice(true);
    if (state == AppLifecycleState.paused) {
      remote.suspended = true;
      remote.send({'type': 'release'});
      remote.lost(remote.generation);
    } else if (state == AppLifecycleState.resumed && remote.suspended) {
      remote.suspended = false;
      remote.connect();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    endVoice(true);
    platform.setMethodCallHandler(null);
    restoreTimeout?.cancel();
    remote.removeListener(update);
    clipboardSync.stop();
    remote.dispose();
    draft.dispose();
    super.dispose();
  }

  Future<void> sendText({bool submit = false}) async {
    if (!remote.connected || (draft.text.isEmpty && !submit)) return;
    if (draft.text.isNotEmpty) {
      // The PC accepts 4,000 UTF-16 units per message. Keep long dictations
      // intact in the editor and only split them when the user sends them.
      final text = draft.text;
      for (int start = 0; start < text.length;) {
        var end = math.min(start + 4000, text.length);
        if (end < text.length) {
          final last = text.codeUnitAt(end - 1);
          if ((last >= 0xd800 && last <= 0xdbff) ||
              (last == 13 && text.codeUnitAt(end) == 10)) {
            end--;
          }
        }
        outgoing.add((text: text.substring(start, end), key: null));
        start = end;
      }
      draft.clear();
    }
    if (submit) outgoing.add((text: null, key: 'enter'));
    if (sending) return;
    setState(() => sending = true);
    while (outgoing.isNotEmpty) {
      final command = outgoing.first;
      final success = command.key == null
          ? await remote.sendText(command.text!)
          : remote.send({'type': 'key', 'key': command.key});
      if (!mounted) return;
      if (!success) {
        draft.text =
            outgoing.map((command) => command.text ?? '').join() + draft.text;
        outgoing.clear();
        setState(() => sending = false);
        showError(
          command.key == null
              ? '未收到输入确认，草稿已保留；请检查电脑内容后再发送'
              : '按键发送失败，请检查电脑上的输入内容',
        );
        return;
      }
      outgoing.removeAt(0);
    }
    setState(() => sending = false);
    // The user may already be writing another message while waiting for the PC.
    if (draft.text.isEmpty) hideKeyboard();
  }

  Future<void> settings() async {
    hideKeyboard();
    final openVoice = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, updateSheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.graphic_eq),
                  title: const Text('豆包语音'),
                  subtitle: Text(
                    doubaoEnabled ? '已启用 · 流式识别 2.0' : '当前为离线识别 · 点此配置',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(context, true),
                ),
                const Divider(height: 28),
                const Text(
                  '指针速度',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                Slider(
                  value: sensitivity,
                  min: .5,
                  max: 3.5,
                  divisions: 12,
                  label: sensitivity.toStringAsFixed(1),
                  onChanged: (value) {
                    setState(() => sensitivity = value);
                    updateSheet(() {});
                  },
                ),
                Text(
                  '${sensitivity.toStringAsFixed(1)}×',
                  style: const TextStyle(color: Color(0xff71848a)),
                ),
                const SizedBox(height: 24),
                const Text(
                  '滚轮速度',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                Slider(
                  key: const ValueKey('scroll-speed'),
                  value: scrollSpeed,
                  min: .5,
                  max: 5,
                  divisions: 18,
                  label: '${scrollSpeed.toStringAsFixed(2)}×',
                  semanticFormatterCallback: (value) => '滚轮速度 $value 倍',
                  onChanged: (value) {
                    setState(() {
                      scrollSpeedEdited = true;
                      scrollSpeed = value;
                    });
                    updateSheet(() {});
                  },
                  onChangeEnd: saveScrollSpeed,
                ),
                Text(
                  '${scrollSpeed.toStringAsFixed(2)}×',
                  style: const TextStyle(color: Color(0xff71848a)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (openVoice == true && mounted) await voiceSettings();
  }

  void key(String name) {
    if (sending) {
      outgoing.add((text: null, key: name));
    } else {
      remote.send({'type': 'key', 'key': name});
    }
  }

  void hideKeyboard() {
    if (!keyboard) return;
    FocusScope.of(context).unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    setState(() => keyboard = false);
  }

  Future<void> openVoiceSettings() async {
    try {
      await platform.invokeMethod<void>('openVoiceSettings');
    } on PlatformException {
      showError('请在手机设置中为 LanTouchPad 开启麦克风权限');
    }
  }

  Future<void> endVoice(bool cancel) async {
    if (voiceCaption == null || voiceCanceled) return;
    if (voiceFinishing && !cancel) return;
    voiceCanceled = cancel;
    if (!cancel && mounted) setState(() => voiceFinishing = true);
    try {
      await platform.invokeMethod<void>('stopVoiceInput', cancel);
    } on PlatformException {
      showError('结束听写失败，请重试');
    } on MissingPluginException {
      // No native recognizer on this platform.
    }
  }

  Future<void> voiceInput() async {
    if (voiceCaption != null || !remote.connected) return;
    voiceCanceled = false;
    voiceFinishing = false;
    setState(() => voiceCaption = '正在准备语音输入…');
    String? text;
    try {
      text = await platform.invokeMethod<String>('voiceInput');
    } on PlatformException catch (error) {
      if (!mounted || voiceCanceled) return;
      if (error.code == 'permission_requested') {
        showError('允许麦克风权限后，请再次按住键盘键说话');
        return;
      } else if (error.code == 'voice_microphone_denied') {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('请为 LanTouchPad 开启麦克风权限，或使用键盘语音输入'),
            action: SnackBarAction(label: '去设置', onPressed: openVoiceSettings),
          ),
        );
      } else if (error.code.startsWith('doubao_')) {
        final message = switch (error.code) {
          'doubao_auth' => '豆包鉴权失败，请检查 API Key 和小时版开通状态',
          'doubao_key' => '无法读取豆包密钥，请重新填写',
          'doubao_quota' => '请检查豆包语音剩余额度或稍后重试',
          'doubao_timeout' => '等待豆包识别超时，请检查网络后重试',
          'doubao_empty' => '没有听清，请再次按住说话',
          'doubao_network' || 'doubao_interrupted' => '豆包连接中断，请检查网络后重试',
          _ => '豆包识别失败，请稍后重试',
        };
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            behavior: SnackBarBehavior.floating,
            margin: EdgeInsets.fromLTRB(12, 8, 12, keyboard ? 8 : 116),
            action: SnackBarAction(label: '语音设置', onPressed: voiceSettings),
          ),
        );
        return;
      } else {
        showError('听写不可用，请点键盘上的麦克风');
      }
    } on MissingPluginException {
      showError('请点键盘上的麦克风进行语音输入');
    } finally {
      if (mounted) setState(() => voiceCaption = null);
    }
    if (!mounted || voiceCanceled) return;
    if (text != null && text.trim().isNotEmpty) {
      final combined = draft.text + text;
      draft.value = TextEditingValue(
        text: combined,
        selection: TextSelection.collapsed(offset: combined.length),
      );
    } else if (text != null) {
      showError('没有听清，请再次按住说话');
    }
    setState(() => keyboard = true);
  }

  void closeEditor() {
    if (voiceCaption != null) endVoice(true);
    hideKeyboard();
  }

  Widget voiceButton({required bool editing}) {
    final listening = voiceCaption != null;
    final label = listening
        ? (voiceFinishing ? '正在整理文字…' : '松手结束')
        : editing
        ? '收起 · 按住说话'
        : doubaoEnabled
        ? '键盘 · 按住说话（豆包）'
        : '键盘 · 按住说话';
    return Tooltip(
      message: '文字输入',
      triggerMode: TooltipTriggerMode.manual,
      child: GestureDetector(
        onLongPressStart: (_) {
          HapticFeedback.selectionClick();
          voiceInput();
        },
        onLongPressEnd: (_) => endVoice(false),
        onLongPressCancel: () {
          if (!voiceFinishing) endVoice(true);
        },
        child: FilledButton.tonal(
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(editing ? 16 : 24),
            ),
            padding: EdgeInsets.symmetric(horizontal: editing ? 10 : 16),
            backgroundColor: listening
                ? const Color(0xff087f6c)
                : const Color(0xffd8eee8),
            foregroundColor: listening ? Colors.white : const Color(0xff075f50),
          ),
          onPressed: () {
            if (listening) return;
            if (editing) {
              hideKeyboard();
            } else {
              setState(() => keyboard = true);
            }
          },
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  listening
                      ? Icons.mic
                      : editing
                      ? Icons.keyboard_hide
                      : Icons.keyboard,
                  size: editing ? 22 : 32,
                ),
                SizedBox(width: editing ? 6 : 12),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: editing ? 15 : 19,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget withVoicePreview(Widget child) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      if (voiceCaption != null)
        AbsorbPointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: const Color(0xff27464c),
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  voiceCaption!,
                  textAlign: TextAlign.center,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );

  Widget touchpad() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
    child: LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          Expanded(
            child: withVoicePreview(
              TouchSurface(
                remote: remote,
                sensitivity: sensitivity,
                scrollSpeed: scrollSpeed,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: math.min(96.0, constraints.maxHeight * .4),
            child: voiceButton(editing: false),
          ),
        ],
      ),
    ),
  );

  Widget shortcutBar() {
    const shortcuts = [
      ('backspace', '退格', Icons.backspace_outlined),
      ('enter', '回车', Icons.keyboard_return),
      ('tab', 'Tab', Icons.keyboard_tab),
      ('left', '左', Icons.arrow_back),
      ('right', '右', Icons.arrow_forward),
      ('up', '上', Icons.arrow_upward),
      ('down', '下', Icons.arrow_downward),
    ];
    final enabled = remote.connected && voiceCaption == null;
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final (name, label, icon) in shortcuts)
            IconButton(
              tooltip: label,
              onPressed: enabled ? () => key(name) : null,
              icon: Icon(icon, size: 21),
            ),
          TextButton(
            onPressed: enabled ? () => key('escape') : null,
            child: const Text('Esc'),
          ),
        ],
      ),
    );
  }

  Widget editor() => LayoutBuilder(
    builder: (context, constraints) {
      // Scaffold already subtracts the IME. Only the draft scrolls, so both
      // actions remain reachable while composing long messages.
      final compact = constraints.maxHeight < 240;
      final enabled = remote.connected && !sending && voiceCaption == null;
      return Padding(
        padding: EdgeInsets.fromLTRB(16, compact ? 4 : 0, 16, compact ? 4 : 8),
        child: Column(
          children: [
            if (!compact) shortcutBar(),
            Expanded(
              child: withVoicePreview(
                KeyboardInput(
                  controller: draft,
                  canSend: remote.connected && voiceCaption == null,
                  onSend: () => sendText(submit: true),
                  onKey: key,
                ),
              ),
            ),
            SizedBox(height: compact ? 6 : 10),
            SizedBox(
              height: compact ? 48 : 64,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: draft,
                      builder: (context, value, _) => FilledButton.tonalIcon(
                        style: textActionStyle,
                        onPressed: enabled && value.text.isNotEmpty
                            ? sendText
                            : null,
                        icon: const Icon(Icons.input_rounded),
                        label: const Text('填入'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      style: textActionStyle,
                      onPressed: enabled ? () => sendText(submit: true) : null,
                      icon: const Icon(Icons.send_rounded),
                      label: const Text('发送'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !keyboard,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && keyboard) closeEditor();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: keyboard
            ? IconButton(
                tooltip: '返回触控板',
                onPressed: closeEditor,
                icon: const Icon(Icons.arrow_back),
              )
            : null,
        titleSpacing: keyboard ? 0 : null,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              keyboard ? '文字输入' : widget.device.name,
              style: const TextStyle(fontSize: 17),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              keyboard && remote.connected ? widget.device.name : remote.status,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: remote.connected
                    ? const Color(0xff087f6c)
                    : Colors.deepOrange,
              ),
            ),
          ],
        ),
        actions: [
          if (!keyboard)
            IconButton(
              tooltip: '文件与剪贴板',
              icon: const Icon(Icons.folder_open_rounded),
              onPressed: remote.connected && voiceCaption == null
                  ? transfers
                  : null,
            ),
          if (keyboard)
            SizedBox(
              width: math.min(164.0, MediaQuery.sizeOf(context).width * .43),
              height: 48,
              child: voiceButton(editing: true),
            ),
          IconButton(
            tooltip: '设置',
            onPressed: voiceCaption == null ? settings : null,
            icon: const Icon(Icons.tune),
          ),
        ],
      ),
      body: SafeArea(child: keyboard ? editor() : touchpad()),
    ),
  );
}

class MouseButton extends StatefulWidget {
  const MouseButton({
    super.key,
    required this.remote,
    required this.button,
    required this.icon,
    required this.label,
    this.onHold,
    this.beforeRelease,
    this.onMove,
  });
  final RemoteConnection remote;
  final String button, label;
  final IconData icon;
  final ValueChanged<bool>? onHold;
  final VoidCallback? beforeRelease;
  final ValueChanged<Offset>? onMove;
  @override
  State<MouseButton> createState() => _MouseButtonState();
}

class _MouseButtonState extends State<MouseButton> {
  final pointers = <int>{};
  void finish(PointerEvent event, bool canceled) {
    if (!pointers.remove(event.pointer) || pointers.isNotEmpty) return;
    widget.beforeRelease?.call();
    widget.remote.send({
      'type': 'button',
      'button': widget.button,
      'down': false,
      'copy': !canceled,
    });
    widget.onHold?.call(false);
    setState(() {});
  }

  @override
  void didUpdateWidget(MouseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.remote.connected) pointers.clear();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      if (!widget.remote.connected) return;
      pointers.add(event.pointer);
      if (pointers.length == 1) {
        widget.remote.send({
          'type': 'button',
          'button': widget.button,
          'down': true,
        });
        widget.onHold?.call(true);
      }
      setState(() {});
    },
    onPointerMove: (event) {
      if (pointers.contains(event.pointer)) widget.onMove?.call(event.delta);
    },
    onPointerUp: (event) => finish(event, false),
    onPointerCancel: (event) => finish(event, true),
    child: Semantics(
      button: true,
      label: widget.label,
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          color: pointers.isEmpty
              ? const Color(0xffe2e9ec)
              : const Color(0xffe5c388),
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Icon(
          widget.icon,
          color: widget.remote.connected
              ? const Color(0xff29464c)
              : Colors.grey,
        ),
      ),
    ),
  );
}

class TouchSurface extends StatefulWidget {
  const TouchSurface({
    super.key,
    required this.remote,
    required this.sensitivity,
    this.scrollSpeed = defaultScrollSpeed,
    this.leftHeld = false,
    this.onTouch,
  });
  final RemoteConnection remote;
  final double sensitivity;
  final double scrollSpeed;
  final bool leftHeld;
  final VoidCallback? onTouch;
  @override
  State<TouchSurface> createState() => _TouchSurfaceState();
}

enum _HoldPhase { none, waiting, ready, rightClicked }

class _TouchSurfaceState extends State<TouchSurface> {
  static const holdDelay = Duration(milliseconds: 450);
  static const dragWindow = Duration(milliseconds: 550);
  static const holdSlop = 8.0;
  final Map<int, Offset> points = {};
  Timer? hold, flush;
  _HoldPhase holdPhase = _HoldPhase.none;
  Offset holdOrigin = Offset.zero;
  Offset movement = Offset.zero;
  double scroll = 0, distance = 0;
  bool dragging = false;
  bool externalDrag = false;
  bool edgeScrolling = false;
  int maxFingers = 0;
  Duration started = Duration.zero;
  Duration? lastTapUp;
  Offset? lastTapPosition;
  @override
  void initState() {
    super.initState();
    flush = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => flushInput(),
    );
  }

  @override
  void didUpdateWidget(TouchSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.remote.connected) reset();
    if (widget.leftHeld && points.isNotEmpty) {
      externalDrag = true;
      edgeScrolling = false;
      cancelHold();
    }
  }

  void flushInput() {
    if (movement != Offset.zero) {
      widget.remote.send({
        'type': 'move',
        'dx': movement.dx,
        'dy': movement.dy,
      });
    }
    if (scroll != 0) widget.remote.send({'type': 'scroll', 'dy': scroll});
    movement = Offset.zero;
    scroll = 0;
  }

  void moveBy(Offset delta) {
    movement += delta;
  }

  void reset() {
    cancelHold();
    points.clear();
    movement = Offset.zero;
    scroll = 0;
    dragging = false;
    externalDrag = false;
    edgeScrolling = false;
    maxFingers = 0;
    lastTapUp = null;
    lastTapPosition = null;
  }

  void cancelHold() {
    hold?.cancel();
    hold = null;
    holdPhase = _HoldPhase.none;
  }

  void beginHold(Offset origin) {
    holdOrigin = origin;
    holdPhase = _HoldPhase.waiting;
    hold = Timer(holdDelay, () {
      if (!mounted || !widget.remote.connected) return;
      // No mouse button goes down until the first deliberate drag movement.
      setState(() => holdPhase = _HoldPhase.ready);
      HapticFeedback.selectionClick();
      hold = Timer(dragWindow, () {
        if (!mounted || !widget.remote.connected) return;
        rightClick();
        setState(() {});
      });
    });
  }

  void rightClick() {
    holdPhase = _HoldPhase.rightClicked;
    widget.remote.send({'type': 'click', 'button': 'right'});
    HapticFeedback.mediumImpact();
  }

  void startDrag() {
    final alreadyVibrated = holdPhase == _HoldPhase.ready;
    cancelHold();
    flushInput();
    dragging = true;
    widget.remote.send({'type': 'button', 'button': 'left', 'down': true});
    if (!alreadyVibrated) HapticFeedback.selectionClick();
  }

  @override
  void dispose() {
    hold?.cancel();
    flush?.cancel();
    // Another finger can open the editor before the drag finger lifts.
    if (dragging && widget.remote.connected) {
      widget.remote.send({
        'type': 'button',
        'button': 'left',
        'down': false,
        'copy': false,
      });
    }
    super.dispose();
  }

  double edgeWidth(double width) => math.min(36, width * .1);

  void down(PointerDownEvent event, double width) {
    widget.onTouch?.call();
    if (!widget.remote.connected) return;
    if (points.isEmpty) {
      started = event.timeStamp;
      distance = 0;
      maxFingers = 0;
      externalDrag = widget.leftHeld;
      // Lock the gesture to its starting region until all fingers lift.
      edgeScrolling =
          !externalDrag &&
          (event.localPosition.dx < edgeWidth(width) ||
              event.localPosition.dx >= width - edgeWidth(width));
      final gap = lastTapUp == null ? null : started - lastTapUp!;
      final doubleTap =
          !externalDrag &&
          !edgeScrolling &&
          gap != null &&
          gap >= Duration.zero &&
          gap <= kDoubleTapTimeout &&
          lastTapPosition != null &&
          (event.localPosition - lastTapPosition!).distance <= kDoubleTapSlop;
      lastTapUp = null;
      lastTapPosition = null;
      if (doubleTap) {
        startDrag();
      } else if (!edgeScrolling && !externalDrag) {
        beginHold(event.localPosition);
      }
    }
    points[event.pointer] = event.localPosition;
    if (points.length > maxFingers) maxFingers = points.length;
    if (points.length > 1) {
      if (holdPhase == _HoldPhase.rightClicked) return;
      cancelHold();
      if (dragging) {
        widget.remote.send({
          'type': 'button',
          'button': 'left',
          'down': false,
          'copy': false,
        });
        dragging = false;
      }
    }
    setState(() {});
  }

  void move(PointerMoveEvent event) {
    final previous = points[event.pointer];
    if (!mounted || previous == null || holdPhase == _HoldPhase.rightClicked) {
      return;
    }
    var delta = event.localPosition - previous;
    points[event.pointer] = event.localPosition;
    if (holdPhase == _HoldPhase.waiting || holdPhase == _HoldPhase.ready) {
      // Measure displacement from touch-down, not cumulative finger jitter.
      // Replay the full first delta after left-down so selection starts at the cursor.
      delta = event.localPosition - holdOrigin;
      if (delta.distance < holdSlop) return;
      if (holdPhase == _HoldPhase.ready) {
        startDrag();
      } else {
        cancelHold();
      }
    }
    distance += delta.distance;
    if (edgeScrolling) {
      scroll += delta.dy * 1.2 * widget.scrollSpeed;
    } else if (points.length == 1 && maxFingers == 1) {
      movement += delta * widget.sensitivity;
    } else if (points.length == 2) {
      scroll += delta.dy * 1.2 * widget.scrollSpeed;
    }
    setState(() {});
  }

  void up(PointerEvent event, {bool cancel = false}) {
    if (!mounted || !points.containsKey(event.pointer)) return;
    points.remove(event.pointer);
    if (points.isEmpty) {
      flushInput();
      if (holdPhase == _HoldPhase.ready ||
          holdPhase == _HoldPhase.rightClicked) {
        // Releasing during the decision window also counts as a stationary hold.
        if (holdPhase == _HoldPhase.ready &&
            !cancel &&
            widget.remote.connected) {
          rightClick();
        }
      } else if (dragging) {
        widget.remote.send({
          'type': 'button',
          'button': 'left',
          'down': false,
          'copy': !cancel,
        });
      } else if (!externalDrag &&
          !edgeScrolling &&
          !cancel &&
          maxFingers <= 2 &&
          distance < (maxFingers == 1 ? holdSlop : 10) &&
          event.timeStamp - started < const Duration(milliseconds: 400)) {
        widget.remote.send({
          'type': 'click',
          'button': maxFingers == 2 ? 'right' : 'left',
        });
        if (maxFingers == 1) {
          lastTapUp = event.timeStamp;
          lastTapPosition = event.localPosition;
        }
      }
      cancelHold();
      dragging = false;
      externalDrag = false;
      edgeScrolling = false;
      maxFingers = 0;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) => down(event, constraints.maxWidth),
      onPointerMove: move,
      onPointerUp: up,
      onPointerCancel: (event) => up(event, cancel: true),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ColoredBox(
          color: const Color(0xffe8eff1),
          child: Stack(
            fit: StackFit.expand,
            children: [
              for (final right in [false, true])
                Positioned(
                  left: right ? null : 0,
                  right: right ? 0 : null,
                  top: 0,
                  bottom: 0,
                  width: edgeWidth(constraints.maxWidth),
                  child: const ColoredBox(
                    color: Color(0xffd8e5e8),
                    child: Center(
                      child: Icon(
                        Icons.swap_vert,
                        color: Color(0xff71848a),
                        size: 22,
                      ),
                    ),
                  ),
                ),
              CustomPaint(
                painter: SurfacePainter(
                  points.values.toList(),
                  dragging || widget.leftHeld,
                ),
              ),
              if (holdPhase == _HoldPhase.ready ||
                  holdPhase == _HoldPhase.rightClicked)
                Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xff27464c),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Text(
                        holdPhase == _HoldPhase.ready ? '移动拖选 · 不动右键' : '已点击右键',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              if (!widget.remote.connected)
                const Center(
                  child: Icon(
                    Icons.wifi_off,
                    color: Color(0xff71848a),
                    size: 40,
                  ),
                ),
              Positioned(
                left: edgeWidth(constraints.maxWidth) + 12,
                bottom: 16,
                child: Icon(
                  dragging ? Icons.pan_tool_alt : Icons.touch_app_outlined,
                  color: const Color(0xff71848a),
                  size: 24,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class SurfacePainter extends CustomPainter {
  SurfacePainter(this.points, this.dragging);
  final List<Offset> points;
  final bool dragging;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xffc4d4d9);
    for (double x = 20; x < size.width; x += 24) {
      for (double y = 20; y < size.height; y += 24) {
        canvas.drawCircle(Offset(x, y), 1, paint);
      }
    }
    paint.color = (dragging ? const Color(0xffd89136) : const Color(0xff087f6c))
        .withValues(alpha: .25);
    for (final point in points) {
      canvas.drawCircle(point, 25, paint);
    }
  }

  @override
  bool shouldRepaint(SurfacePainter oldDelegate) => true;
}
