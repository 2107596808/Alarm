import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/school_session.dart';

void registerSessionTests() {
  testWidgets('同步层从原生 WebView 读取受 URL 范围限制的 HttpOnly 会话', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-alarm-test-');
    final session = await SchoolSession.open(profile);
    final cookies = CookieManager.instance(
      webViewEnvironment: session.environment,
    );
    final school = Uri.https('study-session.invalid', '/school/start');
    final fixture = WebUri(school.toString());
    const name = 'StudyAlarmTestSession';
    const secret = 'test-session-token';
    addTearDown(() async {
      await cookies.deleteCookie(url: fixture, name: name, path: '/school');
    });

    expect(
      await cookies.setCookie(
        url: fixture,
        name: name,
        value: secret,
        isSecure: true,
        isHttpOnly: true,
        path: '/school',
      ),
      isTrue,
    );
    final authorized = await session.cookies(school);
    expect(
      authorized.singleWhere((cookie) => cookie.name == name).value,
      secret,
    );
    final otherPath = await session.cookies(school.replace(path: '/outside'));
    final otherHost = await session.cookies(
      school.replace(host: 'different-session.invalid'),
    );
    expect(otherPath.any((cookie) => cookie.name == name), isFalse);
    expect(otherHost.any((cookie) => cookie.name == name), isFalse);
  });
}
