import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lan_touch_pad/app_update.dart';

class FakeUpdate extends AndroidAppUpdate {
  FakeUpdate({AppRelease? release, this.failCheck = false}) : latest = release;

  AppRelease? latest;
  bool failCheck;
  int checks = 0;
  int installs = 0;
  bool permitInstall = false;
  final downloads = <AppRelease>[];
  final downloadResult = Completer<void>();

  @override
  Future<AppRelease?> check() async {
    checks++;
    if (failCheck) throw StateError('offline');
    return latest;
  }

  @override
  Future<void> download(AppRelease release) {
    downloads.add(release);
    return downloadResult.future;
  }

  @override
  Future<bool> install() async {
    installs++;
    return permitInstall;
  }
}

void main() {
  final sha = 'AB' * 32;
  final release = AppRelease('1.0.10', 11, sha.toLowerCase());
  final valid = {
    'schemaVersion': 1,
    'applicationId': sideBySideApplicationId,
    'versionName': '1.0.10',
    'versionCode': 11,
    'sha256': sha,
  };

  test('accepts a versioned SHA-256 manifest without trusting a URL', () {
    final parsed = AppRelease.fromJson({
      ...valid,
      'url': 'https://invalid.example/foreign.apk',
    });
    expect(parsed.versionName, release.versionName);
    expect(parsed.versionCode, release.versionCode);
    expect(parsed.sha256, release.sha256);
  });

  test('rejects invalid schema, paths, version codes and hashes', () {
    for (final overrides in [
      {'schemaVersion': 2},
      {'applicationId': 'online.yuxiboy.lan_touch_pad'},
      {'applicationId': 'online.yuxiboy.lantouchpad.next.preview'},
      {'versionName': '../../other'},
      {'versionName': '1.2.3\n'},
      {'versionCode': '11'},
      {'versionCode': 0},
      {'versionCode': 2100000001},
      {'sha256': 'xx' * 32},
    ]) {
      expect(
        () => AppRelease.fromJson({...valid, ...overrides}),
        throwsFormatException,
      );
    }
  });

  Future<void> mount(WidgetTester tester, FakeUpdate fake) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AppUpdatePanel(service: fake)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('auto-check never downloads or installs without a tap', (
    tester,
  ) async {
    final fake = FakeUpdate(release: release);
    await mount(tester, fake);
    expect(fake.checks, 1);
    expect(fake.downloads, isEmpty);
    expect(fake.installs, 0);
    expect(find.text('发现新版本 1.0.10'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 1.0.10'), findsNothing);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(fake.checks, 2);
    expect(find.text('发现新版本 1.0.10'), findsOneWidget);
  });

  testWidgets('download must finish before Android install can be opened', (
    tester,
  ) async {
    final fake = FakeUpdate(release: release);
    await mount(tester, fake);
    await tester.tap(find.text('下载'));
    await tester.pumpAndSettle();
    expect(fake.downloads, [release]);
    expect(find.text('安装'), findsNothing);
    fake.downloadResult.complete();
    await tester.pumpAndSettle();
    expect(fake.installs, 0);
    await tester.tap(find.text('安装'));
    await tester.pumpAndSettle();
    expect(find.text('开启允许安装应用后，返回这里再次点安装'), findsOneWidget);
    fake.permitInstall = true;
    await tester.tap(find.text('安装'));
    await tester.pumpAndSettle();
    expect(fake.installs, 2);
    expect(find.text('请在 Android 安装界面确认'), findsOneWidget);
  });

  test('withdrawn catalog is distinct from malformed update data', () {
    final withdrawn = <String, dynamic>{
      'schemaVersion': 1,
      'applicationId': sideBySideApplicationId,
      'releaseAvailable': false,
    };
    expect(AppRelease.readCatalog(withdrawn), isNull);
    expect(
      () => AppRelease.readCatalog({...withdrawn, 'versionCode': 12}),
      throwsFormatException,
    );
    expect(
      () => AppRelease.readCatalog({...withdrawn, 'applicationId': 'wrong'}),
      throwsFormatException,
    );
  });

  Future<FakeUpdate> downloaded(WidgetTester tester) async {
    final fake = FakeUpdate(release: release);
    await mount(tester, fake);
    await tester.tap(find.text('下载'));
    fake.downloadResult.complete();
    await tester.pumpAndSettle();
    return fake;
  }

  testWidgets('withdrawal clears a downloaded offer without opening Android', (
    tester,
  ) async {
    final fake = await downloaded(tester);
    fake.latest = null;
    await tester.tap(find.text('安装'));
    await tester.pumpAndSettle();
    expect(fake.installs, 0);
    expect(find.text('安装'), findsNothing);
    expect(find.text('原更新已不可用'), findsOneWidget);
  });

  testWidgets('changed hash after permission settings forces a new download', (
    tester,
  ) async {
    final fake = await downloaded(tester);
    await tester.tap(find.text('安装'));
    await tester.pumpAndSettle();
    expect(fake.installs, 1);
    fake.latest = AppRelease(
      release.versionName,
      release.versionCode,
      'c' * 64,
    );
    await tester.tap(find.text('安装'));
    await tester.pumpAndSettle();
    expect(fake.installs, 1);
    expect(find.text('下载'), findsOneWidget);
  });

  testWidgets('outage defers a downloaded update without losing retry', (
    tester,
  ) async {
    final fake = await downloaded(tester);
    fake.failCheck = true;
    await tester.tap(find.text('安装'));
    await tester.pumpAndSettle();
    expect(fake.installs, 0);
    expect(find.text('暂时无法确认更新，请联网后重试'), findsOneWidget);
    fake.failCheck = false;
    fake.permitInstall = true;
    await tester.tap(find.text('安装'));
    await tester.pumpAndSettle();
    expect(fake.installs, 1);
  });

  testWidgets('silent offline startup, useful error on manual check', (
    tester,
  ) async {
    final fake = FakeUpdate(failCheck: true);
    await mount(tester, fake);
    expect(find.text('暂时无法检查更新，请稍后重试'), findsNothing);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('暂时无法检查更新，请稍后重试'), findsOneWidget);
  });

  testWidgets('failed download leaves install unavailable and offers retry', (
    tester,
  ) async {
    final fake = FakeUpdate(release: release);
    await mount(tester, fake);
    await tester.tap(find.text('下载'));
    await tester.pumpAndSettle();
    fake.downloadResult.completeError(StateError('bad checksum'));
    await tester.pumpAndSettle();
    expect(find.text('下载或校验失败，请重试'), findsOneWidget);
    expect(find.text('安装'), findsNothing);
    expect(find.text('下载'), findsOneWidget);
  });
}
