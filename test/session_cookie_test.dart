import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/session_cookie.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/sites.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

class _ExpiredCourseSite extends SiteHttp {
  _ExpiredCourseSite({required this.loginExpired, this.ajax = false})
    : super(Site.classviva, (_) async => []);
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
