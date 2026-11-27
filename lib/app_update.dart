import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pub_semver/pub_semver.dart';

const _channel = MethodChannel('study_alarm/update');
const _app = 'StudyAlarm';
const _defaultSite = 'https://ol.18931893.icu:8088';
const _manifestPath = String.fromEnvironment(
  'ALARM_UPDATE_PATH',
  defaultValue: '/releases/StudyAlarm/stable.json',
);
const _site = String.fromEnvironment(
  'ALARM_UPDATE_SITE',
  defaultValue: _defaultSite,
);
const _requestTimeout = Duration(seconds: 15);

class UpdateProblem implements Exception {
  const UpdateProblem(this.message);
  final String message;
}

class InstalledRelease {
  InstalledRelease(this.os, this.arch, this.name, {this.build});

  final String os;
  final String arch;
  final String name;
  final int? build;
}

class AppUpdate {
  AppUpdate(
    this.version,
    this.notes,
    this.url,
    this.size,
    this.sha256,
    this.build,
  );

  final String version;
  final String notes;
  final Uri url;
  final int size;
  final String sha256;
  final int? build;

  static AppUpdate? fromManifest(Object? value, InstalledRelease installed) {
    if (value is! Map<String, dynamic> ||
        value['schema_version'] != 1 ||
        value['app'] != _app ||
        value['channel'] != 'stable' ||
        value['version'] is! String ||
        value['artifacts'] is! List<dynamic>) {
      throw const FormatException('Invalid update manifest');
    }
    final version = Version.parse(value['version'] as String);
    final candidates = (value['artifacts'] as List<dynamic>)
        .whereType<Map<String, dynamic>>()
        .where((item) => item['os'] == installed.os);
    final exact = candidates.where((item) => item['arch'] == installed.arch);
    final matching = exact.isNotEmpty || installed.os != 'android'
        ? exact
        : candidates.where((item) => item['arch'] == 'universal');
    if (matching.isEmpty) return null;
    if (matching.length != 1) {
      throw const FormatException('Duplicate update target');
    }
    final artifact = matching.single;
    final build = artifact['version_code'];
    if (installed.os == 'android') {
      if (build is! int || build <= 0 || installed.build == null) {
        throw const FormatException('Invalid Android version code');
      }
      if (build <= installed.build!) return null;
    } else {
      // Build metadata does not affect SemVer precedence.
      final current = Version.parse(installed.name.split('+').first);
      if (Version.parse(version.toString().split('+').first) <= current) {
        return null;
      }
    }
    final size = artifact['size'];
    final hash = artifact['sha256'];
    if (size is! int ||
        size <= 0 ||
        hash is! String ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash)) {
      throw const FormatException('Invalid update artifact');
    }
    return AppUpdate(
      version.toString(),
      value['notes'] is String ? value['notes'] as String : '',
      _https(artifact['url']),
      size,
      hash.toLowerCase(),
      build is int ? build : null,
    );
  }
}

enum AndroidUpdatePhase { queued, active, paused, ready, failed }

class AndroidUpdateStatus {
  AndroidUpdateStatus(this.update, this.phase, this.received);

  factory AndroidUpdateStatus.fromChannel(Map<String, dynamic> state) {
    final data =
        jsonDecode(state['metadata'] as String) as Map<String, dynamic>;
    return AndroidUpdateStatus(
      AppUpdate(
        data['version'] as String,
        data['notes'] as String,
        _https(data['url']),
        data['size'] as int,
        data['sha256'] as String,
        data['build'] as int,
      ),
      AndroidUpdatePhase.values.byName(state['phase'] as String),
      state['received'] as int,
    );
  }

  final AppUpdate update;
  final AndroidUpdatePhase phase;
  final int received;

  bool get inProgress =>
      phase == AndroidUpdatePhase.queued ||
      phase == AndroidUpdatePhase.active ||
      phase == AndroidUpdatePhase.paused;

  double get progress => (received / update.size).clamp(0.0, 1.0);
}

class AppUpdater {
  AppUpdater({Uri? site, HttpClient Function()? client})
    : site = site ?? Uri.parse(_site),
      _client = client ?? HttpClient.new;

  static bool get supported => Platform.isAndroid || Platform.isWindows;

  final Uri site;
  final HttpClient Function() _client;

  Future<InstalledRelease> installedRelease() async {
    final info = await _channel.invokeMapMethod<String, dynamic>('version');
    return InstalledRelease(
      Platform.isAndroid ? 'android' : 'windows',
      info!['arch'] as String,
      info['name'] as String,
      build: info['build'] as int?,
    );
  }

  Future<AppUpdate?> check(InstalledRelease installed) async {
    final client = _client()..connectionTimeout = _requestTimeout;
    try {
      final request = await client
          .postUrl(_https(site.resolve('/api/fs/get').toString()))
          .timeout(_requestTimeout);
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      request.write(jsonEncode({'path': _manifestPath, 'password': ''}));
      final metadata = await _readJson(
        await request.close().timeout(_requestTimeout),
      );
      if (metadata is! Map<String, dynamic>) throw const FormatException();
      final message = metadata['message'];
      if (metadata['code'] == 404 ||
          metadata['code'] == 500 &&
              message is String &&
              message.contains('object not found')) {
        throw const UpdateProblem('更新站还没有发布学习台版本。');
      }
      final data = metadata['data'];
      if (metadata['code'] != 200 ||
          data is! Map<String, dynamic> ||
          data['is_dir'] == true) {
        throw const UpdateProblem('更新站暂时无法读取版本清单。');
      }
      final response = await _get(client, _https(data['raw_url']), fresh: true);
      return AppUpdate.fromManifest(await _readJson(response), installed);
    } finally {
      client.close(force: true);
    }
  }

  Future<File> downloadWindows(
    AppUpdate update,
    void Function(double) onProgress,
  ) async {
    final cache = await getTemporaryDirectory();
    final downloads = Directory.fromUri(
      cache.uri.resolve('study-alarm-updates/'),
    );
    await downloads.create(recursive: true);
    // A separate staging directory also lets a Windows helper own one download.
    final staging = await downloads.createTemp('update-');
    final partial = File.fromUri(staging.uri.resolve('download.part'));
    try {
      await saveVerified(update, partial, onProgress);
      return await partial.rename(
        File.fromUri(staging.uri.resolve('update.zip')).path,
      );
    } catch (_) {
      await discard(staging);
      rethrow;
    }
  }

  Future<void> saveVerified(
    AppUpdate update,
    File file,
    void Function(double) onProgress,
  ) async {
    final client = _client()..connectionTimeout = _requestTimeout;
    try {
      final response = await _get(client, update.url);
      if (response.statusCode != HttpStatus.ok) {
        throw const UpdateProblem('更新包下载失败，请重试。');
      }
      if (response.contentLength >= 0 &&
          response.contentLength != update.size) {
        throw const UpdateProblem('更新包大小与版本清单不符。');
      }
      final output = await file.open(mode: FileMode.write);
      var received = 0;
      var percent = -1;
      try {
        await for (final chunk in response.timeout(_requestTimeout)) {
          received += chunk.length;
          if (received > update.size) {
            throw const UpdateProblem('更新包大小与版本清单不符。');
          }
          await output.writeFrom(chunk);
          final next = received * 100 ~/ update.size;
          if (next != percent) {
            percent = next;
            onProgress(next / 100);
          }
        }
      } finally {
        await output.close();
      }
      if (received != update.size) {
        throw const UpdateProblem('更新包没有下载完整。');
      }
      if ((await sha256.bind(file.openRead()).first).toString() !=
          update.sha256) {
        throw const UpdateProblem('更新包 SHA-256 校验失败。');
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<AndroidUpdateStatus?> androidUpdateStatus() async {
    final state = await _channel.invokeMapMethod<String, dynamic>(
      'androidUpdateStatus',
    );
    return state == null ? null : AndroidUpdateStatus.fromChannel(state);
  }

  Future<AndroidUpdateStatus> downloadAndroid(AppUpdate update) async {
    final state = await _channel.invokeMapMethod<String, dynamic>(
      'downloadAndroidUpdate',
      jsonEncode({
        'version': update.version,
        'notes': update.notes,
        'url': update.url.toString(),
        'size': update.size,
        'sha256': update.sha256,
        'build': update.build,
      }),
    );
    return AndroidUpdateStatus.fromChannel(state!);
  }

  Future<bool> installAndroid(int build) async {
    return (await _channel.invokeMethod<bool>('installApk', {'build': build}))!;
  }

  Future<void> startWindowsInstaller(File file) async {
    final script = File.fromUri(file.parent.uri.resolve('install.ps1'));
    // Windows PowerShell 5.1 uses the BOM to recognize UTF-8 scripts.
    final contents = await rootBundle.loadString('assets/install_update.ps1');
    await script.writeAsString('\uFEFF$contents', flush: true);
    final windows = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    await Process.start(
      '$windows'
      r'\System32\WindowsPowerShell\v1.0\powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        script.path,
        '-Archive',
        file.path,
        '-Executable',
        Platform.resolvedExecutable,
        '-AppProcessId',
        '$pid',
      ],
      mode: ProcessStartMode.detached,
    );
  }

  Future<void> discard(Directory staging) async {
    try {
      await staging.delete(recursive: true);
    } on FileSystemException {
      // An installer may still be reading its copy after the app resumes.
    }
  }
}

Uri _https(Object? value) {
  final uri = value is String ? Uri.tryParse(value) : null;
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    throw const FormatException('Invalid HTTPS update URL');
  }
  return uri;
}

Future<HttpClientResponse> _get(
  HttpClient client,
  Uri url, {
  bool fresh = false,
}) async {
  for (var hop = 0; hop <= 5; hop++) {
    final request = await client
        .getUrl(_https(url.toString()))
        .timeout(_requestTimeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (fresh) request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    final response = await request.close().timeout(_requestTimeout);
    if (!response.isRedirect) return response;
    final location = response.headers.value(HttpHeaders.locationHeader);
    if (location == null) break;
    await response.drain<void>().timeout(_requestTimeout);
    url = url.resolve(location);
  }
  throw const UpdateProblem('更新站重定向失败。');
}

Future<Object?> _readJson(HttpClientResponse response) async {
  if (response.statusCode == HttpStatus.notFound) {
    throw const UpdateProblem('更新站还没有发布学习台版本。');
  }
  if (response.statusCode != HttpStatus.ok) {
    throw const UpdateProblem('更新站暂时无法读取版本清单。');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response.timeout(_requestTimeout)) {
    bytes.add(chunk);
    if (bytes.length > 1024 * 1024) {
      throw const FormatException('Manifest too large');
    }
  }
  return jsonDecode(utf8.decode(bytes.takeBytes()));
}
