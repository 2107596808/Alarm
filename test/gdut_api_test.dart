import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/gdut_api.dart';

void main() {
  group('选课状态判定', () {
    test('成功返回纯文本 1', () {
      expect(GdutSelectStatus.parse('1'), GdutSelectStatus.success);
      expect(GdutSelectStatus.parse(' 1\n'), GdutSelectStatus.success);
    });

    test('中文原因按关键字判定', () {
      expect(GdutSelectStatus.parse('当前不是选课时间'), GdutSelectStatus.notTime);
      expect(GdutSelectStatus.parse('选课人数超出'), GdutSelectStatus.full);
      expect(GdutSelectStatus.parse('上课时间有冲突'), GdutSelectStatus.conflict);
      expect(GdutSelectStatus.parse('您已经选了该门课程'), GdutSelectStatus.already);
      expect(GdutSelectStatus.parse('超出选课要求门数'), GdutSelectStatus.exceed);
      expect(GdutSelectStatus.parse('别的话'), GdutSelectStatus.unknown);
    });

    test('窗口未开、名额已满、限流和未知允许有条件重试', () {
      expect(GdutSelectStatus.notTime.retryable, isTrue);
      expect(GdutSelectStatus.full.retryable, isTrue);
      expect(GdutSelectStatus.unknown.retryable, isTrue);
      expect(GdutSelectStatus.rateLimited.retryable, isTrue);
      expect(GdutSelectStatus.success.retryable, isFalse);
      expect(GdutSelectStatus.conflict.retryable, isFalse);
      expect(GdutSelectStatus.already.retryable, isFalse);
      expect(GdutSelectStatus.exceed.retryable, isFalse);
    });

    test('成功和硬失败都是终态', () {
      expect(GdutSelectStatus.success.terminal, isTrue);
      expect(GdutSelectStatus.conflict.terminal, isTrue);
      expect(GdutSelectStatus.already.terminal, isTrue);
      expect(GdutSelectStatus.exceed.terminal, isTrue);
      expect(GdutSelectStatus.notTime.terminal, isFalse);
      expect(GdutSelectStatus.full.terminal, isFalse);
    });
  });

  group('限流响应', () {
    final now = DateTime.utc(2026, 12, 8, 12);

    test('Retry-After 接受秒数和 HTTP 时间，忽略格式错误', () {
      expect(parseGdutRetryAfter('120', now: now), const Duration(minutes: 2));
      expect(
        parseGdutRetryAfter('Tue, 08 Dec 2026 12:01:00 GMT', now: now),
        const Duration(minutes: 1),
      );
      expect(
        parseGdutRetryAfter('Tue, 08 Dec 2026 11:59:00 GMT', now: now),
        Duration.zero,
      );
      expect(parseGdutRetryAfter('稍后', now: now), isNull);
    });

    test('429 使用服务端等待时间，冷却期间课程查询也不会发出', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String>[];
      server.listen((request) async {
        requests.add(request.uri.path);
        await request.drain<void>();
        request.response
          ..statusCode = HttpStatus.tooManyRequests
          ..headers.set(HttpHeaders.retryAfterHeader, '120');
        await request.response.close();
      });

      await HttpOverrides.runWithHttpOverrides(() async {
        final client = GdutClient(
          readCookies: (_) async => [],
          writeCookies: (_, _) async {},
        );
        addTearDown(client.close);
        final blocked = isA<GdutProblem>()
            .having((problem) => problem.needsLogin, '需要登录', isFalse)
            .having(
              (problem) => problem.retryAfter?.inSeconds,
              '余下等待秒数',
              greaterThan(110),
            );
        await expectLater(client.select('A', '课程甲'), throwsA(blocked));
        await expectLater(client.listSelected(), throwsA(blocked));
        expect(requests, ['/xsxklist!getAdd.action']);
      }, _GdutLoopbackOverrides(server.port));
    });
  });

  group('会话失效识别', () {
    test('服务端返回登录页时 HTTP 仍是 200，只能看内容开头', () {
      expect(looksLikeGdutLoginPage('<!DOCTYPE html><html>'.codeUnits), isTrue);
      expect(looksLikeGdutLoginPage('  \n<!doctype html>'.codeUnits), isTrue);
      expect(looksLikeGdutLoginPage('<html><body>'.codeUnits), isTrue);
      expect(looksLikeGdutLoginPage('<!DOCTYPE HTML>'.codeUnits), isTrue);
      expect(looksLikeGdutLoginPage('{"rows":[]}'.codeUnits), isFalse);
      expect(looksLikeGdutLoginPage('1'.codeUnits), isFalse);
    });

    test('前导空白不影响判定', () {
      expect(
        looksLikeGdutLoginPage('\t\r\n  <!DOCTYPE html>'.codeUnits),
        isTrue,
      );
    });
  });

  group('统一认证表单', () {
    const page = '''
<html><body><form>
<input type="hidden" name="lt" value="LT-1">
<input type="hidden" name="execution" value="e1s1">
<input type="hidden" name="cllt" value="qrLogin">
<input type="hidden" name="" value="salt-holder">
<input type="text" name="username" value="ignored">
<input id="pwdEncryptSalt" value="1234567890abcdef">
</form></body></html>
''';

    test('提取 pwdEncryptSalt，优先按 id', () {
      expect(extractGdutSalt(page), '1234567890abcdef');
      expect(extractGdutSalt('<html></html>'), isNull);
    });

    test('cllt 必须覆盖页面带来的二维码登录', () {
      final form = buildGdutSsoForm(
        page,
        'student',
        'secret',
        '1234567890abcdef',
      );
      expect(form['cllt'], 'userNameLogin');
      expect(form['dllt'], 'generalLogin');
      expect(form['_eventId'], 'submit');
      expect(form['captcha'], '');
    });

    test('保留 hidden 字段，包括 name 为空的', () {
      final form = buildGdutSsoForm(
        page,
        'student',
        'secret',
        '1234567890abcdef',
      );
      expect(form['lt'], 'LT-1');
      expect(form['execution'], 'e1s1');
      expect(form[''], 'salt-holder');
    });

    test('不把可见输入框的值带进表单', () {
      final form = buildGdutSsoForm(
        page,
        'student',
        'secret',
        '1234567890abcdef',
      );
      expect(form['username'], 'student');
    });

    test('密码用登录页 salt 加密', () {
      final form = buildGdutSsoForm(
        page,
        'student',
        'Test1234',
        '1234567890abcdef',
      );
      expect(
        form['password'],
        '0wA3P8IcfQ9AtO7QoRh4lTHi5vYbl9/PObO5FElZ9kt0BH2WpPYZy8b8hN8Zu3e/'
        '5WeKGf4ZVtzQ46Vc9weHF5PlW/9A4cOuOKT0nClkld4=',
      );
    });

    test('缺少 lt 时补空值，避免服务端缺少字段', () {
      final form = buildGdutSsoForm(
        '<html><body></body></html>',
        'student',
        'secret',
        '1234567890abcdef',
      );
      expect(form.containsKey('lt'), isTrue);
      expect(form['lt'], '');
    });
  });

  group('登录失败原因', () {
    test('识别密码错误', () {
      expect(detectGdutLoginError('用户名或密码不正确'), '用户名或密码不正确');
      expect(detectGdutLoginError('账号或密码错误'), '用户名或密码不正确');
    });

    test('验证码需与错误词同时出现', () {
      expect(detectGdutLoginError('验证码错误'), '验证码错误');
      expect(detectGdutLoginError('验证码不正确'), '验证码错误');
      expect(detectGdutLoginError('请输入验证码'), isNull);
    });

    test('识别锁定和账号不存在', () {
      expect(detectGdutLoginError('账号已被锁定'), '账号已被锁定');
      expect(detectGdutLoginError('用户不存在'), '账号不存在');
    });

    test('正常响应不误报', () {
      expect(detectGdutLoginError('<html>欢迎回来</html>'), isNull);
    });
  });

  group('课程解析', () {
    test('数字和字符串字段都能读取', () {
      final course = GdutCourse.fromRow({
        'kcrwdm': '1365371',
        'kcmc': '高等数学',
        'jxbdm': 'JX-1',
        'pkrs': 120,
        'jxbrs': '118',
        'xmmc': '周一 1-2节 4-203',
        'teaxm': '张老师',
        'xf': '4.0',
        'zxs': '64',
        'kcdlmc': '必修',
        'kkxqdm': '2026-2027-1',
      });
      expect(course.kcrwdm, '1365371');
      expect(course.capacity, 120);
      expect(course.enrolled, 118);
      expect(course.remaining, 2);
      expect(course.isFull, isFalse);
    });

    test('缺失字段回退到空串和 0', () {
      final course = GdutCourse.fromRow(const {});
      expect(course.kcrwdm, '');
      expect(course.capacity, 0);
      expect(course.enrolled, 0);
      expect(course.isFull, isTrue);
    });

    test('null 字段不会抛错', () {
      final course = GdutCourse.fromRow({
        'kcrwdm': null,
        'pkrs': null,
        'jxbrs': null,
      });
      expect(course.kcrwdm, '');
      expect(course.remaining, 0);
    });
  });

  group('服务器时间解析', () {
    test('解析 IMF-fixdate', () {
      final value = parseHttpDate('Sun, 06 Nov 1994 08:49:37 GMT');
      expect(value, 784111777.0);
    });

    test('非法输入返回 null，不抛错', () {
      expect(parseHttpDate(''), isNull);
      expect(parseHttpDate('garbage'), isNull);
      expect(parseHttpDate('Sun, 06 Xxx 1994 08:49:37 GMT'), isNull);
    });
  });
}

class _GdutLoopbackOverrides extends HttpOverrides {
  _GdutLoopbackOverrides(this.port);
  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _GdutLoopbackClient(super.createHttpClient(context), port);
}

class _GdutLoopbackClient extends Fake implements HttpClient {
  _GdutLoopbackClient(this.client, this.port);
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
