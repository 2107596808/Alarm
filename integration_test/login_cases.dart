import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/school_login.dart';
import 'package:study_alarm/school_session.dart';
import 'package:study_alarm/school_browser.dart';
import 'package:study_alarm/study.dart';

WebResourceResponse _page(String text) => WebResourceResponse(
  statusCode: 200,
  reasonPhrase: 'OK',
  contentType: 'text/html',
  contentEncoding: 'utf-8',
  data: Uint8List.fromList(
    utf8.encode('<!doctype html><meta charset=utf-8>$text'),
  ),
);

void registerLoginTests() {
  testWidgets('原站打开后自动登录并回到原测验地址，作业零提交', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-login-return-',
    );
    final store = StudyStore(
      supportDirectory: profile,
      storageKeyPrefix: 'return.${profile.path.hashCode}.',
    );
    await store.open();
    await store.saveCredentials(
      Site.chaoxing,
      const SiteCredentials('student', 'fixture-password'),
    );
    addTearDown(() => store.saveCredentials(Site.chaoxing, null));
    final session = await SchoolSession.open(profile);
    final entry = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/doHomeWorkNew',
      {'workId': '101'},
    );
    final created = Completer<InAppWebViewController>();
    var authenticated = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: entry,
          store: store,
          environment: session.environment,
          onBrowserCreated: created.complete,
          interceptRequest: (request) async {
            final url = request.url.uriValue;
            if (url == entry && authenticated) {
              return _page('''
            <form id="assignment"><button type="submit">提交作业</button></form>
            <script>window.submits = 0; document.querySelector("form").onsubmit = event => {
              event.preventDefault(); submits++;
            };</script>
          ''');
            }
            if (url.queryParameters['workId'] == '202') {
              authenticated = true;
              return _page('<p>Signed in.</p>');
            }
            if (url.host == 'passport2.chaoxing.com') {
              return _page('''
            <input id="phone"><input id="pwd" type="password"><div id="captcha"></div>
            <button id="loginBtn" type="button">登录</button>
            <script>document.getElementById("loginBtn").onclick = () => {
              if (document.getElementById("phone").value === "student" &&
                  document.getElementById("pwd").value === "fixture-password")
                  location.href = "https://mooc1.chaoxing.com/mooc-ans/work/doHomeWorkNew?workId=202";
            };</script>
          ''');
            }
            return _page(
              '<script>location.href="https://passport2.chaoxing.com/login"</script>',
            );
          },
        ),
      ),
    );
    final browser = await created.future;
    var ready = false;
    for (var attempt = 0; attempt < 200; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
      ready =
          parseWebValue(
            await browser.evaluateJavascript(
              source: '!!document.getElementById("assignment")',
            ),
          ) ==
          true;
      if (ready && find.byType(LinearProgressIndicator).evaluate().isEmpty) {
        break;
      }
    }
    expect(ready, isTrue);
    expect((await browser.getUrl())?.uriValue, entry);
    expect(
      parseWebValue(await browser.evaluateJavascript(source: 'window.submits')),
      0,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('各平台后台自动登录沿用原生表单和认证跳转', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-login-');
    final store = StudyStore(
      supportDirectory: profile,
      storageKeyPrefix: 'login.${profile.path.hashCode}.',
    );
    await store.open();
    final session = await SchoolSession.open(profile, store: store);
    final landings = <Site, int>{};
    var unipusNeedsConsent = true;
    final login = SchoolLogin(
      store,
      session: session,
      interceptRequest: (request) async {
        final url = request.url.uriValue;
        if (url.queryParameters['passed'] == 'true') {
          final site = Site.values.firstWhere((site) => site.permits(url));
          landings.update(site, (count) => count + 1, ifAbsent: () => 1);
          return _page('<p>Signed in.</p>');
        }
        if (url.toString() == Site.gdut.entry) {
          return _page(
            '<script>location.href="https://authserver.gdut.edu.cn/authserver/login"</script>',
          );
        }
        if (url.host == 'authserver.gdut.edu.cn') {
          return _page('''
            <a id="userNameLogin_a" href="/authserver/login">账号登录</a>
            <form style="display:none"><input id="username"></form>
            <form id="pwdFromId" action="/authserver/login" method="post">
              <input id="username" name="username">
              <input id="password" name="passwordText" type="password" readonly>
              <input id="saltPassword" name="password" type="hidden">
              <input name="execution" value="csrf-fixture" type="hidden">
              <a id="login_submit" href="#">登录</a>
            </form>
            <script>
              setTimeout(() => document.getElementById("password").readOnly = false, 1500);
              document.getElementById("login_submit").onclick = event => {
                event.preventDefault();
                const form = document.getElementById("pwdFromId");
                form.querySelector("#saltPassword").value = "encrypted:" + form.querySelector("#password").value;
                if (form.querySelector("#username").value === "student" &&
                    form.querySelector("#saltPassword").value === "encrypted:fixture-password" &&
                    form.querySelector("[name=execution]").value === "csrf-fixture") {
                  location.href = "https://jxfw.gdut.edu.cn/?passed=true";
                }
              };
              ${Platform.isWindows ? '''
              navigator.geolocation.getCurrentPosition(
                () => {},
                () => { document.body.dataset.permissionDenied = "true"; }
              );
              ''' : ''}
            </script>
          ''');
        }
        if (url.toString() == Site.classviva.entry) {
          return _page('<script>location.href="/login/index.php"</script>');
        }
        if (url.host == 'classviva.hkust-gz.edu.cn' &&
            url.path == '/login/index.php') {
          return _page(
            '<a href="/auth/oauth2/login.php?id=1">School account</a>',
          );
        }
        if (url.host == 'classviva.hkust-gz.edu.cn' &&
            url.path == '/auth/oauth2/login.php') {
          return _page(
            '<script>location.href="https://sso.hkust-gz.edu.cn/Account/Login"</script>',
          );
        }
        if (url.host == 'sso.hkust-gz.edu.cn') {
          return _page('''
            <form method="post">
              <input id="Username" name="Username">
              <input id="Password" name="Password" type="password">
              <input type="hidden" name="__RequestVerificationToken" value="csrf-fixture">
              <input id="RememberLogin" type="checkbox">
              <button type="submit">Sign in</button>
            </form>
            <script>
              document.querySelector("form").onsubmit = event => {
                event.preventDefault();
                if (document.getElementById("Username").value === "student@hkust-gz.edu.cn" &&
                    document.getElementById("Password").value === "fixture-password" &&
                    document.getElementById("RememberLogin").checked &&
                    document.querySelector("[name=__RequestVerificationToken]").value === "csrf-fixture") {
                  location.href = "https://classviva.hkust-gz.edu.cn/my/?passed=true";
                }
              };
            </script>
          ''');
        }
        if (url.toString() == Site.chaoxing.entry) {
          return _page(
            '<script>location.href="https://passport2.chaoxing.com/login"</script>',
          );
        }
        if (url.host == 'passport2.chaoxing.com') {
          return _page('''
            <input id="phone"><input id="pwd" type="password"><div id="captcha"></div>
            <button id="loginBtn" type="button">登录</button>
            <script>
              document.getElementById("loginBtn").onclick = () => {
                if (document.getElementById("phone").value === "student" &&
                    document.getElementById("pwd").value === "fixture-password") {
                  location.href = "https://i.mooc.chaoxing.com/space/index?passed=true";
                }
              };
            </script>
          ''');
        }
        if (url.toString() == Site.unipus.entry) {
          return _page(
            '<script>location.href="/sso/index.html?service=%2Fhome"</script>',
          );
        }
        if (url.host == 'uai.unipus.cn' && url.path == '/sso/index.html') {
          return _page('''
            <form>
              <input id="username" placeholder="请输入手机号、邮箱或用户名">
              <input id="password" type="password" placeholder="请输入密码">
              <label class="usso-agreements-checkbox">
                <input id="agreement" type="checkbox" ${unipusNeedsConsent ? '' : 'checked'}>
                我已阅读并同意
              </label>
              <button type="button">登 录</button>
            </form>
            <script>
              document.querySelector("button").onclick = () => {
                if (document.getElementById("username").value === "student" &&
                    document.getElementById("password").value === "fixture-password") {
                  location.href = "/home?passed=true";
                }
              };
            </script>
          ''');
        }
        return _page('');
      },
    );
    addTearDown(() async {
      for (final site in Site.values) {
        await store.saveCredentials(site, null);
      }
      await store.saveSessionCookies([]);
    });
    for (final site in Site.values) {
      await store.saveCredentials(
        site,
        SiteCredentials(
          site == Site.classviva ? 'student@hkust-gz.edu.cn' : 'student',
          'fixture-password',
        ),
      );
      if (site == Site.unipus) {
        final consent = await login.ensure(site);
        expect(consent.success, isFalse);
        expect(consent.message, contains('确认协议'));
        expect(landings[site], isNull);
        unipusNeedsConsent = false;
        login.authenticated(site);
      }
      final result = await login.ensure(site);
      expect(result.success, isTrue, reason: '${site.name}: ${result.message}');
      expect(
        landings[site],
        1,
        reason: '${site.name}: official landing reached',
      );
    }
  });

  testWidgets('验证码与密码错误停止自动重试，关闭自动登录后仍可手动填充', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-login-challenge-',
    );
    final store = StudyStore(
      supportDirectory: profile,
      storageKeyPrefix: 'challenge.${profile.path.hashCode}.',
    );
    await store.open();
    await store.saveCredentials(
      Site.chaoxing,
      const SiteCredentials('student', 'fixture-password'),
    );
    addTearDown(() => store.saveCredentials(Site.chaoxing, null));
    final session = await SchoolSession.open(profile);
    var challenge = true;
    final created = Completer<InAppWebViewController>();
    final loaded = Completer<void>();
    final view = HeadlessInAppWebView(
      webViewEnvironment: session.environment,
      initialUrlRequest: URLRequest(
        url: WebUri('https://passport2.chaoxing.com/login'),
      ),
      initialSettings: InAppWebViewSettings(useShouldInterceptRequest: true),
      shouldInterceptRequest: (_, _) async => _page('''
        <input id="phone"><input id="pwd" type="password">
        ${challenge ? '<input id="captcha" name="captcha">' : ''}
        <p id="pwdError" style="display:none">账号或密码错误</p>
        <button id="loginBtn" type="button">登录</button>
        <script>
          window.submits = 0;
          document.getElementById("loginBtn").onclick = () => {
            submits++;
            document.getElementById("pwdError").style.display = "block";
          };
        </script>
      '''),
      onWebViewCreated: created.complete,
      onLoadStop: (_, _) {
        if (!loaded.isCompleted) loaded.complete();
      },
    );
    addTearDown(view.dispose);
    await view.run();
    final browser = await created.future;
    await loaded.future;
    Future<Object?> read(String expression) async =>
        parseWebValue(await browser.evaluateJavascript(source: expression));
    final login = SchoolLogin(store, environment: session.environment);
    final verification = await login.ensure(Site.chaoxing, browser: browser);
    expect(verification.success, isFalse);
    expect(verification.message, contains('验证码'));
    expect(await read('window.submits'), 0);
    expect(await read('document.getElementById("phone").value'), 'student');
    expect(
      (await login.ensure(Site.chaoxing, browser: browser)).success,
      isFalse,
    );
    expect(await read('window.submits'), 0);

    challenge = false;
    await browser.reload();
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (await read('document.getElementById("captcha") === null') == true) {
        break;
      }
    }
    final retry = SchoolLogin(store, environment: session.environment);
    final rejected = await retry.ensure(Site.chaoxing, browser: browser);
    expect(rejected.message, contains('账号密码'));
    expect(await read('window.submits'), 1);
    await retry.ensure(Site.chaoxing, browser: browser);
    expect(await read('window.submits'), 1);
    await store.saveCredentials(
      Site.chaoxing,
      const SiteCredentials('student', 'fixture-password', autoLogin: false),
    );
    expect(
      (await retry.ensure(Site.chaoxing, browser: browser)).disabled,
      isTrue,
    );
    expect(await retry.fill(Site.chaoxing, browser), isTrue);
    expect(await read('window.submits'), 1);
  });
}
