import 'dart:async';
import 'dart:io' as io;

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'session_cookie.dart';
import 'sites.dart';
import 'study.dart';

class SchoolSession {
  SchoolSession._(this.environment, this.store)
    : _cookies = CookieManager.instance(webViewEnvironment: environment);

  final WebViewEnvironment? environment;
  final CookieManager _cookies;
  final StudyStore? store;
  final Map<String, SessionCookie> _saved = {};
  final Set<String> _pendingRestore = {};
  bool _backupReadable = true;
  Timer? _saveTimer;
  static const _webViewChannel = MethodChannel('study_alarm/web_view');

  Future<List<Cookie>> _read(Uri url) async {
    if (!io.Platform.isAndroid) {
      return _cookies.getCookies(url: WebUri('$url'));
    }
    final values = await _webViewChannel.invokeListMethod<String>(
      'readCookies',
      {'url': '$url'},
    );
    return [
      for (final header in values ?? const <String>[]) ?_parseCookie(header),
    ];
  }

  static Cookie? _parseCookie(String header) {
    try {
      final cookie = io.Cookie.fromSetCookieValue(header);
      return Cookie(
        name: cookie.name,
        value: cookie.value,
        domain: cookie.domain,
        path: cookie.path,
        expiresDate: _expiry(cookie),
        isSecure: cookie.secure,
        isHttpOnly: cookie.httpOnly,
        sameSite: HTTPCookieSameSitePolicy.fromNativeValue(
          cookie.sameSite?.name,
        ),
      );
    } on FormatException {
      return null;
    } on io.HttpException {
      return null;
    }
  }

  static int? _expiry(io.Cookie cookie) => cookie.maxAge == null
      ? cookie.expires?.millisecondsSinceEpoch
      : DateTime.now().millisecondsSinceEpoch + cookie.maxAge! * 1000;

  Future<bool> _write(
    Uri url,
    SessionCookie cookie, {
    bool delete = false,
  }) async {
    final domain = cookie.domain.startsWith('.') ? cookie.domain : null;
    if (io.Platform.isAndroid) {
      final expires = cookie.expires;
      final header = [
        '${cookie.name}=${delete ? '' : cookie.value}',
        'Path=${cookie.path}',
        if (domain != null) 'Domain=$domain',
        if (delete)
          'Max-Age=0'
        else if (expires != null)
          'Expires=${io.HttpDate.format(DateTime.fromMillisecondsSinceEpoch(expires, isUtc: true))}',
        if (cookie.secure) 'Secure',
        if (cookie.httpOnly) 'HttpOnly',
        if (cookie.sameSite != null) 'SameSite=${cookie.sameSite}',
      ].join('; ');
      return await _webViewChannel.invokeMethod<bool>('writeCookie', {
            'url': '$url',
            'header': header,
          }) ??
          false;
    }
    if (delete) {
      return _cookies.deleteCookie(
        url: WebUri('$url'),
        name: cookie.name,
        domain: domain,
        path: cookie.path,
      );
    }
    return _cookies.setCookie(
      url: WebUri('$url'),
      name: cookie.name,
      value: cookie.value,
      domain: domain,
      path: cookie.path,
      expiresDate: cookie.expires,
      isSecure: cookie.secure,
      isHttpOnly: cookie.httpOnly,
      sameSite: HTTPCookieSameSitePolicy.fromNativeValue(cookie.sameSite),
    );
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
    final List values;
    try {
      values = await store?.sessionCookies() ?? [];
    } catch (_) {
      _backupReadable = false;
      return;
    }
    _backupReadable = true;
    final cookies = values
        .whereType<Map>()
        .take(256)
        .map(SessionCookie.fromJson)
        .nonNulls
        .toList();
    for (final cookie in cookies) {
      _saved[cookie.key] = cookie;
      _pendingRestore.add(cookie.key);
    }
    for (final cookie in cookies) {
      try {
        final current = await _read(cookie.url);
        final existing = current
            .where(
              (value) =>
                  value.name == cookie.name &&
                  (value.path == null || value.path == cookie.path) &&
                  (value.domain == null || value.domain == cookie.domain),
            )
            .firstOrNull;
        if (existing != null) {
          _pendingRestore.remove(cookie.key);
          _remember(cookie.url, current);
        } else if (await _write(cookie.url, cookie)) {
          _pendingRestore.remove(cookie.key);
        }
      } catch (_) {}
    }
    try {
      await persist();
    } catch (_) {}
  }

  void _remember(Uri url, List<Cookie> values) {
    if (store == null || !Site.values.any((site) => site.permits(url))) return;
    _saved.removeWhere(
      (_, cookie) =>
          cookie.matches(url) &&
          !_pendingRestore.contains(cookie.key) &&
          !values.any(
            (value) =>
                (value.domain == null || value.path == null) &&
                value.name == cookie.name &&
                value.value == cookie.value,
          ),
    );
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
      if (cookie != null) {
        _pendingRestore.remove(cookie.key);
        _saved[cookie.key] = cookie;
      }
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () {
      unawaited(persist().catchError((Object _) {}));
    });
  }

  Future<void> persist() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (!_backupReadable) return;
    _saved.removeWhere((_, cookie) => cookie.expired);
    _pendingRestore.retainAll(_saved.keys.toSet());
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
      final path = value.path?.startsWith('/') == true
          ? value.path!
          : defaultPath;
      final domain = value.domain == null
          ? null
          : '.${value.domain!.replaceFirst(RegExp(r'^\.'), '').toLowerCase()}';
      final expires = _expiry(value);
      final delete =
          value.value.isEmpty ||
          expires != null && expires <= DateTime.now().millisecondsSinceEpoch;
      final cookie = SessionCookie.fromJson({
        'url': Uri.https(url.host, path).toString(),
        'name': value.name,
        'value': delete ? 'deleted' : value.value,
        'domain': domain ?? url.host,
        'path': path,
        'secure': value.secure,
        'httpOnly': value.httpOnly,
        'expires': delete ? null : expires,
        'sameSite': value.sameSite?.name,
      });
      if (cookie == null || !await _write(url, cookie, delete: delete)) {
        continue;
      }
      _pendingRestore.remove(cookie.key);
      if (delete) {
        _saved.remove(cookie.key);
      } else if (store != null) {
        _saved[cookie.key] = cookie;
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
