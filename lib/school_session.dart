import 'dart:async';
import 'dart:io' as io;

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter/services.dart';

import 'sites.dart';
import 'session_cookie.dart';
import 'study.dart';

class SchoolSession {
  SchoolSession._(this.environment, this.store)
    : _cookies = CookieManager.instance(webViewEnvironment: environment);

  final WebViewEnvironment? environment;
  final CookieManager _cookies;
  final StudyStore? store;
  final Map<String, SessionCookie> _saved = {};
  Timer? _saveTimer;

  Future<List<Cookie>> _read(Uri url) async {
    if (!io.Platform.isAndroid) {
      return _cookies.getCookies(url: WebUri('$url'));
    }
    final values = await const MethodChannel(
      'com.pichillilorenzo/flutter_inappwebview_cookiemanager',
    ).invokeMethod<List>('getCookies', {'url': '$url'});
    return [
      for (final value in (values ?? []).whereType<Map>())
        if (value['name'] is String)
          Cookie(
            name: value['name'],
            value: value['value'],
            domain: value['domain'],
            path: value['path'],
            expiresDate: value['expiresDate'],
            isSessionOnly: value['isSessionOnly'],
            isSecure: value['isSecure'],
            isHttpOnly: value['isHttpOnly'],
            sameSite: switch ('${value['sameSite']}'.toLowerCase()) {
              'strict' => HTTPCookieSameSitePolicy.STRICT,
              'lax' => HTTPCookieSameSitePolicy.LAX,
              'none' => HTTPCookieSameSitePolicy.NONE,
              _ => null,
            },
          ),
    ];
  }

  static Future<SchoolSession> open(
    io.Directory directory, {
    StudyStore? store,
  }) async {
    WebViewEnvironment? environment;
    if (io.Platform.isWindows) {
      if (await WebViewEnvironment.getAvailableVersion() == null) {
        throw const SiteProblem('需要 Microsoft Edge WebView2 Runtime 才能访问原站。');
      }
      final profile = io.Directory('${directory.path}/WebView');
      await profile.create(recursive: true);
      environment = await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(userDataFolder: profile.path),
      );
    }
    final session = SchoolSession._(environment, store);
    await session.restore();
    return session;
  }

  Future<void> restore() async {
    final values = await store?.sessionCookies() ?? [];
    for (final row in values.whereType<Map>().take(256)) {
      final cookie = SessionCookie.fromJson(row);
      if (cookie == null) continue;
      final current = await _read(cookie.url);
      final exists = current.any(
        (value) =>
            value.name == cookie.name &&
            (value.path == null || value.path == cookie.path) &&
            (value.domain == null || value.domain == cookie.domain),
      );
      if (!exists) {
        await _cookies.setCookie(
          url: WebUri('${cookie.url}'),
          name: cookie.name,
          value: cookie.value,
          domain: cookie.domain.startsWith('.') ? cookie.domain : null,
          path: cookie.path,
          expiresDate: cookie.expires,
          isSecure: cookie.secure,
          isHttpOnly: cookie.httpOnly,
          sameSite: HTTPCookieSameSitePolicy.fromNativeValue(cookie.sameSite),
        );
        _saved[cookie.key] = cookie;
      } else {
        _remember(cookie.url, current);
      }
    }
    await persist();
  }

  void _remember(Uri url, List<Cookie> values) {
    if (store == null || !Site.values.any((site) => site.permits(url))) return;
    _saved.removeWhere((_, cookie) => cookie.matches(url));
    for (final value in values) {
      if (value.domain == null || value.path == null) continue;
      final expires = value.expiresDate;
      final cookie = SessionCookie.fromJson({
        'url': Uri.https(url.host, value.path!).toString(),
        'name': value.name,
        'value': '${value.value}',
        'domain': value.domain,
        'path': value.path,
        'secure': value.isSecure ?? true,
        'httpOnly': value.isHttpOnly ?? true,
        'sameSite': value.sameSite?.toNativeValue(),
        'expires': value.isSessionOnly == true || expires == null || expires < 0
            ? null
            : io.Platform.isWindows
            ? expires * 1000
            : expires,
      });
      if (cookie != null) _saved[cookie.key] = cookie;
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () {
      unawaited(persist().catchError((Object _) {}));
    });
  }

  Future<void> persist() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    _saved.removeWhere((_, cookie) => cookie.expired);
    await store?.saveSessionCookies([
      for (final cookie in _saved.values.take(256)) cookie.toJson(),
    ]);
  }

  Future<void> checkpoint({Uri? current, Site? site}) async {
    if (store == null) return;
    final targets = <String, Uri>{
      for (final cookie in _saved.values)
        if (site == null || cookie.site == site)
          cookie.url.toString(): cookie.url,
      if (current != null && Site.values.any((site) => site.permits(current)))
        Uri.https(current.host, current.path).toString(): Uri.https(
          current.host,
          current.path,
        ),
    };
    for (final url in targets.values) {
      _remember(url, await _read(url));
    }
    await persist();
  }

  Future<void> receive(Uri url, List<io.Cookie> values) async {
    if (!Site.values.any((site) => site.permits(url))) return;
    for (final value in values) {
      final separator = url.path.lastIndexOf('/');
      final defaultPath = separator <= 0
          ? '/'
          : url.path.substring(0, separator);
      final path = value.path ?? defaultPath;
      final domain = value.domain == null
          ? null
          : '.${value.domain!.replaceFirst(RegExp(r'^\.'), '')}';
      final expires = value.maxAge != null
          ? DateTime.now().millisecondsSinceEpoch + value.maxAge! * 1000
          : value.expires?.millisecondsSinceEpoch;
      final candidate = {
        'url': Uri.https(url.host, path).toString(),
        'name': value.name,
        'value': value.value,
        'domain': domain ?? url.host,
        'path': path,
        'secure': value.secure,
        'httpOnly': value.httpOnly,
        'expires': expires,
      };
      final valid = SessionCookie.fromJson({
        ...candidate,
        'value': value.value.isEmpty ? 'deleted' : value.value,
        'expires': null,
      });
      if (valid == null) continue;
      if (value.value.isEmpty ||
          expires != null && expires <= DateTime.now().millisecondsSinceEpoch) {
        await _cookies.deleteCookie(
          url: WebUri('$url'),
          name: value.name,
          domain: domain,
          path: path,
        );
      } else {
        await _cookies.setCookie(
          url: WebUri('$url'),
          name: value.name,
          value: value.value,
          domain: domain,
          path: path,
          expiresDate: expires,
          isSecure: value.secure,
          isHttpOnly: value.httpOnly,
          sameSite: switch (value.sameSite) {
            io.SameSite.lax => HTTPCookieSameSitePolicy.LAX,
            io.SameSite.strict => HTTPCookieSameSitePolicy.STRICT,
            io.SameSite.none => HTTPCookieSameSitePolicy.NONE,
            _ => null,
          },
        );
      }
    }
    _remember(url, await _read(url));
  }

  Future<List<io.Cookie>> cookies(Uri url) async {
    final values = await _read(url);
    _remember(url, values);
    final results = <io.Cookie>[];
    for (final value in values) {
      try {
        results.add(io.Cookie(value.name, '${value.value}'));
      } on FormatException {
        continue;
      }
    }
    return results;
  }
}
