import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/app_update.dart';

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
