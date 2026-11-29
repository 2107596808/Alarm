import 'dart:io' show Directory;
import 'dart:io' as io show Cookie, SameSite;

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/school_session.dart';
import 'package:study_alarm/session_cookie.dart';
import 'package:study_alarm/study.dart';

void registerSessionTests() {
  testWidgets('迁移会话使用原生 Cookie 存储，已有会话不覆盖', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-portable-session-',
    );
    final store = StudyStore(supportDirectory: profile);
    await store.open();
    final session = await SchoolSession.open(profile, store: store);
    final address = Uri.https(
      'portable-session.chaoxing.com',
      '/fixture/lesson',
    );
    const name = 'StudyAlarmPortableFixture';
    SessionCookie entry(String value) => SessionCookie(
      url: address,
      name: name,
      value: value,
      domain: address.host,
      path: '/fixture',
      secure: true,
      httpOnly: true,
      sameSite: 'Lax',
    );
    addTearDown(() async {
      await session.receive(address, [
        io.Cookie(name, '')
          ..path = '/fixture'
          ..maxAge = 0,
      ]);
      await session.persist();
    });
    expect(
      await session.restorePortableSession(Site.chaoxing, [entry('restored')]),
      1,
    );
    expect(
      await session.restorePortableSession(Site.chaoxing, [
        entry('replacement'),
      ]),
      0,
    );
    expect(
      (await session.cookies(address))
          .singleWhere((cookie) => cookie.name == name)
          .value,
      'restored',
    );
    expect(
      (await store.sessionCookies()).whereType<Map>().singleWhere(
        (cookie) => cookie['name'] == name,
      )['httpOnly'],
      isTrue,
    );
  });

  testWidgets('重开恢复会话及安全属性，保留更新令牌且退出后不会恢复旧会话', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-session-restore-',
    );
    final store = StudyStore(
      supportDirectory: profile,
      storageKeyPrefix: 'session.${profile.path.hashCode}.',
    );
    await store.open();
    final session = await SchoolSession.open(profile, store: store);
    final sessions = [session];
    final manager = CookieManager.instance(
      webViewEnvironment: session.environment,
    );
    final address = Uri.https('study-session.chaoxing.com', '/school/work');
    final url = WebUri('$address');
    const sessionName = 'StudyAlarmSessionFixture';
    const persistentName = 'StudyAlarmPersistentFixture';
    final tomorrow = DateTime.now().toUtc().add(const Duration(days: 1));
    final expires = DateTime.utc(
      tomorrow.year,
      tomorrow.month,
      tomorrow.day,
      17,
      39,
    );
    final renewedExpiry = DateTime.utc(
      tomorrow.year,
      tomorrow.month,
      tomorrow.day + 1,
      12,
      30,
    );
    Future<void> clear() async {
      for (final name in [sessionName, persistentName]) {
        await manager.deleteCookie(url: url, name: name, path: '/school');
        await manager.deleteCookie(
          url: url,
          name: name,
          domain: '.study-session.chaoxing.com',
          path: '/school',
        );
      }
    }

    await clear();
    addTearDown(() async {
      for (final current in sessions) {
        await current.persist();
      }
      await clear();
      await store.saveSessionCookies([]);
    });
    await session.receive(address, [
      io.Cookie(sessionName, 'before-restart')
        ..path = '/school'
        ..secure = true
        ..httpOnly = true
        ..sameSite = io.SameSite.strict,
      io.Cookie(persistentName, 'before-restart')
        ..domain = address.host
        ..path = '/school'
        ..secure = true
        ..httpOnly = true
        ..sameSite = io.SameSite.strict
        ..expires = expires,
    ]);
    await session.checkpoint(current: address);
    final saved = (await store.sessionCookies()).whereType<Map>().toList();
    expect(
      saved.singleWhere((row) => row['name'] == sessionName)['expires'],
      isNull,
    );
    final persistent = saved.singleWhere(
      (row) => row['name'] == persistentName,
    );
    expect(
      persistent['expires'],
      closeTo(expires.millisecondsSinceEpoch, 2000),
    );
    expect(persistent['httpOnly'], isTrue);
    expect(persistent['secure'], isTrue);
    expect(persistent['sameSite'], 'Strict');
    await clear();
    final reopened = await SchoolSession.open(profile, store: store);
    sessions.add(reopened);
    final restored = await reopened.cookies(address);
    expect(
      restored.singleWhere((cookie) => cookie.name == sessionName).value,
      'before-restart',
    );
    expect(
      restored.singleWhere((cookie) => cookie.name == persistentName).value,
      'before-restart',
    );
    expect(
      (await reopened.cookies(address.replace(path: '/outside')))
          .any((cookie) => cookie.name == sessionName),
      isFalse,
    );
    final child = await reopened.cookies(
      address.replace(host: 'child.study-session.chaoxing.com'),
    );
    expect(child.any((cookie) => cookie.name == sessionName), isFalse);
    expect(child.any((cookie) => cookie.name == persistentName), isTrue);

    await reopened.receive(address, [
      io.Cookie(sessionName, 'renewed-by-server')
        ..path = '/school'
        ..secure = true
        ..httpOnly = true,
      io.Cookie(persistentName, 'renewed-persistent')
        ..domain = address.host
        ..path = '/school'
        ..secure = true
        ..httpOnly = true
        ..sameSite = io.SameSite.lax
        ..expires = expires
        ..maxAge = renewedExpiry.difference(DateTime.now()).inSeconds,
    ]);
    await reopened.checkpoint(current: address);
    expect(
      (await reopened.cookies(address))
          .singleWhere((cookie) => cookie.name == sessionName)
          .value,
      'renewed-by-server',
    );
    final renewed = (await store.sessionCookies()).whereType<Map>().singleWhere(
      (row) => row['name'] == persistentName,
    );
    expect(renewed['value'], 'renewed-persistent');
    expect(
      renewed['expires'],
      closeTo(renewedExpiry.millisecondsSinceEpoch, 2000),
    );
    expect(renewed['sameSite'], 'Lax');
    await reopened.receive(address, [
      io.Cookie(sessionName, '')
        ..path = '/school'
        ..maxAge = 0,
      io.Cookie(persistentName, 'old-value')
        ..domain = address.host
        ..path = '/school'
        ..secure = true
        ..httpOnly = true
        ..maxAge = 0,
    ]);
    await reopened.checkpoint(current: address);
    final afterLogout = await SchoolSession.open(profile, store: store);
    sessions.add(afterLogout);
    expect(
      (await afterLogout.cookies(address))
          .any((cookie) => [sessionName, persistentName].contains(cookie.name)),
      isFalse,
    );
    expect(
      (await store.sessionCookies()).whereType<Map>().any(
        (row) => [sessionName, persistentName].contains(row['name']),
      ),
      isFalse,
    );
  });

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
