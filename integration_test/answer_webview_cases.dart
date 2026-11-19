import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/chaoxing_review.dart';
import 'package:study_alarm/materials.dart';
import 'package:study_alarm/school_browser.dart';
import 'package:study_alarm/school_session.dart';
import 'package:study_alarm/study.dart';

const classvivaPage = '''
<form id="responseform">
  <section class="que" id="q1">
    <span class="qno">1</span>
    <div class="formulation">
      <div class="qtext">先计算两个算式。</div>
      <div class="local_testopaqueqe">
        1 + 1 = <input class="codeshard" name="q1_AnSwEr0001" value="2">
        2 + 2 = <input class="codeshard" name="q1_AnSwEr0002">
        <button class="preview" type="button" name="q1_WWpreview">检查</button>
      </div>
    </div>
  </section>
</form>
''';

const classvivaCheckPage = '''
<form id="responseform">
  <section class="que" id="q1">
    <div class="formulation">
      <div class="qtext">
        观察两张图。
        <img alt="第一张" width="20" height="20">
        <span class="feedback"><img alt="结果图"></span>
      </div>
      <div class="local_testopaqueqe">
        <img alt="第二张" width="20" height="20">
        <input class="codeshard" name="q1_AnSwEr0001" value="2">
        <input class="codeshard" name="q1_AnSwEr0002" value="4">
        <input class="codeshard" name="q1_AnSwEr0003">
        <button class="preview" type="button" name="q1_WWpreview">
          <img alt="检查图标">检查
        </button>
      </div>
    </div>
  </section>
  <section class="que" id="q2">
    <div class="formulation">
      <div class="qtext">这一题还没填写。</div>
      <div class="local_testopaqueqe">
        <input class="codeshard" name="q2_AnSwEr0001">
        <button class="preview" type="button" name="q2_WWpreview">检查</button>
      </div>
    </div>
  </section>
  <section class="que" id="q3">
    <div class="formulation">
      <div class="qtext">这一题也已填写。</div>
      <div class="local_testopaqueqe">
        <input class="codeshard" name="q3_AnSwEr0001" value="9">
        <button class="preview" type="button" name="q3_WWpreview">检查</button>
      </div>
    </div>
  </section>
  <button type="submit" name="finishattempt">提交</button>
</form>
<script>
  window.checkedQuestions = [];
  for (const button of document.querySelectorAll("button.preview")) {
    button.addEventListener("click", () => checkedQuestions.push(button.name));
  }
  window.submitted = 0;
  document.getElementById("responseform").addEventListener("submit", event => {
    event.preventDefault();
    submitted++;
  });
</script>
''';

const chaoxingPage = '''
<div id="RightCon">
  <form id="form1">
    <section class="TiMu">
      补全答案。
      <div class="blankItemDiv">
        <textarea id="answerEditor1">原答案</textarea>
        <textarea id="answerEditor2" hidden></textarea>
      </div>
    </section>
  </form>
</div>
<script>
  window.UE = {instants: {
    fixture: {
      key: "answerEditor2",
      body: {},
      value: "",
      getContentTxt() { return this.value; },
      setContent(html) {
        const element = document.createElement("span");
        element.innerHTML = html;
        this.value = element.textContent;
      },
      sync() {
        document.getElementById(this.key).value = this.value;
      }
    }
  }};
</script>
''';

WebResourceResponse localPage(String? fixture) => WebResourceResponse(
  statusCode: fixture == null ? 404 : 200,
  reasonPhrase: fixture == null ? 'Not Found' : 'OK',
  contentType: 'text/html',
  contentEncoding: 'utf-8',
  data: Uint8List.fromList(
    utf8.encode(
      '<!doctype html><meta charset=utf-8>'
      '<meta name=viewport content="width=device-width, initial-scale=1">'
      '${fixture ?? ''}',
    ),
  ),
);

class PreviewStore extends StudyStore {
  PreviewStore(this.port);
  final int port;
  bool vision = false;

  @override
  Future<AiSettings?> aiSettings() async => AiSettings(
    'http://127.0.0.1:$port',
    'local-preview-test',
    '',
    vision: vision,
  );
}

const _recordedStem = String.fromEnvironment('ALARM_HAR_STEM');
const _cdnImage = 'https://p.ananas.chaoxing.com/study-alarm-fixture.png';

Uint8List _questionPng() {
  final image = raster.Image(width: 240, height: 120);
  for (final pixel in image) {
    if (pixel.y >= 48 && pixel.y < 78) {
      pixel.setRgb(218, 124, 27);
    } else {
      pixel.setRgb(19, 94, 128);
    }
  }
  return raster.encodePng(image);
}

Uint8List _textPdf() {
  const stream =
      'BT /F1 16 Tf 20 60 Td (Dragon Boat Festival and river legends.) Tj ET';
  final objects = [
    '<</Type/Catalog/Pages 2 0 R>>',
    '<</Type/Pages/Kids[3 0 R]/Count 1>>',
    '<</Type/Page/Parent 2 0 R/MediaBox[0 0 450 140]/Contents 4 0 R'
        '/Resources<</Font<</F1 5 0 R>>>>>>',
    '<</Length ${stream.length}>>\nstream\n$stream\nendstream',
    '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>',
  ];
  final pdf = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (index, object) in objects.indexed) {
    offsets.add(pdf.length);
    pdf.write('${index + 1} 0 obj\n$object\nendobj\n');
  }
  final xref = pdf.length;
  pdf.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    pdf.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  pdf.write(
    'trailer\n<</Size ${objects.length + 1}/Root 1 0 R>>\nstartxref\n$xref\n%%EOF',
  );
  return Uint8List.fromList(ascii.encode(pdf.toString()));
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  await _waitUntil(
    tester,
    () async => finder.evaluate().isNotEmpty,
    finder.describeMatch(Plurality.many),
  );
}

Future<void> _waitUntil(
  WidgetTester tester,
  Future<bool> Function() ready,
  String description,
) async {
  for (var attempt = 0; attempt < 250; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (await ready()) return;
  }
  fail('未看到 $description');
}

void registerAnswerWebViewTests() {
  testWidgets('超星批阅答案保存后用于重做，核对原值并拒绝跨次旧草稿', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-retry-');
    final session = await SchoolSession.open(profile);
    final store = StudyStore(supportDirectory: profile);
    await store.open();
    final script = await rootBundle.loadString('assets/answer.js');
    final parameters = {
      'courseId': '11',
      'classId': '22',
      'knowledgeid': '33',
      'workId': '44',
      'oldWorkId': '44',
      'workAnswerId': '2',
      'enc': 'fixture-not-for-cache',
    };
    final review = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/selectWorkQuestionYiPiYue',
      parameters,
    );
    final work = review.replace(
      path: '/mooc-ans/work/doHomeWorkNew',
      queryParameters: {...parameters, 'workAnswerId': '3'},
    );
    final nextWork = work.replace(
      queryParameters: {...parameters, 'workAnswerId': '4'},
    );
    final chapter = Uri.https('mooc1.chaoxing.com', '/mycourse/studentstudy');
    const stem = '<div class="Zy_TItle"><p>Complete the two words.</p></div>';
    const header =
        '<div class="ceyan_name"><h3>词形练习</h3><span>满分: 10.0</span></div>';
    const reviewed =
        '''
      <div id="RightCon">$header
        <span class="ans_number">第2次作答</span><button id="redo">重做</button>
        <section class="TiMu" id="question99" data="99">$stem
          <div class="correctAnswerBx">
            <div class="correctAnswer">第一空：<p>historic; historical</p></div>
            <div class="correctAnswer">第二空：<p>oriental</p></div>
          </div>
        </section>
      </div>
      <script>
        window.redone = 0;
        document.getElementById("redo").onclick = () => redone++;
      </script>''';
    const editing =
        '''
      <div id="RightCon">$header<form id="form1">
        <section class="TiMu" data="1">$stem
          <div class="blankItemDiv">
            <textarea id="answerEditor991">wrong</textarea>
            <textarea id="answerEditor992">oriental</textarea>
          </div>
          <input name="tiankongsize99" type="hidden" value="2">
        </section>
        <button type="submit">提交</button>
      </form></div>
      <script>
        window.submitted = 0;
        document.getElementById("form1").onsubmit = event => {
          event.preventDefault(); submitted++;
        };
      </script>''';
    final fixture = {
      chapter: '<iframe src="$review" style="width:96%;height:380px"></iframe>',
      review: reviewed,
      work: editing,
      nextWork: editing,
    };
    final found = Completer<InAppWebViewController>();
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: chapter,
          store: store,
          environment: session.environment,
          onBrowserCreated: found.complete,
          interceptRequest: (request) async =>
              localPage(fixture[Uri.tryParse('${request.url}')]),
        ),
      ),
    );
    final browser = await found.future.timeout(const Duration(seconds: 20));
    Future<Object?> evaluate(String source) async =>
        parseWebValue(await browser.evaluateJavascript(source: source));
    Future<Object?> operate(
      String operation, {
      Map<String, Object?> extra = const {},
    }) => evaluate(
      '($script)(${jsonEncode({'site': 'chaoxing', 'operation': operation, ...extra})})',
    );
    await _waitUntil(tester, () async {
      final rows = await operate('review');
      return rows is List &&
          rows.isNotEmpty &&
          ((rows.first as Map)['questions'] as List).isNotEmpty &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty;
    }, '含公布答案的内嵌批阅页');
    await tester.tap(find.byTooltip('批阅答案'));
    await _waitFor(tester, find.text('批阅与作答次数'));
    expect(find.textContaining('最多 5 次（含首次）'), findsWidgets);
    expect(find.textContaining('剩余次数待确认'), findsWidgets);
    expect(find.textContaining('已在本机保存 2 个空'), findsOneWidget);
    expect(
      await evaluate('document.querySelector("iframe").contentWindow.redone'),
      0,
    );
    final saved = await PublishedReviewLibrary(profile).load();
    expect(saved.values.single.blankCount, 2);
    expect(saved.values.single.progress.lastAttempt, 2);
    expect(
      await File('${profile.path}/chaoxing_answers.json').readAsString(),
      isNot(contains('fixture-not-for-cache')),
    );
    await tester.tap(find.text('返回题页'));
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$work')));
    await _waitUntil(tester, () async {
      final rows = await operate('collect', extra: {'includeFilled': true});
      return rows is List &&
          rows.length == 2 &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty;
    }, '保留上次输入的重做页');
    final originalRows =
        await operate('collect', extra: {'includeFilled': true}) as List;
    final blanks = originalRows
        .whereType<Map>()
        .map((row) => Blank.fromJson(Map<String, dynamic>.from(row)))
        .toList();
    final oldDraft = publishedAnswers(blanks, saved).answers.single.toJson();
    await tester.tap(find.byTooltip('批阅答案'));
    await _waitFor(tester, find.text('核对 1 个空的答案'));
    expect(find.text('依据：原站公布答案'), findsOneWidget);
    expect(find.text('接受的词形：historic；historical'), findsOneWidget);
    expect(find.text('将替换原答案：wrong'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    const values =
        '[...document.querySelectorAll("textarea")].map(input => input.value)';
    expect(await evaluate(values), ['wrong', 'oriental']);
    await tester.tap(find.byTooltip('批阅答案'));
    await _waitFor(tester, find.text('核对 1 个空的答案'));
    await evaluate(
      'document.getElementById("answerEditor991").value = "manual-edit"',
    );
    await tester.tap(find.text('填入原站'));
    await _waitFor(tester, find.textContaining('没有可写入的空'));
    expect(await evaluate(values), ['manual-edit', 'oriental']);
    await tester.tap(find.byTooltip('批阅答案'));
    await _waitFor(tester, find.text('核对 1 个空的答案'));
    await tester.tap(find.text('填入原站'));
    await _waitFor(tester, find.textContaining('已填入 1 个空'));
    expect(await evaluate(values), ['historic', 'oriental']);
    expect(await evaluate('window.submitted'), 0);
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$nextWork')));
    await _waitUntil(tester, () async {
      final rows = await operate('collect', extra: {'includeFilled': true});
      return rows is List &&
          rows.length == 2 &&
          (rows.first as Map)['id'].toString().contains(':4:0:');
    }, '下一次作答的独立身份');
    expect(
      await operate(
        'fill',
        extra: {
          'answers': [oldDraft],
        },
      ),
      0,
    );
    expect(await evaluate(values), ['wrong', 'oriental']);
    expect(await evaluate('window.submitted'), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('原生 WebView 识别、填答和检查两站题页', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-answers-');
    final session = await SchoolSession.open(profile);
    final answerScript = await rootBundle.loadString('assets/answer.js');
    final math = Uri.https(
      'classviva.hkust-gz.edu.cn',
      '/mod/quiz/attempt.php',
    );
    final firstAttempt = math.replace(queryParameters: {'attempt': '101'});
    final laterAttempt = math.replace(queryParameters: {'attempt': '102'});
    final chapter = Uri.https('mooc1.chaoxing.com', '/mycourse/studentstudy');
    final work = chapter.replace(path: '/mooc-ans/work/doHomeWorkNew');
    final fixtures = {
      math: classvivaPage,
      firstAttempt: classvivaCheckPage,
      laterAttempt: classvivaCheckPage,
      chapter: '<iframe src="$work"></iframe>',
      work: chaoxingPage,
    };
    final created = Completer<InAppWebViewController>();
    final intercepted = <String>{};
    final webview = HeadlessInAppWebView(
      webViewEnvironment: session.environment,
      initialUrlRequest: URLRequest(url: WebUri(math.toString())),
      initialSettings: InAppWebViewSettings(useShouldInterceptRequest: true),
      shouldInterceptRequest: (_, request) async {
        final uri = Uri.tryParse('${request.url}');
        if (uri != null) intercepted.add(uri.path);
        final fixture = fixtures[uri];
        return localPage(fixture);
      },
      onWebViewCreated: created.complete,
    );
    addTearDown(webview.dispose);
    await webview.run();
    final browser = await created.future.timeout(const Duration(seconds: 20));

    Future<Object?> evaluate(String source) async =>
        parseWebValue(await browser.evaluateJavascript(source: source));

    Future<Object?> operate(
      Site site,
      String operation, [
      List<Map<String, String>>? answers,
    ]) => evaluate(
      '($answerScript)(${jsonEncode({'site': site.name, 'operation': operation, 'answers': ?answers})})',
    );

    Future<void> check(
      Site site,
      String fields,
      String existing,
      String answer,
    ) async {
      Object? candidates;
      for (var retry = 0; retry < 40; retry++) {
        candidates = await operate(site, 'collect');
        if (candidates is List && candidates.isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      expect(
        candidates,
        isA<List>().having((values) => values.length, 'length', 1),
        reason: 'WebView ${await browser.getUrl()}, intercepted: $intercepted',
      );
      final row = (candidates as List).single as Map;
      final blank = Blank.fromJson(Map<String, dynamic>.from(row));
      expect(blank.number, 2);
      expect(blank.prompt, contains('【第 2 空】'));
      expect(await evaluate(fields), [existing, '']);

      final draft = DraftAnswer(blank, answer).toJson();
      expect(
        await operate(site, 'fill', [
          {...draft, 'prompt': '题目已变化'},
        ]),
        0,
      );
      expect(await evaluate(fields), [existing, '']);
      expect(await operate(site, 'fill', [draft]), 1);
      expect(await evaluate(fields), [existing, answer]);
      expect(await operate(site, 'fill', [draft]), 0);
    }

    await check(
      Site.classviva,
      '[...document.querySelectorAll("input")].map(input => input.value)',
      '2',
      '4',
    );

    const mathValues =
        '[...document.querySelectorAll("input.codeshard")].map(input => input.value)';
    Future<Blank> loadAttempt(Uri uri, String attempt) async {
      await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$uri')));
      List? current;
      await _waitUntil(tester, () async {
        final rows = await operate(Site.classviva, 'collect');
        if (rows is! List || rows.length != 2) return false;
        if (!(rows.first as Map)['id'].toString().contains(':$attempt:')) {
          return false;
        }
        current = rows;
        return true;
      }, 'Classviva 试答页 $attempt');
      return Blank.fromJson(Map<String, dynamic>.from(current!.first as Map));
    }

    final original = await loadAttempt(firstAttempt, '101');
    expect(original.images, hasLength(2));
    expect(original.prompt, contains('[题图 1：第一张]'));
    expect(original.prompt, contains('[题图 2：第二张]'));
    expect(original.prompt, isNot(contains('结果图')));
    expect(original.prompt, isNot(contains('检查图标')));
    expect(await operate(Site.classviva, 'nativePreview'), 2);
    expect(await evaluate('window.checkedQuestions'), [
      'q1_WWpreview',
      'q3_WWpreview',
    ]);
    expect(await evaluate('window.submitted'), 0);
    expect(await evaluate(mathValues), ['2', '4', '', '', '9']);
    final next = await loadAttempt(laterAttempt, '102');
    expect(next.prompt, original.prompt);
    expect(
      await operate(Site.classviva, 'fill', [
        DraftAnswer(original, '5').toJson(),
      ]),
      0,
    );
    expect(await evaluate(mathValues), ['2', '4', '', '', '9']);

    await browser.loadUrl(
      urlRequest: URLRequest(url: WebUri(chapter.toString())),
    );
    await check(
      Site.chaoxing,
      '[...document.querySelector("iframe").contentDocument.querySelectorAll("textarea")].map(input => input.value)',
      '原答案',
      '<测试>&',
    );
  });

  testWidgets('学习台预览题干，取消保留空白，确认后写入答案', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-preview-');
    final session = await SchoolSession.open(profile);
    final ai = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => ai.close(force: true));
    final prompts = <String>[];
    ai.listen((request) async {
      final payload = jsonDecode(
        await utf8.decoder.bind(request).join(),
      ) as Map<String, dynamic>;
      final message = (payload['messages'] as List).last as Map;
      prompts.add(message['content'] as String);
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '[{"id":1,"answer":"4"}]'},
            },
          ],
        }),
      );
      await request.response.close();
    });
    final math = Uri.https(
      'classviva.hkust-gz.edu.cn',
      '/mod/quiz/attempt.php',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.classviva,
          entry: math,
          store: PreviewStore(ai.port),
          environment: session.environment,
          interceptRequest: (request) async => localPage(
            '${request.url}' == math.toString() ? classvivaPage : null,
          ),
        ),
      ),
    );

    final webview = find.byType(InAppWebView);
    final generate = find.byTooltip('AI 填答').hitTestable();
    final largeGenerate = find.text('AI 填答').hitTestable();
    final preview = find.text('核对 1 个空的答案');
    final ready = find.byType(LinearProgressIndicator);

    Future<void> waitUntil(
      bool Function() condition,
      String description,
    ) async {
      for (var attempt = 0; attempt < 80; attempt++) {
        await tester.pump(const Duration(milliseconds: 150));
        if (condition()) return;
      }
      fail(description);
    }

    await waitUntil(
      () => webview.evaluate().isNotEmpty && ready.evaluate().isEmpty,
      '测试作答页未加载',
    );
    Future<void> showPreview() async {
      final button = generate.evaluate().isNotEmpty ? generate : largeGenerate;
      await tester.tap(button);
      await waitUntil(() => preview.evaluate().isNotEmpty, 'AI 预览未显示');
      expect(find.textContaining('先计算两个算式'), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
    }

    await showPreview();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await showPreview();
    expect(prompts, hasLength(2));
    expect(prompts.every((prompt) => prompt.contains('2 + 2')), isTrue);
    await tester.tap(find.text('填入原站'));
    await waitUntil(
      () => find.textContaining('已填入 1 个空').evaluate().isNotEmpty,
      'AI 确认写入后未反馈',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('超星跨域题图与课程 PDF 进入 AI 预览，缺图或缺依据的空不写入', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-materials-');
    final session = await SchoolSession.open(profile);
    final ai = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => ai.close(force: true));
    final received = <List>[];
    ai.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      received.add((payload['messages'] as List).last['content'] as List);
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content':
                    '[{"id":1,"answer":"Miluo River","sourceIds":[1]},'
                    '{"id":2,"answer":"unsupported","sourceIds":[99]}]',
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final store = PreviewStore(ai.port)..directory = profile;
    final png = _questionPng();
    final chapter = Uri.https('mooc1.chaoxing.com', '/mycourse/studentstudy', {
      'courseId': '31415',
      'chapterId': '3',
    });
    final work = chapter.replace(
      path: '/mooc-ans/work/doHomeWorkNew',
      queryParameters: {'courseId': '31415', 'knowledgeid': '3', 'workId': '1'},
    );
    final stem = _recordedStem.isNotEmpty
        ? utf8.decode(base64Decode(_recordedStem))
        : 'Pair work: Complete the chart about Dragon Boat Festival legends.';
    final page =
        '''
      <div class="ceyan_name"><h3>U3 TB 1</h3></div>
      <div id="RightCon"><form id="form1"><div class="TiMu">
        <div class="Zy_TItle"><div class="fontLabel">
          <p>$stem</p><img src="$_cdnImage" width="240" height="120">
        </div></div>
        <div class="blankItemDiv">
          <textarea id="answerEditor1">已有答案</textarea>
          ${[for (var index = 2; index <= 8; index++) '<textarea id="answerEditor$index"></textarea>'].join()}
        </div>
      </div></form></div>''';
    final found = Completer<InAppWebViewController>();
    bool imageLoads = true;
    var openedWork = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: chapter,
          store: store,
          environment: session.environment,
          courseTitle: '领航大学英语一',
          chapterTitle: '第三单元 Holidays and Traditions',
          onBrowserCreated: found.complete,
          interceptRequest: (request) async {
            final url = '${request.url}';
            if (url == work.toString()) openedWork++;
            if (url == _cdnImage && imageLoads) {
              return WebResourceResponse(
                statusCode: 200,
                reasonPhrase: 'OK',
                contentType: 'image/png',
                headers: {'Cache-Control': 'no-store'},
                data: png,
              );
            }
            return localPage(
              url == chapter.toString()
                  ? '<iframe src="$work" style="width:96%;height:340px"></iframe>'
                  : url == work.toString()
                  ? page
                  : null,
            );
          },
        ),
      ),
    );
    final browser = await found.future;
    final answerButton = find.widgetWithText(FilledButton, 'AI 填答');
    final compactButton = find.byTooltip('AI 填答');
    Future<void> generate(Finder outcome) async {
      await _waitUntil(
        tester,
        () async => find.byType(LinearProgressIndicator).evaluate().isEmpty,
        '题页加载完成',
      );
      final button = compactButton.evaluate().isNotEmpty
          ? compactButton
          : answerButton;
      await _waitFor(tester, button.hitTestable());
      await tester.tap(button);
      await _waitFor(tester, find.byType(AlertDialog));
      expect(
        outcome,
        findsOneWidget,
        reason: tester
            .widgetList<Text>(
              find.descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(Text),
              ),
            )
            .map((text) => text.data)
            .join(' / '),
      );
    }

    final readValues = '''[...(document.querySelector("iframe")
        ?.contentDocument?.querySelectorAll("textarea") ?? [])].map(field => field.value)''';
    Future<Object?> values() async =>
        parseWebValue(await browser.evaluateJavascript(source: readValues));

    await _waitFor(tester, find.byTooltip('课程资料'));
    final leftEmpty = find.text('7 个空保留未填');
    final before = ['已有答案', ...List.filled(7, '')];
    await _waitUntil(tester, () async {
      final current = await values();
      return current is List && current.length == 8;
    }, '八个填空');
    await generate(leftEmpty);
    expect(find.textContaining('启用支持图片的模型'), findsOneWidget);
    expect(received, isEmpty);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    store.vision = true;
    await generate(leftEmpty);
    expect(
      find.textContaining('添加对应章节资料'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data)
          .join(' / '),
    );
    expect(received, isEmpty);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(await values(), before);

    final excerpts = await pdfExcerpts(_textPdf());
    expect(excerpts.single.location, 'PDF 第 1 页');
    expect(excerpts.single.text, contains('Dragon Boat Festival'));
    await store.materials.add(
      '31415',
      title: '试用教材',
      chapter: 'Unit 3 Text B',
      excerpts: excerpts,
    );
    expect(await store.materials.load('27182'), isEmpty);
    await tester.tap(find.byTooltip('课程资料'));
    await _waitFor(tester, find.text('试用教材'));
    expect(find.text('添加第三单元补充阅读'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await generate(find.text('核对 1 个空的答案'));
    expect(find.textContaining('AI 未给出有课程资料支持'), findsOneWidget);
    expect(await values(), before);
    final sent = received.single;
    final question = (jsonDecode(sent.first['text'] as String) as List).single;
    expect(question['question'], contains('Dragon Boat Festival'));
    expect(question['sources'].single['location'], 'PDF 第 1 页');
    expect(question['fields'].map((field) => field['blank']), [
      2,
      3,
      4,
      5,
      6,
      7,
      8,
    ]);
    final data = sent[1]['image_url']['url'] as String;
    expect(sent, hasLength(2));
    expect(data, startsWith('data:image/png;base64,'));
    final sentImage = raster.decodePng(base64Decode(data.split(',').last))!;
    expect(sentImage.width / sentImage.height, closeTo(2, 0.12));
    for (final (fraction, color) in [
      (0.2, [19, 94, 128]),
      (0.5, [218, 124, 27]),
    ]) {
      final pixel = sentImage.getPixel(
        sentImage.width ~/ 2,
        (sentImage.height * fraction).floor(),
      );
      expect(
        [pixel.r, pixel.g, pixel.b],
        [for (final channel in color) closeTo(channel, 28)],
        reason:
            'Pixel at $fraction in ${sentImage.width}×${sentImage.height} screenshot',
      );
    }
    final citation = find.text('资料出处（1）');
    await tester.ensureVisible(citation);
    await tester.tap(citation);
    await tester.pumpAndSettle();
    expect(find.text('试用教材 · PDF 第 1 页'), findsOneWidget);
    await tester.tap(find.text('填入原站'));
    await _waitFor(tester, find.textContaining('已填入 1 个空'));
    expect(await values(), ['已有答案', 'Miluo River', ...List.filled(6, '')]);

    imageLoads = false;
    final previousLoad = openedWork;
    await browser.reload();
    await _waitUntil(tester, () async => openedWork > previousLoad, '重新加载当前测验');
    await generate(leftEmpty);
    expect(find.textContaining('题图未能完整读取'), findsOneWidget);
    expect(received, hasLength(1));
    expect(await values(), before);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
