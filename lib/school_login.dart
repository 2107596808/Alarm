import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'school_session.dart';
import 'sites.dart';
import 'study.dart';
import 'web_value.dart';

class LoginResult {
  const LoginResult(this.success, this.message, {this.disabled = false});
  final bool success;
  final String message;
  final bool disabled;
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
  }) async {
    final script = await _script;
    final arguments = jsonEncode({
      'site': site.name,
      'username': account.username,
      'password': account.password,
      'submitted': submitted.toList(),
      'prepared': prepared.toList(),
      'fillOnly': fillOnly,
      if (expectedPage != null)
        'expectedPage': '${expectedPage.origin}${expectedPage.path}',
    });
    final result = parseWebValue(
      await browser.evaluateJavascript(source: '($script)($arguments)'),
    );
    return result is Map ? result : {};
  }

  Future<LoginResult> ensure(Site site, {InAppWebViewController? browser}) =>
      _inFlight.putIfAbsent(site, () async {
        try {
          final account = await store.credentials(site);
          if (account == null || !account.autoLogin) {
            return const LoginResult(false, '请登录原站后同步。', disabled: true);
          }
          final previous = _failed[site];
          if (previous != null &&
              previous.account.username == account.username &&
              previous.account.password == account.password) {
            if (browser != null) await fill(site, browser);
            return previous.result;
          }
          final result = browser == null
              ? await _headless(site, account)
              : await _drive(site, account, browser);
          if (!result.success) {
            _failed[site] = (account: account, result: result);
          }
          return result;
        } catch (_) {
          return const LoginResult(false, '自动登录未完成，请打开原站检查账号或验证要求。');
        } finally {
          _inFlight.remove(site);
        }
      });

  void authenticated(Site site) => _failed.remove(site);

  Future<LoginResult> _headless(Site site, SiteCredentials account) async {
    final created = Completer<InAppWebViewController>();
    final loaded = Completer<void>();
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
          if (url != null && site.permits(url)) {
            await session?.checkpoint(current: url.uriValue, site: site);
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
        if (url != null && site.permits(url)) {
          await browser.loadUrl(urlRequest: URLRequest(url: url));
        }
        return false;
      },
    );
    try {
      await view.run();
      final browser = await created.future.timeout(const Duration(seconds: 15));
      await loaded.future.timeout(const Duration(seconds: 20));
      return await _drive(site, account, browser);
    } finally {
      await view.dispose();
    }
  }

  Future<LoginResult> _drive(
    Site site,
    SiteCredentials account,
    InAppWebViewController browser,
  ) async {
    final submitted = <String>{};
    final prepared = <String>{};
    Uri? previousContent;
    for (var attempt = 0; attempt < 60; attempt++) {
      final document = parseWebValue(
        await browser.evaluateJavascript(
          source: '''({
          url: location.href,
          ready: document.readyState === "complete" && !!document.body,
          password: [...document.querySelectorAll('input[type="password"]')]
            .some(field => !!field.getClientRects().length)
        })''',
        ),
      );
      final url = document is Map && document['url'] is String
          ? Uri.tryParse(document['url'])
          : null;
      if (url == null || url.scheme == 'about') {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        continue;
      }
      if (!site.permits(url)) {
        return const LoginResult(false, '请在原站完成登录验证。');
      }
      final intermediate =
          site == Site.classviva &&
          url.host == classvivaHost &&
          url.path.startsWith('/auth/');
      if (!isLoginUrl(site, url) && !intermediate) {
        final ready =
            document is Map &&
            document['ready'] == true &&
            document['password'] != true;
        if (ready && url == previousContent) {
          await session?.checkpoint(current: url, site: site);
          _failed.remove(site);
          return const LoginResult(true, '已自动登录');
        }
        previousContent = ready ? url : null;
      } else if (!intermediate) {
        previousContent = null;
        final result = await _step(
          site,
          browser,
          account,
          submitted,
          prepared: prepared,
          expectedPage: url,
        );
        final state = result['state'];
        if (state == 'prepared') {
          prepared.add(result['realm'] as String);
        } else if (state == 'submitted' || state == 'redirect') {
          submitted.add(result['realm'] as String);
        } else if (state == 'challenge') {
          return const LoginResult(false, '需要验证码或二次验证，请打开原站完成登录。');
        } else if (state == 'consent') {
          return const LoginResult(false, '请在 U校园登录页确认协议后完成登录。');
        } else if (state == 'failed') {
          return const LoginResult(false, '原站未接受自动登录，请检查已保存的账号密码。');
        } else if (state == 'unsupported') {
          return const LoginResult(false, '此登录方式需要在原站完成验证。');
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return const LoginResult(false, '自动登录等待超时，请打开原站检查。');
  }
}
