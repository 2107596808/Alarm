import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/school_browser.dart';
import 'package:study_alarm/school_session.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/unipus.dart';
import 'package:study_alarm/worksheet.dart' show WorksheetFigures;

import 'answer_webview_cases.dart' show PreviewStore, tapAnswerOption;

const _home = 'uai.unipus.cn';
const _content = 'ucontent.unipus.cn';
const _directory = '/app/cmgt/resource-detail/2030';
const _course = 'course-v2:test+textbook+1';
const _runtime = 'course-v2:runtime+textbook+1';
const _progress = 'https://$_content/course/api/v2/course_progress/$_runtime';
const _catalog = '/api/cmgt/course/getHomeCourseListByStudent';
const _detail = '/api/tla/courseStudy/courseDetail';
const _unitsPage =
    '''
  <div id="course"></div>
  <script>
    const root = document.getElementById("course").attachShadow({mode: "open"});
    fetch("https://$_content/course/api/course/$_course/default").catch(() => {});
    const readProgress = url => {
      const request = new XMLHttpRequest();
      request.open("GET", url);
      request.send();
    };
    const bindCourse = new XMLHttpRequest();
    bindCourse.open("POST", "$_detail");
    bindCourse.send(JSON.stringify({
      courseResourceId: 2030, resourceId: "$_course", courseInstanceId: "$_runtime"
    }));
    for (const [unit, title] of [["u1", "Reading"], ["u2", "Writing"], ["u3", "Extra"]]) {
      const tab = document.createElement("button");
      tab.id = "id-" + unit + "-tab";
      tab.innerHTML = '<span class="unipus-tabs_unitName">' + title + '</span>';
      tab.onclick = () => {
        root.querySelectorAll("button").forEach(el => el.classList.remove("unipus-tabs_tabActive"));
        tab.classList.add("unipus-tabs_tabActive");
        document.body.dataset.unit = unit;
        readProgress("$_progress/" + unit + "/student/default");
      };
      root.append(tab);
      const task = document.createElement("div");
      task.id = "task-" + unit + "-g1";
      task.className = "course_taskItemContainer";
      const taskId = unit + "g1";
      task["__reactFiber\$fixture"] = {key: unit + "/branch/" + taskId};
      task.textContent = "Task 1";
      task.onclick = () => { document.body.dataset.task = taskId; };
      root.append(task);
    }
    readProgress("$_progress/student/default/");
    root.getElementById("id-u1-tab").click();
  </script>
''';

WebResourceResponse _response(
  String text, {
  bool json = false,
  int status = 200,
}) => WebResourceResponse(
  statusCode: status,
  reasonPhrase: status == 200 ? 'OK' : 'Service Unavailable',
  contentType: json ? 'application/json' : 'text/html',
  contentEncoding: 'utf-8',
  headers: {
    'Access-Control-Allow-Origin': 'https://$_home',
    'Cache-Control': 'no-store',
  },
  data: Uint8List.fromList(
    utf8.encode(json ? text : '<!doctype html><meta charset=utf-8>$text'),
  ),
);

Future<Object?> _operate(
  InAppWebViewController browser,
  String script,
  String operation, {
  List<Map<String, Object?>>? answers,
}) async {
  final arguments = jsonEncode({
    'site': 'unipus',
    'operation': operation,
    'answers': ?answers,
  });
  final result = await browser
      .callAsyncJavaScript(functionBody: 'return await ($script)($arguments);')
      .timeout(const Duration(seconds: 15));
  expect(result?.error, isNull);
  return parseWebValue(result?.value);
}

Future<void> _waitForExercise(
  WidgetTester tester,
  InAppWebViewController browser, {
  String? path,
}) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
    final result = await browser.evaluateJavascript(
      source:
          '${path == null ? '' : 'location.pathname === ${jsonEncode(path)} && '}'
          'document.readyState !== "loading" && !!document.getElementById("submit")',
    );
    if (parseWebValue(result) == true) return;
  }
  fail('U校园测试题页未加载完成。');
}

Future<void> _waitForUi(
  WidgetTester tester,
  bool Function() ready,
  String message,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (ready()) {
      await tester.pump(const Duration(milliseconds: 300));
      return;
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
  fail('未看到$message');
}

List<Map<String, Object>> _drafts(List<Map> rows) => rows.map((row) {
  final blank = Blank.fromJson(Map<String, dynamic>.from(row));
  return DraftAnswer(
    blank,
    'A',
    chosenOptions: [
      if (blank.isChoice) blank.options.first,
      if (blank.kind == 'multiple') blank.options.last,
    ],
  ).toJson();
}).toList();

void registerUnipusTests() {
  testWidgets('U校园双问题共用音频和配图只读展示', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-oral-pair-');
    const html = '''
      <div class="pc-header-task-activity">Task 2</div>
      <section class="question-abs-question">
        <div class="abs-direction">Listen first. Answer two questions.</div>
        <div class="question-material"><canvas width="240" height="120"></canvas></div>
        <div class="audio-origin"><button>First</button><button>Second</button></div>
        <article class="oral-study-sentence">
          <div class="sentence-html-container">Question 1</div>
          <div class="ucomp-recorder"><button class="button-record">Record</button></div>
        </article>
      </section>
    ''';
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.unipus,
          entry: Uri.https(_content, '/course/pc.html'),
          store: StudyStore(supportDirectory: profile),
          preferWorksheet: true,
          interceptRequest: (_) async => _response(html),
        ),
      ),
    );
    await _waitForUi(
      tester,
      () => find.text('问题音频 2').evaluate().isNotEmpty,
      '问题音频 2',
    );
    expect(find.text('问题音频 1'), findsOneWidget);
    expect(find.text('问题音频 2'), findsOneWidget);
    expect(find.byType(WorksheetFigures), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('U校园 WebView 同步必修进度，部分失败保留上次状态', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-unipus-sync-');
    final session = await SchoolSession.open(profile);
    final requests = <Uri>[];
    final methods = <String?>[];
    var failWriting = false;
    final now = DateTime.utc(2026, 11, 24);
    final deadline = now.add(const Duration(hours: 3));
    final reader = UnipusReader(
      interceptRequest: (request) async {
        final url = request.url.uriValue;
        requests.add(url);
        methods.add(request.method);
        if (url.host == _home) {
          if (url.path == '/home') {
            return _response('''
              <div class="course-learning-stu-carousel"><div class="slick-slide">
                <button class="link-to-course" onclick="location.href='$_directory?from=home'">
                  教材封面
                </button><span class="course-name">英语教材</span>
              </div></div>
              <script>fetch("$_catalog?fixture=unipus-sync", {cache: "no-store"});</script>
            ''');
          }
          if (url.path == _directory) return _response(_unitsPage);
          if (url.path == _detail) return _response('{"code":1}', json: true);
          if (url.path == _catalog) {
            return _response('''
              {"code":1,"value":{"courseList":[{"courseResourceList":[
                {"instanceId":"$_course","name":"英语教材"}
              ]}]}}
            ''', json: true);
          }
        }
        if (url.host == _content && url.path.contains('/course/api/course/')) {
          return _response(
            jsonEncode({
              'code': 0,
              'rt': {
                'tutorialId': _runtime,
                'units': {'u1': {}, 'u2': {}, 'u3': {}},
              },
              'course': jsonEncode({
                'units': [
                  {
                    'url': 'u1',
                    'children': [
                      {'url': 'u1g1', 'name': 'Task 1', 'role': 'group'},
                    ],
                  },
                  {
                    'url': 'u2',
                    'children': [
                      {'url': 'u2g1', 'name': 'Task 1', 'role': 'group'},
                    ],
                  },
                ],
              }),
            }),
            json: true,
          );
        }
        if (url.host == _content) {
          final part = url.pathSegments[5];
          final unit = const {'u1', 'u2', 'u3'}.contains(part) ? part : null;
          if (unit == 'u2' && failWriting) {
            return _response('{}', json: true, status: 503);
          }
          final result = {
            'tutorialId': _runtime,
            if (unit != null) ...{
              'unit_id': unit,
              'leafs': {
                'g1': {
                  'strategies': {
                    'required': unit != 'u3',
                    'end_time': deadline.millisecondsSinceEpoch ~/ 1000,
                  },
                  'state': {'pass': unit == 'u1' ? 1 : 0},
                },
              },
            } else ...{
              'units': {'u1': {}, 'u2': {}, 'u3': {}},
            },
          };
          return _response(jsonEncode({'code': 0, 'rt': result}), json: true);
        }
        return _response('');
      },
    );
    final first = await reader.read(session.environment, now);
    expect(first.failures, 0);
    expect(first.workCount, 2);
    expect(first.work.map((work) => work.title), [
      'Reading · 必修 1/1',
      'Writing · 必修 0/1',
    ]);
    expect(first.work.map((work) => work.state), [
      WorkState.submitted,
      WorkState.pending,
    ]);
    expect(first.work.last.due, deadline);
    expect(first.catalog.map((task) => task.title), ['Task 1', 'Task 1']);
    expect(first.catalog.map((task) => task.url?.fragment), [
      'study-task-u1g1/u1',
      'study-task-u2g1/u2',
    ]);
    expect(
      requests.where((url) => url.path == _directory).single.queryParameters,
      {'from': 'home'},
    );
    final data = StudyData()
      ..updateWork(Site.unipus, first.work, complete: true)
      ..updateCatalog(first.catalog, complete: true);
    data.checkDeadlines(now, site: Site.unipus);
    expect(data.notices.single.workKey, first.work.last.key);

    failWriting = true;
    requests.clear();
    final second = await reader.read(
      session.environment,
      now,
      target: first.work.last,
    );
    expect(second.failures, 1);
    expect(second.workCount, 0);
    expect(
      requests.any((url) => url.path == '/home' || url.path == _catalog),
      isFalse,
    );
    expect(requests.any((url) => url.path.contains('/u3/')), isFalse);
    data.updateWork(
      Site.unipus,
      second.work,
      complete: false,
      scope: (item) => item.key == first.work.last.key,
    );
    final kept = data.work[first.work.last.key]!;
    expect(kept.state, WorkState.pending);
    expect(kept.due, deadline);
    expect(kept.stale, isTrue);
    expect(data.work[first.work.first.key]?.stale, isFalse);
    expect(methods.where((method) => method == 'POST'), hasLength(2));
    expect(methods, everyElement(isIn(['GET', 'POST'])));
  });

  testWidgets('U校园进度拒绝无映射、错目录和冲突的教材标识', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-unipus-binding-',
    );
    final session = await SchoolSession.open(profile);
    final found = Completer<InAppWebViewController>();
    var reportWrongTutorial = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.unipus,
          entry: Uri.https(_home, _directory),
          store: StudyStore(supportDirectory: profile),
          environment: session.environment,
          onBrowserCreated: found.complete,
          interceptRequest: (request) async {
            final url = request.url.uriValue;
            if (url.path == _detail) return _response('{"code":1}', json: true);
            if (url.host == _content) {
              return _response(
                jsonEncode({
                  'code': 0,
                  'rt': {
                    'tutorialId': reportWrongTutorial ? _course : _runtime,
                  },
                }),
                json: true,
              );
            }
            return _response('<button id="submit">目录</button>');
          },
        ),
      ),
    );
    final browser = await found.future;
    await _waitForExercise(tester, browser);
    await browser.evaluateJavascript(
      source: await rootBundle.loadString('assets/unipus_progress.js'),
    );
    Future<Object?> record(String operation) async {
      final result = await browser.callAsyncJavaScript(
        functionBody:
            '''
          await ($operation);
          await new Promise(resolve => setTimeout(resolve, 100));
          return window.studyAlarmUnipusProgress("overview", "$_course", null);
        ''',
      );
      expect(result?.error, isNull);
      return parseWebValue(result?.value);
    }

    const overview = 'fetch("$_progress/student/default/", {cache:"no-store"})';
    String mapping(int directory, String instance) =>
        '''
      fetch(new Request("https://$_home$_detail", {
        method: "POST", body: JSON.stringify({
          courseResourceId: $directory, resourceId: "$_course", courseInstanceId: "$instance"
        })
      }))
    ''';
    expect(await record(overview), {'unmatched': true});
    expect(await record(mapping(2040, _runtime)), {'unmatched': true});
    final matched = await record(mapping(2030, _runtime));
    expect(matched, isA<Map>().having((row) => row['status'], 'status', 200));
    reportWrongTutorial = true;
    expect(await record(overview), {'unmatched': true});
    reportWrongTutorial = false;
    expect(await record(overview), matched);
    expect(await record(mapping(2030, 'course-v2:other+textbook+1')), {
      'unmatched': true,
    });
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('U校园作业入口打开对应原站单元', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-unipus-open-');
    final session = await SchoolSession.open(profile);
    final store = StudyStore(supportDirectory: profile);
    await store.open();
    final selected = Completer<InAppWebViewController>();
    final entry = Uri.https(_home, _directory, {
      'from': 'home',
    }).replace(fragment: 'study-unit-u2');
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.unipus,
          entry: entry,
          store: store,
          environment: session.environment,
          onBrowserCreated: selected.complete,
          interceptRequest: (request) async => request.url.path == _directory
              ? _response(_unitsPage)
              : _response('{"code":0,"rt":{}}', json: true),
        ),
      ),
    );
    final browser = await selected.future;
    await tester.pump(const Duration(seconds: 1));
    Object? unit;
    for (var attempt = 0; attempt < 100 && unit != 'u2'; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
      unit = parseWebValue(
        await browser.evaluateJavascript(source: 'document.body?.dataset.unit'),
      );
    }
    expect(unit, 'u2');
    expect((await browser.getUrl())?.uriValue, entry.removeFragment());
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('U校园统一目录可直达指定必修任务', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-unipus-task-');
    final session = await SchoolSession.open(profile);
    final store = StudyStore(supportDirectory: profile);
    await store.open();
    final selected = Completer<InAppWebViewController>();
    final entry = Uri.https(_home, _directory, {
      'from': 'home',
    }).replace(fragment: 'study-task-u2g1');
    final directory =
        '''
      $_unitsPage
      <script>
        const task = root.querySelector('#task-u2-g1');
        task.remove();
        setTimeout(() => history.replaceState(null, '', '?from=directory'), 200);
        setTimeout(() => root.append(task), 650);
      </script>
    ''';
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.unipus,
          entry: entry,
          store: store,
          environment: session.environment,
          onBrowserCreated: selected.complete,
          interceptRequest: (request) async => request.url.path == _directory
              ? _response(directory)
              : _response('{"code":0,"rt":{}}', json: true),
        ),
      ),
    );
    final browser = await selected.future;
    Object? task;
    Object? diagnostic;
    for (var attempt = 0; attempt < 100 && task != 'u2g1'; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
      task = parseWebValue(
        await browser.evaluateJavascript(source: 'document.body?.dataset.task'),
      );
    }
    diagnostic = parseWebValue(
      await browser.evaluateJavascript(
        source: '''(() => {
      const root = document.getElementById("course").shadowRoot;
      return {url: location.href, task: document.body.dataset.task,
        buttons: [...root.querySelectorAll("button")].map(button => ({
          id: button.id, taskId: button.dataset.taskId, text: button.textContent,
          rect: button.getClientRects().length
        }))};
    })()''',
      ),
    );
    expect(
      task,
      'u2g1',
      reason:
          '$diagnostic\n${find.textContaining('未找到').evaluate().map((element) => (element.widget as Text).data).join()}',
    );
    expect(
      (await browser.getUrl())?.uriValue,
      entry.removeFragment().replace(queryParameters: {'from': 'directory'}),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('U校园识别听力选择、判断、选词和字母填空，保留原站提交', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-unipus-answer-',
    );
    final session = await SchoolSession.open(profile);
    final store = StudyStore(supportDirectory: profile);
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final receivedAudio = <(String, String)>[];
    api.listen((request) async {
      final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final message = (data['messages'] as List).single as Map;
      final part = (message['content'] as List).single as Map;
      receivedAudio.add((
        request.uri.path,
        part['input_audio']['data'] as String,
      ));
      request.response.write(
        '{"choices":[{"message":{"content":"I plan to walk."}}]}',
      );
      await request.response.close();
    });
    await store.saveAi(
      AiSettings(
        'http://127.0.0.1:${api.port}',
        'fixture-chat',
        '',
        transcription: TranscriptionSettings(
          'fixture-mimo-asr',
          baseUrl: 'http://127.0.0.1:${api.port}/speech',
          provider: TranscriptionProvider.mimo,
        ),
      ),
    );
    final audioRanges = <String?>[];
    final found = Completer<InAppWebViewController>();
    const html = '''
      <div class="pc-header-tabs-container">While you listen</div>
      <div class="pc-header-task-activity">Task 3</div>
      <main class="uls-sc question-abs-question">
        <p class="uls-directions">Listen to the conversation.</p>
        <section class="uls-sc__question">
          <div class="uls-sc__stem-card">
            <div class="uls-sc__material-audio">
              <audio style="display:none" preload="none" src="https://ucontent.cdn.unipus.cn/clip.mp3"></audio>
              <button type="button">Play</button>
            </div>
            <div class="uls-sc__content-label">Plan for the weekend</div>
            What is his plan?
          </div>
          <div class="uls-sc__option" role="button" tabindex="0"><span class="uls-sc__option-text">Walk</span></div>
          <div class="uls-sc__option" role="button" tabindex="0"><span class="uls-sc__option-text">Drive</span></div>
        </section>
        <section class="uls-sc__question">
          <div class="uls-sc__stem-card">He lives nearby.</div>
          <div class="uls-sc__option uls-judgment__option">True</div>
          <div class="uls-sc__option uls-judgment__option">False</div>
        </section>
      </main>
      <div class="question-common-abs-choice multipleChoice">
        <p>Choose the two names.</p><div class="option-wrap">
          <div class="option isNotReview"><span class="caption">A</span><span class="content">Pat</span></div>
          <div class="option isNotReview"><span class="caption">B</span><span class="content">Pen</span></div>
          <div class="option isNotReview"><span class="caption">C</span><span class="content">Kim</span></div>
        </div>
      </div>
      <div class="uls-bc">
        <p>Pick a word.</p>
        <button type="button" class="uls-bc__option">music</button>
        <button type="button" class="uls-bc__option">noise</button>
        The <span class="uls-bc__blank-slot" data-blank-index="0"><button type="button" class="uls-bc__blank">___</button></span> was pleasant.
      </div>
      <div class="uls-ds">
        <p>Choose a response.</p>
        <div class="uls-ds__candidate"><span class="uls-ds__candidate-label">A</span><span class="uls-ds__candidate-text">Good morning.</span></div>
        <div class="uls-ds__candidate"><span class="uls-ds__candidate-label">B</span><span class="uls-ds__candidate-text">Good night.</span></div>
        <span class="uls-ds__blank-slot" data-blank-index="0"><span class="uls-ds__select-shell is-shared">
          <button id="shared" type="button" class="uls-ds__select-trigger" aria-expanded="false"><span class="uls-ds__select-value"></span></button>
        </span></span>
      </div>
      <div class="uls-ds">
        <p>Choose the word for each gap.</p>
        <span class="uls-ds__blank-slot" data-blank-index="0"><span class="uls-ds__select-shell">
          <button id="place" type="button" class="uls-ds__select-trigger" aria-expanded="false"><span class="uls-ds__select-value"></span></button>
        </span></span> was built
        <span class="uls-ds__blank-slot" data-blank-index="1"><span class="uls-ds__select-shell">
          <button id="when" type="button" class="uls-ds__select-trigger" aria-expanded="false"><span class="uls-ds__select-value"></span></button>
        </span></span>.
      </div>
      <div class="question-abs-question">
        <div class="question-common-abs-material"><p>Ella practises after lunch.</p></div>
        <div class="question-common-abs-textmatch">
          <div class="input-wrapper">Complete the dialogue with a letter. <input maxlength="1"><input value="K" maxlength="1"></div>
        </div>
      </div>
      <button id="submit">提交</button>
      <script>
        window.submitted = 0;
        document.getElementById("submit").onclick = () => window.submitted++;
        document.querySelectorAll(".uls-sc__option").forEach(element => {
          element.onclick = () => element.classList.add("selected");
        });
        const choices = document.querySelector(".option-wrap");
        choices.addEventListener("click", event => {
          const row = event.target.closest(".option");
          if (!row) return;
          setTimeout(() => {
            row.classList.add("selected");
            const replacements = [...choices.children].reverse().map((node, index) => {
              const replacement = node.cloneNode(true);
              replacement.querySelector(".caption").textContent = "ABC"[index];
              return replacement;
            });
            choices.replaceChildren(...replacements);
          }, 120);
        });
        const blank = document.querySelector(".uls-bc__blank");
        blank.onclick = () => setTimeout(() => blank.classList.toggle("is-active"), 100);
        document.querySelectorAll(".uls-bc__option").forEach(element => {
          element.onclick = () => {
            if (!blank.classList.contains("is-active")) return;
            setTimeout(() => {
              blank.textContent = element.textContent;
              blank.classList.replace("is-active", "has-value");
              element.disabled = true;
              element.classList.add("is-used");
            }, 100);
          };
        });
        for (const [id, options, mobile] of [
          ["shared", ["A", "B"], false],
          ["place", ["The school", "The museum"], true],
          ["when", ["in 1980", "in 1985"], false]
        ]) {
          const trigger = document.getElementById(id);
          trigger.onclick = () => setTimeout(() => {
            if (trigger.getAttribute("aria-expanded") === "true") {
              document.querySelector(".uls-ds__menu--portal, .uls-ds__mobile-menu").remove();
              trigger.setAttribute("aria-expanded", "false");
              return;
            }
            const menu = document.createElement("div");
            menu.className = mobile ? "uls-ds__mobile-menu" : "uls-ds__menu uls-ds__menu--portal";
            for (const [index, value] of options.entries()) {
              const item = document.createElement("button");
              item.type = "button";
              item.className = mobile ? "uls-ds__mobile-menu-item" : "uls-ds__menu-item";
              if (mobile) {
                item.innerHTML = '<span class="uls-ds__mobile-menu-label"></span><span class="uls-ds__mobile-menu-text"></span>';
                item.firstElementChild.textContent = index + 1;
                item.lastElementChild.textContent = value;
              } else {
                item.textContent = value;
              }
              item.onclick = () => setTimeout(() => {
                trigger.firstElementChild.textContent = value;
                trigger.setAttribute("aria-expanded", "false");
                menu.remove();
              }, 105);
              menu.append(item);
            }
            document.body.append(menu);
            trigger.setAttribute("aria-expanded", "true");
          }, 95);
        }
      </script>
    ''';
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.unipus,
          entry: Uri.https(_content, '/course/pc.html'),
          store: store,
          environment: session.environment,
          onBrowserCreated: found.complete,
          interceptRequest: (request) async {
            if (request.url.path != '/clip.mp3') return _response(html);
            final range = request.headers?.entries
                .where((header) => header.key.toLowerCase() == 'range')
                .firstOrNull
                ?.value;
            audioRanges.add(range);
            return WebResourceResponse(
              statusCode: range == 'bytes=0-' ? 206 : 400,
              reasonPhrase: range == 'bytes=0-'
                  ? 'Partial Content'
                  : 'Bad Request',
              contentType: 'audio/mpeg',
              headers: const {'content-range': 'bytes 0-2/3'},
              data: Uint8List.fromList([1, 2, 3]),
            );
          },
        ),
      ),
    );
    final browser = await found.future;
    final script = await rootBundle.loadString('assets/answer.js');
    Future<Object?> read(String source) async =>
        parseWebValue(await browser.evaluateJavascript(source: source));
    await _waitForExercise(tester, browser);
    final projected = await _operate(browser, script, 'collect');
    final rows = (projected as List).cast<Map>();
    expect(rows.map((row) => row['kind']), [
      'single',
      'boolean',
      'multiple',
      'single',
      'single',
      'single',
      'single',
      'blank',
    ]);
    expect(rows[1]['clips'], rows[0]['clips']);
    expect(rows[1]['prompt'], contains('Plan for the weekend'));
    expect((rows[0]['clips'] as List).single['sources'], [
      'https://ucontent.cdn.unipus.cn/clip.mp3',
    ]);
    expect(rows[2]['clips'], isEmpty);
    expect(rows[5]['options'].map((option) => option['text']), [
      'The school',
      'The museum',
    ]);
    expect(rows[6]['options'].map((option) => option['text']), [
      'in 1980',
      'in 1985',
    ]);
    expect(rows[5]['group'], isNot(rows[6]['group']));
    expect(rows.last['prompt'], contains('【第 2 空】'));
    expect(rows.last['prompt'], contains('Ella practises after lunch.'));
    expect(rows.last['clips'], isEmpty);
    final transcriptButton = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == '题目转写',
    );
    await _waitForUi(tester, () {
      final button = transcriptButton.evaluate().firstOrNull?.widget;
      return button is IconButton && button.onPressed != null;
    }, '可用的题目转写按钮');
    await tester.tap(transcriptButton);
    final dialogue = find.byWidgetPredicate(
      (widget) => widget is SelectableText && widget.data == 'I plan to walk.',
    );
    await _waitForUi(tester, () => dialogue.evaluate().isNotEmpty, '听力转写结果');
    expect(receivedAudio, [
      ('/speech/chat/completions', 'data:audio/mpeg;base64,AQID'),
    ]);
    expect(audioRanges, contains('bytes=0-'));
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    final filled = await _operate(
      browser,
      script,
      'fill',
      answers: _drafts(rows),
    );
    expect(filled, hasLength(8));
    expect(
      (filled as List).map((item) => item['complete']),
      everyElement(isTrue),
    );
    expect(
      await read(
        '[...document.querySelectorAll(".option.selected .content")].map(node => node.textContent)',
      ),
      unorderedEquals(['Pat', 'Kim']),
    );
    expect(
      await read(
        '[...document.querySelectorAll(".uls-ds__select-value")].map(node => node.textContent)',
      ),
      ['A', 'The school', 'in 1980'],
    );
    expect(
      await read('document.querySelector(".uls-bc__blank").textContent'),
      'music',
    );
    expect(
      await read(
        '[...document.querySelectorAll("input")].map(input => input.value)',
      ),
      ['A', 'K'],
    );
    expect(await read('submitted'), 0);
    expect(await _operate(browser, script, 'collect'), isEmpty);
    await read('''document.body.insertAdjacentHTML('beforeend',
      '<span class="pc-body-tip-disReuired">非必修</span>')''');
    await tester.pump(const Duration(milliseconds: 100));
    await read('document.querySelector(".pc-body-tip-disReuired").remove()');
    expect(
      (await read('($script)({site:"unipus",operation:"status"})')
          as Map)['optional'],
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('U校园同网址切换任务会拒绝旧草稿，部分填入逐项确认', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-unipus-draft-',
    );
    final session = await SchoolSession.open(profile);
    final found = Completer<InAppWebViewController>();
    const html = '''
      <div class="pc-header-tabs-container">
        <span class="pc-header-tab-activity">Reading</span><span>Reading</span>
      </div>
      <div class="pc-header-task-activity">Task 1</div>
      <section class="uls-sc__question">
        <div class="uls-sc__stem-card">Choose an answer.</div>
        <button type="button" class="uls-sc__option" onclick="selectAnswer(this)">Yes</button>
        <button type="button" class="uls-sc__option" onclick="selectAnswer(this)">No</button>
      </section>
      <div class="uls-bc">
        <button type="button" class="uls-bc__option is-used" disabled onclick="bankClicks++">taken</button>
        <button type="button" class="uls-bc__option">available</button>
        Add a word <span class="uls-bc__blank-slot"><button type="button" class="uls-bc__blank" onclick="bankClicks++">___</button></span>.
      </div>
      <div class="uls-ds">
        Choose a reply.
        <div class="uls-ds__candidate"><span class="uls-ds__candidate-label">A</span><span class="uls-ds__candidate-text">Yes.</span></div>
        <div class="uls-ds__candidate"><span class="uls-ds__candidate-label">B</span><span class="uls-ds__candidate-text">No.</span></div>
        <span class="uls-ds__blank-slot"><span class="uls-ds__select-shell is-shared">
          <button id="trigger" type="button" class="uls-ds__select-trigger" aria-expanded="false"><span class="uls-ds__select-value"></span></button>
        </span></span>
      </div>
      <div class="question-common-abs-fill-blank">
        Write two letters. <input id="manual" maxlength="1"><input id="automatic" maxlength="1">
      </div>
      <button id="submit" type="button" onclick="submissions++">提交</button>
      <script>
        window.bankClicks = 0;
        window.submissions = 0;
        window.switchOnAnswer = false;
        window.showTab = active => {
          document.querySelectorAll(".pc-header-tabs-container span").forEach((node, index) => {
            node.classList.toggle("pc-header-tab-activity", active === index);
          });
        };
        window.selectAnswer = row => {
          if (window.switchOnAnswer) {
            showTab(1);
          } else {
            row.classList.add("selected");
          }
        };
        const trigger = document.getElementById("trigger");
        trigger.onclick = () => {
          trigger.setAttribute("aria-expanded", "true");
          document.body.insertAdjacentHTML("beforeend", '<div class="uls-ds__menu--portal"><button type="button" class="uls-ds__menu-item">A</button></div>');
          document.querySelector(".uls-ds__menu-item").onclick = event => {
            trigger.firstElementChild.textContent = "B";
            trigger.setAttribute("aria-expanded", "false");
            event.currentTarget.parentElement.remove();
          };
        };
      </script>
    ''';
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.unipus,
          entry: Uri.https(_content, '/course/pc.html'),
          store: StudyStore(supportDirectory: profile),
          environment: session.environment,
          onBrowserCreated: found.complete,
          interceptRequest: (_) async => _response(html),
        ),
      ),
    );
    final browser = await found.future;
    final script = await rootBundle.loadString('assets/answer.js');
    Future<Object?> read(String source) async =>
        parseWebValue(await browser.evaluateJavascript(source: source));
    await _waitForExercise(tester, browser);
    final rows = (await _operate(browser, script, 'collect') as List)
        .cast<Map>();
    expect(rows, hasLength(5));
    final url = (await browser.getUrl())?.uriValue;
    final drafts = _drafts(rows);
    await read('showTab(1)');
    expect((await browser.getUrl())?.uriValue, url);
    expect(await _operate(browser, script, 'fill', answers: drafts), isEmpty);
    expect(await read('document.querySelectorAll(".selected").length'), 0);
    await read('showTab(0); switchOnAnswer = true;');
    expect(await _operate(browser, script, 'fill', answers: drafts), isEmpty);
    expect(await read('document.getElementById("automatic").value'), isEmpty);
    await read(
      'showTab(0); switchOnAnswer = false; document.getElementById("manual").value = "M";',
    );
    expect(
      await _operate(browser, script, 'fill', answers: drafts),
      hasLength(2),
    );
    expect(await read('bankClicks'), 0);
    expect(
      await read(
        'document.querySelector("#trigger .uls-ds__select-value").textContent',
      ),
      'B',
    );
    expect(await read('document.getElementById("automatic").value'), 'A');
    expect(await read('document.getElementById("manual").value'), 'M');
    expect(await read('submissions'), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('U校园同网址切题时取消 AI 连接，新任务能立即填答并报告部分选中', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-unipus-ai-');
    final session = await SchoolSession.open(profile);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final store = PreviewStore(server.port, supportDirectory: profile);
    await store.open();
    final staleClosed = Completer<void>();
    final allowResponse = Completer<void>();
    final prompts = <List>[];
    Socket? staleSocket;
    addTearDown(() async {
      if (!allowResponse.isCompleted) allowResponse.complete();
      staleSocket?.destroy();
      await server.close(force: true);
    });
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final content = payload['messages'].last['content'];
      final prompt = jsonDecode(
        content is String ? content : (content as List).first['text'] as String,
      ) as List;
      prompts.add(prompt);
      if (prompts.length == 1) {
        staleSocket = await request.response.detachSocket(writeHeaders: false);
        staleSocket!.listen((_) {}, onDone: staleClosed.complete);
        return;
      }
      await allowResponse.future;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '[{"id":1,"optionIds":[1,2]}]'},
            },
          ],
        }),
      );
      await request.response.close();
    });
    final found = Completer<InAppWebViewController>();
    const html = '''
      <nav class="pc-header-tabs-container">
        <span class="pc-header-tab-activity">Task 1</span><span>Task 2</span>
      </nav>
      <main id="question"></main>
      <button id="submit" onclick="window.submitted++">提交</button>
      <script>
        window.submitted = 0;
        const question = document.getElementById("question");
        question.innerHTML = '<div class="question-abs-question">Complete the sentence. <input class="input-user-answer" maxlength="3"></div>';
        window.nextTask = () => {
          const tabs = document.querySelectorAll("nav span");
          tabs[0].classList.remove("pc-header-tab-activity");
          tabs[1].classList.add("pc-header-tab-activity");
          question.innerHTML = `<div class="question-common-abs-choice multipleChoice">
            <p>Choose the two names.</p>
            <div class="option-wrap">
              <div class="option isNotReview"><span class="content">Pat</span></div>
              <div class="option isNotReview"><span class="content">Kim</span></div>
            </div>
          </div>`;
          const [first, next] = question.querySelectorAll(".option");
          first.onclick = () => {
            first.classList.add("selected");
            next.setAttribute("aria-disabled", "true");
          };
          next.onclick = () => next.classList.add("selected");
        };
      </script>
    ''';
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.unipus,
          entry: Uri.https(_content, '/course/pc.html'),
          store: store,
          environment: session.environment,
          onBrowserCreated: found.complete,
          interceptRequest: (_) async => _response(html),
        ),
      ),
    );
    final browser = await found.future;
    await _waitForExercise(tester, browser);
    final url = await browser.getUrl();
    final compact = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == '智能作答',
    );
    final wide = find.widgetWithText(FilledButton, '智能作答');
    Finder generate() => compact.evaluate().isNotEmpty ? compact : wide;
    bool enabled() => switch (generate().evaluate().firstOrNull?.widget) {
      final FilledButton button => button.onPressed != null,
      final IconButton button => button.onPressed != null,
      _ => false,
    };
    await _waitForUi(tester, enabled, '可用的 AI 填答');
    await tapAnswerOption(tester, '仅 AI 填答');
    await _waitForUi(tester, () => staleSocket != null, '待取消的模型连接');
    expect((prompts.single.single['fields'] as List).single['maxLength'], 3);
    await browser.evaluateJavascript(source: 'nextTask()');
    expect(await browser.getUrl(), url);
    await _waitForUi(tester, enabled, '切题后可用的 AI 填答');
    await tapAnswerOption(tester, '仅 AI 填答');
    await _waitForUi(
      tester,
      () => prompts.length == 2 && staleClosed.isCompleted,
      '新请求及旧连接关闭',
    );
    expect(prompts.last.single['question'], contains('Choose the two names.'));
    expect((prompts.last.single['fields'] as List).single['maxLength'], isNull);
    expect(enabled(), isFalse);
    allowResponse.complete();
    final preview = find.text('核对 1 项答案');
    await _waitForUi(tester, () => preview.evaluate().isNotEmpty, '新题的答案核对');
    await tester.tap(find.text('填入原站'));
    final report = find.text('多选题部分填入');
    await _waitForUi(tester, () => report.evaluate().isNotEmpty, '多选填入报告');
    expect(find.text('原站已确认选中'), findsOneWidget);
    expect(find.text('Pat'), findsOneWidget);
    expect(find.text('待核对选项'), findsOneWidget);
    expect(find.text('Kim'), findsOneWidget);
    expect(
      parseWebValue(
        await browser.evaluateJavascript(
          source: '[...document.querySelectorAll(".selected .content")].map(node => node.textContent)',
        ),
      ),
      ['Pat'],
    );
    expect(
      parseWebValue(
        await browser.evaluateJavascript(source: 'window.submitted'),
      ),
      0,
    );
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('U校园统一录音页播放、录制、回放并确认提交', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-unipus-oral-');
    const testMicrophone = bool.fromEnvironment('ALARM_TEST_MICROPHONE');
    final useMicrophone = Platform.isWindows || testMicrophone;
    final environment = Platform.isWindows
        ? await WebViewEnvironment.create(
            settings: WebViewEnvironmentSettings(
              userDataFolder: profile.path,
              additionalBrowserArguments: '--use-fake-device-for-media-stream',
            ),
          )
        : null;
    final found = Completer<InAppWebViewController>();
    final html =
        '''
      <div class="pc-header-task-activity">Read aloud</div>
      <div class="abs-direction">Listen and read aloud.</div>
      <article class="oral-study-sentence-scoop">
        <div class="sentence-html-container">Where are the books?</div>
        <div class="button-start" onclick="prepare(this)">开始</div>
        <span class="audio-origin audio-control-box"
          onclick="play('sample')">Play</span>
        <span class="ucomp-recorder" hidden>
          <span class="button-record record-circle-click-long">
            <button class="click-view" onclick="record(this)">Record</button>
          </span>
        </span>
        <span class="score_layout"></span>
        <span class="audio-replay audio-control-box disabled"
          onclick="play('replay')">Replay</span>
      </article>
      <button id="submit" onclick="submitAnswer()">提交</button>
      <script>
        function prepare(button) {
          button.remove();
          document.querySelector('.ucomp-recorder').hidden = false;
        }
        const wave = new ArrayBuffer(16044);
        const header = new DataView(wave);
        for (const [offset, label] of [[0, 'RIFF'], [8, 'WAVEfmt '], [36, 'data']]) {
          for (let index = 0; index < label.length; index++) {
            header.setUint8(offset + index, label.charCodeAt(index));
          }
        }
        for (const [offset, value] of [[4, 16036], [16, 16], [24, 8000], [28, 16000], [40, 16000]]) {
          header.setUint32(offset, value, true);
        }
        for (const [offset, value] of [[20, 1], [22, 1], [32, 2], [34, 16]]) {
          header.setUint16(offset, value, true);
        }
        const player = new Audio(URL.createObjectURL(new Blob([wave], {type: 'audio/wav'})));
        function play(action) {
          player.currentTime = 0;
          player.play().then(() => {
            document.body.dataset[action] = 'played';
          }, error => document.body.dataset[action] = error.name);
        }
        let capture;
        async function record(button) {
          const marker = button.parentElement.querySelector('.countdown-display');
          if (!marker) {
            if ($useMicrophone) {
              try {
                capture = await navigator.mediaDevices.getUserMedia({audio: true});
              } catch (error) {
                document.body.dataset.recordError = error.name;
                return;
              }
            }
            button.insertAdjacentHTML('beforebegin', '<span class="countdown-display">30s</span>');
            return;
          }
          capture?.getTracks().forEach(track => track.stop());
          marker.remove();
          document.querySelector('.score_layout').textContent = '86';
          document.querySelector('.audio-replay').classList.remove('disabled');
        }
        function submitAnswer() {
          document.body.insertAdjacentHTML('beforeend', `
            <div class="ant-modal-confirm">
              <div class="ant-modal-confirm-content">确定提交吗？</div>
              <div class="ant-modal-confirm-btns">
                <button onclick="this.closest('.ant-modal-confirm').remove()">取消</button>
                <button class="ant-btn-primary" onclick="showSummary()">确定</button>
              </div>
            </div>`);
        }
        function showSummary() {
          document.body.innerHTML = `
            <div class="summary">
              <div class="summary-title"><span class="title">答题小结</span></div>
              <div class="info-wrap"><div class="grap-info"><div class="grade">86</div></div></div>
              <div class="answer-info"><div class="item-wrap"><div class="item-done">1</div></div></div>
            </div>`;
        }
      </script>
    ''';
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.unipus,
          entry: Uri.https(_content, '/course/pc.html'),
          store: StudyStore(supportDirectory: profile),
          environment: environment,
          preferWorksheet: true,
          onBrowserCreated: found.complete,
          interceptRequest: (_) async => _response(html),
        ),
      ),
    );
    final browser = await found.future;
    Future<void> visible(String text) =>
        _waitForUi(tester, () => find.text(text).evaluate().isNotEmpty, text);
    Future<void> tap(String text) async {
      await visible(text);
      await tester.ensureVisible(find.text(text));
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await visible('Where are the books?');
    expect(find.text('Listen and read aloud.'), findsOneWidget);
    expect(find.byTooltip('智能作答'), findsNothing);
    await tap('播放范读');
    expect(
      parseWebValue(
        await browser.evaluateJavascript(
          source: 'document.body.dataset.sample',
        ),
      ),
      'played',
    );

    await tap('开始练习');
    await tap('开始录音');
    if (useMicrophone) await tap('允许麦克风');
    await visible('正在录音…');
    expect(find.text('提交作答'), findsNothing);
    await tap('结束录音');
    await visible('86 分');
    await tap('回放录音');
    expect(
      parseWebValue(
        await browser.evaluateJavascript(
          source: 'document.body.dataset.replay',
        ),
      ),
      'played',
    );

    await tap('提交作答');
    await tap('确认提交');
    await tap('确认平台提示并提交');
    await visible('提交结果');
    expect(find.text('本次得分 86 分'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('U校园麦克风记住授权，切题会取消待授权请求', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-unipus-mic-');
    final environment = Platform.isWindows
        ? await WebViewEnvironment.create(
            settings: WebViewEnvironmentSettings(
              userDataFolder: profile.path,
              additionalBrowserArguments: '--use-fake-device-for-media-stream',
            ),
          )
        : null;
    final found = Completer<InAppWebViewController>();
    const html = '''
      <nav><span class="pc-header-tab-activity">Task 1</span></nav>
      <div class="oral-study-sentence">Read the sentence aloud.</div>
      <button id="submit">提交</button>
      <script>
        window.record = () => {
          document.body.dataset.record = "pending";
          navigator.mediaDevices.getUserMedia({audio: true}).then(stream => {
            document.body.dataset.record = stream.getAudioTracks().length ? "granted" : "empty";
            stream.getTracks().forEach(track => track.stop());
          }, error => document.body.dataset.record = error.name);
        };
      </script>
    ''';
    final store = StudyStore(supportDirectory: profile);
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.unipus,
          entry: Uri.https(_content, '/course/pc.html'),
          store: store,
          environment: environment,
          onBrowserCreated: found.complete,
          interceptRequest: (_) async => _response(html),
        ),
      ),
    );
    final browser = await found.future;
    final prompt = find.text('允许 U校园使用麦克风？');
    Future<void> expectRecording(String expected, {int attempts = 100}) async {
      Object? status;
      for (var attempt = 0; attempt < attempts; attempt++) {
        status = parseWebValue(
          await browser.evaluateJavascript(
            source: 'document.body.dataset.record',
          ),
        );
        if (status == expected) return;
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(status, expected);
    }

    Future<void> requestMicrophone() async {
      await _waitForExercise(tester, browser);
      await tester.pump(const Duration(milliseconds: 300));
      await browser.evaluateJavascript(source: 'window.record()');
      try {
        await _waitForUi(tester, () => prompt.evaluate().isNotEmpty, '麦克风许可提示');
      } catch (_) {
        final state = await browser.evaluateJavascript(
          source: 'JSON.stringify({state: document.body.dataset.record, secure: isSecureContext, visible: document.visibilityState, focused: document.hasFocus(), media: !!navigator.mediaDevices})',
        );
        fail('未收到麦克风许可提示，原生页面状态 $state');
      }
    }

    Future<void> loadPage(String path) async {
      final url = WebUri('https://$_content$path');
      await browser.loadUrl(urlRequest: URLRequest(url: url));
      await _waitForExercise(tester, browser, path: path);
    }

    await requestMicrophone();
    await tester.tap(find.text('拒绝'));
    await expectRecording('NotAllowedError');
    await loadPage('/course/second/pc.html');
    await requestMicrophone();
    await browser.evaluateJavascript(
      source: 'document.querySelector("nav span").textContent = "Task 2"',
    );
    await _waitForUi(tester, () => prompt.evaluate().isEmpty, '切题后关闭的授权提示');
    await expectRecording('NotAllowedError');
    if (Platform.isWindows ||
        const bool.fromEnvironment('ALARM_TEST_MICROPHONE')) {
      await loadPage('/course/third/pc.html');
      await requestMicrophone();
      await tester.tap(find.text('允许麦克风'));
      await expectRecording(
        'granted',
        attempts: Platform.isAndroid ? 350 : 100,
      );
      expect(await store.unipusMicrophoneAllowed(), isTrue);
      await loadPage('/course/fourth/pc.html');
      await browser.evaluateJavascript(source: 'window.record()');
      await expectRecording('granted');
      expect(prompt, findsNothing);

      await store.saveUnipusMicrophonePermission(false);
      await loadPage('/course/fifth/pc.html');
      await requestMicrophone();
      await tester.tap(find.text('拒绝'));
      await expectRecording('NotAllowedError');
    }
    await loadPage('/course/catalog.html');
    await browser.evaluateJavascript(source: 'window.record()');
    await expectRecording('NotAllowedError');
    expect(prompt, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
