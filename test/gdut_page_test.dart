import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/gdut_api.dart';
import 'package:study_alarm/gdut_page.dart';
import 'package:study_alarm/gdut_task_controller.dart';
import 'package:study_alarm/gdut_task_preferences.dart';
import 'package:study_alarm/school_login.dart';
import 'package:study_alarm/school_session.dart';
import 'package:study_alarm/study.dart';

void main() {
  testWidgets('搜索可分页，离开选课页再打开能看到同一运行任务', (tester) async {
    tester.view.physicalSize = const Size(1100, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = _CourseClient();
    final tasks = GdutTaskController(client);
    addTearDown(tasks.dispose);
    final store = _TaskStore();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => GdutPage(
                    store: store,
                    session: _UnusedSession(),
                    login: SchoolLogin(store),
                    tasks: tasks,
                  ),
                ),
              ),
              child: const Text('打开选课'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开选课'));
    await tester.pumpAndSettle();
    expect(client.pages, [1]);

    await tester.enterText(
      find.widgetWithText(TextFormField, '搜索已加载课程'),
      '第二页',
    );
    await tester.pumpAndSettle();
    expect(find.text('已加载的课程中没有匹配项。'), findsOneWidget);
    await tester.tap(find.text('加载更多课程'));
    await tester.pumpAndSettle();
    expect(client.pages, [1, 2]);
    await tester.tap(find.widgetWithText(CheckboxListTile, '第二页课程'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始抢课（已选 1 门）'));
    await tester.pumpAndSettle();
    expect(client.selections, ['B']);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tasks.isRunning, isTrue);
    await tester.tap(find.text('打开选课'));
    await tester.pumpAndSettle();
    expect(find.text('选课任务进行中'), findsOneWidget);
    expect(find.text('第二页课程 · 待开始'), findsOneWidget);
    expect(find.text('停止任务'), findsOneWidget);
    expect(client.selections, ['B']);
    expect(client.pages, [1, 2]);

    client.submission.complete(GdutSelectStatus.success);
    await tester.pumpAndSettle();
    expect(find.text('选课任务已结束'), findsOneWidget);
    expect(find.text('已尝试 1 次，已确认 1 门'), findsOneWidget);
    expect(client.selections, ['B']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('建立定时任务时重新校时并提示失败后的本机时间', (tester) async {
    tester.view.physicalSize = const Size(1100, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = _CourseClient();
    final tasks = GdutTaskController(client);
    addTearDown(tasks.dispose);
    final store = _TaskStore(const GdutTaskPreferences(useServerTime: true));
    await tester.pumpWidget(
      MaterialApp(
        home: GdutPage(
          store: store,
          session: _UnusedSession(),
          login: SchoolLogin(store),
          tasks: tasks,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(client.probes, 1);
    await tester.tap(find.widgetWithText(CheckboxListTile, '第一页课程'));
    await tester.pumpAndSettle();
    final scheduled = DateTime.now().add(const Duration(hours: 1));
    final text = scheduled
        .toIso8601String()
        .split('.')
        .first
        .replaceFirst('T', ' ');
    await tester.enterText(
      find.widgetWithText(TextField, '定时开始（留空立即开始）'),
      text,
    );
    await tester.tap(find.text('开始抢课（已选 1 门）'));
    await tester.pumpAndSettle();
    expect(client.probes, 2);
    expect(client.selections, isEmpty);
    expect(
      tasks.grabber?.config.startAt?.toIso8601String().split('.').first,
      text.replaceFirst(' ', 'T'),
    );
    expect(find.textContaining('本次校时失败，已改用本机时间。'), findsWidgets);
    await tester.tap(find.text('停止任务'));
    await tester.pumpAndSettle();
    expect(client.selections, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _UnusedSession extends Fake implements SchoolSession {}

class _TaskStore extends StudyStore {
  _TaskStore([this.preferences = const GdutTaskPreferences()]);

  final GdutTaskPreferences preferences;

  @override
  Future<Object?> readLocalSettings(String name) async => preferences.toJson();
}

class _CourseClient extends Fake implements GdutClient {
  final pages = <int>[];
  final selections = <String>[];
  final submission = Completer<GdutSelectStatus>();
  int probes = 0;

  @override
  Future<(List<GdutCourse>, int)> listCourses({
    int page = 1,
    int rows = 50,
  }) async {
    pages.add(page);
    return (
      [
        GdutCourse.fromRow({
          'kcrwdm': page == 1 ? 'A' : 'B',
          'kcmc': page == 1 ? '第一页课程' : '第二页课程',
        }),
      ],
      2,
    );
  }

  @override
  Future<List<GdutCourse>> listSelected() async => [];

  @override
  Future<GdutPageProbe> probePage() async => GdutPageProbe(
    selectionOpen: true,
    serverOffset: ++probes == 1 ? 120 : null,
    rtt: 0.1,
  );

  @override
  Future<GdutSelectStatus> select(String kcrwdm, String kcmc) {
    selections.add(kcrwdm);
    return submission.future;
  }

  @override
  void close() {}
}
