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
    for (var attempt = 0; attempt < 200 && !created.isCompleted; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(created.isCompleted, isTrue, reason: '超星 WebView 初始化');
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

  testWidgets('U校园教材内自动登录后留在所选必修题', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-unipus-login-',
    );
    final store = StudyStore(
      supportDirectory: profile,
      storageKeyPrefix: 'unipus-login.${profile.path.hashCode}.',
    );
    await store.open();
    await store.saveCredentials(
      Site.unipus,
      const SiteCredentials('student', 'fixture-password'),
    );
    addTearDown(() => store.saveCredentials(Site.unipus, null));
    final session = await SchoolSession.open(profile);
    final directory = Uri.https(
      'uai.unipus.cn',
      '/app/cmgt/resource-detail/2030',
      {'from': 'home'},
    );
    final exercise = Uri.https(
      'ucontent.unipus.cn',
      '/_explorationpc_default/pc.html',
      {'leafId': 'task-2'},
    );
    final callback = Uri.https('ucontent.unipus.cn', '/cas-auth/login/', {
      'next': '$exercise',
    });
    final signIn = Uri.https('sso.unipus.cn', '/sso/login', {
      'service': '$callback',
    });
    final created = Completer<InAppWebViewController>();
    var signedIn = false;
    var directoryLoads = 0;
    var signInLoads = 0;
    var agreementClicks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.unipus,
          entry: directory.replace(fragment: 'study-task-u1g2/u1'),
          store: store,
          environment: session.environment,
          onBrowserCreated: created.complete,
          interceptRequest: (request) async {
            final url = request.url.uriValue;
            if (url == directory) {
              directoryLoads++;
              return _page('''
                <button id="id-u1-tab" class="_tabActive">Unit 1</button>
                <a data-task-id="u1g2" href="$exercise">Task 2</a>
              ''');
            }
            if (url == exercise) {
              return signedIn
                  ? _page('<p id="ready">Required exercise</p>')
                  : _page('<script>location.replace("$signIn")</script>');
            }
            if (url == signIn) {
              signInLoads++;
              return _page('''
                <form id="pw-form">
                  <input name="username"><input name="password" type="password">
                </form>
                <div class="login-action">
                  <button class="btn btn-login" id="login" type="button">登录</button>
                  <div id="agreement"><label><input type="checkbox">我已阅读并同意</label></div>
                </div>
                <script>
                  let agreementClicks = 0;
                  const agreement = document.querySelector("#agreement input");
                  agreement.addEventListener("change", () => agreementClicks++);
                  document.querySelector("#login").onclick = () => {
                    if (document.querySelector("[name=username]").value === "student" &&
                        document.querySelector("[name=password]").value === "fixture-password" &&
                        agreement.checked) {
                      location.replace("$callback&agreementClicks=" + agreementClicks);
                    }
                  };
                </script>
              ''');
            }
            if (url.host == callback.host && url.path == callback.path) {
              signedIn = true;
              agreementClicks = int.parse(
                url.queryParameters['agreementClicks']!,
              );
              return _page(
                '<script>setTimeout(() => location.replace("$exercise"), 1200)</script>',
              );
            }
            return _page('');
          },
        ),
      ),
    );
    final browser = await created.future;
    Future<bool> waitForElement(String id) async {
      for (var attempt = 0; attempt < 150; attempt++) {
        await tester.pump(const Duration(milliseconds: 100));
        final found = parseWebValue(
          await browser.evaluateJavascript(
            source: '!!document.getElementById(${jsonEncode(id)})',
          ),
        );
        if (found == true &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty) {
          return true;
        }
      }
      return false;
    }

    expect(await waitForElement('ready'), isTrue);
    expect((await browser.getUrl())?.uriValue, exercise);
    expect(directoryLoads, 1);
    expect(signInLoads, 1);
    expect(agreementClicks, 1);
    expect(find.text('统一作答'), findsOneWidget);
    expect(find.text('此登录方式需要在应用内完成验证。'), findsNothing);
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
    var schoolButtonVisible = true;
    var startsInSchoolLogin = false;
    var schoolLogins = 0;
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
          final destination = startsInSchoolLogin
              ? 'https://sso.hkust-gz.edu.cn/Account/Login'
              : '/login/index.php';
          return _page('<script>location.href="$destination"</script>');
        }
        if (url.host == 'classviva.hkust-gz.edu.cn' &&
            url.path == '/admin/oauth2callback.php') {
          return _page('''
            <p>Completing school sign-in</p>
            <script>setTimeout(() => location.replace("/my/?passed=true"), 1500)</script>
          ''');
        }
        if (url.host == 'classviva.hkust-gz.edu.cn' &&
            url.path == '/login/index.php') {
          return _page('''
            <p id="loginerrormessage">Invalid login from the previous attempt</p>
            <a href="/auth/oauth2/login.php?id=1" ${schoolButtonVisible ? '' : 'hidden'}>School account</a>
            <form method="post">
              <input id="username" name="username">
              <input id="password" name="password" type="password">
              <button id="loginbtn" type="submit">Platform account</button>
            </form>
            <script>
              const username = document.getElementById("username");
              const password = document.getElementById("password");
              username.addEventListener("focusout", () => {
                setTimeout(() => { password.value = ""; }, 50);
              }, {once: true});
              document.querySelector("form").onsubmit = event => {
                event.preventDefault();
                if (["guest-student", "guest@hkust-gz.edu.cn"].includes(username.value) &&
                    password.value === "fixture-password") {
                  location.href = "/my/?passed=true";
                } else {
                  document.querySelector('#loginerrormessage').textContent = "Invalid login, please try again";
                }
              };
            </script>
          ''');
        }
        if (url.host == 'classviva.hkust-gz.edu.cn' &&
            url.path == '/auth/oauth2/login.php') {
          return _page(
            '<script>location.href="https://sso.hkust-gz.edu.cn/Account/Login"</script>',
          );
        }
        if (url.host == 'sso.hkust-gz.edu.cn') {
          schoolLogins++;
          return _page('''
            <form method="post">
              <input id="Username" name="Username" placeholder="without(@hkust-gz.edu.cn)">
              <input id="Password" name="Password" type="password">
              <input type="hidden" name="__RequestVerificationToken" value="csrf-fixture">
              <input id="RememberLogin" type="checkbox">
              <button type="button">Cancel</button>
              <button type="submit">Sign in</button>
            </form>
            <p class="validation-summary-errors" hidden>Invalid password</p>
            <script>
              document.querySelector("form").onsubmit = event => {
                event.preventDefault();
                if (document.getElementById("Username").value === "student" &&
                    document.getElementById("Password").value === "fixture-password" &&
                    document.getElementById("RememberLogin").checked &&
                    document.querySelector("[name=__RequestVerificationToken]").value === "csrf-fixture") {
                  location.href = "https://classviva.hkust-gz.edu.cn/admin/oauth2callback.php";
                } else {
                  document.querySelector('.validation-summary-errors').hidden = false;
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
                <input id="agreement" type="checkbox">
                我已阅读并同意
              </label>
              <button type="button" class="usso-login-btn">登 录</button>
            </form>
            <script>
              document.querySelector("button").onclick = () => {
                if (document.getElementById("username").value === "student" &&
                    document.getElementById("password").value === "fixture-password" &&
                    document.getElementById("agreement").checked) {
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
      final result = await login.ensure(site);
      expect(result.success, isTrue, reason: '${site.name}: ${result.message}');
      expect(
        landings[site],
        1,
        reason: '${site.name}: official landing reached',
      );
    }
    await store.saveCredentials(
      Site.classviva,
      const SiteCredentials('guest-student', 'fixture-password'),
    );
    final platformAccount = await login.ensure(Site.classviva);
    expect(platformAccount.success, isTrue, reason: platformAccount.message);
    expect(landings[Site.classviva], 2);
    await store.saveCredentials(
      Site.classviva,
      const SiteCredentials('guest-student', 'incorrect-password'),
    );
    final rejected = await login.ensure(Site.classviva);
    expect(rejected.message, contains('账号密码'));
    expect(landings[Site.classviva], 2);
    await store.saveCredentials(
      Site.classviva,
      const SiteCredentials('guest@hkust-gz.edu.cn', 'fixture-password'),
    );
    final recovered = await login.ensure(Site.classviva);
    expect(recovered.success, isTrue, reason: recovered.message);
    expect(landings[Site.classviva], 3);
    await store.saveCredentials(
      Site.classviva,
      const SiteCredentials(
        'guest@hkust-gz.edu.cn',
        'fixture-password',
        classvivaRoute: ClassvivaLoginRoute.platform,
      ),
    );
    expect(
      (await store.credentials(Site.classviva))?.classvivaRoute,
      ClassvivaLoginRoute.platform,
    );
    startsInSchoolLogin = true;
    final direct = await login.ensure(Site.classviva);
    expect(direct.success, isTrue, reason: direct.message);
    expect(landings[Site.classviva], 4);

    startsInSchoolLogin = false;
    schoolButtonVisible = false;
    final previousSchoolLogins = schoolLogins;
    await store.saveCredentials(
      Site.classviva,
      const SiteCredentials('guest@hkust-gz.edu.cn', 'fixture-password'),
    );
    final withoutSchoolButton = await login.ensure(Site.classviva);
    expect(
      withoutSchoolButton.success,
      isTrue,
      reason: withoutSchoolButton.message,
    );
    expect(landings[Site.classviva], 5);
    expect(schoolLogins, previousSchoolLogins);
  });

  testWidgets('U校园仅勾选登录表单，独立协议和动态码仍需验证', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-unipus-challenge-',
    );
    final store = StudyStore(supportDirectory: profile);
    await store.open();
    await store.saveCredentials(
      Site.unipus,
      const SiteCredentials('student', 'fixture-password'),
    );
    final session = await SchoolSession.open(profile);
    final created = Completer<InAppWebViewController>();
    final loaded = Completer<void>();
    final view = HeadlessInAppWebView(
      webViewEnvironment: session.environment,
      initialUrlRequest: URLRequest(
        url: WebUri('https://sso.unipus.cn/sso/login'),
      ),
      initialSettings: InAppWebViewSettings(useShouldInterceptRequest: true),
      shouldInterceptRequest: (_, _) async => _page('''
        <form id="pw-form">
          <input name="username"><input name="password" type="password">
        </form>
        <div class="login-action">
          <button type="button" class="btn-login" id="login">登录</button>
          <div id="agreement"><label><input type="checkbox">我已阅读并同意</label></div>
        </div>
        <section id="agreement-dialog" class="agreement-layer">
          <h2>服务协议与隐私政策</h2>
          <button type="button" onclick="window.consentClicks++">同意</button>
        </section>
        <script>
          window.consentClicks = 0;
          window.loginClicks = 0;
          document.querySelector("#login").onclick = () => {
            if (!document.querySelector("#agreement input").checked) return;
            window.loginClicks++;
            document.querySelector("#pw-form").hidden = true;
            document.body.insertAdjacentHTML("beforeend", '<input id="mfa-code">');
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
    Future<Object?> read(String source) async =>
        parseWebValue(await browser.evaluateJavascript(source: source));

    final consent = await SchoolLogin(store)
        .ensure(Site.unipus, browser: browser);
    expect(consent.verification, isTrue);
    expect(consent.message, contains('确认协议'));
    expect(await read('window.consentClicks'), 0);
    expect(
      await read('document.querySelector("#agreement input").checked'),
      isFalse,
    );
    await browser.evaluateJavascript(
      source: 'document.querySelector("#agreement-dialog").hidden = true;',
    );

    final login = SchoolLogin(store);
    final verification = await login.ensure(Site.unipus, browser: browser);
    expect(verification.verification, isTrue);
    expect(verification.message, contains('二次验证'));
    await login.ensure(Site.unipus, browser: browser);
    expect(await read('window.loginClicks'), 1);
    expect(await read('document.querySelector("#mfa-code").value'), isEmpty);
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
