import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const transferChannel = MethodChannel('online.yuxiboy.lantouchpad/transfer');

Future<Map<String, dynamic>?> _request(
  String action,
  Map<String, dynamic> args,
) async {
  final result = await transferChannel.invokeMethod<String>(action, args);
  return result == null ? null : jsonDecode(result) as Map<String, dynamic>;
}

Future<void> _cancel() async {
  try {
    await transferChannel.invokeMethod<void>('cancel');
  } on MissingPluginException {
    // Not available outside Android.
  }
}

/// Sync only while the touchpad is visible. A new foreground session starts
/// with the PC's current sequence number without reading its existing text.
class ClipboardSync {
  ClipboardSync(this.host, this.active);
  final String host;
  final ValueChanged<bool> active;
  int _epoch = 0;
  bool _running = false;

  void stop() {
    _epoch++;
    if (_running) {
      _running = false;
      active(false);
      unawaited(_cancel());
    }
  }

  Future<void> start(String pc) async {
    stop();
    final epoch = _epoch;
    try {
      final id = await transferChannel.invokeMethod<String>('syncId', {
        'pc': pc,
      });
      if (id == null || epoch != _epoch) return;
      _running = true;
      active(true);
      int? previous;
      while (epoch == _epoch) {
        final result = await _request('watch', {
          'host': host,
          'id': id,
          'previous': previous,
        });
        if (epoch != _epoch || result == null || result['paired'] == false) {
          break;
        }
        previous = result['sequence'] as int;
        final text = result['text'] as String?;
        if (text != null && text.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: text));
        }
      }
    } on MissingPluginException {
      // The control channel can be used without the transfer helper.
    } on PlatformException {
      // The next foreground connection can restart sync.
    } finally {
      if (epoch == _epoch && _running) {
        _running = false;
        active(false);
      }
    }
  }
}

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1048576).toStringAsFixed(1)} MB';
}

class TransferPage extends StatefulWidget {
  const TransferPage({super.key, required this.pc, required this.host});
  final String pc, host;
  @override
  State<TransferPage> createState() => _TransferPageState();
}

class _TransferPageState extends State<TransferPage> {
  final code = TextEditingController();
  final scroll = ScrollController();
  String? id, busy, notice, folder;
  bool paired = false, sync = false, error = false, more = false;
  List<Map<String, dynamic>> items = [];
  double? progress;
  String detail = '';

  @override
  void initState() {
    super.initState();
    transferChannel.setMethodCallHandler((call) async {
      if (call.method != 'progress' || !mounted || busy == null) return;
      final data = call.arguments as Map;
      final int bytes = data['bytes'], size = data['size'];
      setState(() {
        progress = size > 0 ? (bytes / size).clamp(0.0, 1.0) : null;
        final prefix = data['count'] > 1
            ? "${data['index']} / ${data['count']}   "
            : '';
        detail = prefix + _size(bytes) + (size > 0 ? ' / ${_size(size)}' : '');
      });
    });
    connect();
  }

  @override
  void dispose() {
    transferChannel.setMethodCallHandler(null);
    if (busy != null) unawaited(_cancel());
    code.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> perform(
    String label,
    String action,
    Map<String, dynamic> fields,
    FutureOr<void> Function(Map<String, dynamic>) success,
  ) async {
    if (busy != null) return;
    setState(() {
      notice = null;
      error = false;
      busy = label;
      progress = null;
      detail = '';
    });
    try {
      final result = await _request(action, {
        'host': widget.host,
        'id': id,
        ...fields,
      });
      if (!mounted || result == null) return;
      if (action != 'status' && result['paired'] == false) {
        folder = null;
        paired = false;
        sync = false;
        notice = '授权已失效，请重新配对';
        error = true;
        return;
      }
      await success(result);
    } on PlatformException catch (e) {
      notice = e.message ?? '操作失败，请重试';
      error = true;
    } on MissingPluginException {
      notice = '当前版本不支持文件传输';
      error = true;
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  Future<void> connect() => perform('正在连接电脑…', 'status', {}, (data) async {
    id = data['id'] as String;
    paired = data['paired'] == true;
    sync =
        paired &&
        await transferChannel.invokeMethod<String>('syncId', {
              'pc': widget.pc,
            }) ==
            id;
  });

  void pair() {
    FocusScope.of(context).unfocus();
    perform('正在配对…', 'pair', {'code': code.text}, (data) {
      paired = data['paired'] == true;
      code.clear();
      notice = '配对成功，下次自动连接';
    });
  }

  Future<void> setSync(bool value) async {
    await transferChannel.invokeMethod<void>('setSync', {
      'pc': widget.pc,
      'id': value ? id : null,
    });
    if (mounted) setState(() => sync = value);
  }

  void upload(bool images) {
    perform('正在发送到电脑…', 'put', {'images': images}, (data) {
      final files = data['count'] == 1 ? data['name'] : "${data['count']} 个文件";
      notice = '已发送 $files\n电脑位置  下载 / LanTouchPad';
    });
  }

  void copy() {
    perform('正在读取剪贴板…', 'clipboard', {}, (data) async {
      await Clipboard.setData(ClipboardData(text: data['text'] as String));
      notice = '已复制到手机剪贴板';
    });
  }

  void browse(String path, {bool append = false}) {
    perform(
      '正在读取文件夹…',
      'list',
      {'path': path, 'offset': append ? items.length : 0},
      (data) {
        final entries = (data['items'] as List).cast<Map<String, dynamic>>();
        items = [if (append) ...items, ...entries];
        folder = path;
        more = data['more'] == true;
        if (!append && scroll.hasClients) scroll.jumpTo(0);
      },
    );
  }

  void up() {
    if (busy != null) {
      _cancel();
    } else if (folder == '') {
      setState(() {
        folder = null;
        notice = null;
        items = [];
      });
    } else if (folder != null) {
      final parts = folder!.split('/')..removeLast();
      browse(parts.join('/'));
    } else {
      Navigator.pop(context);
    }
  }

  Future<void> open(Map<String, dynamic> item) async {
    final name = item['name'] as String;
    final path = folder!.isEmpty ? name : '$folder/$name';
    if (item['folder'] == true) {
      browse(path);
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('下载到手机？'),
        content: Text('$name\n${_size(item["size"] as int)}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('下载'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    perform('正在下载…', 'get', {'path': path}, (data) {
      final location = data['downloads'] == true
          ? '\n手机位置  下载 / LanTouchPad'
          : '';
      notice = '已下载 ${data["name"]}$location';
    });
  }

  Widget tile(
    IconData icon,
    String label,
    String hint,
    VoidCallback action,
  ) => Card(
    color: Theme.of(context).colorScheme.surface,
    elevation: 0,
    margin: const EdgeInsets.only(bottom: 10),
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(hint),
      trailing: const Icon(Icons.chevron_right),
      onTap: busy == null ? action : null,
    ),
  );

  Widget home() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      if (paired) ...[
        tile(
          Icons.photo_library_outlined,
          '发图片',
          '从相册选择原图',
          () => upload(true),
        ),
        tile(
          Icons.upload_file_outlined,
          '发文件',
          '可多选，单个文件最大 200 MB',
          () => upload(false),
        ),
        tile(
          Icons.folder_open_rounded,
          '从电脑下载',
          '浏览本地磁盘和常用文件夹',
          () => browse(''),
        ),
        tile(Icons.content_copy_rounded, '复制电脑剪贴板', '将电脑当前的文字复制到手机', copy),
        SwitchListTile.adaptive(
          value: sync,
          onChanged: busy == null ? setSync : null,
          title: const Text('自动同步剪贴板'),
          subtitle: const Text('触控板在前台时，用电脑新复制的文字替换手机剪贴板'),
        ),
        const SizedBox(height: 16),
        const Text(
          '手机和电脑的文件都存入各自的「下载 / LanTouchPad」。',
          textAlign: TextAlign.center,
        ),
      ] else if (id != null) ...[
        const Icon(
          Icons.phonelink_lock_rounded,
          size: 52,
          color: Color(0xff087f6c),
        ),
        const SizedBox(height: 16),
        Text(
          '首次配对',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 20),
        const Text('在 Windows 开始菜单或托盘打开「LanTouchPad 文件传输」。核对电脑标识一致后，点「生成配对码」。'),
        const SizedBox(height: 16),
        Text(
          '电脑标识   ${id!.substring(0, 12)}',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: code,
          keyboardType: TextInputType.number,
          obscureText: true,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          decoration: const InputDecoration(labelText: '6 位配对码'),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (code.text.length == 6) pair();
          },
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: busy == null && code.text.length == 6 ? pair : null,
          child: const Text('配对'),
        ),
      ] else if (busy == null) ...[
        const Text('请在电脑上打开「LanTouchPad 文件传输」，确认电脑未锁屏，且两端连接同一局域网。'),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: connect,
          icon: const Icon(Icons.refresh),
          label: const Text('重新连接'),
        ),
      ],
    ],
  );

  Widget browser() => Column(
    children: [
      ListTile(
        leading: const Icon(Icons.arrow_upward),
        title: Text(
          folder!.isEmpty ? '常用文件夹与磁盘' : folder!,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: busy == null ? up : null,
        trailing: IconButton(
          tooltip: '刷新',
          onPressed: busy == null ? () => browse(folder!) : null,
          icon: const Icon(Icons.refresh),
        ),
      ),
      const Divider(height: 1),
      Expanded(
        child: items.isEmpty
            ? const Center(child: Text('文件夹为空'))
            : ListView.builder(
                controller: scroll,
                itemCount: items.length + (more ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index == items.length) {
                    return TextButton(
                      onPressed: busy == null
                          ? () => browse(folder!, append: true)
                          : null,
                      child: const Text('加载更多'),
                    );
                  }
                  final item = items[index];
                  final directory = item['folder'] == true;
                  return ListTile(
                    leading: Icon(
                      directory
                          ? Icons.folder_rounded
                          : Icons.insert_drive_file_outlined,
                      color: directory
                          ? const Color(0xff087f6c)
                          : Colors.blueGrey,
                    ),
                    title: Text(
                      item['name'] as String,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: directory
                        ? null
                        : Text(_size(item['size'] as int)),
                    trailing: Icon(
                      directory ? Icons.chevron_right : Icons.download_rounded,
                    ),
                    onTap: busy == null ? () => open(item) : null,
                  );
                },
              ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: folder == null && busy == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) up();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: '返回',
            icon: const Icon(Icons.arrow_back),
            onPressed: up,
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                folder == null ? '文件与剪贴板' : '从电脑下载',
                style: const TextStyle(fontSize: 18),
              ),
              Text(
                widget.pc,
                style: TextStyle(fontSize: 13, color: colors.primary),
              ),
            ],
          ),
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (busy != null) ...[
                LinearProgressIndicator(value: progress),
                ListTile(
                  title: Text(busy!),
                  subtitle: detail.isEmpty ? null : Text(detail),
                  trailing: TextButton(
                    onPressed: _cancel,
                    child: const Text('取消'),
                  ),
                ),
              ] else if (notice != null)
                Container(
                  color: error
                      ? colors.errorContainer
                      : colors.primaryContainer,
                  child: ListTile(
                    title: Text(
                      notice!,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      onPressed: () => setState(() => notice = null),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                ),
              Expanded(child: folder == null ? home() : browser()),
            ],
          ),
        ),
      ),
    );
  }
}
