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
  testWidgets('统一设置页显示临期窗口和课程同步', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: studyTheme(),
        home: SettingsPage(
          ready: true,
          nearDays: 1,
          courses: {
            Site.classviva: ['课程甲', '课程乙'],
            Site.chaoxing: ['英语'],
            Site.unipus: ['教材'],
          },
          selectedCourses: const {},
          onNearDaysChanged: (_) async {},
          onCoursesChanged: (_, _) async {},
          onReminders: () async {},
          onTools: () async {},
        ),
      ),
    );
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('临期显示窗口'), findsOneWidget);
    expect(find.text('课程同步'), findsOneWidget);
    expect(find.text('账号与平台'), findsOneWidget);
    expect(find.byType(Panel), findsNWidgets(3));
    expect(find.text('Classviva'), findsOneWidget);
    expect(find.text('超星学习通'), findsOneWidget);
    expect(find.text('U校园 AI 版'), findsOneWidget);
    expect(find.text('同步全部课程 · 共 2 门'), findsOneWidget);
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
