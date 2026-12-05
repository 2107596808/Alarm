import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/main.dart';
import 'package:study_alarm/question_media.dart';
import 'package:study_alarm/school_browser.dart';
import 'package:study_alarm/sites.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/study_ui.dart';
import 'package:study_alarm/unipus.dart';

const _pendingTitle = '练习一';
const _partialTitle = '练习二';
const _fullTitle = '练习三';
const _chapterTitle = '章节听力';
const _chapterNotice = '$_chapterTitle即将截止';
const _pendingNotice = '$_pendingTitle即将截止';
const _partialNotice = '$_partialTitle即将截止';
const _changeNotice = '测试课程 换教室';
const _unipusTitle = '英语第一单元 · 必修 1/3';
const _unipusNotice = '$_unipusTitle即将截止';

void registerStartupTests() {
  testWidgets('同步中可打开全量备份，旧同步不会覆盖恢复前的数据', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final profile = await Directory.systemTemp.createTemp('study-backup-sync-');
    final seed = StudyStore(supportDirectory: profile);
    final snapshot = await seed.open();
    const existing = Work(
      id: 'backup-existing',
      site: Site.unipus,
      title: '备份中的原任务',
      course: '英语',
      state: WorkState.pending,
    );
    snapshot.mergeWork([existing]);
    await seed.save(snapshot);
    final pending = Completer<SiteSync>();
    final fixture = _StartupFixture(
      DateTime.now(),
      '',
      onUnipusRefresh: (_) => pending.future,
    );
    await tester.pumpWidget(
      StudyApp(
        home: StudyHome(
          store: StudyStore(
            supportDirectory: profile,
            storageKeyPrefix: 'backup.${profile.path.hashCode}.',
          ),
          siteClient: fixture.connect,
          unipusReader: fixture.unipus,
        ),
      ),
    );
    await tester.tap(find.text(Shelf.platforms.label));
    await tester.pump();
    final button = find.widgetWithText(FilledButton, '全量备份与恢复');
    await _waitFor(
      tester,
      () =>
          button.evaluate().isNotEmpty &&
          tester.widget<FilledButton>(button).onPressed != null,
      '同步期间的全量备份入口',
      settle: false,
    );
    expect(find.text('正在同步'), findsWidgets);
    await tester.tap(button);
    await _waitFor(
      tester,
      () => find.text('导出全量备份').evaluate().isNotEmpty,
      '全量备份页',
    );
    expect(find.text('导入并恢复'), findsOneWidget);
    pending.complete(
      SiteSync(
        work: [
          const Work(
            id: 'backup-late',
            site: Site.unipus,
            title: '取消前发出的迟到任务',
            course: '英语',
            state: WorkState.pending,
          ),
        ],
        workCount: 1,
      ),
    );
    await tester.pumpAndSettle();
    final saved = await StudyStore(supportDirectory: profile).open();
    expect(saved.work[existing.key]?.title, existing.title);
    expect(saved.work.values.any((work) => work.id == 'backup-late'), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('平台同步总超时保留快照，可重试且拒绝迟到结果', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final profile = await Directory.systemTemp.createTemp(
      'study-sync-timeout-',
    );
    final seed = StudyStore(supportDirectory: profile);
    final existing = await seed.open();
    final now = DateTime.now();
    Work item(String title) => Work(
      id: 'unit-1',
      site: Site.unipus,
      title: title,
      course: '测试课程',
      state: WorkState.pending,
      due: now.add(const Duration(hours: 8)),
    );
    existing.updateWork(Site.unipus, [item('既有快照')], complete: true);
    existing.synced.addAll({for (final site in Site.values) site: now});
    await seed.save(existing);
    final late = Completer<SiteSync>();
    final retry = Completer<SiteSync>();
    var attempts = 0;
    final fixture = _StartupFixture(
      now,
      '',
      onUnipusRefresh: (_) => ++attempts == 1 ? late.future : retry.future,
    );
    await tester.pumpWidget(
      StudyApp(
        home: StudyHome(
          store: StudyStore(supportDirectory: profile),
          siteClient: fixture.connect,
          unipusReader: fixture.unipus,
          syncTimeout: const Duration(seconds: 4),
        ),
      ),
    );
    final platforms = find.widgetWithText(ListTile, Shelf.platforms.label);
    await tester.tap(platforms);
    await tester.pump();
    final card = find.ancestor(
      of: find.text(Site.unipus.title),
      matching: find.byType(Panel),
    );
    final sync = find.descendant(
      of: card,
      matching: find.widgetWithText(TextButton, '同步'),
    );
    await _waitFor(
      tester,
      () =>
          sync.evaluate().isNotEmpty &&
          tester.widget<TextButton>(sync).onPressed != null,
      '平台初始化并启用同步按钮',
      settle: false,
      attempts: 300,
    );
    await tester.ensureVisible(sync);
    await tester.tap(sync);
    await _waitFor(tester, () => attempts == 1, '手动同步已开始', settle: false);
    await _waitFor(
      tester,
      () => find.textContaining('读取原站数据超时').evaluate().isNotEmpty,
      '总超时提示',
      settle: false,
    );
    expect(attempts, 1);
    expect(
      (await StudyStore(
        supportDirectory: profile,
      ).open()).work.values.any((work) => work.title == '既有快照'),
      isTrue,
    );
    await tester.ensureVisible(sync);
    await tester.tap(sync);
    await _waitFor(tester, () => attempts == 2, '可立即再次刷新', settle: false);
    retry.complete(SiteSync(work: [item('重试成功')], workCount: 1));
    await _waitFor(
      tester,
      () => find.text('已同步 1 个必修单元').evaluate().isNotEmpty,
      '重试成功',
    );
    late.complete(SiteSync(work: [item('过期响应')], workCount: 1));
    await tester.pumpAndSettle();
    final snapshot = await StudyStore(supportDirectory: profile).open();
    expect(snapshot.work[item('').key]?.title, '重试成功');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('后台同步中立即打开原站，返回后恢复同步', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-open-direct-');
    final gate = Completer<void>();
    final fixture = _StartupFixture(
      DateTime.now(),
      '',
      classvivaWait: gate.future,
    );
    await tester.pumpWidget(
      StudyApp(
        home: StudyHome(
          store: StudyStore(
            supportDirectory: profile,
            storageKeyPrefix: 'cancel.${profile.path.hashCode}.',
          ),
          siteClient: fixture.connect,
          unipusReader: fixture.unipus,
          interceptBrowserRequest: (_) async => _browserPage(),
        ),
      ),
    );
    Finder navigation(Shelf target) => find.descendant(
      of: find.byType(NavigationBar).evaluate().isEmpty
          ? find.byType(ListTile)
          : find.byType(NavigationBar),
      matching: find.text(target.label),
    );
    await tester.tap(navigation(Shelf.platforms));
    final open = find.descendant(
      of: find.ancestor(
        of: find.text(Site.classviva.title),
        matching: find.byType(Panel),
      ),
      matching: find.text('打开原站'),
    );
    for (var i = 0; i < 100 && !fixture.started.contains(Site.classviva); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(fixture.started, contains(Site.classviva));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(SchoolBrowser), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(fixture.classvivaReads, 1);
    gate.complete();
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(fixture.classvivaReads, 1);
    await _waitForBrowserLoad(tester);
    Navigator.of(tester.element(find.byType(SchoolBrowser))).pop();
    await _waitFor(tester, () => fixture.classvivaReads == 2, '返回后的同步');
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.byType(SchoolBrowser), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('连续打开两份作业，补齐被中断的局部刷新', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-work-queue-');
    final store = StudyStore(supportDirectory: profile);
    final snapshot = await store.open();
    for (final site in Site.values) {
      snapshot.synced[site] = DateTime.now();
    }
    final works = [
      for (final unit in ['u1', 'u2'])
        Work(
          id: '2030:course-v2:test:$unit',
          site: Site.unipus,
          title: '必修练习 $unit',
          course: '英语',
          state: WorkState.pending,
          url: Uri.https(
            'uai.unipus.cn',
            '/app/cmgt/resource-detail/2030',
          ).replace(fragment: 'study-unit-$unit'),
        ),
    ];
    final tasks = [
      for (final item in works)
        Work(
          id: '${item.id}g1',
          site: Site.unipus,
          title: '${item.title} · Task 1',
          course: item.course,
          state: WorkState.pending,
          url: item.url!.replace(
            fragment: 'study-task-${item.id.split(':').last}g1',
          ),
        ),
    ];
    snapshot.mergeWork(works);
    snapshot.updateCatalog(tasks, complete: true);
    await store.save(snapshot);
    final loads = <String>[];
    final gate = Completer<void>();
    final fixture = _StartupFixture(
      DateTime.now(),
      '',
      onUnipusRefresh: (target) async {
        expect(target, isNotNull);
        loads.add(target!.id);
        if (loads.length == 1) await gate.future;
        return SiteSync(work: [target], workCount: 1);
      },
    );
    await tester.pumpWidget(
      StudyApp(
        home: StudyHome(
          store: StudyStore(supportDirectory: profile),
          siteClient: fixture.connect,
          unipusReader: fixture.unipus,
          interceptBrowserRequest: (_) async => _browserPage(),
        ),
      ),
    );
    final browser = find.byType(SchoolBrowser);
    await _tap(tester, find.byIcon(Shelf.catalog.icon));
    for (final (index, item) in tasks.indexed) {
      final row = find.widgetWithText(ListTile, item.title);
      await _waitFor(
        tester,
        () =>
            row.evaluate().isNotEmpty &&
            tester.widget<ListTile>(row).onTap != null,
        '可打开的${item.title}',
        settle: false,
      );
      await tester.ensureVisible(row);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(row);
      await _waitFor(
        tester,
        () => browser.evaluate().isNotEmpty,
        '${item.title}的作答页',
        settle: false,
      );
      expect(tester.widget<SchoolBrowser>(browser).entry, item.url);
      await _waitForBrowserLoad(tester);
      Navigator.of(tester.element(browser)).pop();
      await _waitFor(
        tester,
        () => browser.evaluate().isEmpty && loads.isNotEmpty,
        '${item.title}关闭后开始刷新',
        settle: false,
      );
      expect(loads, [works.first.id], reason: '正在等待第 ${index + 1} 次关闭后的刷新');
    }
    gate.complete();
    await _waitFor(tester, () => loads.length == 3, '两份作业的局部刷新完成');
    expect(loads, [works.first.id, works.first.id, works.last.id]);
    expect(fixture.started, {Site.unipus});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('打开缓存作业打断全量同步，返回后先刷新本题再恢复全量', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-full-queue-');
    final seed = StudyStore(supportDirectory: profile);
    final snapshot = await seed.open();
    for (final site in Site.values.where((site) => site != Site.unipus)) {
      snapshot.synced[site] = DateTime.now();
    }
    final work = Work(
      id: '2030:course-v2:test:u1',
      site: Site.unipus,
      title: '缓存必修练习',
      course: '英语',
      state: WorkState.pending,
      url: Uri.https(
        'uai.unipus.cn',
        '/app/cmgt/resource-detail/2030',
      ).replace(fragment: 'study-unit-u1'),
    );
    final task = Work(
      id: '${work.id}g1',
      site: Site.unipus,
      title: '缓存必修 Task 1',
      course: work.course,
      state: WorkState.pending,
      url: work.url!.replace(fragment: 'study-task-u1g1/u1'),
    );
    snapshot.mergeWork([work]);
    snapshot.updateCatalog([task], complete: true);
    await seed.save(snapshot);
    final gate = Completer<void>();
    final reads = <String>[];
    final fixture = _StartupFixture(
      DateTime.now(),
      '',
      onUnipusRefresh: (target) async {
        reads.add(target?.id ?? 'full');
        if (reads.length == 1) {
          await gate.future;
          return const SiteSync();
        }
        return SiteSync(work: [work], catalog: [task], workCount: 1);
      },
    );
    await tester.pumpWidget(
      StudyApp(
        home: StudyHome(
          store: StudyStore(supportDirectory: profile),
          siteClient: fixture.connect,
          unipusReader: fixture.unipus,
          interceptBrowserRequest: (_) async => _browserPage(),
        ),
      ),
    );
    final row = find.widgetWithText(ListTile, work.title);
    final browser = find.byType(SchoolBrowser);
    await _waitFor(tester, () => reads.isNotEmpty, '首轮全量同步', settle: false);
    await tester.ensureVisible(row);
    await tester.tap(row);
    final taskRow = find.widgetWithText(ListTile, task.title);
    await _waitFor(
      tester,
      () => taskRow.evaluate().isNotEmpty,
      '缓存必修目录',
      settle: false,
    );
    await tester.ensureVisible(taskRow);
    await tester.tap(taskRow);
    await _waitFor(
      tester,
      () => browser.evaluate().isNotEmpty,
      '缓存作业页',
      settle: false,
    );
    expect(tester.widget<SchoolBrowser>(browser).entry, task.url);
    expect(reads, ['full']);
    await _waitForBrowserLoad(tester);
    Navigator.of(tester.element(browser)).pop();
    await _waitFor(
      tester,
      () => browser.evaluate().isEmpty,
      '返回工作台',
      settle: false,
    );
    gate.complete();
    await _waitFor(tester, () => reads.length == 3, '局部及全量同步');
    expect(reads, ['full', work.id, 'full']);
    expect(taskRow, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('统一目录显示缓存必修 Task 并直达应用内任务', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-catalog-');
    final store = StudyStore(supportDirectory: profile);
    final snapshot = await store.open();
    for (final site in Site.values) {
      snapshot.synced[site] = DateTime.now();
    }
    final task = Work(
      id: '2030:course-v2:test:u1g19',
      site: Site.unipus,
      title: 'Task 1',
      course: '英语教材 · Unit 1 · Listening 2 · While you listen',
      state: WorkState.pending,
      url: Uri.https(
        'uai.unipus.cn',
        '/app/cmgt/resource-detail/2030',
      ).replace(fragment: 'study-task-u1g19'),
    );
    final unit = Work(
      id: '2030:course-v2:test:u1',
      site: Site.unipus,
      title: 'Unit 1 · 必修 0/1',
      course: '英语教材',
      state: WorkState.pending,
      url: task.url!.replace(fragment: 'study-unit-u1'),
    );
    final other = Work(
      id: '2030:course-v2:test:u2g1',
      site: Site.unipus,
      title: 'Task from Unit 2',
      course: '英语教材 · Unit 2',
      state: WorkState.pending,
      url: task.url!.replace(fragment: 'study-task-u2g1/u2'),
    );
    snapshot.work[unit.key] = unit;
    snapshot.updateCatalog([task, other], complete: true);
    await store.save(snapshot);
    final fixture = _StartupFixture(DateTime.now(), '');
    await tester.pumpWidget(
      StudyApp(
        home: StudyHome(
          store: StudyStore(supportDirectory: profile),
          siteClient: fixture.connect,
          unipusReader: fixture.unipus,
          interceptBrowserRequest: (_) async => _browserPage(),
        ),
      ),
    );
    await _tap(tester, find.byIcon(Shelf.work.icon));
    await _tap(tester, find.text(unit.title));
    final row = find.widgetWithText(ListTile, 'Task 1');
    await _waitFor(tester, () => row.evaluate().isNotEmpty, '缓存任务目录');
    expect(find.text(task.course), findsOneWidget);
    expect(find.byType(SchoolBrowser), findsNothing);
    expect(find.text(other.course), findsNothing);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await _waitFor(
      tester,
      () => find.byType(SchoolBrowser).evaluate().isNotEmpty,
      '应用内任务页',
    );
    expect(
      tester.widget<SchoolBrowser>(find.byType(SchoolBrowser)).entry,
      task.url,
    );
    await _waitForBrowserLoad(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('窄屏可为 U校园必修单元设置并清除本地截止时间', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final profile = await Directory.systemTemp.createTemp('study-local-due-');
    final seed = StudyStore(supportDirectory: profile);
    final snapshot = await seed.open();
    for (final site in Site.values) {
      snapshot.synced[site] = DateTime.now();
    }
    const work = Work(
      id: 'fixture-local-due',
      site: Site.unipus,
      title: '必修单元',
      course: '英语教材',
      state: WorkState.pending,
    );
    snapshot.mergeWork([work]);
    await seed.save(snapshot);
    late StudyStore currentStore;
    Future<void> launch() async {
      currentStore = StudyStore(supportDirectory: profile);
      await tester.pumpWidget(StudyApp(home: StudyHome(store: currentStore)));
      await _tap(
        tester,
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(Shelf.work.label),
        ),
      );
    }

    final control = find.byTooltip('本地截止时间');
    await launch();
    await _waitFor(tester, () => control.evaluate().isNotEmpty, '截止时间菜单');
    await _tap(tester, control);
    await _tap(tester, find.text('设置截止时间'));
    await _tap(tester, find.text('下一步'));
    await _tap(tester, find.text('保存'));
    final displayed = find.textContaining('本地截止 ');
    expect(displayed, findsOneWidget);
    await currentStore.writesSettled;
    await tester.pumpWidget(const SizedBox.shrink());
    await launch();
    await _waitFor(tester, () => displayed.evaluate().isNotEmpty, '重启后的截止时间');
    await _tap(tester, control);
    await _tap(tester, find.text('清除本地截止时间'));
    expect(find.textContaining('无明确截止时间'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('学习台在窄屏大字体下可导航、筛选作业并配置 AI', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final profile = await Directory.systemTemp.createTemp('study-narrow-ui-');
    final store = StudyStore(supportDirectory: profile);
    final snapshot = await store.open();
    final now = DateTime.now();
    final today = chinaTime(now);
    final monday = today.subtract(Duration(days: today.weekday - 1));
    List<String> weekDates(int offset) => [
      for (var day = 0; day < 7; day++)
        monday
            .add(Duration(days: offset + day))
            .toIso8601String()
            .substring(0, 10),
    ];
    for (final site in Site.values) {
      snapshot.synced[site] = now;
    }
    snapshot.timetable = Timetable('1', '2026 学年第一学期', 5, {
      5: WeekSchedule(weekDates(0), []),
      6: WeekSchedule(weekDates(7), []),
    });
    final upcoming = Work(
      id: 'long-title',
      site: Site.classviva,
      title: '微积分第十二章复习练习：指数函数、分部积分和微分方程综合练习',
      course: '高等数学 · 必修练习',
      state: WorkState.pending,
      due: now.add(const Duration(hours: 8)),
    );
    const finished = Work(
      id: 'finished',
      site: Site.classviva,
      title: '已完成的第一章复习',
      course: '高等数学',
      state: WorkState.submitted,
      score: 10,
      maximum: 10,
    );
    snapshot.mergeWork([upcoming, finished]);
    await store.save(snapshot);
    await tester.pumpWidget(
      StudyApp(
        home: StudyHome(store: StudyStore(supportDirectory: profile)),
      ),
    );
    await _waitFor(
      tester,
      () => find.text(upcoming.title).evaluate().isNotEmpty,
      '工作台显示缓存作业',
    );

    Future<void> navigate(Shelf shelf) => _tap(
      tester,
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(shelf.label),
      ),
    );

    await _tap(tester, find.text('项临期'));
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '临期')).selected,
      isTrue,
    );
    expect(find.text(finished.title), findsNothing);
    expect(tester.getSize(find.text(upcoming.title)).height, greaterThan(48));
    expect(find.text('临期 · 待完成'), findsOneWidget);

    final todayHeader = find.bySemanticsLabel(RegExp(r' 今天$'));
    final semantics = tester.ensureSemantics();
    try {
      await navigate(Shelf.timetable);
      expect(todayHeader, findsOneWidget);
      await _tap(tester, find.byTooltip('下一周'));
      expect(todayHeader, findsNothing);
      await _tap(tester, find.byTooltip('上一周'));
      expect(todayHeader, findsOneWidget);
    } finally {
      semantics.dispose();
    }

    await navigate(Shelf.catalog);
    await tester.enterText(find.byType(TextField), '分部积分');
    await tester.pumpAndSettle();
    expect(find.text(upcoming.title), findsOneWidget);
    expect(find.text(finished.title), findsNothing);
    await _tap(tester, find.byTooltip('清除搜索'));
    expect(find.text('高等数学'), findsOneWidget);

    await navigate(Shelf.platforms);
    final platform = find.ancestor(
      of: find.text(Site.gdut.title),
      matching: find.byType(Panel),
    );
    await _tap(
      tester,
      find.descendant(of: platform, matching: find.text('账号设置')),
    );
    expect(find.widgetWithText(TextField, '账号'), findsOneWidget);
    await _tap(tester, find.text('取消'));

    await navigate(Shelf.ai);
    await _tap(tester, find.text('Reasoning mode'));
    await _tap(tester, find.byType(DropdownButtonFormField<ReasoningLevel>));
    await _tap(tester, find.text('xhigh').last);
    await _tap(tester, find.text('音视频转写'));
    await tester.ensureVisible(find.text('保存 AI 配置'));
    expect(find.text('xhigh'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('重启后直接打开缓存的超星作业并定位对应卡片', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-chapter-cache-',
    );
    final prefix = 'chapter.${profile.path.hashCode}.';
    final seed = StudyStore(
      supportDirectory: profile,
      storageKeyPrefix: prefix,
    );
    final snapshot = await seed.open();
    final chapter = Uri.https('mooc1.chaoxing.com', '/mycourse/studentstudy', {
      'courseId': '11',
      'clazzid': '22',
      'chapterId': '33',
      'enc': 'fixture-access-token',
    }).replace(fragment: 'chapter-card-2');
    snapshot.updateWork(Site.chaoxing, [
      Work(
        id: '22:33:44:j1',
        title: _chapterTitle,
        site: Site.chaoxing,
        course: '英语 · 第二单元',
        state: WorkState.pending,
        url: chapter,
        stale: true,
      ),
    ], complete: true);
    await seed.save(snapshot);
    expect(
      await File('${profile.path}/study.json').readAsString(),
      isNot(contains('fixture-access-token')),
    );
    final gate = Completer<void>();
    final fixture = _StartupFixture(
      DateTime.now(),
      '',
      chaoxingWait: gate.future,
    );
    await tester.pumpWidget(
      StudyApp(
        home: StudyHome(
          store: StudyStore(
            supportDirectory: profile,
            storageKeyPrefix: prefix,
          ),
          siteClient: fixture.connect,
          unipusReader: fixture.unipus,
          interceptBrowserRequest: (_) async => _browserPage(),
        ),
      ),
    );
    final row = find.widgetWithText(ListTile, _chapterTitle);
    for (
      var attempt = 0;
      attempt < 100 && !fixture.started.contains(Site.chaoxing);
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(fixture.started, contains(Site.chaoxing));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 350));
    final browser = tester.widget<SchoolBrowser>(find.byType(SchoolBrowser));
    expect(browser.entry, chapter);
    expect(browser.targetQuizKey, '11:22:33:44');
    expect(gate.isCompleted, isFalse);
    await _waitForBrowserLoad(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    gate.complete();
  });

  testWidgets('启动自动同步课表和作业，显示新提醒并在重启后保留已读', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-startup-');
    final today = chinaTime(DateTime.now());
    final day = today.toIso8601String().substring(0, 10);
    final due = today
        .add(const Duration(hours: 6))
        .toIso8601String()
        .substring(0, 16)
        .replaceFirst('T', ' ');
    final chapterDue = '${today.month}-${today.day}';
    final fixture = _StartupFixture(today, due, chapterDue: chapterDue);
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

    late StudyStore currentStore;
    Future<void> launch() async {
      currentStore = StudyStore(supportDirectory: profile);
      await tester.pumpWidget(
        StudyApp(
          home: StudyHome(
            store: currentStore,
            siteClient: fixture.connect,
            unipusReader: fixture.unipus,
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
      expect(notice(_chapterNotice), findsOneWidget);
      expect(notice(_unipusNotice), findsOneWidget);
      expect(notice('$_fullTitle即将截止'), findsNothing);
    }

    await launch();
    expect(fixture.started, containsAll(Site.values));
    final counter = find.widgetWithText(InkWell, '项临期');
    expect(
      find.descendant(of: counter, matching: find.text('4')),
      findsOneWidget,
    );
    final chapterRow = find.widgetWithText(ListTile, _chapterTitle);
    expect(
      find.descendant(of: chapterRow, matching: find.text('临期 · 待完成')),
      findsOneWidget,
    );
    await show();
    await _tap(tester, find.text('全部已读'));
    await currentStore.writesSettled;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    fixture.started.clear();
    await launch();
    expect(fixture.started, isEmpty);
    await show();
    expect(find.text('全部已读'), findsNothing);
    await _tap(tester, find.text('关闭'));
    await tester.pumpWidget(const SizedBox.shrink());
    final restored = await StudyStore(supportDirectory: profile).open();
    expect(restored.notices, hasLength(5));
    final chapter = restored.work.values.singleWhere(
      (work) => work.site == Site.chaoxing,
    );
    expect(chapter.due, isNull);
    expect(chapter.dateHint, chapterDue);
    expect(restored.unread, isEmpty);
    expect(restored.timetable!.weeks[22]!.lessons.single.room, '新教室');
    expect(
      restored.work.values.where((work) => work.below).single.title,
      _partialTitle,
    );
  });

  testWidgets('各平台的账号和 AI 配置各自保存，重新打开后仍可读取', (tester) async {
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
    final audioRequests = <String>[];
    final audioKeys = <String?>[];
    final mimoRequests = <Map>[];
    final mimoKeys = <String?>[];
    server.listen((request) async {
      if (request.uri.path == '/mimo/chat/completions') {
        mimoKeys.add(request.headers.value('authorization'));
        mimoRequests.add(
          jsonDecode(await utf8.decoder.bind(request).join()) as Map,
        );
        request.response.write('{"choices":[{"message":{"content":""}}]}');
        await request.response.close();
        return;
      }
      if (request.uri.path.endsWith('/audio/transcriptions')) {
        audioRequests.add(
          latin1.decode(
            await request.fold(<int>[], (bytes, part) => bytes..addAll(part)),
          ),
        );
        audioKeys.add(request.headers.value('authorization'));
        request.response.write('ready');
        await request.response.close();
        return;
      }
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
          home: StudyHome(
            store: store(),
            siteClient: fixture.connect,
            unipusReader: fixture.unipus,
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
    }

    Finder field(String label) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == label,
    );
    Finder destination(Shelf shelf) {
      final sidebar = find.widgetWithText(ListTile, shelf.label);
      return sidebar.evaluate().isNotEmpty
          ? sidebar
          : find.byWidgetPredicate(
              (widget) =>
                  widget is NavigationDestination &&
                  widget.label == shelf.label,
            );
    }

    Future<void> openAccount(Site site) async {
      await _tap(
        tester,
        find.descendant(
          of: find.ancestor(
            of: find.text(site.title),
            matching: find.byType(Panel),
          ),
          matching: find.text('账号设置'),
        ),
      );
      await _waitFor(
        tester,
        () => field('账号').evaluate().isNotEmpty,
        '${site.title}账号窗口',
      );
    }

    Future<void> openAiSettings() async {
      await _tap(tester, destination(Shelf.ai));
      await _waitFor(tester, () {
        final address = field('服务地址').evaluate().singleOrNull?.widget;
        return address is TextField && address.enabled == true;
      }, 'AI 配置读取完成');
    }

    await launch();
    await _tap(tester, destination(Shelf.platforms));
    for (final site in Site.values) {
      await openAccount(site);
      await tester.enterText(field('账号'), 'student-${site.name}');
      await tester.enterText(field('密码'), 'test-password-${site.name}');
      await _tap(tester, find.text('在此设备记住账号和密码'));
      if (site == Site.classviva) {
        await _tap(tester, find.text('失效后自动续登'));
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
    await _tap(tester, find.text('音视频转写'));
    final audioModel = field('转写模型');
    await tester.ensureVisible(audioModel);
    await tester.enterText(audioModel, 'third-party-asr');
    final audioService = field('独立转写服务地址（选填）');
    await tester.ensureVisible(audioService);
    final speechUrl = '$baseUrl/speech/audio/transcriptions';
    await tester.enterText(audioService, speechUrl);
    await tester.pump();
    final audioKey = field('转写服务 API Key');
    await tester.ensureVisible(audioKey);
    await tester.enterText(audioKey, 'test-speech-key');
    await _tap(
      tester,
      find.byType(DropdownButtonFormField<TranscriptionFormat>),
    );
    await _tap(tester, find.text('text').last);
    await _tap(tester, find.text('测试转写连接'));
    await _waitFor(
      tester,
      () => find.text('转写服务已接受测试音频（text）。').evaluate().isNotEmpty,
      'ASR 连接成功',
    );
    expect(
      audioRequests.single,
      allOf(
        contains('text'),
        contains('RIFF'),
        isNot(contains('chunking_strategy')),
      ),
    );
    expect(audioKeys.single, 'Bearer test-speech-key');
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
    expect(savedAi?.transcription?.model, 'third-party-asr');
    expect(savedAi?.transcription?.baseUrl, speechUrl);
    expect(savedAi?.transcription?.apiKey, 'test-speech-key');
    expect(savedAi?.transcription?.format, TranscriptionFormat.text);
    expect(savedAi?.transcription?.autoChunking, isFalse);
    expect(find.text('Reasoning effort'), findsOneWidget);
    expect(find.text('medium'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await launch();
    await _tap(tester, destination(Shelf.platforms));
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
                of: find.text('失效后自动续登'),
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
    expect(tester.widget<TextField>(audioService).controller!.text, speechUrl);
    expect(
      tester.widget<TextField>(audioKey).controller!.text,
      'test-speech-key',
    );

    await _tap(
      tester,
      find.byType(DropdownButtonFormField<TranscriptionProvider>),
    );
    await _tap(tester, find.text('Xiaomi MiMo').last);
    final mimoService = field('MiMo 服务地址');
    final mimoKey = field('MiMo API Key');
    expect(
      tester.widget<TextField>(mimoService).controller!.text,
      mimoAsrDefaultUrl,
    );
    expect(
      tester.widget<TextField>(audioModel).controller!.text,
      mimoAsrDefaultModel,
    );
    expect(tester.widget<TextField>(mimoKey).controller!.text, isEmpty);
    expect(find.text('转写响应格式'), findsNothing);
    expect(find.text('服务端自动分段'), findsNothing);
    await tester.ensureVisible(mimoService);
    await tester.enterText(mimoService, '$baseUrl/mimo');
    await tester.ensureVisible(mimoKey);
    await tester.enterText(mimoKey, 'test-mimo-key');
    await _tap(tester, find.byType(DropdownButtonFormField<MimoAsrLanguage>));
    await _tap(tester, find.text('英文').last);
    await _tap(tester, find.text('测试转写连接'));
    await _waitFor(
      tester,
      () => find.text('转写服务已接受测试音频（Xiaomi MiMo）。').evaluate().isNotEmpty,
      'MiMo 连接成功',
    );
    expect(mimoRequests.single['model'], mimoAsrDefaultModel);
    expect(mimoKeys.single, 'Bearer test-mimo-key');
    expect(mimoRequests.single['asr_options'], {'language': 'en'});
    final mimoMessage = (mimoRequests.single['messages'] as List).single;
    final mimoPart = (mimoMessage['content'] as List).single;
    expect(
      mimoPart['input_audio']['data'],
      startsWith('data:audio/wav;base64,'),
    );
    await _tap(tester, find.text('保存 AI 配置'));
    await _waitFor(
      tester,
      () => find.text('AI 配置已保存到本机。').evaluate().isNotEmpty,
      'MiMo 配置保存完成',
    );
    final savedMimo = (await reader.aiSettings())?.transcription;
    expect(savedMimo?.provider, TranscriptionProvider.mimo);
    expect(savedMimo?.mimoLanguage, MimoAsrLanguage.en);
    expect(savedMimo?.apiKey, 'test-mimo-key');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await launch();
    await openAiSettings();
    expect(
      tester.widget<TextField>(mimoService).controller!.text,
      '$baseUrl/mimo',
    );
    expect(tester.widget<TextField>(mimoKey).controller!.text, 'test-mimo-key');
    expect(find.text('英文'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
}

Future<void> _waitForBrowserLoad(WidgetTester tester) async {
  final browser = find.byType(SchoolBrowser);
  await _waitFor(
    tester,
    () {
      final element = browser.evaluate().firstOrNull;
      return element != null && SchoolBrowser.hasNativeController(element);
    },
    '作业页原生 WebView 初始化',
    settle: false,
  );
  await tester.pump();
}

WebResourceResponse _browserPage() => WebResourceResponse(
  contentType: 'text/html',
  contentEncoding: 'utf-8',
  statusCode: 200,
  reasonPhrase: 'OK',
  data: Uint8List.fromList(utf8.encode('<!doctype html><p>fixture</p>')),
);

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition,
  String description, {
  bool settle = true,
  int attempts = 100,
}) async {
  for (var attempt = 0; attempt < attempts; attempt++) {
    if (condition()) {
      if (settle) await tester.pumpAndSettle(const Duration(milliseconds: 100));
      return;
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
  fail('未看到 $description');
}

class _StartupFixture {
  _StartupFixture(
    this.day,
    this.due, {
    this.classvivaWait,
    this.chaoxingWait,
    this.chapterDue,
    this.onUnipusRefresh,
  });

  final Future<void>? classvivaWait;
  final Future<void>? chaoxingWait;
  final Future<SiteSync> Function(Work?)? onUnipusRefresh;
  int classvivaReads = 0;

  final DateTime day;
  final String due;
  final String? chapterDue;
  final unipusDeadline = DateTime.now().add(const Duration(hours: 8));
  final started = <Site>{};
  late final unipus = _StartupUnipusReader(this);

  SiteHttp connect(Site site, ReadCookies cookies, WriteCookies write) {
    if (site != Site.unipus) started.add(site);
    return _FixtureSite(site, cookies, write, this);
  }
}

class _StartupUnipusReader extends UnipusReader {
  const _StartupUnipusReader(this.fixture);

  final _StartupFixture fixture;

  @override
  Future<SiteSync> read(
    WebViewEnvironment? environment,
    DateTime now, {
    bool Function()? cancelled,
    Work? target,
    Set<String> selectedCourses = const {},
  }) async {
    fixture.started.add(Site.unipus);
    if (fixture.onUnipusRefresh != null) {
      return fixture.onUnipusRefresh!(target);
    }
    if (fixture.chapterDue == null) return const SiteSync();
    return SiteSync(
      work: [
        Work(
          id: 'fixture-u1',
          site: Site.unipus,
          title: _unipusTitle,
          course: '英语教材',
          state: WorkState.inProgress,
          due: fixture.unipusDeadline,
        ),
      ],
      workCount: 1,
    );
  }
}

class _FixtureSite extends SiteHttp {
  _FixtureSite(super.site, super.readCookies, super.writeCookies, this.fixture);

  final _StartupFixture fixture;

  @override
  Future<SitePage> fetch(
    Uri url, {
    Uri? from,
    Map<String, String>? form,
    Object? readQuery,
  }) async {
    if (url.path == '/my/') {
      fixture.classvivaReads++;
      await fixture.classvivaWait;
    }
    if (url.path == '/visit/interaction') await fixture.chaoxingWait;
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
      '/visit/interaction' => '<div id="courseList"></div>',
      '/mooc-ans/visit/courselistdata' =>
        fixture.chapterDue == null ? '<div id="courseList"></div>' : '<div id="courseList"><a href="/visit/stucoursemiddle">英语</a></div>',
      '/visit/stucoursemiddle' =>
        '<a data-url="/mycourse/studentcourse"></a><input id="courseid" value="11">'
            '<input id="clazzid" value="22"><input id="cpi" value="3">',
      '/mycourse/studentcourse' =>
        '''<div class="chapter_item" title="听力练习（${fixture.chapterDue}）" onclick="toOld('11','33','22',0)"></div>''',
      '/mycourse/transfer' => '<script>var utEnc = "fixture";</script>',
      '/mooc-ans/mycourse/studentstudyAjax' =>
        '<iframe id="mediaiframe" src="/knowledge/cards"></iframe>',
      '/knowledge/cards' =>
        '''<script>var mArg = {"attachments":[{"jobid":"j1","mid":"m1","enc":"fixture"}]};</script>
        <iframe class="ans-work-module" module="work" data='{"workid":"44","jobid":"j1","mid":"m1"}'></iframe>''',
      '/mooc-ans/api/work' =>
        '<div id="RightCon"><div class="testTit_status">待完成</div>'
            '<div class="ceyan_name"><h3>$_chapterTitle</h3></div></div>',
      _ => throw StateError('No fixture for ${url.path}'),
    };
    return SitePage(
      url.path == '/mycourse/transfer'
          ? url.replace(path: '/mycourse/studentstudy')
          : url,
      page,
    );
  }
}
