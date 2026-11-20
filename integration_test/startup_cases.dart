import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/main.dart';
import 'package:study_alarm/settings.dart';
import 'package:study_alarm/sites.dart';
import 'package:study_alarm/study.dart';

const _pendingTitle = '练习一';
const _partialTitle = '练习二';
const _fullTitle = '练习三';
const _pendingNotice = '$_pendingTitle即将截止';
const _partialNotice = '$_partialTitle即将截止';
const _changeNotice = '测试课程 换教室';

void registerStartupTests() {
  testWidgets('启动自动同步课表和作业，显示新提醒并在重启后保留已读', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-startup-');
    final today = chinaTime(DateTime.now());
    final day = today.toIso8601String().substring(0, 10);
    final due = today
        .add(const Duration(hours: 6))
        .toIso8601String()
        .substring(0, 16)
        .replaceFirst('T', ' ');
    final fixture = _StartupFixture(today, due);
    final seed = StudyStore(supportDirectory: profile);
    final original = await seed.open();
    original.updateTimetable(
      Timetable('1', '测试学期', 22, {
        22: WeekSchedule(
          [day],
          [
            Lesson(
              sourceId: 'trial-lesson',
              courseId: 'test-course',
              title: '测试课程',
              date: day,
              periods: const [1, 2],
              room: '原教室',
              teacher: '',
            ),
          ],
        ),
      }),
      DateTime.now(),
    );
    await seed.save(original);

    Future<void> launch() async {
      await tester.pumpWidget(
        StudyApp(
          home: StudyHome(
            store: StudyStore(supportDirectory: profile),
            siteClient: fixture.connect,
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('无法初始化本地资料或内嵌浏览器。'), findsNothing);
    }

    final dialog = find.byType(AlertDialog);
    Finder notice(String title) =>
        find.descendant(of: dialog, matching: find.text(title));
    Future<void> show() async {
      await _tap(tester, find.byTooltip('提醒'));
      expect(notice(_pendingNotice), findsOneWidget);
      expect(notice(_partialNotice), findsOneWidget);
      expect(notice(_changeNotice), findsOneWidget);
      expect(notice('$_fullTitle即将截止'), findsNothing);
    }

    await launch();
    expect(fixture.started, containsAll(Site.values));
    await show();
    await _tap(tester, find.text('全部已读'));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    fixture.started.clear();
    await launch();
    expect(fixture.started, containsAll(Site.values));
    await show();
    expect(find.text('全部已读'), findsNothing);
    await _tap(tester, find.text('关闭'));
    await tester.pumpWidget(const SizedBox.shrink());
    final restored = await StudyStore(supportDirectory: profile).open();
    expect(restored.notices, hasLength(3));
    expect(restored.unread, isEmpty);
    expect(restored.timetable!.weeks[22]!.lessons.single.room, '新教室');
    expect(
      restored.work.values.where((work) => work.below).single.title,
      _partialTitle,
    );
  });

  testWidgets('三个平台的账号和 AI 配置各自保存，重新打开后仍可读取', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-settings-');
    StudyStore store() => StudyStore(
      supportDirectory: profile,
      storageKeyPrefix:
          'integration.${profile.uri.pathSegments.where((part) => part.isNotEmpty).last}.',
    );
    final reader = store();
    addTearDown(() async {
      for (final site in Site.values) {
        await reader.saveCredentials(site, null);
      }
      await reader.saveAi(null);
    });
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <String>[];
    server.listen((request) async {
      requests.add(await utf8.decoder.bind(request).join());
      request.response.write(
        '{"choices":[{"message":{"content":"[{\\"id\\":1,\\"answer\\":\\"5\\"}]"}}]}',
      );
      await request.response.close();
    });
    final baseUrl = 'http://127.0.0.1:${server.port}';
    final fixture = _StartupFixture(DateTime.now(), '');

    Future<void> launch() async {
      await tester.pumpWidget(
        StudyApp(
          home: StudyHome(store: store(), siteClient: fixture.connect),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
    }

    Finder field(String label) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == label,
    );
    Future<void> openAccount(Site site) async {
      await _tap(
        tester,
        find.descendant(
          of: find.ancestor(
            of: find.text(site.title),
            matching: find.byType(Panel),
          ),
          matching: find.text('账号密码'),
        ),
      );
      await _waitFor(
        tester,
        () => field('账号').evaluate().isNotEmpty,
        '${site.title}账号窗口',
      );
    }

    Future<void> openAiSettings() async {
      await _tap(tester, find.byIcon(Shelf.ai.icon));
      await _waitFor(tester, () {
        final address = field('服务地址').evaluate().singleOrNull?.widget;
        return address is TextField && address.enabled == true;
      }, 'AI 配置读取完成');
    }

    await launch();
    await _tap(tester, find.byIcon(Shelf.platforms.icon));
    for (final site in Site.values) {
      await openAccount(site);
      await tester.enterText(field('账号'), 'student-${site.name}');
      await tester.enterText(field('密码'), 'test-password-${site.name}');
      await _tap(tester, find.text('在此设备记住账号和密码'));
      if (site == Site.classviva) {
        await _tap(tester, find.text('自动登录'));
      }
      await _tap(tester, find.text('保存'));
      await _waitFor(
        tester,
        () => find.byType(AlertDialog).evaluate().isEmpty,
        '${site.title}账号保存完成',
      );
      final saved = await reader.credentials(site);
      expect(saved?.username, 'student-${site.name}');
      expect(saved?.password, 'test-password-${site.name}');
      expect(saved?.autoLogin, site != Site.classviva);
    }

    await openAiSettings();
    await tester.enterText(field('服务地址'), baseUrl);
    await tester.enterText(field('模型名称'), 'test-model');
    await tester.enterText(field('API Key'), 'test-ai-key');
    await _tap(tester, find.text('测试连接'));
    await _waitFor(
      tester,
      () => find.text('连接和文字答题测试通过。').evaluate().isNotEmpty,
      'AI 文字答题连接成功',
    );
    expect(requests.single, contains('2 + 3'));
    expect(requests.single, isNot(contains('test-password')));
    await _tap(tester, find.text('模型支持图片输入'));
    await _tap(tester, find.text('Reasoning mode'));
    await _tap(tester, find.text('保存 AI 配置'));
    await _waitFor(
      tester,
      () => find.text('AI 配置已保存到本机。').evaluate().isNotEmpty,
      'AI 配置保存完成',
    );
    final savedAi = await reader.aiSettings();
    expect(savedAi?.baseUrl, baseUrl);
    expect(savedAi?.model, 'test-model');
    expect(savedAi?.apiKey, 'test-ai-key');
    expect(savedAi?.vision, isTrue);
    expect(savedAi?.reasoning, ReasoningLevel.medium);
    expect(find.text('Reasoning effort'), findsOneWidget);
    expect(find.text('medium'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await launch();
    await _tap(tester, find.byIcon(Shelf.platforms.icon));
    for (final site in Site.values) {
      await openAccount(site);
      expect(
        tester.widget<TextField>(field('账号')).controller!.text,
        'student-${site.name}',
      );
      expect(tester.widget<TextField>(field('密码')).controller!.text, isEmpty);
      expect(
        tester
            .widget<SwitchListTile>(
              find.ancestor(
                of: find.text('自动登录'),
                matching: find.byType(SwitchListTile),
              ),
            )
            .value,
        site != Site.classviva,
      );
      await _tap(tester, find.text('取消'));
    }
    await openAiSettings();
    expect(tester.widget<TextField>(field('服务地址')).controller!.text, baseUrl);
    expect(
      tester.widget<TextField>(field('模型名称')).controller!.text,
      'test-model',
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.ancestor(
              of: find.text('模型支持图片输入'),
              matching: find.byType(SwitchListTile),
            ),
          )
          .value,
      isTrue,
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.ancestor(
              of: find.text('Reasoning mode'),
              matching: find.byType(SwitchListTile),
            ),
          )
          .value,
      isTrue,
    );
    expect(find.text('Reasoning effort'), findsOneWidget);
    expect(find.text('medium'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition,
  String description,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (condition()) {
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      return;
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
  fail('未看到 $description');
}

class _StartupFixture {
  _StartupFixture(this.day, this.due);

  final DateTime day;
  final String due;
  final started = <Site>{};

  SiteHttp connect(Site site, ReadCookies cookies) {
    started.add(site);
    return _FixtureSite(site, cookies, this);
  }
}

class _FixtureSite extends SiteHttp {
  _FixtureSite(super.site, super.readCookies, this.fixture);

  final _StartupFixture fixture;

  @override
  Future<SitePage> fetch(
    Uri url, {
    Uri? from,
    Map<String, String>? form,
    Object? readQuery,
  }) async {
    final page = switch (url.path) {
      '/xsgrkbcx!getXsgrbkList.action' =>
        '<select id="xnxqdm"><option selected value="1">测试学期</option></select>'
            '<script>var val = "" || "22";</script>',
      '/xsgrkbcx!getKbRq.action' => jsonEncode([
        [
          {
            'dgksdm': 'trial-lesson',
            'jxbdm': 'test-course',
            'kcmc': '测试课程',
            'xq': '1',
            'jcdm2': '1,2',
            'jxcdmc': '新教室',
          },
        ],
        [
          for (var offset = 0; offset < 7; offset++)
            {
              'xqmc': '${offset + 1}',
              'rq': fixture.day
                  .add(Duration(days: offset))
                  .toIso8601String()
                  .substring(0, 10),
            },
        ],
      ]),
      '/my/' =>
        '<body id="page-my-index">'
            '<div data-region="myoverview"></div>'
            '<script>var config = {"sesskey":"fixture"};</script></body>',
      '/lib/ajax/service.php' =>
        '[{"error":false,"data":{"courses":[{"id":10,"fullname":"高等数学"}]}}]',
      '/course/view.php' =>
        '<body id="page-course-view-test"><main role="main">'
            '<div class="activity"><a href="/mod/quiz/view.php?id=11">$_pendingTitle</a></div>'
            '<div class="activity"><a href="/mod/quiz/view.php?id=12">$_partialTitle</a></div>'
            '<div class="activity"><a href="/mod/quiz/view.php?id=13">$_fullTitle</a></div>'
            '</main></body>',
      '/mod/quiz/view.php' =>
        '<body id="page-mod-quiz-view"><main role="main">'
            '<div data-region="activity-dates"><strong>Closes:</strong> ${fixture.due}</div>'
            '${switch (url.queryParameters['id']) {
              '11' => '<form action="/mod/quiz/startattempt.php"><button>现在试答测验</button></form>',
              '12' => '<h3>最高分: 7.00/8.00。</h3>',
              _ => '<h3>最高分: 8.00/8.00。</h3>',
            }}</main></body>',
      '/visit/interaction' ||
      '/mooc-ans/visit/courselistdata' => '<div id="courseList"></div>',
      _ => throw StateError('No fixture for ${url.path}'),
    };
    return SitePage(url, page);
  }
}
