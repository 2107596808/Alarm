import 'dart:async';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/session_cookie.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/sites.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('重定向后同步客户端不再发送原站已删除的 Cookie', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final sent = <List<String>>[];
    server.listen((request) async {
      sent.add(request.cookies.map((c) => c.value).toList());
      if (request.uri.path == '/first') {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(HttpHeaders.locationHeader, '/next');
        request.response.cookies.add(
          Cookie('fixture', 'deleted')
            ..path = '/'
            ..maxAge = 0,
        );
      }
      await request.response.close();
    });
    final jar = [Cookie('fixture', 'before')];
    await _LoopbackOverrides(server.port).run(() async {
      final client = SiteHttp(Site.classviva, (_) async => jar, (
        _,
        changes,
      ) async {
        expect(changes.single.maxAge, 0);
        jar.clear();
      });
      try {
        await client.fetch(Uri.https(classvivaHost, '/first'));
      } finally {
        client.close();
      }
    });
    expect(sent, [
      ['before'],
      isEmpty,
    ]);
  });

  test('原站响应持续滴流也会结束，请求超时后仍可重试', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final response = request.response..bufferOutput = false;
      if (request.uri.path == '/slow') {
        try {
          for (var chunk = 0; chunk < 100; chunk++) {
            response.write('data\n');
            await response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
          await response.close();
        } on Object {
          return;
        }
      } else {
        response.write('ready');
        await response.close();
      }
    });
    await _LoopbackOverrides(server.port).run(() async {
      final client = SiteHttp(
        Site.classviva,
        (_) async => [],
        (_, _) async {},
        responseTimeout: const Duration(milliseconds: 180),
      );
      addTearDown(client.close);
      await expectLater(
        client.fetch(Uri.https(classvivaHost, '/slow')),
        throwsA(isA<TimeoutException>()),
      );
      expect(
        (await client.fetch(Uri.https(classvivaHost, '/ready'))).text,
        'ready',
      );
    });
  });

  test('403 和陌生跳转不是会话失效，401 与已知登录跳转仍是', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final response = request.response;
      switch (request.uri.path) {
        case '/forbidden':
          response.statusCode = HttpStatus.forbidden;
        case '/unauthorized':
          response.statusCode = HttpStatus.unauthorized;
        case '/sign-in':
        case '/outside':
          response.statusCode = HttpStatus.temporaryRedirect;
          response.headers.set(
            HttpHeaders.locationHeader,
            request.uri.path == '/sign-in'
                ? '/login/index.php'
                : 'https://outside.invalid/redirect',
          );
      }
      await response.close();
    });
    await _LoopbackOverrides(server.port).run(() async {
      final client = SiteHttp(Site.classviva, (_) async => [], (_, _) async {});
      addTearDown(client.close);
      for (final (path, login) in [
        ('/forbidden', false),
        ('/unauthorized', true),
        ('/sign-in', true),
        ('/outside', false),
      ]) {
        await expectLater(
          client.fetch(Uri.https(classvivaHost, path), readQuery: {}),
          throwsA(
            isA<SiteProblem>().having((error) => error.login, 'login', login),
          ),
        );
      }
    });
    expect(
      () => parseGdutWeek('<h1>Forbidden</h1>'),
      throwsA(
        isA<SiteProblem>().having((error) => error.login, 'login', false),
      ),
    );
    expect(
      () => parseGdutWeek('<input type="password">'),
      throwsA(isA<SiteProblem>().having((error) => error.login, 'login', true)),
    );
  });

  Map<String, Object?> data() => {
    'url': 'https://mooc1.chaoxing.com/school',
    'name': 'test_session',
    'value': 'fixture-only',
    'domain': 'mooc1.chaoxing.com',
    'path': '/school',
    'secure': true,
    'httpOnly': true,
    'sameSite': 'Lax',
    'expires': DateTime.now()
        .add(const Duration(hours: 1))
        .millisecondsSinceEpoch,
  };

  test('会话备份保留作用域、安全属性和到期时间，拒绝跨域及相近路径', () {
    final cookie = SessionCookie.fromJson(data())!;
    expect(SessionCookie.fromJson(cookie.toJson())?.toJson(), cookie.toJson());
    expect(
      cookie.matches(Uri.parse('https://mooc1.chaoxing.com/school')),
      isTrue,
    );
    expect(
      cookie.matches(Uri.parse('https://mooc1.chaoxing.com/school/work')),
      isTrue,
    );
    expect(
      cookie.matches(Uri.parse('https://mooc1.chaoxing.com/schoolwork')),
      isFalse,
    );
    expect(
      cookie.matches(Uri.parse('https://other.chaoxing.com/school')),
      isFalse,
    );
    expect(
      cookie.matches(Uri.parse('http://mooc1.chaoxing.com/school')),
      isFalse,
    );
    final parent = SessionCookie.fromJson({
      ...data(),
      'domain': '.chaoxing.com',
    })!;
    expect(
      parent.matches(Uri.parse('https://other.chaoxing.com/school')),
      isTrue,
    );
    expect(
      parent.matches(Uri.parse('https://chaoxing.com.evil.test/school')),
      isFalse,
    );
  });

  test('过期、外站、凭据查询地址及损坏的会话不能恢复', () {
    for (final override in [
      {'expires': 1},
      {'url': 'https://mooc1.chaoxing.com/school?token=fixture'},
      {'url': 'https://outside.invalid/school'},
      {'domain': '.com'},
      {'domain': '.hkust-gz.edu.cn'},
      {'path': '/school\ninjected'},
      {'name': 'invalid;name'},
      {'value': 'invalid\nvalue'},
      {'sameSite': 'unknown'},
      {'httpOnly': 'false'},
    ]) {
      expect(SessionCookie.fromJson({...data(), ...override}), isNull);
    }
  });

  test('旧账号记录默认启用自动登录，关闭后能持久化且各平台独立', () async {
    FlutterSecureStorage.setMockInitialValues({
      'account.chaoxing': '["old-student","fixture-password"]',
    });
    final store = StudyStore();
    expect((await store.credentials(Site.chaoxing))?.autoLogin, isTrue);
    await store.saveCredentials(
      Site.gdut,
      const SiteCredentials('student', 'fixture-password', autoLogin: false),
    );
    expect((await StudyStore().credentials(Site.gdut))?.autoLogin, isFalse);
    expect((await StudyStore().credentials(Site.chaoxing))?.autoLogin, isTrue);
  });

  test('课程批量读取遇到登录过期会向上报告，普通读取失败仍可部分同步', () async {
    final expired = _ExpiredCourseSite(loginExpired: true);
    addTearDown(expired.close);
    await expectLater(
      syncClassviva(expired),
      throwsA(
        isA<SiteProblem>().having((error) => error.login, 'login', isTrue),
      ),
    );
    final unavailable = _ExpiredCourseSite(loginExpired: false);
    addTearDown(unavailable.close);
    final partial = await syncClassviva(unavailable);
    expect(partial.failures, 1);
    expect(partial.workCount, 0);
  });

  test('Classviva AJAX 的失效登录不能被当成普通课程列表失败', () async {
    final expired = _ExpiredCourseSite(loginExpired: true, ajax: true);
    addTearDown(expired.close);
    await expectLater(
      syncClassviva(expired),
      throwsA(
        isA<SiteProblem>().having((error) => error.login, 'login', isTrue),
      ),
    );
  });
}

// Exercise SiteHttp's real redirect loop with an isolated loopback server.
class _LoopbackOverrides extends HttpOverrides {
  _LoopbackOverrides(this.port);
  final int port;

  Future<void> run(Future<void> Function() body) =>
      HttpOverrides.runWithHttpOverrides(body, this);

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _LoopbackClient(super.createHttpClient(context), port);
}

class _LoopbackClient extends Fake implements HttpClient {
  _LoopbackClient(this.client, this.port);
  final HttpClient client;
  final int port;

  @override
  set connectionTimeout(Duration? value) => client.connectionTimeout = value;
  @override
  set userAgent(String? value) => client.userAgent = value;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) => client.openUrl(
    method,
    url.replace(scheme: 'http', host: '127.0.0.1', port: port),
  );
  @override
  void close({bool force = false}) => client.close(force: force);
}

class _ExpiredCourseSite extends SiteHttp {
  _ExpiredCourseSite({required this.loginExpired, this.ajax = false})
    : super(Site.classviva, (_) async => [], (_, _) async {});
  final bool loginExpired;
  final bool ajax;

  @override
  Future<SitePage> fetch(
    Uri url, {
    Uri? from,
    Map<String, String>? form,
    Object? readQuery,
  }) async {
    if (url.path == '/my/') {
      return SitePage(url, '''
        <body id="page-my-index">
          <div data-region="myoverview">
            <a class="coursename" href="/course/view.php?id=1">课程</a>
          </div>
          <script>var config = {"sesskey":"fixture"};</script>
        </body>
      ''');
    }
    if (url.path == '/lib/ajax/service.php') {
      return SitePage(
        url,
        ajax
            ? '[{"error":true,"exception":{"errorcode":"invalidsesskey"}}]'
            : '[{"error":false,"data":{"courses":[{"id":1,"fullname":"课程"}]}}]',
      );
    }
    throw SiteProblem('fixture course unavailable', login: loginExpired);
  }
}
