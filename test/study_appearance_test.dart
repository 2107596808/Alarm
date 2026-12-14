import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/main.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/study_appearance.dart';
import 'package:study_alarm/study_ui.dart';
import 'package:study_alarm/settings.dart';

void main() {
  testWidgets('作业定位今天：无当天作业时落在昨天与明天之间', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(StudyApp(home: StudyHome(store: _LoadingStore())));
    final dynamic home = tester.state(find.byType(StudyHome));
    final now = DateTime.now();
    for (var i = -12; i <= 12; i++) {
      if (i == 0) continue;
      final w = Work(
        id: 'd$i',
        site: Site.unipus,
        title: '作业编号$i',
        course: '英语',
        state: WorkState.pending,
        due: now.add(Duration(days: i)),
      );
      home.data.work[w.key] = w;
    }
    await tester.tap(find.text('作业'));
    await tester.pump();
    final marker = find.textContaining('今天 · ');
    expect(tester.getTopLeft(marker).dy, greaterThan(760));
    await tester.tap(find.byTooltip('定位到今天'));
    await tester.pump(); // Rebuild the date marker.
    await tester.pump(); // Start scrolling after layout.
    await tester.pump(const Duration(milliseconds: 500));
    final y = tester.getTopLeft(marker).dy;
    expect(y, inInclusiveRange(60, 650));
    expect(tester.getTopLeft(find.text('作业编号-1')).dy, lessThan(y));
    expect(tester.getTopLeft(find.text('作业编号1')).dy, greaterThan(y));
  });

  testWidgets('U校园单元目录按状态计数，筛选与搜索叠加', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(StudyApp(home: StudyHome(store: _LoadingStore())));
    final dynamic home = tester.state(find.byType(StudyHome));
    Work make(String id, WorkState state, String unit) => Work(
      id: id,
      site: Site.unipus,
      title: id,
      course: '英语 · $unit · Listening',
      state: state,
      url: Uri.https('uai.unipus.cn', '/app/cmgt/resource-detail/2030').replace(
        fragment: id == unit ? 'study-unit-$unit' : 'study-task-$id/$unit',
      ),
    );
    for (final w in [
      make('before', WorkState.pending, 'u1'),
      make('during', WorkState.inProgress, 'u1'),
      make('after', WorkState.submitted, 'u1'),
      make('other', WorkState.submitted, 'u2'),
    ]) {
      home.data.catalog[w.key] = w;
    }
    await home.openWork(make('u1', WorkState.inProgress, 'u1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('待完成 2'), findsOneWidget);
    expect(find.text('全部 3'), findsOneWidget);
    expect(find.text('before'), findsOneWidget);
    expect(find.text('after'), findsNothing);
    await tester.tap(find.text('已完成 1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('after'), findsOneWidget);
    expect(find.text('other'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'during');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('已完成 0'), findsOneWidget);
    expect(find.text('进行中 1'), findsOneWidget);
    await home.openWork(make('u2', WorkState.submitted, 'u2'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('other'), findsOneWidget);
  });

  testWidgets('统一设置页按五组归并设置入口', (tester) async {
    tester.view.physicalSize = const Size(1400, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: studyTheme(),
        home: SettingsPage(
          ready: true,
          nearDays: 1,
          onNearDaysChanged: (_) async {},
          onReminders: () async {},
          onPlatforms: () async {},
          onAi: () async {},
          onAiGovernance: () async {},
          onAppearance: () async {},
          onUpdate: () async {},
          onProfiles: () async {},
          onPlatformBackup: () async {},
          onHistoricalBank: () async {},
          onDiagnostics: () async {},
          onBackup: () async {},
          onCalendar: () async {},
          onExtension: () async {},
          onDataTools: () async {},
        ),
      ),
    );
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('临期显示窗口'), findsOneWidget);
    for (final group in ['学习与提醒', '平台与账号', '答题与 AI', '外观与更新', '数据与备份']) {
      expect(find.text(group), findsOneWidget);
    }
    expect(find.byType(Panel), findsNWidgets(5));
    expect(find.text('平台账号与登录'), findsOneWidget);
    expect(find.text('AI 配置'), findsOneWidget);
    expect(find.text('AI 用量与模型策略'), findsOneWidget);
    expect(find.text('全量备份与恢复'), findsOneWidget);
    expect(find.text('系统提醒'), findsOneWidget);
  });

  testWidgets('平台页按平台显示同步课程范围且不重复全局入口', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: studyTheme(),
        home: Scaffold(
          body: PlatformsPage(
            store: StudyStore(),
            session: null,
            messages: const {},
            synced: const {},
            running: const {},
            ready: true,
            onOpen: (_) async {},
            onLogin: (_) async {},
            onSync: (_) async {},
            courses: const {
              Site.chaoxing: ['英语', '高数'],
              Site.unipus: ['教材'],
            },
            selectedCourses: const {
              Site.chaoxing: {'英语'},
            },
            onCoursesChanged: (_, _) async {},
          ),
        ),
      ),
    );
    expect(find.text('同步课程范围'), findsNWidgets(3));
    expect(find.text('已选 1 门 · 共 2 门'), findsOneWidget);
    expect(find.text('同步全部课程 · 共 1 门'), findsOneWidget);
    expect(find.text('全量备份与恢复'), findsNothing);
    expect(find.text('同步诊断'), findsNothing);
    expect(find.text('数据与工具'), findsNothing);
  });
  test('外观偏好可覆盖保存和重新读取，损坏配置回退默认值', () async {
    final directory = await Directory.systemTemp.createTemp('appearance-test-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File.fromUri(directory.uri.resolve('appearance.json'));
    final store = AppearanceStore(file);
    expect((await store.read()).mode, ThemeMode.system);
    await store.write(
      const StudyAppearance(mode: ThemeMode.dark, palette: StudyPalette.ocean),
    );
    await store.write(
      const StudyAppearance(mode: ThemeMode.light, palette: StudyPalette.iris),
    );
    final restored = await AppearanceStore(file).read();
    expect(restored.mode, ThemeMode.light);
    expect(restored.palette, StudyPalette.iris);
    await file.writeAsString('{"mode":"dark","palette":"old-color"}');
    final partial = await store.read();
    expect(partial.mode, ThemeMode.dark);
    expect(partial.palette, StudyPalette.pine);
    await file.writeAsString('{broken');
    expect((await store.read()).mode, ThemeMode.system);
  });

  test('六套主题都有独立的浅色和深色配色', () {
    for (final brightness in Brightness.values) {
      final accents = <Color>{};
      for (final palette in StudyPalette.values) {
        final theme = studyTheme(palette: palette, brightness: brightness);
        expect(theme.brightness, brightness);
        accents.add(theme.colorScheme.primary);
        final warning = studyWarningColors(brightness);
        final light = warning.foreground.computeLuminance() + 0.05;
        final dark = warning.background.computeLuminance() + 0.05;
        expect(light > dark ? light / dark : dark / light, greaterThan(4.5));
      }
      expect(accents, hasLength(StudyPalette.values.length));
    }
  });

  test('语义状态色跟随主题与明暗，且都满足对比度', () {
    for (final brightness in Brightness.values) {
      for (final palette in StudyPalette.values) {
        final colors = studyTheme(
          palette: palette,
          brightness: brightness,
        ).colorScheme;
        for (final status in StudyStatus.values) {
          final resolved = status.resolve(colors);
          final light = resolved.foreground.computeLuminance() + 0.05;
          final dark = resolved.background.computeLuminance() + 0.05;
          expect(
            light > dark ? light / dark : dark / light,
            greaterThan(4.5),
            reason: '${palette.name} ${brightness.name} ${status.name}',
          );
        }
      }
    }
  });

  test('课程色板两端一致，索引按课程名排序稳定分配', () {
    expect(
      StudyCourseColors.light,
      hasLength(StudyCourseColors.onLight.length),
    );
    expect(StudyCourseColors.dark, hasLength(StudyCourseColors.onDark.length));
    expect(StudyCourseColors.light, hasLength(StudyCourseColors.dark.length));

    const titles = ['英语', '高数', '体育'];
    for (final title in titles) {
      final index = StudyCourseColors.indexOfTitle(title, titles);
      expect(index, inInclusiveRange(0, StudyCourseColors.light.length - 1));
      expect(
        StudyCourseColors.indexOfTitle(title, titles),
        index,
        reason: '同一门课必须得到同一个颜色',
      );
    }
    expect(StudyCourseColors.indexOfTitle('未知课程', titles), 0);

    for (final brightness in Brightness.values) {
      for (var index = 0; index < StudyCourseColors.light.length; index++) {
        final resolved = StudyCourseColors.resolve(index, brightness);
        final light = resolved.foreground.computeLuminance() + 0.05;
        final dark = resolved.background.computeLuminance() + 0.05;
        expect(
          light > dark ? light / dark : dark / light,
          greaterThan(3),
          reason: '课程块 $index ${brightness.name}',
        );
      }
    }

    // Indices wrap so a long course list keeps reusing the palette.
    expect(
      StudyCourseColors.resolve(
        StudyCourseColors.light.length,
        Brightness.light,
      ).background,
      StudyCourseColors.light.first,
    );
  });

  testWidgets('作答状态按语义显示图标和底色', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: studyTheme(),
        home: const Scaffold(
          body: Column(
            children: [
              InlineStatus('已写入 6 项', status: StudyStatus.success),
              InlineStatus('请重新核对', status: StudyStatus.warning),
              InlineStatus('读取失败', status: StudyStatus.error),
            ],
          ),
        ),
      ),
    );
    expect(find.text('已写入 6 项'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_outlined), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
  });

  testWidgets('空态统一显示图标、文案和可选操作', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: studyTheme(),
        home: Scaffold(
          body: Column(
            children: [
              const StudyEmpty('今天没有已同步的课程。', icon: Icons.event_busy_outlined),
              StudyEmpty(
                '连接广工教务。',
                icon: Icons.school_outlined,
                action: FilledButton(
                  onPressed: () {},
                  child: const Text('打开广工教务'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('今天没有已同步的课程。'), findsOneWidget);
    expect(find.byIcon(Icons.event_busy_outlined), findsOneWidget);
    expect(find.byIcon(Icons.school_outlined), findsOneWidget);
    expect(find.text('打开广工教务'), findsOneWidget);
  });

  testWidgets('窄屏可切换深浅和主题，不丢失当前页面，并响应系统设置', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dispatcher = tester.platformDispatcher;
    dispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpWidget(StudyApp(home: StudyHome(store: _LoadingStore())));

    ThemeData currentTheme() =>
        Theme.of(tester.element(find.byType(AppearanceButton)));

    Future<void> refresh() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await tester.tap(find.widgetWithText(NavigationDestination, '课表'));
    await refresh();
    expect(find.text('打开广工教务'), findsOneWidget);
    await tester.tap(find.byTooltip('外观与主题'));
    await refresh();
    await tester.tap(find.widgetWithText(ChoiceChip, '深色'));
    await refresh();
    expect(currentTheme().brightness, Brightness.dark);
    final pine = currentTheme().colorScheme.primary;
    await tester.tap(find.widgetWithText(ChoiceChip, '海洋蓝'));
    await refresh();
    expect(currentTheme().colorScheme.primary, isNot(pine));
    expect(currentTheme().brightness, Brightness.dark);

    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.tap(find.widgetWithText(ChoiceChip, '浅色'));
    await refresh();
    expect(currentTheme().brightness, Brightness.light);
    await tester.tap(find.widgetWithText(ChoiceChip, '跟随系统'));
    await refresh();
    expect(currentTheme().brightness, Brightness.dark);
    dispatcher.platformBrightnessTestValue = Brightness.light;
    await refresh();
    expect(currentTheme().brightness, Brightness.light);
    expect(
      currentTheme().colorScheme.primary,
      studyTheme(palette: StudyPalette.ocean).colorScheme.primary,
    );
    await tester.tap(find.text('完成'));
    await refresh();
    expect(find.text('打开广工教务'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _LoadingStore extends StudyStore {
  @override
  Future<StudyData> open({bool recoverCorruption = true}) =>
      Completer<StudyData>().future;
}
