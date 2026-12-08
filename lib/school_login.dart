import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'school_session.dart';
import 'sites.dart';
import 'study.dart';
import 'web_value.dart';

class LoginResult {
  const LoginResult(
    this.success,
    this.message, {
    this.disabled = false,
    this.verification = false,
  });
  final bool success;
  final String message;
  final bool disabled;
  final bool verification;
}

class SchoolLogin {
  SchoolLogin(
    this.store, {
    this.session,
    this.environment,
    this.interceptRequest,
  });
  final StudyStore store;
  final SchoolSession? session;
  final WebViewEnvironment? environment;
  final Future<WebResourceResponse?> Function(WebResourceRequest)?
  interceptRequest;
  final _inFlight = <Site, Future<LoginResult>>{};
  final _failed = <Site, ({SiteCredentials account, LoginResult result})>{};
  final _verification = <Site, ({SiteCredentials account, DateTime until})>{};
  static const _nativeTimeout = Duration(seconds: 10);
  static const _cancelled = LoginResult(false, '已取消自动登录。');
  late final _script = rootBundle.loadString('assets/login.js');

  Future<bool> fill(Site site, InAppWebViewController browser) async {
    final account = await store.credentials(site);
    if (account == null) return false;
    for (var attempt = 0; attempt < 12; attempt++) {
      final value = await _step(site, browser, account, {}, fillOnly: true);
      if (value['state'] == 'filled') return true;
      if (value['state'] != 'waiting') return false;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  Future<Map> _step(
    Site site,
    InAppWebViewController browser,
    SiteCredentials account,
    Set<String> submitted, {
    Set<String> prepared = const {},
    bool fillOnly = false,
    Uri? expectedPage,
    ClassvivaLoginRoute? route,
  }) async {
    final script = await _script;
    final arguments = jsonEncode({
      'site': site.name,
      'username': account.username,
      'password': account.password,
      'submitted': submitted.toList(),
      'prepared': prepared.toList(),
      'fillOnly': fillOnly,
      if (site == Site.classviva)
        'classvivaRoute': (route ?? account.classvivaRoute).name,
      if (expectedPage != null)
        'expectedPage': '${expectedPage.origin}${expectedPage.path}',
    });
    final result = parseWebValue(
      await browser
          .evaluateJavascript(source: '($script)($arguments)')
          .timeout(_nativeTimeout),
    );
    return result is Map ? result : {};
  }

  Future<LoginResult> ensure(
    Site site, {
    InAppWebViewController? browser,
    bool retry = false,
    bool Function()? isCurrent,
  }) async {
    if (isCurrent?.call() == false) return _cancelled;
    final pending = _inFlight[site];
    if (pending != null) {
      final result = await pending;
      if (result != _cancelled) return result;
      return ensure(site, browser: browser, retry: retry, isCurrent: isCurrent);
    }
    return _inFlight.putIfAbsent(site, () async {
      try {
        final account = await store.credentials(site).timeout(_nativeTimeout);
        if (isCurrent?.call() == false) return _cancelled;
        if (account == null || !account.autoLogin) {
          return const LoginResult(false, '请在应用内登录后同步。', disabled: true);
        }
        if (retry) _failed.remove(site);
        final previous = _failed[site];
        final challenge = _verification[site];
        if (challenge != null &&
            challenge.account.username == account.username &&
            challenge.account.password == account.password &&
            challenge.account.classvivaRoute == account.classvivaRoute &&
            challenge.until.isAfter(DateTime.now())) {
          if (browser != null) await fill(site, browser);
          return const LoginResult(
            false,
            '请先在应用内完成平台要求的验证。',
            verification: true,
          );
        }
        if (previous != null &&
            previous.account.username == account.username &&
            previous.account.password == account.password &&
            previous.account.classvivaRoute == account.classvivaRoute) {
          if (browser != null) await fill(site, browser);
          return previous.result;
        }
        final result = browser == null
            ? await _headless(site, account, isCurrent)
            : await _drive(site, account, browser, isCurrent);
        if (isCurrent?.call() == false) return _cancelled;
        if (!result.success) {
          if (result.verification &&
              (site != Site.classviva || result == _challengeRequired)) {
            _verification[site] = (
              account: account,
              until: DateTime.now().add(const Duration(minutes: 10)),
            );
          } else if (result.message == _invalidCredentials.message) {
            _failed[site] = (account: account, result: result);
          }
        }
        return result;
      } on TimeoutException {
        if (isCurrent?.call() == false) return _cancelled;
        return const LoginResult(false, '自动登录等待超时，请在应用内检查登录状态。');
      } catch (_) {
        if (isCurrent?.call() == false) return _cancelled;
        return const LoginResult(false, '自动登录未完成，请在应用内检查账号或验证要求。');
      } finally {
        _inFlight.remove(site);
      }
    });
  }

  void authenticated(Site site) {
    _failed.remove(site);
    _verification.remove(site);
  }

  static const _invalidCredentials = LoginResult(
    false,
    '平台未接受自动登录，请检查已保存的账号密码。',
  );

  static const _challengeRequired = LoginResult(
    false,
    '需要验证码或二次验证，请在应用内完成登录。',
    verification: true,
  );
  static const _consentRequired = LoginResult(
    false,
    '请在 U校园登录页确认协议后完成登录。',
    verification: true,
  );
  static final _classvivaPlatformLogin = WebUri(
    'https://$classvivaHost/login/index.php',
  );

  bool _signInRedirect(Site site, Uri url) =>
      (site == Site.classviva &&
          (url.host == 'idp.ust.hk' ||
              url.host == classvivaHost &&
                  (url.path.startsWith('/auth/') ||
                      url.path == '/admin/oauth2callback.php'))) ||
      (site == Site.unipus &&
          url.host == 'ucontent.unipus.cn' &&
          url.path.startsWith('/cas-auth/login'));

  Future<Map> _readPage(InAppWebViewController browser) async {
    final document = parseWebValue(
      await browser
          .evaluateJavascript(
            source: '''JSON.stringify({
          url: location.href,
          ready: document.readyState === "complete" && !!document.body &&
            !document.querySelector("#main-frame-error, #interstitial-wrapper"),
          password: [...document.querySelectorAll('input[type="password"]')]
            .some(field => !!field.getClientRects().length)
        })''',
          )
          .timeout(_nativeTimeout),
    );
    return document is Map ? document : const {};
  }

  Future<bool> finishVerification(
    Site site,
    InAppWebViewController browser,
    Uri page,
  ) async {
    if (!site.permits(page) ||
        isLoginUrl(site, page) ||
        _signInRedirect(site, page)) {
      return false;
    }
    final document = await _readPage(browser);
    if (document['url'] != '$page' ||
        document['ready'] != true ||
        document['password'] == true) {
      return false;
    }
    await session?.checkpoint(current: page, site: site);
    authenticated(site);
    return true;
  }

  Future<LoginResult> _headless(
    Site site,
    SiteCredentials account,
    bool Function()? isCurrent,
  ) async {
    final created = Completer<InAppWebViewController>();
    final loaded = Completer<void>();
    var active = true;
    bool current() => active && isCurrent?.call() != false;
    final view = HeadlessInAppWebView(
      webViewEnvironment: session?.environment ?? environment,
      initialUrlRequest: URLRequest(url: WebUri(site.entry)),
      initialSettings: InAppWebViewSettings(
        userAgent: schoolUserAgent,
        allowFileAccess: false,
        allowContentAccess: false,
        saveFormData: false,
        useShouldOverrideUrlLoading: true,
        useShouldInterceptRequest: interceptRequest != null,
        supportMultipleWindows: true,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
      ),
      onWebViewCreated: created.complete,
      onPermissionRequest: (_, request) async => PermissionResponse(
        resources: request.resources,
        action: PermissionResponseAction.DENY,
      ),
      shouldInterceptRequest: interceptRequest == null
          ? null
          : (_, request) => interceptRequest!(request),
      onLoadStop: (_, url) async {
        try {
          if (current() && url != null && site.permits(url)) {
            await session
                ?.checkpoint(
                  current: url.uriValue,
                  site: site,
                  isCurrent: current,
                )
                .timeout(_nativeTimeout);
          }
        } catch (_) {}
        if (!loaded.isCompleted) loaded.complete();
      },
      onReceivedError: (_, request, error) {
        if (request.isForMainFrame == true &&
            error.type != WebResourceErrorType.CONNECTION_ABORTED &&
            !loaded.isCompleted) {
          loaded.completeError(StateError('login page did not load'));
        }
      },
      shouldOverrideUrlLoading: (_, request) async =>
          request.isForMainFrame != true ||
              request.request.url != null && site.permits(request.request.url!)
          ? NavigationActionPolicy.ALLOW
          : NavigationActionPolicy.CANCEL,
      onCreateWindow: (browser, request) async {
        final url = request.request.url;
        if (current() && url != null && site.permits(url)) {
          await browser
              .loadUrl(urlRequest: URLRequest(url: url))
              .timeout(_nativeTimeout);
        }
        return false;
      },
    );
    try {
      await view.run().timeout(_nativeTimeout);
      final browser = await created.future.timeout(const Duration(seconds: 15));
      if (!current()) return _cancelled;
      await loaded.future.timeout(const Duration(seconds: 20));
      return await _drive(site, account, browser, current);
    } finally {
      active = false;
      try {
        await view.dispose().timeout(_nativeTimeout);
      } catch (_) {}
    }
  }

  Future<LoginResult> _drive(
    Site site,
    SiteCredentials account,
    InAppWebViewController browser,
    bool Function()? isCurrent,
  ) async {
    final submitted = <String>{};
    final prepared = <String>{};
    var route = account.classvivaRoute;
    Uri? previousContent;
    var openedPlatformLogin = false;
    Uri? unsupportedPage;
    Duration? unsupportedSince;
    final timer = Stopwatch()..start();
    while (timer.elapsed < const Duration(seconds: 40)) {
      if (isCurrent?.call() == false) return _cancelled;
      final document = await _readPage(browser);
      if (isCurrent?.call() == false) return _cancelled;
      final url = document['url'] is String
          ? Uri.tryParse(document['url'])
          : null;
      if (url == null || url.scheme == 'about') {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        continue;
      }
      if (!site.permits(url)) {
        return const LoginResult(
          false,
          '登录跳转需要在应用内完成，请继续等待页面完成认证。',
          verification: true,
        );
      }
      if (site == Site.classviva &&
          route == ClassvivaLoginRoute.platform &&
          url.host != classvivaHost &&
          !openedPlatformLogin) {
        openedPlatformLogin = true;
        await browser
            .loadUrl(urlRequest: URLRequest(url: _classvivaPlatformLogin))
            .timeout(_nativeTimeout);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        continue;
      }
      if (unsupportedPage != url) {
        unsupportedPage = url;
        unsupportedSince = null;
      }
      if (_signInRedirect(site, url)) {
        previousContent = null;
      } else if (!isLoginUrl(site, url)) {
        final ready = document['ready'] == true && document['password'] != true;
        if (ready && url == previousContent) {
          await session
              ?.checkpoint(current: url, site: site, isCurrent: isCurrent)
              .timeout(_nativeTimeout);
          if (isCurrent?.call() == false) return _cancelled;
          authenticated(site);
          return const LoginResult(true, '已自动登录');
        }
        previousContent = ready ? url : null;
      } else {
        previousContent = null;
        final result = await _step(
          site,
          browser,
          account,
          submitted,
          prepared: prepared,
          expectedPage: url,
          route: route,
        );
        final state = result['state'];
        if (state != 'unsupported') unsupportedSince = null;
        if (state == 'prepared') {
          prepared.add(result['realm'] as String);
        } else if (state == 'submitted' || state == 'redirect') {
          submitted.add(result['realm'] as String);
        } else if (state == 'challenge') {
          return _challengeRequired;
        } else if (state == 'consent') {
          return _consentRequired;
        } else if (state == 'formChanged') {
          return const LoginResult(
            false,
            'Classviva 登录表单在提交前被重置，请在应用内登录。',
            verification: true,
          );
        } else if (state == 'failed') {
          if (site == Site.classviva &&
              route == ClassvivaLoginRoute.automatic &&
              url.host == 'sso.hkust-gz.edu.cn' &&
              result['allowPlatformFallback'] == true) {
            route = ClassvivaLoginRoute.platform;
            openedPlatformLogin = true;
            await browser
                .loadUrl(urlRequest: URLRequest(url: _classvivaPlatformLogin))
                .timeout(_nativeTimeout);
            await Future<void>.delayed(const Duration(milliseconds: 500));
            continue;
          }
          return _invalidCredentials;
        } else if (state == 'unsupported') {
          if (site == Site.classviva) {
            unsupportedSince ??= timer.elapsed;
            if (document['ready'] != true ||
                timer.elapsed - unsupportedSince < const Duration(seconds: 2)) {
              await Future<void>.delayed(const Duration(milliseconds: 500));
              continue;
            }
          }
          return const LoginResult(
            false,
            '当前登录页面需要在应用内完成验证。',
            verification: true,
          );
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return const LoginResult(
      false,
      '自动登录等待超时，请在应用内检查登录状态。',
      verification: true,
    );
  }
}
