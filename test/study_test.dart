import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart';
import 'package:image/image.dart' as raster;
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/chaoxing.dart';
import 'package:study_alarm/materials.dart';
import 'package:study_alarm/sites.dart';
import 'package:study_alarm/study.dart';

const math = Work(
  id: '1',
  site: Site.classviva,
  title: '微积分',
  course: '高等数学',
  state: WorkState.unknown,
);
const chapter = Work(
  id: '2',
  site: Site.chaoxing,
  title: '单元练习',
  course: '英语',
  state: WorkState.unknown,
  dateHint: '11-19',
);

Lesson lesson(String room) => Lesson(
  sourceId: 'session-1',
  courseId: 'math',
  title: '高等数学',
  date: '2026-11-20',
  periods: [1, 2],
  room: room,
  teacher: '老师',
);

void main() {
  test('层级课程和教材任务都按基础课程筛选', () {
    expect(courseSelectionKey('英语 · 第一章'), '英语');
    expect(courseSelected({'英语'}, '英语 · 第一章'), isTrue);
    expect(courseSelected({'英语教材'}, '英语教材 · Unit 2 · Task 1'), isTrue);
    expect(courseSelected({'英语'}, '数学'), isFalse);
  });

  test('平台课程选择持久化，并只更新选中的课程', () {
    final first = const Work(
      id: 'first',
      site: Site.classviva,
      title: '作业一',
      course: '课程甲',
      state: WorkState.pending,
    );
    final second = const Work(
      id: 'second',
      site: Site.classviva,
      title: '作业二',
      course: '课程乙',
      state: WorkState.pending,
    );
    final catalogFirst = const Work(
      id: 'catalog-first',
      site: Site.unipus,
      title: '单元一',
      course: '课程甲',
      state: WorkState.pending,
    );
    final catalogSecond = const Work(
      id: 'catalog-second',
      site: Site.unipus,
      title: '单元二',
      course: '课程乙',
      state: WorkState.pending,
    );
    final data = StudyData()
      ..mergeWork([first, second])
      ..mergeCatalog([catalogFirst, catalogSecond]);
    data.availableCourses[Site.classviva] = {'课程甲', '课程乙'};
    data.selectedCourses[Site.classviva] = {'课程甲'};
    data.nearDays = 3;
    data.setSelectedCourses(Site.unipus, {'课程甲'});
    data.updateWork(
      Site.classviva,
      [first],
      complete: true,
      scope: (item) => item.course == '课程甲',
    );
    data.updateCatalog(
      [catalogFirst],
      complete: true,
      scope: (item) => item.course == '课程甲',
    );
    expect(data.work.keys, contains(second.key));
    expect(data.catalog.keys, contains(catalogSecond.key));
    final restored = StudyData.fromJson(
      jsonDecode(jsonEncode(data.toJson())) as Map<String, dynamic>,
    );
    expect(restored.coursesFor(Site.classviva), {'课程甲'});
    expect(restored.coursesFor(Site.unipus), {'课程甲'});
    expect(restored.nearDays, 3);
    expect(
      restored.courseOptions(Site.classviva),
      unorderedEquals(['课程甲', '课程乙']),
    );
  });

  test('临期窗口按档案配置生效', () {
    final due = DateTime.utc(2026, 12, 5);
    final work = Work(
      id: 'near-days',
      site: Site.classviva,
      title: '临期测试',
      course: '课程甲',
      state: WorkState.pending,
      due: due,
    );
    final data = StudyData()..mergeWork([work]);
    final now = DateTime.utc(2026, 12, 2);
    expect(data.isDueSoon(work, now), isFalse);
    data.nearDays = 3;
    expect(data.isDueSoon(work, now), isTrue);
  });

  test('按北京时间选中缓存课表的实际周次', () {
    const timetable = Timetable('20261', '秋季', 12, {
      12: WeekSchedule(['2026-11-22'], []),
      13: WeekSchedule(['2026-11-23', '2026-11-25'], []),
    });
    expect(timetable.weekOn(DateTime.utc(2026, 11, 22, 15, 59)), 12);
    expect(timetable.weekOn(DateTime.utc(2026, 11, 22, 16)), 13);
    expect(timetable.weekOn(DateTime.utc(2026, 11, 25)), 13);
    expect(timetable.weekOn(DateTime.utc(2026, 12, 1)), isNull);
  });

  test('章节刷新只更新本章且保留其他章节和账号作业', () {
    Work task(String id, Site site, WorkState state) =>
        Work(id: id, site: site, title: id, course: '示例', state: state);
    final first = task('3:4:11', Site.chaoxing, WorkState.pending);
    final removed = task('3:4:12', Site.chaoxing, WorkState.pending);
    final outside = task('3:5:11', Site.chaoxing, WorkState.pending);
    final math = task('1', Site.classviva, WorkState.pending);
    final done = task(first.id, first.site, WorkState.submitted);
    final data = StudyData()..mergeWork([first, removed, outside, math]);
    bool scope(Work work) => chaoxingChapterKey(work) == '3:4';
    data.updateWork(Site.chaoxing, [], complete: false, scope: scope);
    expect(data.work[first.key]?.stale, isTrue);
    expect(data.work[outside.key]?.stale, isFalse);
    data.updateWork(
      Site.chaoxing,
      [done, task(outside.id, outside.site, WorkState.submitted)],
      complete: true,
      excluded: {outside.key},
      scope: scope,
    );
    expect(data.work.values, unorderedEquals([done, outside, math]));
  });

  test('引用课文段落编号的题在缺少原文时不猜答案', () async {
    final result = await draftAnswers(
      const AiSettings('https://example.test', 'test', ''),
      Site.chaoxing,
      const [Blank('1', '第 1 题', 'Read Paras. 11–14 again.', 1, 1)],
    );
    expect(result.answers, isEmpty);
    expect(result.skipped.values.single, contains('课文'));
  });

  test('AI 缓慢分段回包超时后改用流式请求并全部生成', () async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final closed = Completer<void>();
    Socket? slow;
    Timer? trickle;
    var requests = 0;
    addTearDown(() async {
      trickle?.cancel();
      slow?.destroy();
      await api.close(force: true);
    });
    api.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      if (++requests > 1) {
        final payload = jsonDecode(body) as Map;
        final groups = jsonDecode(payload['messages'][1]['content'] as String);
        request.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode([
                    for (final group in groups as List)
                      for (final field in (group['fields'] as List))
                        {'id': field['id'], 'answer': 'ready'},
                  ]),
                },
              },
            ],
          }),
        );
        await request.response.close();
        return;
      }
      final reply = jsonEncode({
        'choices': [
          {
            'message': {'content': '[{"id":1,"answer":"ready"}]'},
          },
        ],
      });
      const chunks = 20;
      final socket = await request.response.detachSocket(writeHeaders: false);
      slow = socket;
      socket.listen(
        (_) {},
        onDone: () {
          trickle?.cancel();
          closed.complete();
        },
      );
      socket.write(
        'HTTP/1.1 200 OK\r\nContent-Length: ${reply.length + chunks}\r\n\r\n',
      );
      trickle = Timer.periodic(const Duration(milliseconds: 40), (timer) {
        socket.write(' ');
        if (timer.tick == chunks) {
          timer.cancel();
          socket.write(reply);
        }
      });
    });
    final preview = await runZoned(
      () => draftAnswers(
        AiSettings('http://127.0.0.1:${api.port}', 'test', ''),
        Site.chaoxing,
        [
          for (var index = 1; index <= 11; index++)
            Blank('$index', '第 $index 空', 'Fill in the word.', 1, 1),
        ],
      ),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) =>
            parent.createTimer(
              zone,
              duration == const Duration(seconds: 65)
                  ? const Duration(milliseconds: 300)
                  : duration,
              callback,
            ),
      ),
    );
    await closed.future.timeout(const Duration(seconds: 2));
    expect(requests, 3);
    expect(preview.skipped, isEmpty);
    expect(preview.answers, hasLength(11));
    expect(
      preview.answers.map((answer) => answer.value),
      everyElement('ready'),
    );
  });

  test('首次同步建立基准，失败时保留旧周，只提醒实际的教室变化', () {
    final data = StudyData();
    final now = DateTime.utc(2026, 11, 19, 2);
    data.updateTimetable(
      Timetable('1', '秋季学期', 12, {
        12: WeekSchedule(['2026-11-20'], [lesson('原教室')]),
        13: const WeekSchedule(['2026-11-23'], []),
      }),
      now,
    );
    expect(data.notices, isEmpty);
    final updated = Timetable('1', '秋季学期', 12, {
      12: WeekSchedule(['2026-11-20'], [lesson('新教室')]),
    });
    data.updateTimetable(updated, now);
    data.updateTimetable(updated, now.add(const Duration(minutes: 1)));
    expect(data.timetable!.weeks.keys, containsAll([12, 13]));
    expect(data.notices.single.title, '高等数学 换教室');
    expect(data.notices.single.detail, contains('原教室'));
  });

  test('跨周移动同一课时只报一次调课，不合并不同排课记录', () {
    final now = DateTime.utc(2026, 11, 19, 2);
    final original = lesson('原教室');
    Lesson moved(String id) => Lesson(
      sourceId: id,
      courseId: original.courseId,
      title: original.title,
      date: '2026-11-23',
      periods: [3, 4],
      room: '新教室',
      teacher: original.teacher,
    );
    final baseline = Timetable('1', '秋季学期', 12, {
      12: WeekSchedule(['2026-11-20'], [original]),
      13: const WeekSchedule(['2026-11-23'], []),
    });
    Timetable changed(Lesson entry) => Timetable('1', '秋季学期', 12, {
      12: const WeekSchedule(['2026-11-20'], []),
      13: WeekSchedule(['2026-11-23'], [entry]),
    });
    final sameLesson = StudyData()
      ..updateTimetable(baseline, now)
      ..updateTimetable(changed(moved(original.sourceId)), now);
    expect(sameLesson.notices.single.title, '高等数学 调课');
    expect(sameLesson.notices.single.detail, contains('2026-11-20'));
    expect(sameLesson.notices.single.detail, contains('2026-11-23'));

    final unrelated = StudyData()
      ..updateTimetable(baseline, now)
      ..updateTimetable(changed(moved('different-source')), now);
    expect(
      unrelated.notices.map((notice) => notice.title),
      unorderedEquals(['高等数学 新增', '高等数学 取消']),
    );
  });

  test('临期状态会核对和去重，详情失败保留上一状态与新截止时间', () {
    final now = DateTime.utc(2026, 11, 19, 2);
    Work quiz(WorkState state, {DateTime? due, bool stale = false}) => Work(
      id: math.id,
      site: math.site,
      title: math.title,
      course: math.course,
      state: state,
      stale: stale,
      due: due ?? now.add(const Duration(hours: 12)),
    );
    final pending = quiz(WorkState.pending);
    final data = StudyData()
      ..updateWork(Site.classviva, [
        quiz(WorkState.unknown, stale: true),
      ], complete: false);
    data.checkDeadlines(now);
    expect(data.notices.single.title, contains('请确认完成状态'));
    expect(data.notices.single.detail, contains('状态待确认'));
    data.updateWork(Site.classviva, [pending], complete: true);
    final restored = StudyData.fromJson(
      jsonDecode(jsonEncode(data.toJson())) as Map<String, dynamic>,
    );
    restored.checkDeadlines(now.add(const Duration(hours: 1)));
    expect(restored.notices.single.workKey, pending.key);
    expect(restored.notices.single.title, '微积分即将截止');
    final revisedDue = now.add(const Duration(hours: 16));
    restored.updateWork(Site.classviva, [
      quiz(WorkState.unknown, due: revisedDue, stale: true),
    ], complete: false);
    final stale = restored.work[pending.key]!;
    expect(stale.stale, isTrue);
    expect(stale.due, revisedDue);
    expect(stale.state, WorkState.pending);
    expect(restored.isDueSoon(stale, now), isTrue);
    restored.checkDeadlines(now);
    expect(restored.notices.first.detail, contains('待完成 · '));
    expect(restored.notices.first.detail, contains('待刷新'));
  });

  test('作业删除、完成、过期和改期时同步撤下旧提醒', () {
    final now = DateTime.utc(2026, 11, 19, 2);
    Work work(DateTime due, {WorkState state = WorkState.pending}) => Work(
      id: 'deadline',
      site: Site.classviva,
      title: '微积分',
      course: '高等数学',
      state: state,
      due: due,
    );
    final first = work(now.add(const Duration(hours: 12)));
    final data = StudyData()
      ..updateWork(Site.classviva, [first], complete: true)
      ..checkDeadlines(now);
    final originalId = data.notices.single.id;
    data.read.add(originalId);

    final revised = work(now.add(const Duration(hours: 16)));
    data
      ..updateWork(Site.classviva, [revised], complete: true)
      ..checkDeadlines(now);
    expect(data.notices, hasLength(1));
    expect(data.notices.single.id, isNot(originalId));
    expect(data.notices.single.detail, contains(formatChina(revised.due!)));
    expect(data.read, isEmpty);

    data
      ..updateWork(Site.classviva, [
        work(revised.due!, state: WorkState.submitted),
      ], complete: true)
      ..checkDeadlines(now);
    expect(data.notices, isEmpty);

    data
      ..updateWork(Site.classviva, [revised], complete: true)
      ..checkDeadlines(now);
    expect(data.notices, hasLength(1));
    data
      ..updateWork(Site.classviva, const [], complete: true)
      ..checkDeadlines(now);
    expect(data.work, isEmpty);
    expect(data.notices, isEmpty);

    data
      ..updateWork(Site.classviva, [first], complete: true)
      ..checkDeadlines(now)
      ..checkDeadlines(first.due!.add(const Duration(minutes: 1)));
    expect(data.notices, isEmpty);
  });

  test('中文午别可写在时间之后', () {
    expect(
      parseDeadline('2026年11月20日 3:30 下午'),
      DateTime.utc(2026, 11, 20, 7, 30),
    );
    expect(
      parseDeadline('2026年11月20日 3:30 p.m.'),
      DateTime.utc(2026, 11, 20, 7, 30),
    );
  });

  test('Classviva 优先使用整份最高分和带时分的截止日期', () {
    final result = parseClassvivaQuiz(
      parse('''
      <body id="page-mod-quiz-view"><div role="main">
      <div data-region="activity-dates"><div><strong>Closes:</strong> 2026年11月20日 星期五 23:59</div></div>
      <h3>最高分: 7.00/8.00。</h3>
      <table class="quizattemptsummary"><tr><td>分数</td><td>10.00/10.00</td></tr>
      <tr><td>Grade</td><td>8.00/8.00</td></tr></table>
      </div></body>
    '''),
      math,
    );
    expect(result.score, 7);
    expect(result.maximum, 8);
    expect(result.below, isTrue);
    expect(result.state, WorkState.submitted);
    expect(result.due, DateTime.utc(2026, 11, 20, 15, 59));
    expect(parseDeadline('2026年02月30日 15:30'), isNull);
    expect(parseDeadline('11-19'), isNull);
  });

  test('Classviva 区分未提交、已完成和重试', () {
    Work interpret(String text) => parseClassvivaQuiz(
      parse('''
      <body id="page-mod-quiz-view"><div role="main">
      <form action="/mod/quiz/startattempt.php"><button>$text</button></form>
      </div></body>
    '''),
      math,
    );
    expect(interpret('现在试答测验').state, WorkState.pending);
    expect(interpret('继续试答').state, WorkState.inProgress);
    expect(interpret('再次尝试测验').state, WorkState.submitted);
  });

  test('Classviva 剩余次数结合个人历史，排除预览和重复显示', () {
    Work interpret(String history) => parseClassvivaQuiz(
      parse('''
        <body id="page-mod-quiz-view"><main role="main">
        <div class="quizinfo"><p>允许试答次数：5</p><p>评分方法：最高分</p></div>
        $history
        </main></body>
      '''),
      math,
    );
    final result = interpret('''
      <table class="quizattemptsummary"><tbody>
        <tr><td>1</td><td>完成</td></tr>
        <tr><td>预览</td><td>完成</td></tr>
      </tbody></table>
      <ul class="list-unstyled">
        <li><div class="card"><div class="card-header"><h4 class="card-title">试答 1</h4></div></div></li>
        <li><div class="card"><div class="card-header"><h4 class="card-title">第 3 次试答</h4></div></div></li>
      </ul>
      <form action="/mod/quiz/startattempt.php"><button>继续试答</button></form>
    ''');
    expect(result.quizAttempts?.remaining, 3);
    expect(
      Work.fromJson(result.markStale().toJson()).quizAttempts?.remaining,
      3,
    );
    expect(
      interpret('''
        <form action="/mod/quiz/startattempt.php"><button>再次尝试测验</button></form>
      ''').quizAttempts,
      isNull,
    );
  });

  test('Classviva 区分剩余零次、不限与原站未提供', () {
    QuizAttempts? interpret(String info, [String access = '']) =>
        parseClassvivaAttempts(
          parse('''
            <main><div class="quizinfo">$info</div>
            <div class="quizattempt">$access</div></main>
          ''').querySelector('main')!,
        );
    expect(
      interpret('Attempts allowed: 5', 'No more attempts are allowed.'),
      isA<QuizAttempts>().having((quota) => quota.remaining, 'remaining', 0),
    );
    expect(interpret('Attempts allowed: unlimited')?.label, '作答次数不限');
    expect(interpret('剩余可作答次数：2 次')?.remaining, 2);
    expect(
      interpret('Grading method: Highest grade', 'This quiz is closed'),
      isNull,
    );
  });

  test('Classviva 从最终成绩整句读取总分，不采用最后一次试答成绩', () {
    for (final title in [
      '您这次测验的最终成绩是9.00/9.00。',
      'Your final grade for this quiz is 9.00/9.00.',
    ]) {
      final result = parseClassvivaQuiz(
        parse('''
          <body id="page-mod-quiz-view"><main role="main">
          <h3>$title</h3>
          <table class="quizattemptsummary"><tr><td>Grade</td><td>0.00/9.00</td></tr></table>
          </main></body>
        '''),
        math,
      );
      expect(result.score, 9);
      expect(result.maximum, 9);
      expect(result.full, isTrue);
    }
  });

  test('Classviva 按原站参数查询已选课程，跳过推荐题库', () async {
    const method =
        'core_course_get_enrolled_courses_by_timeline_classification';
    final client = RecordedSite(Site.classviva, [
      SitePage(Uri.parse(Site.classviva.entry), '''
        <body id="page-my-index">
          <aside data-region="courses-view">
            <a class="coursename" href="/course/view.php?id=2">推荐题库</a>
          </aside>
          <div data-region="myoverview"></div>
          <script>var config = {"sesskey":"fixture"};</script>
        </body>
      '''),
      SitePage(
        Uri.https(classvivaHost, '/lib/ajax/service.php', {
          'sesskey': 'fixture',
          'info': method,
        }),
        '[{"error":false,"data":{"courses":[{"id":1,"fullname":"高等数学"}]}}]',
      ),
      SitePage(Uri.https(classvivaHost, '/course/view.php', {'id': '1'}), '''
        <body id="page-course-view-weeks"><div role="main">
          <div class="activity"><a href="/mod/quiz/view.php?id=5">函数</a></div>
        </div></body>
      '''),
      SitePage(Uri.https(classvivaHost, '/mod/quiz/view.php', {'id': '5'}), '''
        <body id="page-mod-quiz-view"><div role="main">
          <div data-region="activity-dates">
            <p><strong>Closes:</strong> 2026年11月30日 23:59</p>
          </div>
          <form action="/mod/quiz/startattempt.php"><button>开始试答</button></form>
        </div></body>
      '''),
    ]);
    addTearDown(client.close);

    final synced = await syncClassviva(client);
    final query = (client.readQueries.single as List).single as Map;
    expect(query['methodname'], method);
    expect(query['args']['requiredfields'], [
      'id',
      'fullname',
      'shortname',
      'showcoursecategory',
      'showshortname',
      'visible',
      'enddate',
    ]);
    expect(synced.failures, 0);
    expect(synced.workCount, 1);
    expect(synced.work.single.state, WorkState.pending);
    expect(synced.work.single.due, DateTime.utc(2026, 11, 30, 15, 59));
  });

  test('超星只收录有任务点的测验，部分同步失败时也移除已确认的非任务点', () async {
    final client = _TaskPointSite();
    addTearDown(client.close);
    final result = await syncChaoxing(client);
    expect(client.readJobs, ['j1', 'j2']);
    expect(result.workCount, 2);
    expect(result.failures, 1);
    expect(result.work.map((work) => work.state), [
      WorkState.pending,
      WorkState.submitted,
    ]);
    expect(result.work.map((work) => work.chapterTasks?.remaining), [2, 2]);
    final scoped = await syncChaoxingChapter(client, result.work.last);
    expect(scoped.work.last.state, WorkState.submitted);
    expect(scoped.work.last.chapterTasks?.completed, isTrue);
    final optional = Work(
      id: '22:33:46:0',
      site: Site.chaoxing,
      course: '英语',
      title: '自选练习',
      state: WorkState.pending,
      due: DateTime.utc(2026, 11, 25, 6),
    );
    expect(result.excludedWork, {optional.key});
    final data = StudyData()
      ..updateWork(Site.chaoxing, [optional], complete: true)
      ..checkDeadlines(DateTime.utc(2026, 11, 25));
    final notice = data.notices.single;
    data.read.add(notice.id);
    data.updateWork(
      Site.chaoxing,
      result.work,
      complete: false,
      excluded: result.excludedWork,
    );
    expect(
      data.work.keys,
      unorderedEquals(result.work.map((work) => work.key)),
    );
    expect(
      data.notices.where((notice) => notice.workKey == optional.key),
      isEmpty,
    );
    expect(data.read, isNot(contains(notice.id)));
  });

  test('超星标题截止日按北京时间进入临期，旧快照可用且提醒去重', () {
    const pending = Work(
      id: 'today',
      site: Site.chaoxing,
      title: '单元练习',
      course: '英语',
      state: WorkState.pending,
      dateHint: '11-23',
    );
    const graded = Work(
      id: 'graded',
      site: Site.chaoxing,
      title: '已满分练习',
      course: '英语',
      state: WorkState.submitted,
      dateHint: '11-23',
      score: 10,
      maximum: 10,
    );
    final before = DateTime.utc(2026, 11, 22, 15, 59);
    final today = DateTime.utc(2026, 11, 23, 13, 16);
    final data = StudyData()
      ..updateWork(Site.chaoxing, [pending, graded], complete: true);
    data.synced[Site.chaoxing] = before;
    data.checkDeadlines(before);
    expect(data.notices, isEmpty);
    expect(data.isDueSoon(pending, today), isTrue);
    expect(data.isDueSoon(pending.markStale(), today), isTrue);
    expect(data.isDueSoon(graded, today), isFalse);
    final midnight = DateTime.utc(2026, 11, 23, 16);
    expect(data.reminderDeadline(pending, today), midnight);
    expect(data.isDueSoon(pending, midnight), isFalse);
    expect(data.deadlineLabel(pending, today), '截止 11月23日');
    expect(pending.due, isNull);
    data.checkDeadlines(today);
    final restored = StudyData.fromJson(
      jsonDecode(jsonEncode(data.toJson())) as Map<String, dynamic>,
    );
    restored.checkDeadlines(today.add(const Duration(minutes: 5)));
    expect(restored.notices.single.workKey, pending.key);
    expect(restored.notices.single.detail, contains('截止 11月23日'));
  });

  test('超星无年份的标题日期按同步时所在学期跨年解释', () {
    Work parseTitle(String title) => parseChaoxingWork(
      parse(
        '<div id="RightCon"><div class="testTit_status">待完成</div>'
        '<div class="ceyan_name"><h3>$title</h3></div></div>',
      ),
      chapter,
    );
    final data = StudyData();
    data.synced[Site.chaoxing] = DateTime.utc(2026, 12, 30);
    final january = parseTitle('单元练习（1月2日）');
    final december = parseTitle('单元练习 12-31截止');
    final januaryDate = DateTime.utc(2027, 1, 2, 9);
    expect(data.isDueSoon(january, januaryDate), isTrue);
    expect(data.isDueSoon(december, januaryDate), isFalse);
    expect(
      data.reminderDeadline(january, januaryDate),
      DateTime.utc(2027, 1, 2, 16),
    );
    expect(
      data.reminderDeadline(parseTitle('单元练习（2028-01-02）'), januaryDate),
      DateTime.utc(2028, 1, 2, 16),
    );
    expect(
      data.reminderDeadline(parseTitle('单元练习（2-30）'), januaryDate),
      isNull,
    );
    expect(data.isDueSoon(january, DateTime.utc(2028, 1, 2, 9)), isFalse);
  });

  test('超星作业页明确截止时间优先于标题日期', () {
    final result = parseChaoxingWork(
      parse('''
      <div id="RightCon"><div class="testTit_status">已完成</div>
      <div class="ceyan_name"><h3>练习</h3><span>题量: 1</span><span>满分: 10.0</span></div>
      <span class="achievement">本次成绩<i>8</i>分</span></div>
    '''),
      chapter,
    );
    expect(result.state, WorkState.submitted);
    expect(result.score, 8);
    expect(result.maximum, 10);
    expect(result.below, isTrue);
    expect(result.due, isNull);
    expect(result.dateHint, '11-19');
    final scheduled = parseChaoxingWork(
      parse('''
      <div id="RightCon"><div class="testTit_status">待完成</div>
      <div class="ceyan_name"><h3>练习</h3><span>满分: 10.0</span></div>
      <div>截止时间：2026-11-20 23:59</div></div>
    '''),
      chapter,
    );
    expect(scheduled.due, DateTime.utc(2026, 11, 20, 15, 59));
    expect(scheduled.state, WorkState.pending);
    final data = StudyData()
      ..updateWork(Site.chaoxing, [scheduled], complete: true)
      ..checkDeadlines(DateTime.utc(2026, 11, 20, 0), site: Site.classviva);
    expect(data.notices, isEmpty);
    data.checkDeadlines(DateTime.utc(2026, 11, 20, 0), site: Site.chaoxing);
    expect(data.notices.single.workKey, scheduled.key);
  });

  test('超星区分截止锁定、待批阅及已完成但未显示总分', () {
    Work read(String status, String extra) => parseChaoxingWork(
      parse('''
        <div id="RightCon"><div class="testTit_status">$status</div>
        <div class="ceyan_name"><h3>练习</h3><span>满分: 14.0</span>$extra</div>
        <div class="TiMu"><div class="answerScore"><span class="scoreNum">3</span></div></div></div>
      '''),
      chapter,
    );
    final closed = read('', '截止时间: 2026-10-15 23:55:00（已截止，不能作答）');
    expect(closed.status, '已截止 · 无法作答');
    expect(closed.due, DateTime.utc(2026, 10, 15, 15, 55));
    expect(closed.needsStatusCheck, isFalse);
    final awaiting = read('待批阅', '');
    expect(awaiting.status, '已提交 · 待批阅');
    final noGrade = read('已完成', '');
    expect(noGrade.status, '已完成 · 原站未显示成绩');
    expect(noGrade.maximum, 14);
    expect(noGrade.score, isNull);
    expect(Work.fromJson(noGrade.markStale().toJson()).status, noGrade.status);
    expect(read('', '').state, WorkState.unknown);
  });

  test('AI 配置可连接 Chat Completions 并过滤无效答案', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requestSeen = server.first.then((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content':
                    '[{"id":1,"answer":" 4 "},{"id":1,"answer":"5"},'
                    '{"id":9,"answer":"超出题号"},{"id":2,"answer":" "}]',
              },
            },
          ],
        }),
      );
      await request.response.close();
      expect(request.method, 'POST');
      expect(request.uri.path, '/v1/chat/completions');
      expect(
        request.headers.value(HttpHeaders.authorizationHeader),
        'Bearer test-key',
      );
      expect(payload['model'], 'test-model');
      expect(payload['messages'][1]['content'], contains('2 + 2'));
    });
    const first = Blank('field-1', '第 1 空', '2 + 2 = 【第 1 空】', 1, 1);
    const second = Blank('field-2', '第 2 空', '2 + 3 = 【第 1 空】', 1, 1);
    final answers = await draftAnswers(
      AiSettings('http://127.0.0.1:${server.port}', 'test-model', 'test-key'),
      Site.classviva,
      [first, second],
    );
    await requestSeen;
    expect(answers.answers.single.blank, first);
    expect(answers.answers.single.value, '4');
    expect(answers.skipped.keys, [second]);
  });

  test('AI 分批请求遇到网关超时后自动拆分重试', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final batches = <int>[];
    final streams = <bool>[];
    final progress = <(int, int)>[];
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      streams.add(payload['stream'] == true);
      final groups = jsonDecode(payload['messages'][1]['content'] as String);
      final count = (groups as List).single['fields'] as List;
      batches.add(count.length);
      request.response.headers.contentType = ContentType.json;
      if (batches.length <= 2) {
        request.response.statusCode = 504;
      } else {
        request.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode([
                    for (var index = 1; index <= count.length; index++)
                      {'id': index, 'answer': 'answer $batches-$index'},
                  ]),
                },
              },
            ],
          }),
        );
      }
      await request.response.close();
    });
    const blanks = [
      Blank('one', '第 1 空', 'Complete the notes.', 1, 3),
      Blank('two', '第 2 空', 'Complete the notes.', 2, 3),
      Blank('three', '第 3 空', 'Complete the notes.', 3, 3),
    ];
    final result = await draftAnswers(
      AiSettings('http://127.0.0.1:${server.port}', 'test-model', ''),
      Site.chaoxing,
      blanks,
      onBatch: (current, total) => progress.add((current, total)),
    );
    expect(batches, [3, 3, 2, 1]);
    expect(streams, [false, true, false, false]);
    expect(progress, [(1, 1), (2, 2), (3, 4), (4, 4)]);
    expect(result.answers, hasLength(3));
    expect(result.skipped, isEmpty);
  });

  test('AI 网关超时后改用 SSE 流式回退并解析增量答案', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    var streamed = false;
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      requests++;
      if (requests == 1) {
        request.response.statusCode = 504;
        await request.response.close();
        return;
      }
      streamed = payload['stream'] == true;
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      for (final chunk in ['[{"id":1,"answer":"stream', 'ed"}]']) {
        request.response.write(
          'data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': chunk},
              },
            ],
          })}\n\n',
        );
      }
      request.response.write('data: [DONE]\n\n');
      await request.response.close();
    });
    final result = await draftAnswers(
      AiSettings('http://127.0.0.1:${server.port}', 'test-model', ''),
      Site.chaoxing,
      const [Blank('one', '第 1 空', 'Complete the sentence.', 1, 1)],
    );
    expect(requests, 2);
    expect(streamed, isTrue);
    expect(result.answers.single.value, 'streamed');
    expect(result.skipped, isEmpty);
  });

  test('配对题遇到网关错误时整组重试，保持答案一一对应', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final counts = <int>[];
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final groups =
          jsonDecode(payload['messages'][1]['content'] as String) as List;
      final count = (groups.single['fields'] as List).length;
      counts.add(count);
      if (counts.length == 1) {
        request.response.statusCode = 503;
      } else {
        request.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode([
                    for (var index = 1; index <= count; index++)
                      {
                        'id': index,
                        'optionIds': [index],
                      },
                  ]),
                },
              },
            ],
          }),
        );
      }
      await request.response.close();
    });
    const options = [
      ChoiceOption('one', 'First item'),
      ChoiceOption('two', 'Second item'),
      ChoiceOption('three', 'Third item'),
    ];
    final result = await draftAnswers(
      AiSettings('http://127.0.0.1:${server.port}', 'test-model', ''),
      Site.unipus,
      [
        for (var index = 1; index <= options.length; index++)
          Blank(
            'pair-$index',
            '第 $index 项',
            'Match the lines.',
            index,
            options.length,
            group: 'pair',
            kind: 'single',
            options: options,
            sequence: true,
          ),
      ],
    );
    expect(counts, [3, 3]);
    expect(
      result.answers.map((draft) => draft.chosenOptions.single.key),
      options.map((option) => option.key),
    );
    expect(result.skipped, isEmpty);
  });

  test('流式回退被网关拒绝后仍按原超时拆分整批', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final statuses = <int>[];
    final batches = <int>[];
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final groups =
          jsonDecode(payload['messages'][1]['content'] as String) as List;
      final fields = groups.single['fields'] as List;
      batches.add(fields.length);
      if (statuses.isEmpty) {
        statuses.add(504);
        request.response.statusCode = 504;
      } else if (payload['stream'] == true) {
        statuses.add(400);
        request.response.statusCode = 400;
      } else {
        statuses.add(200);
        request.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode([
                    for (var index = 1; index <= fields.length; index++)
                      {'id': index, 'answer': 'answer $index'},
                  ]),
                },
              },
            ],
          }),
        );
      }
      await request.response.close();
    });
    const blanks = [
      Blank('one', '第 1 空', 'Complete the notes.', 1, 3),
      Blank('two', '第 2 空', 'Complete the notes.', 2, 3),
      Blank('three', '第 3 空', 'Complete the notes.', 3, 3),
    ];
    final result = await draftAnswers(
      AiSettings('http://127.0.0.1:${server.port}', 'test-model', ''),
      Site.chaoxing,
      blanks,
    );
    expect(statuses, [504, 400, 200, 200]);
    expect(batches, [3, 3, 2, 1]);
    expect(result.answers, hasLength(3));
    expect(result.skipped, isEmpty);
  });

  test('Classviva 的 AI 草稿用 e 的幂保留指数值和运算顺序', () async {
    const examples = {
      '(3-exp(-2))/(exp(-2)-4)': '(3-e^(-2))/(e^(-2)-4)',
      'exp (1+exp(-2))^2': '(e^(1+e^(-2)))^2',
      'exp(x) ** 2': '(e^(x)) ** 2',
      'exp(2)!': '(e^(2))!',
      '[exp(-2),exp(3))': '[e^(-2),e^(3))',
      'e^(-2)+sqrt(2)*pi': 'e^(-2)+sqrt(2)*pi',
      'my_exp(x)+math.exp(x)+exp()+exp(x': 'my_exp(x)+math.exp(x)+exp()+exp(x',
    };
    final input = [...examples.keys, 'exp(x)^2'];
    final blanks = [
      for (final (index, _) in examples.keys.indexed)
        Blank('field-$index', '第 ${index + 1} 空', '计算表达式 $index', 1, 1),
      const Blank('limited', '长度受限', '求幂', 1, 1, maxLength: 8),
    ];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final prompts = <String>[];
    final fieldsSeen = <Map>[];
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      prompts.add(payload['messages'][0]['content'] as String);
      final groups =
          jsonDecode(payload['messages'][1]['content'] as String) as List;
      fieldsSeen.add((groups.last['fields'] as List).single as Map);
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode([
                  for (final (index, value) in input.indexed)
                    {'id': index + 1, 'answer': value},
                ]),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final settings = AiSettings(
      'http://127.0.0.1:${server.port}',
      'test-model',
      '',
    );
    final classviva = await draftAnswers(settings, Site.classviva, blanks);
    final chaoxing = await draftAnswers(settings, Site.chaoxing, blanks);

    expect(prompts.first, contains('自然指数写成 e^(...)'));
    expect(prompts, everyElement(contains('maxLength')));
    expect(fieldsSeen.map((field) => field['maxLength']), [8, 8]);
    expect(prompts.last, isNot(contains('WeBWorK')));
    expect(classviva.answers.map((answer) => answer.value), examples.values);
    expect(classviva.skipped.keys, [blanks.last]);
    expect(classviva.skipped[blanks.last], contains('超过 8 个字符'));
    expect(chaoxing.answers.map((answer) => answer.value), input);
  });

  test('AI 连接测试要求文字计算和真实的图片颜色识别', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final prompts = <Object>[];
    var corruptResponse = false;
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final content = (payload['messages'] as List).last['content'] as Object;
      prompts.add(content);
      var answer = '5';
      if (content is List) {
        final dataUrl = content.last['image_url']['url'] as String;
        final png = raster.decodePng(base64Decode(dataUrl.split(',').last))!;
        final pixel = png.getPixel(24, 24);
        answer = switch ((pixel.r, pixel.g, pixel.b)) {
          (0, 0, 0) => 'black',
          (final red, final green, _) when red > 200 && green > 100 => 'yellow',
          (final red, _, final blue) when red > 100 && blue > 120 => 'purple',
          (final red, _, _) when red > 200 => 'red',
          (_, final green, _) when green > 100 => 'green',
          (_, _, final blue) when blue > 200 => 'blue',
          _ => 'unknown',
        };
      }
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode([
                  {'id': 1, 'answer': corruptResponse ? 'unknown' : answer},
                ]),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final address = 'http://127.0.0.1:${server.port}';
    final text = AiSettings(address, 'local-probe', '');
    final vision = AiSettings(address, 'local-probe', '', vision: true);
    await testAiConnection(text);
    await testAiConnection(vision);
    expect(prompts.first, contains('2 + 3'));
    final parts = prompts[1] as List;
    expect(parts.first['text'], contains('[题图 1]'));
    expect(
      parts.last['image_url']['url'],
      startsWith('data:image/png;base64,'),
    );
    corruptResponse = true;
    await expectLater(testAiConnection(text), throwsA(isA<AiProblem>()));
    await expectLater(testAiConnection(vision), throwsA(isA<AiProblem>()));
  });

  test('模型拒收图片时仍保留同页纯文字题的建议', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final content = (payload['messages'] as List).last['content'];
      if (content is List) {
        request.response.statusCode = HttpStatus.unsupportedMediaType;
      } else {
        request.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {'content': '[{"id":1,"answer":"4"}]'},
              },
            ],
          }),
        );
      }
      await request.response.close();
    });
    const text = Blank('text', '文字题', '2 + 2', 1, 1);
    const visual = Blank(
      'image',
      '图片题',
      '请看 [题图 1]',
      1,
      1,
      images: [QuestionImage('figure', true)],
    );
    final result = await draftAnswers(
      AiSettings(
        'http://127.0.0.1:${server.port}',
        'test-model',
        '',
        vision: true,
      ),
      Site.chaoxing,
      [visual, text],
      images: {'figure': 'data:image/png;base64,dGVzdA=='},
    );
    expect(result.answers.single.blank, text);
    expect(result.skipped[visual], contains('HTTP 415'));
  });

  test('思考模式与图片输入独立，同时开启时一并发送且旧配置兼容', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final payloads = <Map>[];
    server.listen((request) async {
      payloads.add(jsonDecode(await utf8.decoder.bind(request).join()) as Map);
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '[{"id":1,"answer":"red"}]'},
            },
          ],
        }),
      );
      await request.response.close();
    });
    final address = 'http://127.0.0.1:${server.port}';
    const visual = Blank(
      'thinking-image',
      '图片题',
      '阅读 [题图 1]',
      1,
      1,
      images: [QuestionImage('figure', true)],
    );
    await draftAnswers(
      AiSettings(address, 'reasoning-model', 'key', vision: true),
      Site.classviva,
      [visual],
      images: {'figure': 'data:image/png;base64,dGVzdA=='},
    );
    await draftAnswers(
      AiSettings(
        address,
        'reasoning-model',
        'key',
        vision: true,
        reasoning: ReasoningLevel.high,
      ),
      Site.classviva,
      [visual],
      images: {'figure': 'data:image/png;base64,dGVzdA=='},
    );
    expect(payloads.first, isNot(contains('reasoning_effort')));
    expect(payloads.last['reasoning_effort'], 'high');
    final content = (payloads.last['messages'] as List).last['content'] as List;
    expect(content.last['image_url']['url'], startsWith('data:image/png'));
    expect(payloads.last['messages'][1]['content'], isNot(contains('key')));
    for (final level in ReasoningLevel.values) {
      expect(ReasoningLevel.fromValue(level.value), level);
    }
  });

  test('附有完整短文和词库的选词填空不因 Text B 标题强制要求教材', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <Map>[];
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      requests.add(payload);
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': '[{"id":1,"answer":"g"},{"id":2,"answer":"k"}]',
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    const prompt =
        'Read the following passage and choose from the word bank the one '
        'which best fits each gap. Two words or expressions are extra. (填写字母) '
        '[题图 1] The Dragon Boat Festival or Duanwu Jie has a rich history '
        'in China and there are some 1) ____ stories about its origin. '
        'The most popular and accepted tale is that it was celebrated to '
        'memorize the 2) ____ poet Qu Yuan, who was punished for disloyalty '
        'to the state of Chu during the Warring States period.';
    const first = Blank(
      'cloze-one',
      '第 1 空',
      prompt,
      1,
      2,
      workTitle: 'U3 Text B-cloze',
      images: [QuestionImage('words', true)],
    );
    const second = Blank(
      'cloze-two',
      '第 2 空',
      prompt,
      2,
      2,
      workTitle: 'U3 Text B-cloze',
      images: [QuestionImage('words', true)],
    );
    final settings = AiSettings(
      'http://127.0.0.1:${server.port}',
      'test-model',
      '',
      vision: true,
    );
    final result = await draftAnswers(
      settings,
      Site.chaoxing,
      [first, second],
      images: {'words': 'data:image/png;base64,dGVzdA=='},
    );
    expect(result.answers.map((draft) => draft.value), ['g', 'k']);
    expect(result.skipped, isEmpty);
    final content = requests.single['messages'][1]['content'] as List;
    final question =
        (jsonDecode(content.first['text'] as String) as List).single;
    expect(question, isNot(contains('needsSource')));
    expect(question['question'], contains('Qu Yuan'));
    const incomplete = Blank(
      'incomplete',
      '缺少课文的填空',
      'Read the following passage and choose from the word bank.',
      1,
      2,
      workTitle: 'U3 Text B-cloze',
    );
    final missing = await draftAnswers(settings, Site.chaoxing, [incomplete]);
    expect(missing.answers, isEmpty);
    expect(missing.skipped[incomplete], contains('课文依据'));
    expect(requests, hasLength(1));
  });

  test('构词示例中的 Text A 不影响独立题，缺少引用材料时仍提示', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <Map>[];
    server.listen((request) async {
      requests.add(jsonDecode(await utf8.decoder.bind(request).join()) as Map);
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '[{"id":1,"answer":"historical"}]'},
            },
          ],
        }),
      );
      await request.response.close();
    });
    const wordBuilding = Blank(
      'word-form',
      '第 1 空',
      'Complete the following table. [题图 1]\n'
          '题组配套材料：Study the example. In Text A, the adjective is historical.',
      1,
      1,
      workTitle: 'U4 word building',
      images: [QuestionImage('word-table', true)],
    );
    const passage = Blank(
      'text-a',
      '根据课文作答',
      'In Text A, how does the author describe the event?',
      1,
      1,
    );
    const missingTable = Blank(
      'table-missing',
      '根据表格作答',
      'Use the words from the above table.',
      1,
      1,
      missingReferencedTable: true,
    );
    final result = await draftAnswers(
      AiSettings(
        'http://127.0.0.1:${server.port}',
        'test-model',
        '',
        vision: true,
      ),
      Site.chaoxing,
      [wordBuilding, passage, missingTable],
      images: {'word-table': 'data:image/png;base64,dGVzdA=='},
    );
    expect(result.answers.single.value, 'historical');
    expect(result.skipped[passage], contains('课文依据'));
    expect(result.skipped[missingTable], contains('上方表格'));
    final content = requests.single['messages'][1]['content'] as List;
    final question =
        (jsonDecode(content.first['text'] as String) as List).single;
    expect(question, isNot(contains('needsSource')));
    expect(content.last['image_url']['url'], startsWith('data:image/png'));
  });

  test('超星不因测验标题或题内短文拦截可独立作答的题', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final questions = <Map>[];
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      questions.addAll(
        (jsonDecode(body['messages'][1]['content'] as String) as List)
            .cast<Map>(),
      );
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': '[{"id":1,"answer":"historical"},{"id":2,"answer":"village"}]',
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    const independent = Blank(
      'independent',
      '词形',
      'The film is about a historic event. Give its adjective.',
      1,
      1,
      workTitle: 'U3 Text A',
    );
    const included = Blank(
      'included',
      '短文',
      'According to the passage, where did she return?\n'
          '题组配套材料：Passage: After her work in the city ended, she returned to the village where she grew up.',
      1,
      1,
    );
    final result = await draftAnswers(
      AiSettings('http://127.0.0.1:${server.port}', 'test-model', ''),
      Site.chaoxing,
      [independent, included],
    );
    expect(result.skipped, isEmpty);
    expect(result.answers.map((draft) => draft.value), [
      'historical',
      'village',
    ]);
    expect(questions, hasLength(2));
    expect(
      questions.every((question) => !question.containsKey('needsSource')),
      isTrue,
    );
  });

  test('引用课文段落的短题干在缺少资料时提示补充，不调用模型', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      requests++;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '[{"id":1,"answer":"from passage"}]'},
            },
          ],
        }),
      );
      await request.response.close();
    });
    const prompt =
        'Exposition (Paras. 1-4): Prissy happened to know 1) ________.';
    const missing = Blank('passage', '第 1 空', prompt, 1, 1);
    final settings = AiSettings(
      'http://127.0.0.1:${server.port}',
      'test-model',
      '',
    );
    final skipped = await draftAnswers(settings, Site.chaoxing, [missing]);
    expect(requests, 0);
    expect(skipped.answers, isEmpty);
    expect(skipped.skipped[missing], contains('课文依据'));

    final embedded = Blank(
      'embedded',
      '第 1 空',
      '$prompt\n${'The passage text explains what happened. ' * 30}',
      1,
      1,
    );
    final answered = await draftAnswers(settings, Site.chaoxing, [embedded]);
    expect(requests, 1);
    expect(answered.answers.single.value, 'from passage');
  });

  test('题组材料很长也不能替代短题干引用的课文', () async {
    var requests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      requests++;
      await request.drain<void>();
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '[{"id":1,"answer":"guessed"}]'},
            },
          ],
        }),
      );
      await request.response.close();
    });
    final blank = Blank(
      'passage',
      '第 1 空',
      'Read Paras. 1-4 and complete the chart.\n'
          '题组配套材料：${'This is general grammar guidance. ' * 70}',
      1,
      1,
    );
    final result = await draftAnswers(
      AiSettings('http://127.0.0.1:${server.port}', 'test-model', ''),
      Site.chaoxing,
      [blank],
    );
    expect(requests, 0);
    expect(result.answers, isEmpty);
    expect(result.skipped[blank], contains('课文'));
  });

  test('题图题没有返回答案时提示补充课文或表格', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '[]'},
            },
          ],
        }),
      );
      await request.response.close();
    });
    const image = QuestionImage('chart', true);
    const blank = Blank(
      'image-question',
      '第 1 空',
      'Complete the chart from the picture.',
      1,
      1,
      images: [image],
    );
    final result = await draftAnswers(
      AiSettings(
        'http://127.0.0.1:${server.port}',
        'test-model',
        '',
        vision: true,
      ),
      Site.chaoxing,
      const [blank],
      images: {'chart': 'data:image/png;base64,dGVzdA=='},
    );
    expect(result.answers, isEmpty);
    expect(result.skipped[blank], contains('题图'));
    expect(result.skipped[blank], contains('资料'));
  });

  test('教材检索识别单元别名并保留相关片段的原段落位置', () {
    final sources = findMaterialReferences(
      [
        CourseMaterial(
          'first',
          '第三单元笔记',
          'Unit 3',
          textExcerpts('这一段讲其他内容。\n\nDragon Boat Festival and river legends.'),
        ),
        const CourseMaterial('second', '第二单元', 'U2', [
          MaterialExcerpt(
            'PDF 第 11 页',
            'Dragon Boat Festival and river legends.',
          ),
        ]),
      ],
      question: 'Complete the chart about Dragon Boat Festival legends.',
      chapter: 'B1U3 Text B',
    );
    expect(sources.first.title, '第三单元笔记');
    final imageSources = findMaterialReferences(
      const [
        CourseMaterial('story', 'Unit 3 novel synopsis', 'Unit 3 · Text A', [
          MaterialExcerpt('第 2 段', 'Prissy overhears her uncle in the store.'),
        ]),
        CourseMaterial('notes', 'Unit 3 reading notes', 'U3TB', [
          MaterialExcerpt('第 1 段', 'Complete the chart for a different text.'),
        ]),
        CourseMaterial('other', 'Unit 4 novel synopsis', 'Unit 4 · Text A', [
          MaterialExcerpt('第 1 段', 'Complete the chart for a different unit.'),
        ]),
      ],
      question: 'Complete the chart. [题图 1]',
      chapter: 'U3TA comprehension 1',
    );
    expect(imageSources.single.title, 'Unit 3 novel synopsis');
    expect(sources.first.excerpt.location, '第 2 段');
    expect(sources.every((source) => source.title == '第三单元笔记'), isTrue);
  });

  test('读取整篇简短课文资料时保留低词频的结尾和原顺序', () {
    final story = [
      for (var paragraph = 1; paragraph <= 7; paragraph++)
        MaterialExcerpt('第 $paragraph 段', 'Story plot setup $paragraph.'),
      const MaterialExcerpt('第 8 段', 'They reconciled at dinner.'),
    ];
    final materials = [
      CourseMaterial('story', 'Unit 3 Text A story notes', '', story),
      const CourseMaterial('other', 'U3TB story notes', '', [
        MaterialExcerpt('第 1 段', 'Story plot setup for another passage.'),
      ]),
    ];
    final sources = findMaterialReferences(
      materials,
      question: 'Complete the story plot chart.',
      chapter: 'U3TA comprehension 1',
    );
    expect(sources.map((source) => source.excerpt), orderedEquals(story));

    final longSources = findMaterialReferences(
      [
        CourseMaterial('long', 'U3TA story', '', [
          ...story,
          MaterialExcerpt('附件', 'Supplementary reading. ' * 320),
        ]),
      ],
      question: 'Complete the story plot chart.',
      chapter: 'U3TA comprehension 1',
    );
    expect(longSources, hasLength(5));
    expect(
      longSources.every((source) => source.excerpt.text.contains('plot setup')),
      isTrue,
    );
  });

  test('区分阅读选择题的漏答、无效编号和缺少资料引用', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': '[{"id":1,"answer":"T"},{"id":2,"optionIds":[2]}]',
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final blanks = [
      for (var index = 1; index <= 3; index++)
        Blank(
          'reading-$index',
          '第 $index 题',
          'Which statement about the story is true?',
          1,
          1,
          courseId: '11',
          workTitle: 'U4 Text B',
          kind: 'single',
          options: const [
            ChoiceOption('true', 'T'),
            ChoiceOption('false', 'F'),
          ],
        ),
    ];
    final result = await draftAnswers(
      AiSettings('http://127.0.0.1:${server.port}', 'test-model', ''),
      Site.chaoxing,
      blanks,
      materials: const {
        '11': [
          CourseMaterial('reading', 'Unit 4 Text B', '', [
            MaterialExcerpt('第 1 段', 'The story begins on the train.'),
          ]),
        ],
      },
    );
    expect(result.answers, isEmpty);
    expect(result.skipped[blanks[0]], contains('有效的选项编号'));
    expect(result.skipped[blanks[1]], contains('课程资料支持'));
    expect(result.skipped[blanks[2]], contains('未返回'));
  });

  final harDirectory = Platform.environment['ALARM_HAR_DIR'];
  test('解析用户提供的教务课表、Classviva 作业和超星章节 HTML', () {
    final gdut = harPages(harDirectory!, 'jxfw.gdut.edu.cn.har');
    final schedule = parseGdutWeek(
      gdut.firstWhere((page) => page.url.path.endsWith('getKbRq.action')).text,
    );
    expect(schedule.days, hasLength(7));
    expect(schedule.lessons, isNotEmpty);
    expect(schedule.lessons.every((entry) => entry.periods.isNotEmpty), isTrue);

    final classviva = harPages(harDirectory, 'classviva.hkust-gz.edu.cn.har');
    final quiz = parseClassvivaQuiz(
      classviva
          .firstWhere((page) => page.url.path.endsWith('quiz/view.php'))
          .document,
      math,
    );
    expect(quiz.due, isNotNull);
    expect(quiz.state, WorkState.pending);
    expect(quiz.quizAttempts?.remaining, 5);

    final chaoxing = harPages(harDirectory, 'mooc12.chaoxing.com.har');
    final pending = parseChaoxingWork(
      chaoxing
          .firstWhere((page) => page.url.path.endsWith('/doHomeWorkNew'))
          .document,
      chapter,
    );
    final graded = parseChaoxingWork(
      chaoxing
          .firstWhere(
            (page) => page.url.path.endsWith('/selectWorkQuestionYiPiYue'),
          )
          .document,
      chapter,
    );
    expect(pending.state, WorkState.pending);
    expect(pending.maximum, greaterThan(0));
    expect(graded.state, WorkState.submitted);
    expect(graded.score, isNotNull);
    expect(graded.maximum, greaterThan(0));
    expect(pending.due, isNull);
    expect(graded.due, isNull);

    final exercise = chaoxing
        .where((page) => page.url.path.endsWith('/doHomeWorkNew'))
        .expand((page) => page.document.querySelectorAll('#RightCon .TiMu'))
        .firstWhere(
          (element) =>
              elementText(element.querySelector('.Zy_TItle'))
                  .toLowerCase()
                  .contains('dragon boat festival') &&
              element.querySelectorAll('.blankItemDiv textarea').length == 8,
        );
    final stem = exercise.querySelector('.Zy_TItle')!;
    expect(stem.querySelectorAll('img'), hasLength(1));
    final notes = File('assets/unit3_dragon_boat.md').readAsStringSync();
    final sources = findMaterialReferences(
      [CourseMaterial('sample', '端午节补充阅读', 'Unit 3', textExcerpts(notes))],
      question: elementText(stem),
      chapter: 'B1U3 Text B',
    );
    for (final topic in ['Qu Yuan', 'zongzi', 'dragons', 'Wu Zixu']) {
      expect(
        sources.any(
          (source) => source.excerpt.text.contains('The story of $topic'),
        ),
        isTrue,
        reason: '应检索到图表中的 $topic',
      );
    }
  }, skip: harDirectory == null ? '仅在提供本机 HAR 目录时运行。' : false);

  test('使用已录制的响应回放三个平台的同步链路', () async {
    final directory = harDirectory!;
    final gdut = RecordedSite(Site.gdut, [
      ...harPages(directory, 'jxfw.gdut.edu.cn.har'),
    ]);
    final schedule = await syncGdut(gdut);
    expect(schedule.timetable?.currentWeek, greaterThan(0));
    expect(schedule.workCount, greaterThan(0));
    expect(schedule.failures, greaterThan(0));

    final classviva = RecordedSite(Site.classviva, [
      ...harPages(directory, 'classviva.hkust-gz.edu.cn.har'),
    ]);
    final math = await syncClassviva(classviva);
    expect(math.workCount, greaterThan(0));
    expect(math.work.any((work) => !work.stale && work.due != null), isTrue);
    final quiz = math.work.firstWhere((work) => !work.stale);
    final detail = await syncClassvivaQuiz(classviva, quiz);
    expect(detail.work.single.key, quiz.key);
    expect(detail.work.single.state, quiz.state);

    final chaoxing = RecordedSite(Site.chaoxing, [
      ...harPages(directory, 'i.mooc.chaoxing.com.har'),
      ...harPages(directory, 'mooc12.chaoxing.com.har'),
      ...harPages(directory, 'mooc1.chaoxing.com.har'),
    ]);
    final chapters = await syncChaoxing(chaoxing);
    expect(
      chapters.work.any((work) => !work.stale && work.incomplete),
      isTrue,
      reason: chaoxing.trace.join('\n'),
    );
    expect(
      chapters.work.any((work) => !work.stale && work.score != null),
      isTrue,
    );
    expect(
      chapters.work.every((work) => work.url!.path == '/mycourse/studentstudy'),
      isTrue,
    );
    final last = chapters.work.last;
    final priority = chaoxingChapterKey(last)!;
    final scoped = await syncChaoxingChapter(chaoxing, last);
    expect(
      scoped.work.map((work) => work.key),
      unorderedEquals(
        chapters.work
            .where((work) => chaoxingChapterKey(work) == priority)
            .map((work) => work.key),
      ),
    );
    final published = <Work>[];
    final prioritized = await syncChaoxing(
      chaoxing,
      chapterPriority: {priority: 0},
      onWork: published.addAll,
    );
    expect(chaoxingChapterKey(published.first), priority);
    expect(
      prioritized.work.map((work) => work.key),
      unorderedEquals(chapters.work.map((work) => work.key)),
    );
  }, skip: harDirectory == null ? '仅在提供本机 HAR 目录时运行。' : false);
}

class _TaskPointSite extends SiteHttp {
  _TaskPointSite() : super(Site.chaoxing, (_) async => [], (_, _) async {});

  final readJobs = <String>[];

  @override
  Future<SitePage> fetch(
    Uri url, {
    Uri? from,
    Map<String, String>? form,
    Object? readQuery,
  }) async {
    final body = switch (url.path) {
      '/visit/interaction' => '<div id="courseList"></div>',
      '/mooc-ans/visit/courselistdata' =>
        '<div id="courseList"><a href="/visit/stucoursemiddle">英语</a></div>',
      '/visit/stucoursemiddle' =>
        '<a data-url="/mycourse/studentcourse"></a><input id="cpi" value="3">',
      '/mycourse/studentcourse' =>
        '<div class="chapter_item" title="单元" onclick="toOld(11,33,22,0)">'
            '单元<input class="knowledgeJobCount" value="2"></div>',
      '/mooc-ans/mycourse/studentstudycourselist' => '<div class="posCatalog_select" id="cur33"><span class="icon_Completed"></span></div>',
      '/mycourse/transfer' => '<script>var utEnc = "fixture";</script>',
      '/mooc-ans/mycourse/studentstudyAjax' =>
        '<iframe id="mediaiframe" src="/knowledge/cards"></iframe>',
      '/knowledge/cards' =>
        '''
        <script>var mArg = {"attachments":[{"jobid":"j1","mid":"m1","enc":"fixture","job":true},{"jobid":"j2","mid":"m2","enc":"fixture"},{"mid":"m3","enc":"fixture"}]};</script>
        <iframe class="ans-work-module" module="work" data='{"workid":"44","jobid":"j1","mid":"m1"}'></iframe>
        <iframe class="ans-work-module" module="work" data='{"workid":"45","jobid":"j2","mid":"m2"}'></iframe>
        <iframe class="ans-work-module" module="work" data='{"workid":"46","mid":"m3"}'></iframe>
        <iframe class="ans-work-module" module="work" data='{"workid":"47","jobid":"j4"}'></iframe>
        ''',
      '/mooc-ans/api/work' => switch (url.queryParameters['jobid']) {
        'j1' =>
          '<div id="RightCon"><span class="testTit_status">待完成</span></div>',
        'j2' =>
          '<div id="RightCon"><span class="testTit_status">已完成</span></div>',
        _ => throw StateError('不应读取非任务点测验'),
      },
      _ => throw StateError('无法识别测试页面'),
    };
    if (url.path == '/mooc-ans/api/work') {
      readJobs.add(url.queryParameters['jobid']!);
    }
    return SitePage(
      url.path == '/mycourse/transfer'
          ? Uri.parse(url.queryParameters['refer']!)
          : url,
      body,
    );
  }
}

class RecordedSite extends SiteHttp {
  RecordedSite(Site site, this.pages)
    : super(site, (_) async => [], (_, _) async {});

  final List<SitePage> pages;
  final Set<String> trace = {};
  final readQueries = <Object>[];

  @override
  Future<SitePage> fetch(
    Uri url, {
    Uri? from,
    Map<String, String>? form,
    Object? readQuery,
  }) async {
    if (readQuery != null) readQueries.add(readQuery);
    final Map<String, String> identity = switch (url.path) {
      '/mooc-ans/visit/stucoursemiddle' => {'courseid': 'courseid'},
      '/mycourse/transfer' => {'chapterId': 'chapterId'},
      '/mooc-ans/api/work' => {'jobid': 'jobid', 'knowledgeid': 'knowledgeid'},
      '/mooc-ans/knowledge/cards' => {
        'knowledgeid': 'knowledgeid',
        'num': 'num',
      },
      _ => {for (final key in url.queryParameters.keys) key: key},
    };
    final Set<String> paths = switch (url.path) {
      '/mooc-ans/visit/stucoursemiddle' => {'/mooc2-ans/mycourse/stu'},
      '/mycourse/transfer' => {'/mycourse/studentstudy'},
      '/mooc-ans/api/work' => {
        '/mooc-ans/work/doHomeWorkNew',
        '/mooc-ans/work/selectWorkQuestionYiPiYue',
      },
      _ => {url.path},
    };
    final parameters = url.path == '/mycourse/transfer'
        ? Uri.parse(url.queryParameters['refer']!).queryParameters
        : url.queryParameters;
    for (final page in pages) {
      if (!paths.contains(page.url.path)) continue;
      if (identity.entries.every(
        (key) => parameters[key.key] == page.url.queryParameters[key.value],
      )) {
        trace.add('Matched ${url.path}');
        return page;
      }
      trace.add(
        'Saw ${url.path} with different values for ${identity.entries.where((key) => parameters[key.key] != page.url.queryParameters[key.value]).map((key) => key.key).join(', ')}',
      );
    }
    trace.add('Missing ${url.path}');
    throw SiteProblem('此 HAR 未录制 ${url.path}');
  }
}

Iterable<SitePage> harPages(String directory, String name) sync* {
  final file = File('$directory/$name');
  final payload =
      jsonDecode(file.readAsStringSync().replaceFirst('\ufeff', '')) as Map;
  for (final entry in (payload['log'] as Map)['entries'] as List) {
    if (entry['response']['status'] != 200) continue;
    final content = entry['response']['content'];
    final text = content['text'];
    if (text is! String || text.isEmpty) continue;
    final url = Uri.parse(entry['request']['url'] as String);
    yield SitePage(
      url,
      content['encoding'] == 'base64'
          ? utf8.decode(base64Decode(text), allowMalformed: true)
          : text,
    );
  }
}
