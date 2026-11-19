import 'dart:io' as io;

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'sites.dart';

class SchoolSession {
  SchoolSession._(this.environment)
    : _cookies = CookieManager.instance(webViewEnvironment: environment);

  final WebViewEnvironment? environment;
  final CookieManager _cookies;

  static Future<SchoolSession> open(io.Directory directory) async {
    if (!io.Platform.isWindows) return SchoolSession._(null);
    if (await WebViewEnvironment.getAvailableVersion() == null) {
      throw const SiteProblem('需要 Microsoft Edge WebView2 Runtime 才能访问原站。');
    }
    final profile = io.Directory('${directory.path}/WebView');
    await profile.create(recursive: true);
    final environment = await WebViewEnvironment.create(
      settings: WebViewEnvironmentSettings(userDataFolder: profile.path),
    );
    return SchoolSession._(environment);
  }

  Future<List<io.Cookie>> cookies(Uri url) async {
    final values = await _cookies.getCookies(url: WebUri(url.toString()));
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
