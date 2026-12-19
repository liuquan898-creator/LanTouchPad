import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Only the configured flag is read back from Android.
class DoubaoSettings extends StatefulWidget {
  const DoubaoSettings({super.key, required this.device});
  final MethodChannel device;

  @override
  State<DoubaoSettings> createState() => _DoubaoSettingsState();
}

class _DoubaoSettingsState extends State<DoubaoSettings> {
  final input = TextEditingController();
  bool? configured;
  bool saving = false;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final saved = await widget.device.invokeMethod<bool>('hasDoubaoKey');
      if (mounted) setState(() => configured = saved ?? false);
    } on PlatformException {
      if (mounted) setState(() => error = '读取语音设置失败，请重新打开设置');
    } on MissingPluginException {
      if (mounted) setState(() => error = '当前设备不支持豆包语音');
    }
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> openConsole() async {
    try {
      await widget.device.invokeMethod<void>('openDoubaoConsole');
    } on PlatformException {
      if (mounted) setState(() => error = '请在浏览器打开火山引擎的豆包语音控制台');
    }
  }

  Future<void> update({bool remove = false}) async {
    if (saving || configured == null) return;
    final key = input.text.trim();
    if (remove) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('切回离线识别？'),
          content: const Text('将移除本机保存的 API Key。下次使用豆包时需要重新填写。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('移除'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    } else if (key.isEmpty ||
        key.length > 1024 ||
        key.codeUnits.any((c) => c < 33 || c > 126)) {
      setState(() => error = '请只粘贴 API Key，不包含空格或说明文字');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.device.invokeMethod<void>(
        'setDoubaoKey',
        remove ? null : key,
      );
      if (!mounted) return;
      input.clear();
      setState(() => saving = false);
      Navigator.pop(context, !remove);
    } on PlatformException {
      if (mounted) {
        setState(() {
          saving = false;
          error = '无法保存语音设置，请稍后重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = configured == true;
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('豆包语音')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.graphic_eq,
                      color: colors.onPrimaryContainer,
                      size: 32,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      configured == null
                          ? '语音输入'
                          : enabled
                          ? '正在使用豆包语音'
                          : '当前使用离线识别',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text('长按键盘键说话，松手后校正文字并放入草稿。确认后再点填入或发送。'),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Text(
                '豆包流式语音识别 2.0',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              const Text('请在火山引擎开通小时版或领取试用，再复制豆包语音新版控制台的 API Key。'),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: saving ? null : openConsole,
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('打开豆包语音控制台'),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: input,
                enabled: configured != null && !saving,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                keyboardType: TextInputType.visiblePassword,
                decoration: InputDecoration(
                  labelText: enabled ? '更换 API Key' : 'API Key',
                  hintText: enabled ? '已加密保存，粘贴新密钥可更换' : '粘贴豆包语音 API Key',
                  prefixIcon: const Icon(Icons.key),
                  border: const OutlineInputBorder(),
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error!, style: TextStyle(color: colors.error)),
                ),
              const SizedBox(height: 14),
              Text(
                '密钥在本机加密保存。使用豆包时，按住期间的语音会上传至火山引擎，可能按音频时长计费。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: saving || configured == null ? null : () => update(),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: Text(
                  saving
                      ? '正在保存…'
                      : enabled
                      ? '更新密钥'
                      : '保存并启用豆包',
                ),
              ),
              if (enabled)
                TextButton(
                  onPressed: saving ? null : () => update(remove: true),
                  child: const Text('移除密钥，切回离线识别'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
