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

  test('临期提醒要求明确截止时间和待办状态，并且重新读取快照后仍去重', () {
    final now = DateTime.utc(2026, 11, 19, 2);
    final pending = Work(
      id: '1',
      site: Site.classviva,
      title: '微积分',
      course: '高等数学',
      state: WorkState.pending,
      due: now.add(const Duration(hours: 12)),
    );
    final data = StudyData()
      ..updateWork(Site.classviva, [pending], complete: true);
    data.updateWork(Site.chaoxing, [chapter], complete: true);
    data.checkDeadlines(now);
    final restored = StudyData.fromJson(
      jsonDecode(jsonEncode(data.toJson())) as Map<String, dynamic>,
    );
    restored.checkDeadlines(now.add(const Duration(hours: 1)));
    expect(restored.notices.single.workKey, pending.key);
    restored.updateWork(Site.classviva, [], complete: false);
    expect(restored.work[pending.key]?.stale, isTrue);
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

  test('超星章节区分明确截止和标题日期提示', () {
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
    expect(sources.first.excerpt.location, '第 2 段');
    expect(sources.every((source) => source.title == '第三单元笔记'), isTrue);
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
  }, skip: harDirectory == null ? '仅在提供本机 HAR 目录时运行。' : false);
}

class RecordedSite extends SiteHttp {
  RecordedSite(Site site, this.pages) : super(site, (_) async => []);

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
