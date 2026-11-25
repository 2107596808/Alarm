import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/school_browser.dart';
import 'package:study_alarm/school_session.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/unipus.dart';

const _home = 'uai.unipus.cn';
const _content = 'ucontent.unipus.cn';
const _directory = '/app/cmgt/resource-detail/2030';
const _course = 'course-v2:test+textbook+1';
const _progress =
    'https://$_content/course/api/v2/course_progress/course-v2:runtime+textbook+1';
const _catalog = '/api/cmgt/course/getHomeCourseListByStudent';
const _unitsPage =
    '''
  <div id="course"></div>
  <script>
    const root = document.getElementById("course").attachShadow({mode: "open"});
    const readProgress = url => {
      const request = new XMLHttpRequest();
      request.open("GET", url);
      request.send();
    };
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

void registerUnipusTests() {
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
              <script>fetch("$_catalog");</script>
            ''');
          }
          if (url.path == _directory) return _response(_unitsPage);
          if (url.path == _catalog) {
            return _response('''
              {"code":1,"value":{"courseList":[{"courseResourceList":[
                {"instanceId":"$_course","name":"英语教材"}
              ]}]}}
            ''', json: true);
          }
        }
        if (url.host == _content) {
          final part = url.pathSegments[5];
          final unit = const {'u1', 'u2', 'u3'}.contains(part) ? part : null;
          if (unit == 'u2' && failWriting) {
            return _response('{}', json: true, status: 503);
          }
          final result = unit == null
              ? const {
                  'units': {'u1': {}, 'u2': {}, 'u3': {}},
                }
              : {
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
    expect(
      requests.where((url) => url.path == _directory).single.queryParameters,
      {'from': 'home'},
    );
    final data = StudyData()
      ..updateWork(Site.unipus, first.work, complete: true);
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
    expect(methods, everyElement('GET'));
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

  testWidgets('U校园识别听力选择、判断、选词和字母填空，保留原站提交', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-unipus-answer-',
    );
    final session = await SchoolSession.open(profile);
    final found = Completer<InAppWebViewController>();
    const html = '''
      <div class="pc-header-tabs-container">While you listen</div>
      <div class="pc-header-task-activity">Task 3</div>
      <div class="question-abs-question">
        <p class="uls-directions">Listen to the conversation.</p>
        <audio controls src="https://ucontent.cdn.unipus.cn/clip.mp3"></audio>
        <section class="uls-sc__question">
          <div class="uls-sc__stem-card">What is his plan?</div>
          <div class="uls-sc__option" role="button" tabindex="0"><span class="uls-sc__option-text">Walk</span></div>
          <div class="uls-sc__option" role="button" tabindex="0"><span class="uls-sc__option-text">Drive</span></div>
        </section>
        <section class="uls-sc__question">
          <div class="uls-sc__stem-card">He lives nearby.</div>
          <div class="uls-sc__option uls-judgment__option">True</div>
          <div class="uls-sc__option uls-judgment__option">False</div>
        </section>
      </div>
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
        The <span class="uls-bc__blank-slot" data-blank-index="0"><button class="uls-bc__blank">___</button></span> was pleasant.
      </div>
      <div class="uls-ds">
        <p>Choose a response.</p>
        <div class="uls-ds__candidate"><span class="uls-ds__candidate-label">A</span><span class="uls-ds__candidate-text">Good morning.</span></div>
        <div class="uls-ds__candidate"><span class="uls-ds__candidate-label">B</span><span class="uls-ds__candidate-text">Good night.</span></div>
        <span class="uls-ds__blank-slot"><button class="uls-ds__select-trigger"><span class="uls-ds__select-value"></span></button></span>
      </div>
      <div class="question-abs-question">
        Complete the dialogue with a letter. <input class="input-user-answer" maxlength="1">
        <input class="input-user-answer" value="K" maxlength="1">
      </div>
      <button id="submit">提交</button>
      <script>
        window.submitted = 0;
        document.getElementById("submit").onclick = () => window.submitted++;
        document.querySelectorAll(".uls-sc__option,.option").forEach(element => {
          element.onclick = () => element.classList.add("selected");
        });
        document.querySelectorAll(".uls-bc__option").forEach(element => {
          element.onclick = () => {
            const blank = document.querySelector(".uls-bc__blank");
            blank.textContent = element.textContent;
            blank.classList.add("has-value");
          };
        });
        document.querySelector(".uls-ds__select-trigger").onclick = () => {
          for (const letter of ["A", "B"]) {
            const item = document.createElement("button");
            item.className = "uls-ds__menu-item";
            item.textContent = letter;
            item.onclick = () => {
              document.querySelector(".uls-ds__select-value").textContent = letter;
              document.querySelectorAll(".uls-ds__menu-item").forEach(row => row.remove());
            };
            document.body.append(item);
          }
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
    Object? projected;
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
      projected = await read('($script)({site:"unipus",operation:"collect"})');
      if (projected is List && projected.isNotEmpty) break;
    }
    final rows = (projected as List).cast<Map>();
    expect(rows.map((row) => row['kind']), [
      'single',
      'boolean',
      'multiple',
      'single',
      'single',
      'blank',
    ]);
    expect(rows[1]['clips'], rows[0]['clips']);
    expect((rows[0]['clips'] as List).single['sources'], [
      'https://ucontent.cdn.unipus.cn/clip.mp3',
    ]);
    expect(rows.last['prompt'], contains('【第 2 空】'));
    final answers = [
      for (final row in rows)
        {
          'id': row['id'],
          'prompt': row['prompt'],
          'mediaKey': row['mediaKey'],
          if (row['options'] case final List options) ...{
            'choiceKind': row['kind'],
            'optionSet': options.map((option) => option['key']).toList(),
            'optionKeys': [
              options.first['key'],
              if (row['kind'] == 'multiple') options.last['key'],
            ],
          } else
            'value': 'A',
        },
    ];
    final filled = await browser.callAsyncJavaScript(
      functionBody:
          'return await ($script)({site:"unipus",operation:"fill",answers:${jsonEncode(answers)}});',
    );
    expect(parseWebValue(filled?.value), 6);
    expect(
      await read(
        '[...document.querySelectorAll("input")].map(input => input.value)',
      ),
      ['A', 'K'],
    );
    expect(await read('submitted'), 0);
    expect(
      await read('($script)({site:"unipus",operation:"collect"})'),
      isEmpty,
    );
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
}
