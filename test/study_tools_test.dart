import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/ai_governance.dart';
import 'package:study_alarm/android_background_sync.dart';
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/chaoxing.dart';
import 'package:study_alarm/chaoxing_quick_answer.dart';
import 'package:study_alarm/full_backup.dart';
import 'package:study_alarm/materials.dart';
import 'package:study_alarm/lesson_agenda.dart';
import 'package:study_alarm/math_text.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/study_exports.dart';
import 'package:study_alarm/study_profiles.dart';
import 'package:study_alarm/sync_diagnostics.dart';
import 'package:study_alarm/system_reminders.dart';

void main() {
  final now = DateTime.utc(2026, 11, 30, 2);
  final due = DateTime.utc(2026, 12, 1, 9);
  final task = Work(
    id: 'unit-1',
    site: Site.unipus,
    title: '测试作业, 第一项',
    course: '英语',
    state: WorkState.unknown,
    url: Uri.parse('https://ucontent.unipus.cn/pc.html?private=private-link'),
  );
  final chapter = Work(
    id: 'chapter-1',
    site: Site.chaoxing,
    title: '期末练习',
    course: '英语',
    state: WorkState.pending,
    dateHint: '12-01',
    url: Uri.parse(
      'https://mooc1.chaoxing.com/mycourse/studentstudy?courseId=42',
    ),
  );

  test('全量备份往返所有档案密码、AI 密钥、资料、截止和已读状态', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('study-full-test-');
    addTearDown(() => root.delete(recursive: true));
    final profiles = StudyProfiles(Directory('${root.path}/source'), '', true);
    final source = profiles.store('');
    final snapshot = await source.open();
    snapshot.work.addAll({task.key: task, chapter.key: chapter});
    snapshot.synced[Site.chaoxing] = now;
    snapshot.setLocalDeadline(task, due, now);
    snapshot.notices.add(Notice('notice', '课表变动', '示例', now));
    snapshot.read.add('notice');
    await source.save(snapshot);
    for (final site in Site.values) {
      await source.saveCredentials(
        site,
        SiteCredentials(
          'fixture-${site.name}',
          'password-${site.name}',
          autoLogin: false,
        ),
      );
    }
    await source.saveAi(
      const AiSettings(
        'https://ai.invalid/v1',
        'answer',
        'answer-key',
        transcription: TranscriptionSettings(
          'asr',
          baseUrl: 'https://speech.invalid/v1',
          apiKey: 'speech-key',
        ),
      ),
    );
    await source.materials.add(
      '42',
      title: '教材',
      chapter: '第一单元',
      excerpts: const [MaterialExcerpt('第 3 页', '复习资料')],
    );
    final alternate = await profiles.create('下一学期');
    final alternateStore = profiles.store(alternate.id);
    await alternateStore.open();
    await alternateStore.saveCredentials(
      Site.chaoxing,
      const SiteCredentials('another-student', 'alternate-secret'),
    );
    final backup = await FullBackup.capture(
      source,
      snapshot,
      profiles: profiles,
    );
    const passphrase = 'strong test passphrase';
    final encrypted = await backup.encrypt(passphrase);
    expect(utf8.decode(encrypted), isNot(contains('password-classviva')));
    expect(utf8.decode(encrypted), isNot(contains('answer-key')));
    final read = await FullBackup.decrypt(encrypted, passphrase);
    expect(read.accountCount, 5);
    expect(
      read.otherProfiles['下一学期']!.platforms.accounts[Site.chaoxing]?.password,
      'alternate-secret',
    );
    expect(read.snapshot.localDeadline(task), due);
    expect(read.snapshot.read, contains('notice'));
    expect(read.snapshot.work[chapter.key]?.url, chapter.url);
    expect(read.ai?.transcription?.apiKey, 'speech-key');

    final targetProfiles = StudyProfiles(
      Directory('${root.path}/target'),
      '',
      true,
    );
    final target = StudyStore(
      supportDirectory: targetProfiles.root,
      storageKeyPrefix: 'restored.',
    );
    await target.open();
    await target.saveCredentials(
      Site.classviva,
      const SiteCredentials('different-login', 'untouched'),
    );
    await expectLater(read.restore(target), throwsFormatException);
    expect((await target.credentials(Site.classviva))?.password, 'untouched');
    await target.saveCredentials(Site.classviva, null);
    await read.restore(target);
    final plan = await read.planOtherProfiles(targetProfiles);
    await read.restoreOtherProfiles(targetProfiles, plan);
    final restored = (await targetProfiles.list()).last;
    expect(
      (await targetProfiles.store(restored.id).credentials(Site.chaoxing))
          ?.username,
      'another-student',
    );
    for (final site in Site.values) {
      expect(
        (await target.credentials(site))?.password,
        'password-${site.name}',
      );
      expect((await target.credentials(site))?.autoLogin, isFalse);
    }
    expect(
      (await target.materials.load('42')).single.excerpts.single.text,
      '复习资料',
    );
    expect((await target.aiSettings())?.apiKey, 'answer-key');
  });

  test('日历转义内容并保留日期语义，扩展及诊断不带链接或身份信息', () {
    final snapshot = StudyData()
      ..work.addAll({task.key: task, chapter.key: chapter});
    snapshot.setLocalDeadline(task, due, now);
    final ics = exportStudyCalendar(snapshot, now);
    expect(ics, contains('DTSTART:20261201T090000Z\r\n'));
    expect(ics, contains('DTSTART;VALUE=DATE:20261201\r\n'));
    expect(ics, contains(r'测试作业\, 第一项'));
    expect(
      ics.split('\r\n').every((line) => utf8.encode(line).length <= 75),
      isTrue,
    );
    final extension = jsonEncode(extensionSnapshot(snapshot, now));
    expect(extension, contains('unipus'));
    expect(extension, contains('chaoxing'));
    expect(extension, isNot(contains('private-link')));
    final diagnostic = jsonEncode(
      syncDiagnosticReport(
        {
          Site.unipus: SyncRecord(
            now,
            const Duration(seconds: 2),
            '读取原站数据',
            SyncOutcome.timeout,
            false,
          ),
        },
        snapshot,
        now,
      ),
    );
    expect(diagnostic, contains('2000'));
    expect(diagnostic, isNot(contains(task.title)));
    expect(diagnostic, isNot(contains('private-link')));
    expect(workSyncExplanation(snapshot, task, now), contains('确认状态'));
  });

  test('系统提醒避开跨夜免打扰，满分不提醒，保留重复提醒', () {
    final snapshot = StudyData()..work[task.key] = task;
    final deadline = DateTime.utc(2026, 12, 1, 0, 30);
    snapshot.setLocalDeadline(task, deadline, now);
    final events = planReminders(
      snapshot,
      const ReminderPreferences(enabled: true, leadHours: 10, repeat: true),
      now,
    );
    expect(events, hasLength(1));
    expect(
      DateTime.fromMillisecondsSinceEpoch(events.single.when, isUtc: true),
      DateTime.utc(2026, 12, 1),
    );
    final withoutQuiet = planReminders(
      snapshot,
      const ReminderPreferences(
        enabled: true,
        leadHours: 10,
        repeat: true,
        quiet: false,
      ),
      now,
    );
    expect(withoutQuiet, hasLength(2));
    expect(planReminders(snapshot, const ReminderPreferences(), now), isEmpty);
  });

  test('上课通知按北京时间排程，独立开关且调课后换标识', () {
    const lesson = Lesson(
      sourceId: 'old',
      courseId: 'math',
      title: '高等数学',
      date: '2026-12-01',
      periods: [1, 2],
      room: '教4-203',
      teacher: '',
    );
    final data = StudyData()
      ..timetable = const Timetable('2026-2027-1', '第一学期', 1, {
        1: WeekSchedule(['2026-12-01'], [lesson]),
      });
    final events = planReminders(
      data,
      const ReminderPreferences(classLeadMinutes: 10, quiet: false),
      now,
    );
    expect(events.single.course, isTrue);
    expect(
      DateTime.fromMillisecondsSinceEpoch(events.single.when, isUtc: true),
      DateTime.utc(2026, 12, 1, 0, 20),
    );
    expect(events.single.title, '高等数学 · 08:30 · 教4-203');
    expect(planReminders(data, const ReminderPreferences(), now), isEmpty);

    final moved = planReminders(
      StudyData()
        ..timetable = const Timetable('2026-2027-1', '第一学期', 1, {
          1: WeekSchedule(
            ['2026-12-01'],
            [
              Lesson(
                sourceId: 'new',
                courseId: 'math',
                title: '高等数学',
                date: '2026-12-01',
                periods: [3],
                room: '教4-203',
                teacher: '',
              ),
            ],
          ),
        }),
      const ReminderPreferences(classLeadMinutes: 10, quiet: false),
      now,
    );
    expect(moved.single.id, isNot(events.single.id));
    expect(
      moved.single.when,
      DateTime.utc(2026, 12, 1, 2, 15).millisecondsSinceEpoch,
    );
    final payload = jsonDecode(
      androidReminderPayload(
        data,
        const ReminderPreferences(classLeadMinutes: 10, quiet: false),
        now,
      ),
    ) as Map<String, dynamic>;
    expect(payload['days'], ['2026-12-01']);
    expect(payload['lessons'], hasLength(1));
    expect(payload['events'].single['course'], isTrue);
  });

  test('超星课堂活动只提醒进行中，重复同步去重，结束后可再次提醒', () {
    final page = classroomActivityPage(
      chaoxingActivityPage(
        courseId: '1',
        clazzId: '2',
        cpi: '3',
        fid: '4',
      ).toString(),
    )!;
    const preferences = ReminderPreferences(
      classroomActivities: true,
      quiet: false,
    );
    final data = StudyData();
    ClassroomActivities? snapshot(int status) => parseChaoxingActivities(
      {
        'result': 1,
        'data': {
          'activeList': [
            {'id': 9, 'activeType': 4, 'status': '$status', 'nameOne': '课堂提问'},
            {'id': 8, 'activeType': 4, 'status': 2},
            {'id': 7, 'activeType': 4, 'status': 0},
          ],
        },
      },
      page,
      '大学英语',
    );
    data.updateClassroomActivities([snapshot(1)!], now);
    final notice = data.notices.single;
    expect(notice.title, '抢答 · 课堂提问');
    expect(notice.activityPage, page);
    final event = planReminders(data, preferences, now).single;
    expect(event.activity, isTrue);
    final saved = StudyData.fromJson(
      jsonDecode(jsonEncode(data.toJson())) as Map<String, dynamic>,
    );
    expect(saved.notices.single.activityPage, page);
    final next = now.add(const Duration(minutes: 1));
    saved.updateClassroomActivities([snapshot(1)!], next);
    expect(planReminders(saved, preferences, next).single.id, event.id);
    expect(parseChaoxingActivities({'result': 0}, page, '大学英语'), isNull);
    saved.updateClassroomActivities([], next);
    expect(saved.notices.single.id, notice.id);
    saved.updateClassroomActivities([snapshot(2)!], next);
    expect(saved.notices, isEmpty);
    saved.updateClassroomActivities([snapshot(1)!], next);
    expect(planReminders(saved, preferences, next).single.id, isNot(event.id));
  });

  test('课表小组件区分上课中、下一节、无课与尚未同步', () {
    const lesson = Lesson(
      sourceId: 'english',
      courseId: 'english',
      title: '大学英语',
      date: '2026-12-01',
      periods: [3],
      room: '教2-214',
      teacher: '',
    );
    final agenda = LessonAgenda(
      const Timetable('2026-2027-1', '第一学期', 1, {
        1: WeekSchedule(['2026-12-01'], [lesson, lesson]),
      }),
      now,
    );
    expect(agenda.occurrences, hasLength(1));
    expect(windowsTimetableWidget(agenda, now)['focus'], contains('下一节'));
    final classDay = DateTime.utc(2026, 12, 1, 2);
    final sameDay = LessonAgenda(
      const Timetable('2026-2027-1', '第一学期', 1, {
        1: WeekSchedule(['2026-12-01'], [lesson]),
      }),
      classDay,
    );
    expect(sameDay.today(classDay), hasLength(1));
    expect(sameDay.nextChange(classDay), DateTime.utc(2026, 12, 1, 2, 25));
    expect(
      windowsTimetableWidget(sameDay, classDay)['lessons'],
      contains('教2-214'),
    );
    expect(
      windowsTimetableWidget(agenda, DateTime.utc(2026, 12, 1, 2, 40))['focus'],
      contains('上课中'),
    );
    final later = DateTime.utc(2026, 12, 2, 16);
    expect(
      windowsTimetableWidget(
        LessonAgenda(
          const Timetable('2026-2027-1', '第一学期', 1, {
            1: WeekSchedule(['2026-12-01', '2026-12-03'], []),
          }),
          later,
        ),
        later,
      )['lessons'],
      '今天没有课程',
    );
    expect(
      windowsTimetableWidget(LessonAgenda(null, now), now)['lessons'],
      '今日课表尚未同步',
    );
    expect(
      nextChinaDay(DateTime.utc(2026, 12, 1, 18)),
      DateTime.utc(2026, 12, 2, 16),
    );
  });

  test('超星课堂活动开关只影响活动通知，作业和课程提醒保持不变', () {
    final page = classroomActivityPage(
      chaoxingActivityPage(
        courseId: '1',
        clazzId: '2',
        cpi: '3',
        fid: '4',
      ).toString(),
    )!;
    final data = StudyData();
    final activity = parseChaoxingActivities(
      {
        'result': 1,
        'data': {
          'activeList': [
            {'id': 1, 'activeType': 4, 'status': 1, 'nameOne': '抢答'},
          ],
        },
      },
      page,
      '英语',
    )!;
    data.updateClassroomActivities([activity], now);
    const disabled = ReminderPreferences(
      enabled: true,
      classLeadMinutes: 0,
      classroomActivities: false,
      quiet: false,
    );
    final events = planReminders(data, disabled, now);
    expect(events.where((event) => event.activity), isEmpty);
    expect(disabled.toJson()['classroomActivities'], isFalse);
    final restored = ReminderPreferences.fromJson(disabled.toJson());
    expect(restored.classroomActivities, isFalse);
  });

  test('超星抢答使用短 HTTP 周期，页面内仍由 300ms 事件轮询确认', () {
    expect(ChaoxingQuickAnswer.interval, const Duration(seconds: 3));
    expect(ChaoxingQuickAnswer.interval, lessThan(const Duration(seconds: 12)));
  });

  test('旧提醒配置保留默认值并序列化新的上课提前量', () {
    final old = ReminderPreferences.fromJson(const {
      'enabled': true,
      'leadHours': 10,
    });
    expect(old.classLeadMinutes, 0);
    expect(old.sendsNotifications, isTrue);
    const saved = ReminderPreferences(classLeadMinutes: 15);
    final restored = ReminderPreferences.fromJson(saved.toJson());
    expect(restored.classLeadMinutes, 15);
    expect(restored.sendsNotifications, isTrue);
  });

  test('AI 用量隔离未知 token，暂停超过上限后的新请求并路由模型', () async {
    final root = await Directory.systemTemp.createTemp('study-ai-ledger-test-');
    addTearDown(() => root.delete(recursive: true));
    final store = StudyStore(supportDirectory: root);
    await store.open();
    const policy = AiPolicy(12, null, null, {
      Site.classviva: (model: 'math', effort: ReasoningLevel.xhigh),
    });
    await store.saveLocalSettings(aiPolicyKey, policy.toJson());
    final tracker = await AiAccounting.open(store, Site.classviva);
    const base = AiSettings('https://example.invalid/v1', 'base', 'fixture');
    expect(tracker.policy.route(base, Site.classviva).model, 'math');
    expect(tracker.policy.route(base, Site.chaoxing).model, 'base');
    await tracker.record(
      const AnswerRequestStats(Duration(seconds: 1), false, null, null, null),
    );
    expect(tracker.canRequest, isTrue);
    await tracker.record(
      const AnswerRequestStats(Duration(seconds: 2), true, 10, 2, 12),
    );
    expect(tracker.canRequest, isFalse);
    expect((await AiAccounting.open(store, Site.chaoxing)).canRequest, isFalse);
    final usage = (await AiAccounting.today(store))[Site.classviva]!;
    expect(
      (usage.tokens, usage.requests, usage.unknown, usage.failures),
      (12, 2, 1, 1),
    );
  });

  test('后台结果保留章节链接，并拒绝覆盖新快照或合并不完整的结果', () {
    final initial = chapter.markStale();
    final snapshot = StudyData()..work[initial.key] = initial;
    final prior = now.subtract(const Duration(minutes: 30));
    snapshot.synced[Site.chaoxing] = prior;
    final payload = {
      'chaoxing': {
        'base': prior.toIso8601String(),
        'updated': now.toIso8601String(),
        'complete': true,
        'work': [chapter.toJson()],
        'excluded': [],
      },
      'unipus': {
        'base': null,
        'updated': now.toIso8601String(),
        'complete': true,
        'work': [task.toJson()],
        'excluded': [],
      },
    };
    expect(applyBackgroundResults(snapshot, payload, now), isTrue);
    expect(snapshot.work[chapter.key]?.url, chapter.url);
    expect(snapshot.work[chapter.key]?.stale, isFalse);
    expect(snapshot.work[task.key], isNull);
    expect(applyBackgroundResults(snapshot, payload, now), isFalse);
  });

  test('超星活动页地址必须带 fid，缺参数时原站会停在空白加载页', () {
    final page = chaoxingActivityPage(
      courseId: '1',
      clazzId: '2',
      cpi: '3',
      fid: '4',
    );
    expect(page.queryParameters, {
      'courseid': '1',
      'clazzid': '2',
      'cpi': '3',
      'ut': 's',
      'fid': '4',
    });
    expect(classroomActivityPage(page.toString()), page);
    expect(
      classroomActivityPage(
        'https://mobilelearn.chaoxing.com/page/active/stuActiveList'
        '?courseid=1&clazzid=2&cpi=3&ut=s',
      ),
      isNull,
    );
    expect(
      classroomActivityPage(
        'https://mobilelearn.chaoxing.com/page/active/stuActiveList'
        '?courseid=1&clazzid=2&cpi=3&fid=4&ut=s&t=1',
      ),
      isNull,
    );
    expect(
      classroomActivityPage(
        'https://mobilelearn.chaoxing.com/page/active/stuActiveList'
        '?courseid=1&clazzid=2&cpi=3&fid=abc&ut=s',
      ),
      isNull,
    );
    expect(
      classroomActivityPage(
        'https://mobilelearn.chaoxing.com/page/active/stuActiveList'
        '?courseid=1&clazzid=2&cpi=3&fid=4&ut=x',
      ),
      isNull,
    );
  });

  testWidgets('公式渲染极限和分式，异常 TeX 可回退', (tester) async {
    const unsupported = r'$\notasupportedcommand{a}$';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 190,
            child: Column(
              children: [
                MathText(
                  r'计算 $\lim\_{ x \rightarrow +\infty } \frac{2 x + 5}{\ln(3 + 3 e^{x})}$。',
                ),
                MathText(unsupported),
              ],
            ),
          ),
        ),
      ),
    );
    final formula = tester.widgetList<Math>(find.byType(Math)).first;
    expect(formula.parseError, isNull);
    expect(find.text(unsupported), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
