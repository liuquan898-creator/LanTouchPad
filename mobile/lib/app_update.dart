import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const sideBySideApplicationId = 'online.yuxiboy.lantouchpad.next';

class AppRelease {
  const AppRelease(this.versionName, this.versionCode, this.sha256);

  final String versionName;
  final int versionCode;
  final String sha256;

  bool matches(AppRelease? other) =>
      other?.versionName == versionName &&
      other?.versionCode == versionCode &&
      other?.sha256 == sha256;

  static AppRelease? readCatalog(Object? data) {
    if (data is Map<String, dynamic> &&
        data['schemaVersion'] == 1 &&
        data['applicationId'] == sideBySideApplicationId &&
        data['releaseAvailable'] == false) {
      if (data.containsKey('versionName') ||
          data.containsKey('versionCode') ||
          data.containsKey('sha256')) {
        throw const FormatException('Conflicting release catalog');
      }
      return null;
    }
    return fromJson(data);
  }

  static AppRelease fromJson(Object? data) {
    if (data is! Map<String, dynamic> ||
        data['schemaVersion'] != 1 ||
        data['applicationId'] != sideBySideApplicationId) {
      throw const FormatException('Invalid release manifest');
    }
    final name = data['versionName'];
    final code = data['versionCode'];
    final digest = data['sha256'];
    if (name is! String ||
        !RegExp(r'^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$').hasMatch(name) ||
        code is! int ||
        code < 1 ||
        code > 2100000000 ||
        digest is! String ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(digest)) {
      throw const FormatException('Invalid release fields');
    }
    return AppRelease(name, code, digest.toLowerCase());
  }
}

class AndroidAppUpdate {
  const AndroidAppUpdate();

  static const _channel = MethodChannel('online.yuxiboy.lantouchpad/update');
  static final _manifest = Uri.https(
    'yuxiboy.online',
    '/lantouchpad/update-next.json',
  );

  Future<AppRelease?> check() async {
    final installed = await _channel.invokeMethod<int>('versionCode');
    if (installed == null) throw StateError('Version unavailable');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      return await (() async {
        final request = await client.getUrl(_manifest);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          throw const HttpException('Update catalog unavailable');
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 8192) {
            throw const FormatException('Update catalog too large');
          }
          bytes.addAll(chunk);
        }
        final release = AppRelease.readCatalog(jsonDecode(utf8.decode(bytes)));
        return release != null && release.versionCode > installed
            ? release
            : null;
      })().timeout(const Duration(seconds: 12));
    } finally {
      client.close(force: true);
    }
  }

  Future<void> download(AppRelease release) =>
      _channel.invokeMethod<void>('download', {
        'versionName': release.versionName,
        'versionCode': release.versionCode,
        'sha256': release.sha256,
      });

  Future<bool> install() async =>
      await _channel.invokeMethod<bool>('install') ?? false;
}

class AppUpdatePanel extends StatefulWidget {
  const AppUpdatePanel({super.key, this.service = const AndroidAppUpdate()});

  final AndroidAppUpdate service;

  @override
  State<AppUpdatePanel> createState() => _AppUpdatePanelState();
}

class _AppUpdatePanelState extends State<AppUpdatePanel> {
  AppRelease? _release;
  bool _busy = false;
  bool _downloaded = false;
  bool _dismissed = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _check(automatic: true);
  }

  Future<void> _check({bool automatic = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final release = await widget.service.check();
      if (!mounted) return;
      setState(() {
        if (release?.matches(_release) != true) {
          _downloaded = false;
        }
        _release = release;
        _dismissed = false;
        if (!automatic && release == null) _message = '已是最新版本';
      });
    } catch (_) {
      if (mounted && !automatic) {
        setState(() => _message = '暂时无法检查更新，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download() async {
    final release = _release;
    if (_busy || release == null) return;
    setState(() {
      _busy = true;
      _message = '正在下载并校验更新…';
    });
    try {
      await widget.service.download(release);
      if (mounted) {
        setState(() {
          _downloaded = true;
          _message = '下载完成，请确认安装';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _message = '下载或校验失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install() async {
    final preparedRelease = _release;
    if (_busy || !_downloaded || preparedRelease == null) return;
    setState(() => _busy = true);
    try {
      final AppRelease? current;
      try {
        current = await widget.service.check();
      } catch (_) {
        if (mounted) {
          setState(() => _message = '暂时无法确认更新，请联网后重试');
        }
        return;
      }
      if (!mounted) return;
      if (!preparedRelease.matches(current)) {
        setState(() {
          _release = current;
          _downloaded = false;
          _message = '原更新已不可用';
        });
        return;
      }
      final opened = await widget.service.install();
      if (mounted) {
        setState(() {
          _message = opened ? '请在 Android 安装界面确认' : '开启允许安装应用后，返回这里再次点安装';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _downloaded = false;
          _message = '无法启动安装，请重新下载';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = _dismissed ? null : _release;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (release != null)
            Card(
              child: ListTile(
                title: Text('发现新版本 ${release.versionName}'),
                subtitle: _message == null ? null : Text(_message!),
                trailing: FilledButton(
                  onPressed: _busy
                      ? null
                      : (_downloaded ? _install : _download),
                  child: Text(_downloaded ? '安装' : '下载'),
                ),
              ),
            ),
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (release == null && _message != null) Text(_message!),
              TextButton(
                onPressed: _busy ? null : _check,
                child: const Text('检查更新'),
              ),
              if (release != null)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _dismissed = true;
                          _message = null;
                        }),
                  child: const Text('稍后'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
