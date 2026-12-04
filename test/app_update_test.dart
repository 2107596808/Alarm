import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/app_update.dart';
import 'package:study_alarm/main.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/update_dialog.dart';

void main() {
  const bytes = [1, 2, 3, 4];
  final url = Uri.parse('https://updates.example/StudyAlarm.zip');
  final hash = sha256.convert(bytes).toString();
  final windows = InstalledRelease('windows', 'x86_64', '0.1.9+15');
  final android = InstalledRelease('android', 'aarch64', '0.1.11', build: 15);
  Map<String, Object?> artifact(String os, String arch, {int? build}) => {
    'os': os,
    'arch': arch,
    'url': url.toString(),
    'size': bytes.length,
    'sha256': hash,
    'version_code': ?build,
  };
  Map<String, Object?> manifest(String version, List<Object?> artifacts) => {
    'schema_version': 1,
    'app': 'StudyAlarm',
    'channel': 'stable',
    'version': version,
    'notes': '新版',
    'artifacts': artifacts,
  };

  test('Windows 使用 SemVer 并跳过其他架构和构建元数据', () {
    final win = artifact('windows', 'x86_64');
    final arm = artifact('windows', 'aarch64');
    expect(
      AppUpdate.fromManifest(manifest('0.1.10', [arm, win]), windows)?.version,
      '0.1.10',
    );
    expect(
      AppUpdate.fromManifest(manifest('0.1.9+16', [win]), windows),
      isNull,
    );
    expect(AppUpdate.fromManifest(manifest('0.1.10', [arm]), windows), isNull);
    expect(
      AppUpdate.fromManifest(manifest('0.1.9-rc.1', [win]), windows),
      isNull,
    );
  });

  test('Android 优先匹配设备架构并以 version_code 决定更新', () {
    final universal = artifact('android', 'universal', build: 18);
    final exact = artifact('android', 'aarch64', build: 16);
    final old = artifact('android', 'aarch64', build: 15);
    expect(
      AppUpdate.fromManifest(
        manifest('0.1.10', [exact, universal]),
        android,
      )?.build,
      16,
    );
    expect(
      AppUpdate.fromManifest(manifest('0.1.12', [universal]), android)?.build,
      18,
    );
    expect(AppUpdate.fromManifest(manifest('0.1.12', [old]), android), isNull);
  });

  test('Android 可分别匹配 armv7 和 x86_64 分包', () {
    final armv7 = InstalledRelease('android', 'armv7', '0.1.11', build: 15);
    final x86_64 = InstalledRelease('android', 'x86_64', '0.1.11', build: 15);
    final artifacts = [
      artifact('android', 'aarch64', build: 16),
      artifact('android', 'armv7', build: 17),
      artifact('android', 'x86_64', build: 18),
    ];
    expect(
      AppUpdate.fromManifest(manifest('0.1.12', artifacts), armv7)?.build,
      17,
    );
    expect(
      AppUpdate.fromManifest(manifest('0.1.12', artifacts), x86_64)?.build,
      18,
    );
  });

  test('按 fs/get 返回地址获取稳定清单，拒绝同大小损坏包', () async {
    final dir = await Directory.systemTemp.createTemp('alarm-update-test-');
    addTearDown(() => dir.delete(recursive: true));
    final metadataUrl = Uri.parse('https://updates.example/api/fs/get');
    final manifestUrl = Uri.parse(
      'https://updates.example/d/stable.json?sign=test',
    );
    var payload = bytes;
    final requests = <Uri>[];
    final updater = AppUpdater(
      site: metadataUrl,
      client: () => _Client((uri) {
        requests.add(uri);
        if (uri == metadataUrl) {
          return utf8.encode(
            jsonEncode({
              'code': 200,
              'data': {'raw_url': manifestUrl.toString()},
            }),
          );
        }
        if (uri == manifestUrl) {
          return utf8.encode(
            jsonEncode(manifest('0.1.10', [artifact('windows', 'x86_64')])),
          );
        }
        expect(uri, url);
        return payload;
      }),
    );
    final update = (await updater.check(windows))!;
    expect(requests, [metadataUrl, manifestUrl]);
    expect(update.notes, '新版');
    final downloaded = File.fromUri(dir.uri.resolve('update.zip'));
    final progress = <double>[];
    await updater.saveVerified(update, downloaded, progress.add);
    expect(await downloaded.readAsBytes(), bytes);
    expect(progress.last, 1);

    payload = [4, 3, 2, 1];
    await expectLater(
      updater.saveVerified(update, downloaded, (_) {}),
      throwsA(
        isA<UpdateProblem>().having(
          (e) => e.message,
          'message',
          contains('SHA-256'),
        ),
      ),
    );
  });

  Future<void> startApp(
    WidgetTester tester,
    AppUpdater updater, {
    StudyStore? store,
  }) async {
    await tester.pumpWidget(
      StudyApp(
        home: StudyHome(
          key: UniqueKey(),
          store: store ?? _DefaultUpdateStudyStore(),
          updater: updater,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  final preference = find.widgetWithText(SwitchListTile, '启动时自动检查更新');
  final manualCheck = find.byTooltip('检查更新');

  testWidgets('每次启动默认检查，关闭后保留设置且仍可手动检查', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final update = AppUpdate('0.1.10', '', url, bytes.length, hash, null);
    final updater = _WindowsUpdater(windows, () async => update);
    Future<void> restart() =>
        startApp(tester, updater, store: _StartingStudyStore());

    await restart();
    expect(updater.checks, 1);
    expect(find.text('发现新版本 0.1.10'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(preference).value, isTrue);
    await tester.tap(find.text('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(updater.checks, 1);
    expect(find.byType(UpdateDialog), findsNothing);

    await restart();
    expect(updater.checks, 2);
    await tester.tap(preference);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(preference).value, isFalse);
    await tester.tap(find.text('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await restart();
    expect(updater.checks, 2);
    expect(find.byType(UpdateDialog), findsNothing);
    await tester.tap(manualCheck);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(updater.checks, 3);
    expect(find.text('发现新版本 0.1.10'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(preference).value, isFalse);
    await tester.tap(preference);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(preference).value, isTrue);
    await tester.tap(find.text('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await restart();
    expect(updater.checks, 4);
    expect(find.text('发现新版本 0.1.10'), findsOneWidget);
  });

  testWidgets('手动检查复用正在执行的启动检查，只打开一个弹窗', (tester) async {
    final pending = Completer<AppUpdate?>();
    final updater = _WindowsUpdater(windows, () => pending.future);

    await startApp(tester, updater);
    expect(updater.checks, 1);
    expect(find.byType(UpdateDialog), findsNothing);
    await tester.tap(manualCheck);
    pending.complete(AppUpdate('0.1.10', '', url, bytes.length, hash, null));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(UpdateDialog, skipOffstage: false), findsOneWidget);
    expect(find.text('发现新版本 0.1.10'), findsOneWidget);
    expect(updater.checks, 1);
  });

  testWidgets('启动检查无新版或离线时保持安静', (tester) async {
    final current = _WindowsUpdater(windows, () async => null);
    final offline = _WindowsUpdater(
      windows,
      () async => throw const SocketException('offline'),
    );
    for (final updater in [current, offline]) {
      await startApp(tester, updater);
      expect(updater.checks, 1);
      expect(find.byType(UpdateDialog), findsNothing);
    }
  });

  testWidgets('Android 更新息屏恢复与重开弹窗沿用原下载', (tester) async {
    final updater = _AndroidUpdater(
      AppUpdate('0.1.21', '', url, 100, hash, 22),
    );
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) =>
                    UpdateDialog(updater: updater, beforeRestart: () async {}),
              ),
              child: const Text('打开更新'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开更新'));
    await tester.pumpAndSettle();
    updater.phase = AndroidUpdatePhase.queued;
    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();
    expect(find.text('等待系统开始下载…'), findsOneWidget);
    updater.received = 20;
    updater.phase = AndroidUpdatePhase.active;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('正在下载更新… 20%'), findsOneWidget);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    updater.received = 70;
    updater.phase = AndroidUpdatePhase.paused;
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('正在下载更新… 20%'), findsOneWidget);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.textContaining('系统已暂停下载（70%）'), findsOneWidget);

    await tester.tap(find.text('后台下载'));
    await tester.pumpAndSettle();
    updater.received = 100;
    updater.phase = AndroidUpdatePhase.ready;
    await tester.tap(find.text('打开更新'));
    await tester.pumpAndSettle();
    expect(find.text('更新包已下载，可以安装。'), findsOneWidget);
    expect(updater.downloads, 1);
    expect(updater.installs, 0);
    await tester.tap(find.text('安装更新'));
    await tester.pumpAndSettle();
    expect(updater.installs, 1);
  });
}

class _StartingStudyStore extends StudyStore {
  @override
  Future<StudyData> open({bool recoverCorruption = true}) =>
      Completer<StudyData>().future;
}

class _DefaultUpdateStudyStore extends _StartingStudyStore {
  @override
  Future<bool> autoCheckUpdates() async => true;
}

class _WindowsUpdater extends AppUpdater {
  _WindowsUpdater(this.installed, this.respond);

  final InstalledRelease installed;
  final Future<AppUpdate?> Function() respond;
  int checks = 0;

  @override
  Future<InstalledRelease> installedRelease() async => installed;

  @override
  Future<AppUpdate?> check(InstalledRelease installed) {
    checks++;
    return respond();
  }
}

class _AndroidUpdater extends AppUpdater {
  _AndroidUpdater(this.update);

  final AppUpdate update;
  var downloads = 0;
  var installs = 0;
  var received = 0;
  var phase = AndroidUpdatePhase.active;

  @override
  Future<InstalledRelease> installedRelease() async =>
      InstalledRelease('android', 'x86_64', '0.1.20', build: 21);

  @override
  Future<AppUpdate?> check(InstalledRelease installed) async => update;

  @override
  Future<AndroidUpdateStatus?> androidUpdateStatus() async =>
      downloads > 0 ? AndroidUpdateStatus(update, phase, received) : null;

  @override
  Future<AndroidUpdateStatus> downloadAndroid(AppUpdate update) async {
    downloads++;
    return AndroidUpdateStatus(update, phase, received);
  }

  @override
  Future<bool> installAndroid(int build) async {
    installs++;
    return true;
  }
}

class _Client extends Fake implements HttpClient {
  _Client(this.respond);
  final List<int> Function(Uri) respond;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> postUrl(Uri url) async =>
      _Request(() => respond(url));

  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _Request(() => respond(url));

  @override
  void close({bool force = false}) {}
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.respond);
  final List<int> Function() respond;

  @override
  bool followRedirects = false;

  @override
  final HttpHeaders headers = _Headers();

  @override
  void write(Object? object) {}

  @override
  Future<HttpClientResponse> close() async => _Response(respond());
}

class _Headers extends Fake implements HttpHeaders {
  @override
  ContentType? contentType;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(List<int> bytes)
    : contentLength = bytes.length,
      super(Stream.value(bytes));

  @override
  final int contentLength;

  @override
  final int statusCode = HttpStatus.ok;

  @override
  final bool isRedirect = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
