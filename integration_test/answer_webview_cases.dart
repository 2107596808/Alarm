import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show Endian;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/chaoxing_review.dart';
import 'package:study_alarm/materials.dart';
import 'package:study_alarm/question_media.dart';
import 'package:study_alarm/school_browser.dart';
import 'package:study_alarm/school_session.dart';
import 'package:study_alarm/study.dart';

import 'question_video_fixture.dart';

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
    button.addEventListener("click", () => {
      checkedQuestions.push(button.name);
      setTimeout(() => {
        const box = button.closest(".local_testopaqueqe");
        const fields = [...box.querySelectorAll("input.codeshard")];
        const rows = fields.map(input => '<tr><td>' + input.value +
          '</td><td class="' + (input.value === '4' ? 'ResultsWithError' : 'ResultsWithoutError') +
          '">' + (input.value === '4' ? 'Syntax error' : 'Preview') + '</td></tr>');
        box.insertAdjacentHTML('beforeend', '<div class="outcome"><table class="attemptResults">' +
          rows.join('') + '</table></div>');
      }, 100);
    });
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

const chaoxingEssayPage = '''
<div class="ceyan_name"><h3>U3 translation</h3></div>
<div id="RightCon">
  <form id="form1">
    <div class="singleQuesId" id="question991">
      <div class="TiMu newTiMu" data="4">
        <div class="Zy_TItle">
          <span class="newZy_TItle">【简答题】</span>
          <p>Translate the passage into English.</p>
          <p>清明节是中国二十四节气之一，一般在每年的4月5日前后。</p>
        </div>
        <div class="answerInput" id="essayEditorShell">
          <div id="inpDiv991" class="InpDIV"></div>
          <div class="textDIV" style="display:none">
            <textarea id="answer991" name="answer991"></textarea>
          </div>
        </div>
        <input id="answertype991" name="answertype991" type="hidden" value="4">
      </div>
    </div>
    <button type="submit">提交</button>
  </form>
</div>
<script>
  window.UE = {instants: {
    essay: {
      key: "answer991",
      body: {},
      value: "",
      getContentTxt() { return this.value; },
      getContent() { return this.value; },
      setContent(html) {
        const element = document.createElement("span");
        element.innerHTML = html;
        this.value = element.textContent;
      },
      sync() {
        document.getElementById(this.key).value = this.value;
        document.getElementById("inpDiv991").textContent = this.value;
      }
    }
  }};
  window.submitted = 0;
  document.getElementById("form1").addEventListener("submit", event => {
    event.preventDefault();
    submitted++;
  });
</script>
''';

const chaoxingEssayReviewPage = '''
<div class="ceyan_name"><h3>U3 translation</h3></div>
<div id="RightCon">
  <div class="singleQuesId" id="question991">
    <div class="TiMu newTiMu" data="4">
      <div class="Zy_TItle">
        <span class="newZy_TItle">【简答题】</span>
        <p>Translate the passage into English.</p>
      </div>
      <div class="newAnswerBx">
        <div class="myAnswerBx"><div class="myAnswer">我的答案：Qingming is a solar term.</div></div>
        <div class="correctAnswerBx"><div class="correctAnswer">正确答案：<p>Qingming is one of the 24 solar terms.</p></div></div>
      </div>
    </div>
  </div>
  <button type="submit">提交</button>
</div>
<script>
  window.submitted = 0;
  document.querySelector("button").addEventListener("click", event => {
    event.preventDefault();
    submitted++;
  });
</script>
''';

const chaoxingCurrentEssayPage =
    '''
<div id="RightCon">
  <div class="ceyan_name"><h3>U6 translation</h3></div>
  <form id="form1">
    <div class="singleQuesId" id="question405918908">
      <div class="TiMu newTiMu" data="4">
        <div class="Zy_TItle clearfix">
          <i class="fl">1</i>
          <div class="fontLabel">
            <span class="newZy_TItle">【简答题】</span>
            <p><img src="$_cdnImage" width="240" height="120"></p>（15.0分）
          </div>
        </div>
        <div class="clearfix">
          <ul class="Zy_ulTk"><li>
            <span>填写答案</span>
            <div id="edui1"><div id="essayBody" contenteditable="true"></div></div>
            <textarea id="answer405918908" name="answer405918908" hidden></textarea>
          </li></ul>
          <input id="answertype405918908" name="answertype405918908"
            type="hidden" value="4">
        </div>
      </div>
    </div>
    <button type="submit">提交</button>
  </form>
</div>
<script>
  window.UE = {instants: {
    ueditorInstance: {
      key: "ueditor_1",
      options: {textarea: "answer405918908"},
      container: document.getElementById("edui1"),
      body: document.getElementById("essayBody"),
      getContentTxt() { return this.body.textContent; },
      getContent() { return this.body.innerHTML; },
      setContent(html) { this.body.innerHTML = html; },
      sync() {
        document.getElementById("answer405918908").value = this.getContentTxt();
      }
    }
  }};
  window.submitted = 0;
  document.getElementById("form1").addEventListener("submit", event => {
    event.preventDefault();
    submitted++;
  });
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
  PreviewStore(this.port, {super.supportDirectory});
  final int port;
  bool vision = false;
  TranscriptionSettings? transcription;

  @override
  Future<AiSettings?> aiSettings() async => AiSettings(
    'http://127.0.0.1:$port',
    'local-preview-test',
    '',
    vision: vision,
    transcription: transcription,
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

Uint8List _textPdf({bool scan = false}) {
  final stream = scan
      ? '0.1 0.3 0.8 rg 20 40 300 45 re f'
      : 'BT /F1 16 Tf 20 60 Td (Dragon Boat Festival and river legends.) Tj ET';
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

Future<void> tapAnswerOption(WidgetTester tester, String label) async {
  final menu = find
      .byWidgetPredicate(
        (widget) =>
            widget is PopupMenuButton &&
            widget.enabled &&
            widget.tooltip == '更多作答选项',
      )
      .hitTestable();
  await _waitFor(tester, menu);
  await tester.tap(menu);
  final option = find.text(label).hitTestable();
  await _waitFor(tester, option);
  await tester.tap(option);
}

Future<void> _waitUntil(
  WidgetTester tester,
  Future<bool> Function() ready,
  String description, {
  Future<String> Function()? diagnostic,
}) async {
  for (var attempt = 0; attempt < 250; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (await ready()) return;
  }
  fail(
    '未看到 $description${diagnostic == null ? '' : '\n${await diagnostic()}'}',
  );
}

Uint8List _silentWav() {
  const samples = 8000 * 9;
  final wav = ByteData(44 + samples);
  void tag(int offset, String label) => wav.buffer.asUint8List().setRange(
    offset,
    offset + 4,
    ascii.encode(label),
  );
  void u16(int offset, int value) =>
      wav.setUint16(offset, value, Endian.little);
  void u32(int offset, int value) =>
      wav.setUint32(offset, value, Endian.little);
  tag(0, 'RIFF');
  u32(4, wav.lengthInBytes - 8);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  u32(16, 16);
  u16(20, 1);
  u16(22, 1);
  u32(24, 8000);
  u32(28, 8000);
  u16(32, 1);
  u16(34, 8);
  tag(36, 'data');
  u32(40, samples);
  return wav.buffer.asUint8List()..fillRange(44, wav.lengthInBytes, 128);
}

void registerAnswerWebViewTests() {
  for (final site in [Site.chaoxing, Site.classviva, Site.unipus]) {
    testWidgets('${site.title}导出当前作业与附件，保留原站作答', (tester) async {
      final profile = await Directory.systemTemp.createTemp('study-export-');
      addTearDown(() => profile.delete(recursive: true));
      final entry = switch (site) {
        Site.chaoxing => Uri.https(
          'mooc1.chaoxing.com',
          '/mooc-ans/work/selectWorkQuestionYiPiYue',
        ),
        Site.classviva => Uri.https(
          'classviva.hkust-gz.edu.cn',
          '/mod/quiz/review.php',
        ),
        Site.unipus => Uri.https('ucontent.unipus.cn', '/fixture/pc.html'),
        Site.gdut => throw StateError(
          'No assignment pages on the timetable site',
        ),
      };
      final png = base64Encode(_questionPng());
      final question =
          '''
        <p>Inspect this unsupported exercise layout.</p>
        <select><option value="private-choice-value">Visible option</option></select>
        <img src="data:image/png;base64,$png">
        <audio controls src="/fixture.wav?token=fixture-media-secret"></audio>
        <a href="/fixture.pdf?token=fixture-document-secret">Worksheet</a>
        <p hidden>Hidden response</p>
        <input type="hidden" name="sesskey" value="fixture-session-secret">
        <button type="submit">提交</button>
      ''';
      final html = switch (site) {
        Site.chaoxing =>
          '<div id="RightCon"><div class="TiMu">$question</div></div>',
        Site.classviva =>
          '<main id="region-main"><div class="que">$question</div></main>',
        Site.unipus => '<div class="question-abs-question">$question</div>',
        Site.gdut => throw StateError(
          'No assignment pages on the timetable site',
        ),
      };
      const channel = MethodChannel('study_alarm/assignment_export');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      Uint8List? savedOnAndroid;
      if (Platform.isAndroid) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'save');
          savedOnAndroid = await File(call.arguments['path'] as String)
              .readAsBytes();
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      var postRequests = 0;
      final browser = Completer<InAppWebViewController>();
      await tester.pumpWidget(
        MaterialApp(
          home: SchoolBrowser(
            site: site,
            entry: entry,
            store: StudyStore(supportDirectory: profile),
            onBrowserCreated: browser.complete,
            interceptRequest: (request) async {
              if (request.method == 'POST') postRequests++;
              final path = request.url.uriValue.path;
              final (bytes, mime) = switch (path) {
                '/fixture.wav' => (_silentWav(), 'audio/wav'),
                '/fixture.pdf' => (_textPdf(), 'application/pdf'),
                _ => (
                  Uint8List.fromList(
                    utf8.encode(
                      '<!doctype html><meta charset=utf-8><meta name=viewport '
                      'content="width=device-width, initial-scale=1">'
                      '<title>Assignment export fixture</title>$html',
                    ),
                  ),
                  'text/html',
                ),
              };
              return WebResourceResponse(
                contentType: mime,
                contentEncoding: 'utf-8',
                statusCode: 200,
                reasonPhrase: 'OK',
                data: bytes,
              );
            },
          ),
        ),
      );
      await _waitUntil(
        tester,
        () async =>
            browser.isCompleted &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty &&
            await (await browser.future).evaluateJavascript(
                  source: '!!document.querySelector("select") && document.images[0].complete',
                ) ==
                true,
        '导出题页已加载',
      );
      final toolbar = find.byTooltip('导出当前作业');
      if (toolbar.evaluate().isEmpty) {
        final menu = find.byTooltip('网页操作');
        await _waitFor(tester, menu);
        await tester.tap(menu);
        await tester.pumpAndSettle();
        await tester.tap(find.text('导出当前作业'));
      } else {
        await tester.tap(toolbar);
      }
      final directory = Directory(
        '${profile.path}${Platform.pathSeparator}学习台作业',
      );
      Uint8List? exported;
      await _waitUntil(tester, () async {
        if (Platform.isAndroid) return savedOnAndroid != null;
        if (!await directory.exists()) return false;
        final files = await directory
            .list()
            .where((file) => file.path.endsWith('.zip'))
            .toList();
        final archive = files.whereType<File>().firstOrNull;
        if (archive == null) return false;
        try {
          exported = await archive.readAsBytes();
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
        return exported != null;
      }, '作业导出文件');
      final contents = ZipDecoder().decodeBytes(savedOnAndroid ?? exported!);
      final json = utf8.decode(contents.findFile('assignment.json')!.content);
      expect(json, contains('Inspect this unsupported exercise layout.'));
      expect(json, contains('Visible option'));
      expect(json, contains('"type": "select"'));
      expect(json, isNot(contains('private-choice-value')));
      expect(json, isNot(contains('Hidden response')));
      expect(json, isNot(contains('fixture-session-secret')));
      expect(json, isNot(contains('fixture-media-secret')));
      expect(json, isNot(contains('fixture-document-secret')));
      expect(
        contents.files.map((file) => file.name),
        containsAll(['page-1/clip-1.wav', 'page-1/document-1.pdf']),
      );
      expect(
        contents.files.any((file) => file.name.startsWith('page-1/image-1.')),
        isTrue,
      );
      expect(postRequests, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('超星嵌套测验导出同标签视频和讲稿，题目转写走 MiMo', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-chapter-video-',
    );
    final session = await SchoolSession.open(profile);
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final requests = <Map>[];
    api.listen((request) async {
      requests.add({
        'path': request.uri.path,
        'payload': jsonDecode(await utf8.decoder.bind(request).join()),
      });
      request.response.write(
        '{"choices":[{"message":{"content":"Five quick tips for making a poster."}}]}',
      );
      await request.response.close();
    });
    final store = PreviewStore(api.port, supportDirectory: profile)
      ..transcription = TranscriptionSettings(
        mimoAsrDefaultModel,
        provider: TranscriptionProvider.mimo,
        baseUrl: 'http://127.0.0.1:${api.port}',
      );
    await store.open();
    const host = 'mooc1.chaoxing.com';
    final chapter = Uri.https(host, '/mycourse/studentstudy');
    final card = Uri.https(host, '/mooc-ans/knowledge/cards', {'num': '2'});
    final otherCard = card.replace(queryParameters: {'num': '1'});
    final module = Uri.https(host, '/ananas/modules/work/index.html');
    final prior = module.replace(queryParameters: {'slot': 'previous'});
    final quiz = Uri.https(host, '/mooc-ans/work/selectWorkQuestionYiPiYue');
    final edit = Uri.https(host, '/mooc-ans/work/doHomeWorkNew');
    final player = Uri.https(host, '/ananas/modules/video/index.html');
    final viewer = Uri.https(host, '/ananas/modules/pdf/index.html');
    final screen = Uri.https('pan-yz.chaoxing.com', '/screen/v2/file_fixture');
    final video = Uri.https('s2.cldisk.com', '/poster.mp4');
    final document = Uri.https('s3.cldisk.com', '/poster.png');
    final otherVideo = video.replace(path: '/other.mp4');
    const question =
        'The five quick tips for creating effective posters are as follows.';
    final pages = {
      chapter:
          '<iframe hidden src="$otherCard"></iframe>'
          '<iframe src="$card" style="width:98%;height:560px"></iframe>',
      otherCard:
          '<p>Other tab only</p><video src="$otherVideo" controls preload="none"></video>',
      card:
          '''
        <div id="pageDiv" class="ans-cc">
          <p>Other exercise only</p><video src="$otherVideo" controls preload="none"></video>
          <div class="ans-attach-ct"><iframe src="$prior"></iframe></div>
          <div class="ans-attach-ct videoContainer">
            <div class="ans-job-icon ans-job-video"></div>
            <iframe src="$player"></iframe><div class="scrollLayer"></div>
          </div>
          <p>Poster lesson transcript</p>
          <div class="ans-attach-ct"><iframe src="$viewer"></iframe></div>
          <div class="ans-attach-ct"><div class="ans-job-icon"></div>
            <iframe id="workModule" src="$module" style="width:94%;height:420px"></iframe>
          </div>
        </div>''',
      prior: '',
      module:
          '<iframe id="work" src="$quiz" style="width:96%;height:380px"></iframe>',
      player:
          '<video controls preload="none" src="$video" width="180" height="120"></video>',
      viewer:
          '<iframe id="panView" src="$screen" width="260" height="180"></iframe>',
      screen: '<img src="$document" width="210" height="230">',
      for (final uri in [quiz, edit])
        uri:
            '''
          <div id="RightCon"><div class="ceyan_name"><h3>Part 2 Section B Watching</h3></div>
            <form id="form1"><div class="TiMu">
              <div class="Zy_TItle">$question</div>
              ${uri == edit ? '<div class="blankItemDiv"><textarea id="answerEditor1"></textarea></div>' : ''}
            </div></form>
          </div>''',
    };
    final rawVideo = questionVideoFixture();
    final rawDocument = raster.encodePng(raster.Image(width: 210, height: 230));
    const channel = MethodChannel('study_alarm/assignment_export');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Uint8List? savedOnAndroid;
    if (Platform.isAndroid) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'save');
        savedOnAndroid = await File(call.arguments['path'] as String)
            .readAsBytes();
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    final browser = Completer<InAppWebViewController>();
    var postRequests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: chapter,
          store: store,
          environment: session.environment,
          onBrowserCreated: browser.complete,
          interceptRequest: (request) async {
            if (request.method == 'POST') postRequests++;
            final uri = request.url.uriValue;
            if (uri == video || uri == otherVideo || uri == document) {
              return WebResourceResponse(
                statusCode: 200,
                reasonPhrase: 'OK',
                contentType: uri == document ? 'image/png' : 'video/mp4',
                data: uri == document ? rawDocument : rawVideo,
              );
            }
            return localPage(pages[uri]);
          },
        ),
      ),
    );
    await _waitUntil(tester, () async => browser.isCompleted, '超星 WebView 初始化');
    final controller = await browser.future;
    final script = await rootBundle.loadString('assets/answer.js');
    Future<Object?> inspect(String operation) async {
      const timeout = Duration(seconds: 3);
      try {
        final ready = await controller
            .evaluateJavascript(
              source:
                  'location.hostname === "$host" && document.readyState === "complete"',
            )
            .timeout(timeout);
        if (parseWebValue(ready) != true) return null;
        final result = await controller
            .callAsyncJavaScript(
              functionBody:
                  '''
                await ($script)({operation:'prepareMedia',site:'chaoxing'});
                return await ($script)({operation:${jsonEncode(operation)},site:'chaoxing'});
              ''',
            )
            .timeout(timeout);
        return parseWebValue(result?.value);
      } on TimeoutException {
        return null;
      }
    }

    await _waitUntil(tester, () async {
      final data = await inspect('inspectAssignment');
      return data is List &&
          data.length == 1 &&
          data.single['title'] == 'Part 2 Section B Watching' &&
          data.single['media'].any(
            (image) => image['ready'] == true && image['documentPage'] == true,
          );
    }, '当前标签的测验和讲稿');
    final export = find.byTooltip('导出当前作业');
    final actions = find.byTooltip('网页操作');
    await _waitUntil(
      tester,
      () async =>
          find.byType(LinearProgressIndicator).evaluate().isEmpty &&
          (export.evaluate().isNotEmpty || actions.evaluate().isNotEmpty),
      '作业导出入口',
    );
    if (export.evaluate().isEmpty) {
      await tester.tap(actions);
      await _waitFor(tester, find.text('导出当前作业'));
      await tester.tap(find.text('导出当前作业'));
    } else {
      await tester.tap(export);
    }
    final directory = Directory('${profile.path}/学习台作业');
    File? exported;
    await _waitUntil(tester, () async {
      if (Platform.isAndroid) return savedOnAndroid != null;
      if (!await directory.exists()) return false;
      exported = directory
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.zip'))
          .firstOrNull;
      return exported != null;
    }, '海报题导出文件');
    final archive = ZipDecoder().decodeBytes(
      savedOnAndroid ?? await exported!.readAsBytes(),
    );
    final json = utf8.decode(archive.findFile('assignment.json')!.content);
    final page = (jsonDecode(json)['pages'] as List).single;
    expect(page['questions'].single, {'text': question, 'controls': []});
    expect(page['images'].single['documentPage'], isTrue);
    expect(archive.findFile(page['images'].single['file']), isNotNull);
    expect(page['media'].single['file'], 'page-1/clip-1.mp4');
    expect(archive.findFile('page-1/clip-1.mp4')!.size, rawVideo.length);
    expect(json, isNot(contains('Other exercise only')));
    expect(json, isNot(contains('Other tab only')));
    expect(json, isNot(contains('cldisk.com')));
    final transcribe = find.byWidgetPredicate(
      (widget) =>
          widget is IconButton &&
          widget.tooltip == '题目转写' &&
          widget.onPressed != null,
      description: '可用的题目转写按钮',
    );
    await _waitFor(tester, transcribe);
    await tester.tap(transcribe);
    final transcript = find.widgetWithText(AlertDialog, '题目转写');
    await _waitUntil(
      tester,
      () async => transcript.evaluate().isNotEmpty,
      '题目转写弹窗',
      diagnostic: () async => '本地转写请求数为 ${requests.length}',
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: transcript,
        matching: find.textContaining('Five quick tips for making a poster.'),
      ),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(
            find.descendant(of: transcript, matching: find.byType(Text)),
          )
          .map((label) => label.data)
          .whereType<String>()
          .join(' · '),
    );
    final request = requests.single;
    expect(request['path'], '/v1/chat/completions');
    final payload = request['payload'] as Map;
    expect(payload['model'], mimoAsrDefaultModel);
    final input =
        payload['messages'].single['content'].single['input_audio']['data']
            as String;
    expect(input, startsWith('data:audio/wav;base64,'));
    final wav = base64Decode(input.split(',').last);
    expect(ascii.decode(wav.sublist(0, 4)), 'RIFF');
    expect(ByteData.sublistView(wav).getUint32(24, Endian.little), 16000);
    expect(ByteData.sublistView(wav).getUint16(22, Endian.little), 1);
    await tester.tap(find.widgetWithText(TextButton, '关闭'));
    await tester.pumpAndSettle();
    await controller.evaluateJavascript(
      source:
          'document.querySelector("iframe:not([hidden])").contentDocument'
          '.querySelector("#workModule").contentDocument.querySelector("#work").src = ${jsonEncode('$edit')};',
    );
    await _waitUntil(tester, () async {
      final fields = await inspect('collect');
      if (fields is! List || fields.isEmpty) return false;
      expect(fields.single['clips'].single['sources'], ['$video']);
      expect(fields.single['media'].single['documentPage'], isTrue);
      return true;
    }, '可作答版本的同组材料');
    expect(postRequests, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('超星 AI 填答等待时可取消并立即重试', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-cancel-ai-');
    final session = await SchoolSession.open(profile);
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final firstClosed = Completer<void>();
    final allowReply = Completer<void>();
    Socket? firstConnection;
    var requests = 0;
    addTearDown(() async {
      if (!allowReply.isCompleted) allowReply.complete();
      firstConnection?.destroy();
      await api.close(force: true);
    });
    api.listen((request) async {
      await request.drain<void>();
      if (++requests == 1) {
        final connection = await request.response.detachSocket(
          writeHeaders: false,
        );
        firstConnection = connection;
        connection.listen((_) {}, onDone: firstClosed.complete);
        return;
      }
      await allowReply.future;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '[{"id":1,"answer":"new draft"}]'},
            },
          ],
        }),
      );
      await request.response.close();
    });
    final quiz = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/doHomeWorkNew',
    );
    final found = Completer<InAppWebViewController>();
    final store = PreviewStore(api.port, supportDirectory: profile);
    await store.open();
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: quiz,
          store: store,
          environment: session.environment,
          onBrowserCreated: found.complete,
          interceptRequest: (_) async => localPage(chaoxingPage),
        ),
      ),
    );
    await _waitUntil(tester, () async => found.isCompleted, '超星 WebView 初始化');
    final browser = await found.future;
    final compact = find
        .byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == '智能作答',
        )
        .hitTestable();
    final wide = find.widgetWithText(FilledButton, '智能作答').hitTestable();
    Finder button() => compact.evaluate().isNotEmpty ? compact : wide;
    Future<void> waitForAnswerButton() => _waitUntil(
      tester,
      () async => switch (button().evaluate().firstOrNull?.widget) {
        final IconButton control => control.onPressed != null,
        final FilledButton control => control.onPressed != null,
        _ => false,
      },
      '可用的 AI 填答按钮',
    );
    Future<Object?> fieldValues() async => parseWebValue(
      await browser.evaluateJavascript(
        source: '[...document.querySelectorAll("textarea")].map(field => field.value)',
      ),
    );

    await _waitUntil(
      tester,
      () async => (await fieldValues() as List?)?.length == 2,
      '超星题页的两个输入框',
    );
    await waitForAnswerButton();
    await tapAnswerOption(tester, '仅 AI 填答');
    await _waitUntil(
      tester,
      () async => firstConnection != null,
      '待取消的 AI 请求',
      diagnostic: () async =>
          '请求数 $requests，页面文字 ${tester.widgetList<Text>(find.byType(Text)).map((label) => label.data).nonNulls.join(' · ')}',
    );
    expect(find.text('正在等待 AI 回复'), findsOneWidget);
    await tester.tap(find.text('取消填答'));
    await waitForAnswerButton();
    expect(find.text('正在等待 AI 回复'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(await fieldValues(), ['原答案', '']);

    await tapAnswerOption(tester, '仅 AI 填答');
    await _waitUntil(
      tester,
      () async => requests == 2 && firstClosed.isCompleted,
      '旧连接关闭且重试请求已发出',
    );
    expect(find.text('正在等待 AI 回复'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    allowReply.complete();
    await _waitFor(tester, find.text('核对 1 个空的答案'));
    expect(find.text('new draft'), findsOneWidget);
    expect(await fieldValues(), ['原答案', '']);

    await tester.tap(find.text('填入原站'));
    await _waitUntil(
      tester,
      () async => (await fieldValues() as List).last == 'new draft',
      '确认后填入新草稿',
    );
    expect(await fieldValues(), ['原答案', 'new draft']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('超星七空图题读取词汇图、前置音频和多份配套文档', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-chapter-doc-');
    final session = await SchoolSession.open(profile);
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final modelInputs = <List>[];
    var uploads = 0;
    api.listen((request) async {
      if (request.uri.path == '/v1/audio/transcriptions') {
        await request.drain<void>();
        uploads++;
        request.response.write(
          jsonEncode({
            'segments': [
              {'speaker': 'A', 'start': 0, 'text': 'Fixture chorus.'},
            ],
          }),
        );
      } else {
        final payload =
            jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        modelInputs.add(payload['messages'][1]['content'] as List);
        request.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode([
                    for (var number = 1; number <= 7; number++)
                      {'id': number, 'answer': 'word $number'},
                  ]),
                },
              },
            ],
          }),
        );
      }
      await request.response.close();
    });
    final store = PreviewStore(api.port, supportDirectory: profile)
      ..vision = true;
    await store.open();
    const host = 'mooc1.chaoxing.com';
    final chapter = Uri.https(host, '/mycourse/studentstudy');
    final card = Uri.https(host, '/knowledge/cards');
    final quiz = Uri.https(host, '/mooc-ans/work/doHomeWorkNew');
    final workModule = Uri.https(host, '/ananas/modules/work/index.html');
    final viewer = Uri.https(host, '/ananas/modules/pdf/index.html');
    final screen = Uri.https('mooc12.chaoxing.com', '/mooc-ans/screen/file');
    final player = Uri.https(
      'mooc12.chaoxing.com',
      '/ananas/modules/audio/index_new.html',
    );
    final sound = Uri.https(host, '/fixture.wav');
    final documentPage = Uri.https(
      'p.ananas.chaoxing.com',
      '/document-page.png',
    );
    final anotherViewer = viewer.replace(query: 'fixture=another');
    final anotherScreen = screen.replace(query: 'fixture=another');
    final vocabulary = Uri.https(host, '/vocabulary.png');
    final document2 = documentPage.replace(path: '/document-second.png');
    final worksheet = Uri.https(host, '/worksheet.txt');
    final rasterPage = raster.Image(width: 290, height: 210);
    raster.fill(rasterPage, color: raster.ColorRgb8(29, 84, 152));
    final pagePng = raster.encodePng(rasterPage);
    final vocabularyImage = raster.Image(width: 320, height: 180);
    raster.fill(vocabularyImage, color: raster.ColorRgb8(52, 119, 72));
    final vocabularyPng = raster.encodePng(vocabularyImage);
    final stemPng = _questionPng();
    final wav = _silentWav();
    final pages = {
      chapter: '<iframe src="$card" style="width:96%;height:650px"></iframe>',
      card:
          '''
        <figure><img src="$vocabulary" alt="Vocabulary for the chorus"></figure>
        <div class="ans-attach-ct">
          <div class="ans-job-icon"></div>
          <iframe module="insertaudio" src="$player"></iframe>
        </div>
        <div class="ans-attach-ct">
          <iframe class="ans-attach-online insertdoc-online-pdf"
            objectid="fixture-doc-2" src="$anotherViewer"></iframe>
        </div>
        <a href="$worksheet">Worksheet.txt</a>
        <div class="ans-attach-ct">
          <div class="ans-job-icon"></div>
          <iframe class="ans-work-module" style="width:96%;height:340px"
            src="$workModule"></iframe>
        </div>
        <p><br></p>
        <div class="ans-attach-ct">
          <iframe class="ans-attach-online insertdoc-online-pdf"
            objectid="fixture-doc" src="$viewer"></iframe>
        </div>
        <h3>下一节</h3>
        <div class="ans-attach-ct">
          <iframe objectid="next-section-doc" src="$anotherViewer"></iframe>
        </div>''',
      workModule:
          '<iframe id="frame_content" src="$quiz" style="width:96%;height:300px"></iframe>',
      player: '<audio controls preload="none"><source src="$sound"></audio>',
      viewer:
          '<div id="docContainer"><iframe id="panView" src="$screen"></iframe></div>',
      screen: '<img src="$documentPage">',
      anotherViewer:
          '<div id="docContainer"><iframe id="panView" src="$anotherScreen"></iframe></div>',
      anotherScreen: '<img data-src="$document2">',
      quiz:
          '''
        <div id="RightCon"><div class="ceyan_name"><h3>U4 starter</h3></div>
        <form id="form1"><div class="TiMu">
          <div class="Zy_TItle">1 [填空题] <img src="$_cdnImage"> (14.0分)</div>
          <div class="blankItemDiv">
            ${[for (var number = 1; number <= 7; number++) '<textarea id="answerEditor$number"></textarea>'].join()}
          </div>
        </div></form></div>''',
    };
    final loadedPaths = <String>{};
    final found = Completer<InAppWebViewController>();
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: chapter,
          store: store,
          environment: session.environment,
          onBrowserCreated: found.complete,
          interceptRequest: (request) async {
            final uri = request.url.uriValue;
            loadedPaths.add(uri.path);
            if ('$uri' == _cdnImage ||
                uri == vocabulary ||
                uri == documentPage ||
                uri == document2 ||
                uri == sound ||
                uri == worksheet) {
              return WebResourceResponse(
                statusCode: 200,
                reasonPhrase: 'OK',
                contentType: uri == sound
                    ? 'audio/wav'
                    : uri == worksheet
                    ? 'text/plain'
                    : 'image/png',
                data: uri == sound
                    ? wav
                    : uri == worksheet
                    ? utf8.encode(
                        'The handout includes an exercise called Fixture chorus.',
                      )
                    : uri == documentPage || uri == document2
                    ? pagePng
                    : uri == vocabulary
                    ? vocabularyPng
                    : stemPng,
              );
            }
            return localPage(pages[uri]);
          },
        ),
      ),
    );
    await _waitUntil(tester, () async => found.isCompleted, '超星 WebView 初始化');
    final browser = await found.future;
    final script = await rootBundle.loadString('assets/answer.js');
    Future<List?> collect() async {
      final fields = parseWebValue(
        await browser.evaluateJavascript(
          source: '($script)({site:"chaoxing", operation:"collect"})',
        ),
      );
      return fields is List ? fields : null;
    }

    await _waitUntil(
      tester,
      () async => (await collect())?.length == 7,
      '七个输入框均已读取',
      diagnostic: () async => '$loadedPaths',
    );
    List? fields;
    String? probeError;
    await _waitUntil(
      tester,
      () async {
        final probe = await browser.callAsyncJavaScript(
          functionBody:
              'return await ($script)({site:"chaoxing", operation:"prepareMedia"});',
        );
        probeError = probe?.error;
        fields = await collect();
        if (fields?.length != 7) return false;
        final field = fields!.first as Map;
        final media = field['media'] as List;
        final clips = field['clips'] as List;
        return media.length == 4 &&
            media.every((image) => image['ready'] == true) &&
            clips.length == 1 &&
            (clips.single['sources'] as List).contains('$sound');
      },
      '题图、测验前后的两份配套文档图片与独立音频均已读取',
      diagnostic: () async =>
          '$loadedPaths，采集结果 ${fields?.firstOrNull}，探测错误 $probeError',
    );

    for (final withTranscript in [false, true]) {
      store.transcription = withTranscript
          ? const TranscriptionSettings('local-transcription')
          : null;
      final compact = find.byTooltip('智能作答').hitTestable();
      final wide = find.widgetWithText(FilledButton, '智能作答').hitTestable();
      Finder button() => compact.evaluate().isNotEmpty ? compact : wide;
      await _waitUntil(
        tester,
        () async =>
            find.byType(LinearProgressIndicator).evaluate().isEmpty &&
            button().evaluate().isNotEmpty,
        '题页可填答',
      );
      await tapAnswerOption(tester, '仅 AI 填答');
      await _waitFor(tester, find.text('核对 7 个空的答案'));
      expect(find.text('已提供原站配套文档 2 页'), findsOneWidget);
      expect(find.text('已提供题组配套图片 1 张'), findsOneWidget);
      final content = modelInputs.last;
      final question =
          (jsonDecode(content.first['text'] as String) as List).single;
      expect(question['question'], contains('配套文档 1 · 第 1 页：[题图 3]'));
      expect(question['question'], contains('配套文档 2 · 第 1 页：[题图 4]'));
      expect(question['question'], contains('Vocabulary for the chorus'));
      expect(question['sources'].single['excerpt'], contains('The handout'));
      expect(question['fields'], hasLength(7));
      expect(question['imageInputs'], [
        '题图 1（题图）',
        '题图 2（题组图片）',
        '题图 3（配套文档）、题图 4（配套文档）',
      ]);
      expect(content, hasLength(4));
      final docUrl = content[3]['image_url']['url'] as String;
      final sentPage = raster.decodeImage(
        base64Decode(docUrl.split(',').last),
      )!;
      expect([sentPage.width, sentPage.height], [290, 210]);
      expect(uploads, withTranscript ? 1 : 0);
      if (withTranscript) {
        expect(
          (question['transcripts'] as List).single['text'],
          contains('Fixture chorus.'),
        );
        expect(find.text('音视频转写'), findsOneWidget);
      } else {
        expect(question.containsKey('transcripts'), isFalse);
        expect(find.textContaining('在「AI 配置」中开启音视频转写'), findsOneWidget);
      }
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    }
    expect(modelInputs, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final delivery in ['Blob', 'HLS', 'DASH']) {
    testWidgets('视频 $delivery 发送解码音轨和带时间的画面', (tester) async {
      if (delivery == 'Blob') {
        final scan = await readMaterialFile(
          _textPdf(scan: true),
          'pdf',
          imageLimit: 1,
        );
        expect(scan.excerpts, isEmpty);
        expect(scan.images.single.location, 'PDF 第 1 页');
        expect(
          raster.decodeImage(
            base64Decode(scan.images.single.data.split(',').last),
          ),
          isNotNull,
        );
      }
      final profile = await Directory.systemTemp.createTemp(
        'study-video-frame-',
      );
      final session = await SchoolSession.open(profile);
      final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => api.close(force: true));
      final requests = <Object>[];
      api.listen((request) async {
        if (request.uri.path.endsWith('/audio/transcriptions')) {
          final bytes = await request.fold(
            <int>[],
            (buffer, row) => buffer..addAll(row),
          );
          requests.add(latin1.decode(bytes.take(420).toList()));
          request.response.write('{"text":"The displayed color is red."}');
        } else {
          final payload =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          requests.add(payload['messages'][1]['content'] as Object);
          request.response.write(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': '[{"id":1,"answer":"red"}]'},
                },
              ],
            }),
          );
        }
        await request.response.close();
      });
      final fixture = questionVideoFixture();
      final video = base64Encode(fixture);
      final quiz = Uri.https(
        'mooc1.chaoxing.com',
        '/mooc-ans/work/doHomeWorkNew',
      );
      final store = PreviewStore(api.port, supportDirectory: profile)
        ..vision = true
        ..transcription = const TranscriptionSettings('fixture-asr');
      await store.open();
      final browser = Completer<InAppWebViewController>();
      final manifest = delivery == 'HLS' ? '/clip.m3u8' : '/clip.mpd';
      const hls = '''
#EXTM3U
#EXT-X-MAP:URI="init.mp4"
#EXTINF:1.128,
chunk.m4s
#EXT-X-ENDLIST
''';
      const dash = '''
<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT1.128S">
  <Period>
    <AdaptationSet mimeType="audio/mp4"><Representation id="sound">
      <SegmentList><Initialization sourceURL="init.mp4"/><SegmentURL media="chunk.m4s"/></SegmentList>
    </Representation></AdaptationSet>
    <AdaptationSet mimeType="video/mp4"><Representation id="video">
      <SegmentList><Initialization sourceURL="init.mp4"/><SegmentURL media="chunk.m4s"/></SegmentList>
    </Representation></AdaptationSet>
  </Period>
</MPD>''';
      final mediaResources = {
        '/clip.m3u8': ('application/vnd.apple.mpegurl', utf8.encode(hls)),
        '/clip.mpd': ('application/dash+xml', utf8.encode(dash)),
        '/init.mp4': ('video/mp4', fixture.sublist(0, 1270)),
        '/chunk.m4s': ('video/iso.segment', fixture.sublist(1270)),
      };
      await tester.pumpWidget(
        MaterialApp(
          home: SchoolBrowser(
            site: Site.chaoxing,
            entry: quiz,
            environment: session.environment,
            store: store,
            onBrowserCreated: browser.complete,
            interceptRequest: (request) async {
              if (mediaResources[request.url.path] case (
                final type,
                final bytes,
              )) {
                return WebResourceResponse(
                  statusCode: 200,
                  reasonPhrase: 'OK',
                  contentType: type,
                  data: Uint8List.fromList(bytes),
                );
              }
              return localPage(
                request.url.uriValue == quiz
                    ? '''
        <div id="RightCon"><form id="form1"><div class="TiMu">
          <div class="Zy_TItle">Watch the video and name the colour.
            <video id="material" controls preload="none" width="180" height="140"
              ${delivery == 'Blob' ? '' : 'data-src="$manifest"'}></video>
          </div><div class="blankItemDiv"><textarea id="answerEditor1"></textarea></div>
        </div></form></div>
        ${delivery == 'Blob' ? '''<script>
          const media = document.getElementById('material');
          const data = Uint8Array.from(atob('$video'), char => char.charCodeAt(0));
          media.src = URL.createObjectURL(new Blob([data], {type: 'video/mp4'}));
        </script>''' : ''}'''
                    : null,
              );
            },
          ),
        ),
      );
      await _waitUntil(
        tester,
        () async => browser.isCompleted,
        '超星 WebView 初始化',
      );
      final compact = find.byTooltip('智能作答').hitTestable();
      final wide = find.widgetWithText(FilledButton, '智能作答').hitTestable();
      Finder button() => compact.evaluate().isEmpty ? wide : compact;
      await _waitUntil(
        tester,
        () async =>
            find.byType(LinearProgressIndicator).evaluate().isEmpty &&
            button().evaluate().isNotEmpty,
        '视频测验加载完成',
      );
      await tapAnswerOption(tester, '仅 AI 填答');
      await _waitUntil(
        tester,
        () async => find.text('核对 1 个空的答案').evaluate().isNotEmpty,
        '视频题草稿',
        diagnostic: () async => [
          ...tester
              .widgetList<SnackBar>(find.byType(SnackBar))
              .map((bar) => (bar.content as Text).data),
          ...tester
              .widgetList<AlertDialog>(find.byType(AlertDialog))
              .map((dialog) => (dialog.title as Text).data),
          '已收到 ${requests.length} 个模型请求',
        ].join(' · '),
      );
      expect(requests, hasLength(2));
      expect(
        requests.first,
        allOf(contains('filename="question.wav"'), contains('RIFF')),
      );
      expect(requests.last, isA<List>(), reason: '${requests.last}');
      final content = requests.last as List;
      final prompt =
          (jsonDecode(content.first['text'] as String) as List).single;
      expect(prompt['imageInputs'].single, contains('视频 1 · 0:00'));
      expect(
        prompt['transcripts'].single['text'],
        contains('displayed color is red'),
      );
      final picture = raster.decodeJpg(
        base64Decode(
          (content.last['image_url']['url'] as String).split(',').last,
        ),
      )!;
      expect(picture.getPixel(10, 10).r, greaterThan(190));
      expect(find.textContaining('已提供视频 1 的 1 帧画面'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('超星音视频转写区分说话人并按题送入 AI，可定位和重播依据', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-media-');
    final session = await SchoolSession.open(profile);
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final uploads = <String>[];
    final prompts = <String>[];
    api.listen((request) async {
      if (request.uri.path == '/v1/audio/transcriptions') {
        uploads.add(await latin1.decoder.bind(request).join());
        request.response.write(
          jsonEncode({
            'segments': [
              {'speaker': 'B', 'start': 0, 'text': 'Where is the library?'},
              {
                'speaker': 'A',
                'start': 4.25,
                'end': 5.25,
                'text': 'By the river.',
              },
              {'speaker': 'B', 'start': 6, 'text': 'Thank you.'},
            ],
          }),
        );
      } else {
        final prompt = await utf8.decoder.bind(request).join();
        prompts.add(prompt);
        request.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': prompt.contains('What did the man say?')
                      ? '[{"id":1,"optionIds":[2],"transcriptIds":[2,900]}]'
                      : '[]',
                },
              },
            ],
          }),
        );
      }
      await request.response.close();
    });
    final store = PreviewStore(api.port, supportDirectory: profile)
      ..transcription = const TranscriptionSettings(
        'mock-diarize',
        format: TranscriptionFormat.diarizedJson,
      );
    await store.open();
    final quiz = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/doHomeWorkNew',
      {'courseId': '11', 'workId': '44'},
    );
    final attachedQuiz = quiz.replace(
      queryParameters: {'courseId': '11', 'workId': '45'},
    );
    final chapter = quiz.replace(path: '/mycourse/studentstudy');
    final player = Uri.https(
      'p.ananas.chaoxing.com',
      '/ananas/modules/video/index.html',
    );
    final video = Uri.https('p.ananas.chaoxing.com', '/library.wav');
    final wav = _silentWav();
    final caption = Uri.https('mooc1.chaoxing.com', '/dialogue.vtt');
    final fixture =
        '''
    <div id="RightCon"><form id="form1">
      <section>
        <p>Listen to the conversation.</p>
        <iframe src="$player" allow="autoplay" style="width:310px;height:120px"></iframe>
        <div class="TiMu"><p>What did the man say?</p><ul id="library-options">
          <li><label><input type="radio" name="library" value="A">A. By the school.</label></li>
          <li><label><input type="radio" name="library" value="B">B. By the river.</label></li>
        </ul></div>
        <div class="TiMu"><p>How did the woman respond?</p>
          <label><input type="radio" name="response" value="A">Excuse me.</label>
          <label><input type="radio" name="response" value="B">Thank you.</label>
        </div>
      </section>
      <div class="TiMu"><p>Which word is a verb?</p>
        <label><input type="radio" name="verb" value="A">Run</label>
        <label><input type="radio" name="verb" value="B">Library</label>
      </div>
      <div class="TiMu"><div class="Zy_TItle">有字幕的视频题
        <video controls preload="none" width="160"><track src="$caption" kind="subtitles" default></video>
      </div></div>
    </form></div>''';
    late InAppWebViewController browser;
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: quiz,
          store: store,
          environment: session.environment,
          onBrowserCreated: (value) => browser = value,
          interceptRequest: (request) async {
            final uri = request.url.uriValue;
            if (uri == quiz) return localPage(fixture);
            if (uri == chapter) {
              return localPage('''
                <p>Listen to the conversation.</p>
                <audio controls preload="none" src="$video"></audio>
                <p>Transcript: The library is near the river.</p>
                <div><iframe src="$attachedQuiz" width="360" height="360"></iframe></div>
              ''');
            }
            if (uri == attachedQuiz) {
              return localPage('''
                <div id="RightCon"><form id="form1">
                  <div class="TiMu"><p>What did the man say?</p>
                    <label><input type="radio" name="quote" value="A">By the river.</label>
                    <label><input type="radio" name="quote" value="B">By the school.</label>
                  </div>
                  <div class="TiMu"><p>Which word is a verb?</p>
                    <label><input type="radio" name="verb" value="A">Run</label>
                    <label><input type="radio" name="verb" value="B">Library</label>
                  </div>
                </form></div>
              ''');
            }
            if (uri == player) {
              return localPage(
                '<audio controls muted preload="auto" src="data:audio/wav;base64,${base64Encode(wav)}"><source src="$video"></audio>'
                '<script>document.querySelector("audio").addEventListener("seeked", event => parent.postMessage({fixtureTime:event.target.currentTime}, "*") );</script>',
              );
            }
            if (uri == video || uri == caption) {
              return WebResourceResponse(
                statusCode: 200,
                reasonPhrase: 'OK',
                contentType: uri == video ? 'audio/wav' : 'text/vtt',
                data: uri == video
                    ? wav
                    : utf8.encode(
                        'WEBVTT\n\n00:00:00.000 --> 00:00:02.000\n<v Lin>See you later.</v>',
                      ),
              );
            }
            return localPage(null);
          },
        ),
      ),
    );
    final readMedia = find.byTooltip('题目转写');
    await _waitUntil(
      tester,
      () async =>
          readMedia.evaluate().isNotEmpty &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty,
      '超星音视频题页完成加载',
    );
    await tester.tap(readMedia);
    await _waitFor(tester, find.textContaining('说话人 1： Where is the library?'));
    expect(find.textContaining('说话人 2： By the river.'), findsOneWidget);
    expect(find.textContaining('Lin： See you later.'), findsOneWidget);
    expect(uploads.single, contains('RIFF'));
    await tester.tap(find.widgetWithText(TextButton, '关闭'));
    await tester.pumpAndSettle();
    final script = await rootBundle.loadString('assets/answer.js');
    final rows = parseWebValue(
      await browser.evaluateJavascript(
        source: '($script)({site: "chaoxing", operation: "collect"})',
      ),
    ) as List;
    expect(rows.map((row) => row['prompt']), [
      'What did the man say?',
      'How did the woman respond?',
      'Which word is a verb?',
    ]);
    expect(rows.map((row) => (row['clips'] as List).length), [1, 1, 0]);
    await tapAnswerOption(tester, '仅 AI 填答');
    await _waitUntil(
      tester,
      () async => find.text('核对 1 项答案').evaluate().isNotEmpty,
      '根据转写生成建议',
      diagnostic: () async =>
          '转写请求 ${uploads.length}，答题请求 ${prompts.length}，'
          '页面反馈 ${tester.widgetList<SnackBar>(find.byType(SnackBar)).map((bar) => (bar.content as Text).data).toList()}。',
    );
    final batches = [
      for (final prompt in prompts)
        (jsonDecode(
          (jsonDecode(prompt) as Map)['messages'].last['content'],
        ) as List).cast<Map>(),
    ];
    expect(batches, hasLength(3));
    expect(batches[0].single['question'], 'Which word is a verb?');
    expect(batches[0].single.containsKey('transcripts'), isFalse);
    expect(batches[1].map((row) => row['question']), [
      'What did the man say?',
      'How did the woman respond?',
    ]);
    final shared = batches[1].first;
    expect(
      shared['transcripts'].single['text'],
      contains('说话人 2： By the river.'),
    );
    expect(
      batches[1].last['transcriptFromField'],
      shared['fields'].first['id'],
    );
    expect(batches[1].last.containsKey('transcripts'), isFalse);
    expect(batches[2].single['question'], 'How did the woman respond?');
    expect(batches[2].single['transcripts'], shared['transcripts']);
    expect(prompts, everyElement(isNot(contains('See you later.'))));
    expect(uploads, hasLength(1));
    expect(find.text('B. By the river.'), findsOneWidget);
    expect(find.textContaining('0:04 · 说话人 2'), findsOneWidget);
    expect(find.textContaining('Thank you.'), findsNothing);
    await browser.evaluateJavascript(
      source: 'window.addEventListener("message", e => { if (e.data?.fixtureTime) window.fixtureTime = e.data.fixtureTime; });',
    );
    await tester.ensureVisible(find.text('跳到原播放器'));
    await tester.tap(find.text('跳到原播放器'));
    await _waitFor(tester, find.text('已定位到 0:04。'));
    await _waitUntil(tester, () async {
      final time = parseWebValue(
        await browser.evaluateJavascript(source: 'window.fixtureTime'),
      );
      return time is num && (time - 4.25).abs() < 0.05;
    }, '原播放器跳到对白开始秒数');
    await tester.tap(find.text('回到核对'));
    await _waitFor(tester, find.text('重播这句'));
    await tester.ensureVisible(find.text('重播这句'));
    await tester.tap(find.text('重播这句'));
    await _waitUntil(
      tester,
      () async =>
          find.textContaining('正在重播 0:04').evaluate().isNotEmpty ||
          find.textContaining('请点击原播放器播放').evaluate().isNotEmpty,
      '原播放器定位并请求重播',
    );
    await tester.tap(find.text('回到核对'));
    await _waitFor(tester, find.text('填入原站'));
    await browser.evaluateJavascript(
      source: '''
      const list = document.querySelector('#library-options');
      list.prepend(list.lastElementChild);
      list.children[0].querySelector('label').lastChild.textContent = 'A. By the river.';
      list.children[1].querySelector('label').lastChild.textContent = 'B. By the school.';
    ''',
    );
    await tester.tap(find.text('填入原站'));
    await _waitUntil(
      tester,
      () async =>
          await browser.evaluateJavascript(
            source:
                'document.querySelector("input[name=library]:checked")?.value',
          ) ==
          'B',
      '根据转写填入建议',
    );
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$chapter')));
    List? adjacent;
    await _waitUntil(tester, () async {
      if ((await browser.getUrl())?.uriValue != chapter) return false;
      adjacent = parseWebValue(
        await browser.evaluateJavascript(
          source: '($script)({site: "chaoxing", operation: "collect"})',
        ),
      ) as List?;
      return adjacent?.length == 2;
    }, '章节播放器旁的两道题');
    expect(adjacent!.first['prompt'], contains('Transcript: The library'));
    expect(adjacent!.first['clips'], hasLength(1));
    expect(adjacent!.last['prompt'], 'Which word is a verb?');
    expect(adjacent!.last['clips'], isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('超星历史批阅按课程目录关联测验并自动保存十空', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-history-');
    final session = await SchoolSession.open(profile);
    final store = StudyStore(supportDirectory: profile);
    await store.open();
    final history = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/record-list',
      {'courseId': '11', 'classId': '22', 'workId': '44', 'workAnswerId': '55'},
    );
    final work = Work(
      id: '22:33:44:fixture',
      site: Site.chaoxing,
      title: '十空练习',
      course: '大学英语',
      state: WorkState.submitted,
      url: history.replace(path: '/mycourse/studentstudy'),
    );
    const answers = ['d', 'a', 'i', 'h', 'g', 'l', 'e', 'k', 'f', 'c'];
    final rows = [
      for (final (index, answer) in answers.indexed)
        '<div class="correctAnswer marTop16">第${'一二三四五六七八九十'[index]}空<p>$answer</p></div>',
    ].join();
    final details =
        '''
      <div class="viewBx_tit"><h3 class="viewMenuTit">第1次作答</h3></div>
      <div class="viewContain"><div id="ZyBottom">
        <div class="TiMu newTiMu ans-cc singleQuesId" data="99">
          <div class="Zy_TItle"><i class="fl">1</i>
            <span class="newZy_TItle">【填空题】</span><p>Complete the passage.</p>
          </div>
          <div class="myAllAnswerBx"><div class="myAnswer">第一空<p>wrong</p></div></div>
          <div class="correctAnswerBx marBot16">
            <div class="correctAnswer"><span class="answerFont fl">正确答案：</span><p class="clear"></p></div>
            $rows
            <div class="correctAnswer" hidden>第一空<p>hidden</p></div>
          </div>
        </div>
      </div></div>
    ''';
    final created = Completer<InAppWebViewController>();
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: history,
          store: store,
          environment: session.environment,
          targetQuizKey: '11:22:33:45',
          knownChaoxingQuizKeys: {chaoxingWorkQuizKey(work)!},
          onBrowserCreated: created.complete,
          interceptRequest: (request) async => localPage(
            Uri.tryParse('${request.url}') == history
                ? '''
                  <div class="viewHead"><span class="headName">十空练习</span></div>
                  <div class="viewBx"><div id="recordDetail"></div></div>
                  <script>function showAttempt() {
                    document.querySelector('#recordDetail').innerHTML = ${jsonEncode(details)};
                  }</script>
                  '''
                : null,
          ),
        ),
      ),
    );
    await _waitUntil(
      tester,
      () async => created.isCompleted,
      '历史批阅 WebView 初始化',
    );
    final browser = await created.future;
    await _waitUntil(
      tester,
      () async =>
          parseWebValue(
            await browser.evaluateJavascript(
              source: "typeof showAttempt === 'function' && window.studyAlarmWatchingReviews === true",
            ),
          ) ==
          true,
      '开始监测历史批阅',
      diagnostic: () async =>
          '${await browser.evaluateJavascript(source: "JSON.stringify([location.pathname, typeof showAttempt, !!window.studyAlarmWatchingReviews])")}',
    );
    final library = PublishedReviewLibrary(profile);
    expect(await library.load(), isEmpty);
    await browser.evaluateJavascript(source: 'showAttempt()');
    const quizKey = '11:22:33:44';
    await _waitUntil(
      tester,
      () async => (await library.load())[quizKey]?.blankCount == 10,
      '第一份批阅异步载入后自动保存十空',
    );
    final saved = (await library.load()).values.single;
    expect(saved.quizKey, quizKey);
    expect(
      saved.questions.single.answers.values.map((values) => values.single),
      answers,
    );
    expect(chaoxingHistoryQuizKey(history, [quizKey, '11:22:34:44']), isNull);
    expect(find.text('重做'), findsNothing);
    await tapAnswerOption(tester, '获取答案');
    await _waitFor(tester, find.text('公布答案与作答次数'));
    expect(find.text('已在本机保存 10 个空的公布答案。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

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
      'oldWorkId': 'aabbccddaabbccddaabbccddaabbccdd',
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
    final otherReview = review.replace(
      queryParameters: {
        ...parameters,
        'workId': '45',
        'oldWorkId': '00112233001122330011223300112233',
      },
    );
    final otherWork = otherReview.replace(path: work.path);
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
        <section class="TiMu"><p>Choose a word.</p>
          <label><input type="radio" name="choice" value="A" checked>Historic</label>
          <label><input type="radio" name="choice" value="B">Modern</label>
        </section>
        <button type="submit">提交</button>
      </form></div>
      <script>
        window.submitted = 0;
        document.getElementById("form1").onsubmit = event => {
          event.preventDefault(); submitted++;
        };
      </script>''';
    const selectedReview = '''
      <div id="RightCon">
        <div class="ceyan_name"><h3>同章节另一份测验</h3></div>
        <section class="TiMu" id="question100" data="1">
          <div class="Zy_TItle">选出饮品。</div>
          <ul class="Zy_ulTop"><li>A. 水</li><li>B. 石头</li><li>C. 茶</li></ul>
          <div class="correctAnswerBx"><p class="correctAnswer">正确答案：AC</p></div>
        </section>
        <section class="TiMu" id="question101" data="3">
          <div class="Zy_TItle">石头是一种饮品。</div>
          <ul class="Zy_ulBottom"><li>正确</li><li>错误</li></ul>
          <div class="correctAnswer">正确答案：错误</div>
        </section>
      </div>''';
    const selectedEditing = '''
      <div id="RightCon"><form id="form1">
        <section class="TiMu" id="question100" data="1">
          <div class="Zy_TItle">选出饮品。</div>
          <label><input type="checkbox" name="drink" value="tea">A. 茶</label>
          <label><input type="checkbox" name="drink" value="stone">B. 石头</label>
          <label><input type="checkbox" name="drink" value="water">C. 水</label>
        </section>
        <section class="TiMu" id="question101" data="3">
          <div class="Zy_TItle">石头是一种饮品。</div>
          <label><input type="radio" name="statement" value="false">错误</label>
          <label><input type="radio" name="statement" value="true">正确</label>
        </section>
      </form></div>''';
    final fixture = {
      chapter:
          '<iframe src="$review" style="width:96%;height:380px"></iframe>'
          '<div aria-hidden="true" style="height:1400px"></div>'
          '<iframe src="$otherReview" style="width:96%;height:380px"></iframe>',
      review: reviewed,
      otherReview: selectedReview,
      work: editing,
      nextWork: editing,
      otherWork: selectedEditing,
    };
    final found = Completer<InAppWebViewController>();
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: chapter,
          store: store,
          targetQuizKey: '11:22:33:aabbccddaabbccddaabbccddaabbccdd',
          readPublishedAnswers: true,
          environment: session.environment,
          onBrowserCreated: found.complete,
          interceptRequest: (request) async =>
              localPage(fixture[Uri.tryParse('${request.url}')]),
        ),
      ),
    );
    await _waitUntil(tester, () async => found.isCompleted, '超星 WebView 初始化');
    final browser = await found.future;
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
    await _waitFor(tester, find.text('公布答案与作答次数'));
    expect(find.text('词形练习'), findsOneWidget);
    expect(find.text('同章节另一份测验'), findsNothing);
    expect(find.text('historic；historical'), findsOneWidget);
    expect(find.text('oriental'), findsOneWidget);
    expect(find.textContaining('最多 5 次（含首次）'), findsNothing);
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
          rows.length == 3 &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty;
    }, '保留上次输入的重做页');
    final originalRows =
        await operate('collect', extra: {'includeFilled': true}) as List;
    expect(originalRows.map((row) => row['kind']), [
      'blank',
      'blank',
      'single',
    ]);
    expect((originalRows.last as Map)['choiceFilled'], isTrue);
    final blanks = originalRows
        .whereType<Map>()
        .map((row) => Blank.fromJson(Map<String, dynamic>.from(row)))
        .toList();
    final oldDraft = publishedAnswers(blanks, saved).answers.single.toJson();
    await tapAnswerOption(tester, '获取答案');
    await _waitFor(tester, find.text('核对 1 个空的答案'));
    expect(find.text('依据：原站公布答案'), findsOneWidget);
    expect(find.text('接受的词形：historic；historical'), findsOneWidget);
    expect(find.text('将替换原答案：wrong'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    const values =
        '[...document.querySelectorAll("textarea")].map(input => input.value)';
    expect(await evaluate(values), ['wrong', 'oriental']);
    await tapAnswerOption(tester, '获取答案');
    await _waitFor(tester, find.text('核对 1 个空的答案'));
    await evaluate(
      'document.getElementById("answerEditor991").value = "manual-edit"',
    );
    await tester.tap(find.text('填入原站'));
    await _waitFor(tester, find.textContaining('没有可写入的空'));
    expect(await evaluate(values), ['manual-edit', 'oriental']);
    await tapAnswerOption(tester, '获取答案');
    await _waitFor(tester, find.text('核对 1 个空的答案'));
    await tester.tap(find.text('填入原站'));
    await _waitFor(tester, find.textContaining('已填入 1 个空'));
    expect(await evaluate(values), ['historic', 'oriental']);
    expect(
      await evaluate(
        'document.querySelector("input[name=choice]:checked").value',
      ),
      'A',
    );
    expect(await evaluate('window.submitted'), 0);
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$nextWork')));
    await _waitUntil(tester, () async {
      final rows = await operate('collect', extra: {'includeFilled': true});
      return rows is List &&
          rows.length == 3 &&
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
    expect(
      await operate('collect', extra: {'targetQuizKey': '11:22:33:45'}),
      isEmpty,
    );
    expect(
      await operate(
        'collect',
        extra: {
          'includeFilled': true,
          'targetQuizKey': '11:22:33:00112233001122330011223300112233',
        },
      ),
      isEmpty,
    );
    expect(
      await operate(
        'collect',
        extra: {
          'includeFilled': true,
          'targetQuizKey': '11:23:33:aabbccddaabbccddaabbccddaabbccdd',
        },
      ),
      isEmpty,
    );
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$chapter')));
    await _waitUntil(tester, () async {
      final rows = await operate(
        'review',
        extra: {'targetQuizKey': '11:22:33:45'},
      );
      return rows is List &&
          rows.length == 1 &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty;
    }, '原章节的两个内嵌测验');
    expect(
      await operate('locateQuiz', extra: {'targetQuizKey': '11:22:33:45'}),
      isTrue,
    );
    final visibleReviews = await operate('review') as List;
    expect(visibleReviews, hasLength(1));
    expect((visibleReviews.single as Map)['quizKey'], '11:22:33:45');
    await tapAnswerOption(tester, '获取答案');
    await _waitFor(tester, find.text('同章节另一份测验'));
    expect(find.text('词形练习'), findsNothing);
    expect(find.text('A. 水；C. 茶'), findsOneWidget);
    expect(find.text('B. 错误'), findsOneWidget);
    await tester.tap(find.text('返回题页'));
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$otherWork')));
    await _waitUntil(tester, () async {
      final rows = await operate('collect');
      return rows is List &&
          rows.length == 2 &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty;
    }, '新测验的多选和判断题');
    await tapAnswerOption(tester, '获取答案');
    await _waitFor(tester, find.text('核对 2 项答案'));
    expect(find.text('A. 茶\nC. 水'), findsOneWidget);
    expect(find.text('A. 错误'), findsOneWidget);
    await tester.tap(find.text('填入原站'));
    await _waitFor(tester, find.textContaining('已填入 2 项答案'));
    expect(
      await evaluate(
        '[...document.querySelectorAll("input:checked")].map(input => input.value)',
      ),
      ['tea', 'water', 'false'],
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('超星内嵌测验自动记忆公开答案并在确认重做后填入', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-auto-redo-');
    final session = await SchoolSession.open(profile);
    final store = StudyStore(supportDirectory: profile);
    await store.open();
    final library = PublishedReviewLibrary(profile);
    const host = 'mooc1.chaoxing.com';
    final chapter = Uri.https(host, '/mycourse/studentstudy');
    final reopened = chapter.replace(queryParameters: {'view': 'review'});
    final wrapper = Uri.https(host, '/ananas/modules/work/index.html');
    final reopenedWrapper = wrapper.replace(
      queryParameters: {'view': 'review'},
    );
    final work = Uri.https(host, '/mooc-ans/work/doHomeWorkNew', {
      'courseId': '11',
      'classId': '22',
      'knowledgeid': '33',
      'workId': '44',
      'workAnswerId': '6',
    });
    final review = work.replace(
      path: '/mooc-ans/work/selectWorkQuestionYiPiYue',
    );
    final retry = work.replace(
      queryParameters: {...work.queryParameters, 'page': 'retry'},
    );
    final nearby = work.replace(
      queryParameters: {...work.queryParameters, 'page': 'nearby'},
    );
    final following = work.replace(
      queryParameters: {...work.queryParameters, 'page': 'following'},
    );
    const stem = '<div class="Zy_TItle">Complete the vocabulary.</div>';
    const choiceStem = '<div class="Zy_TItle">Choose the drinks.</div>';
    final editing =
        '''
      <div id="RightCon"><form id="form1">
        <section class="TiMu" id="question99" data="2">
          $stem
          <input name="tiankongsize99" type="hidden" value="4">
          <div class="blankItemDiv">
            <textarea id="answerEditor991">wrong</textarea>
            <textarea id="answerEditor992">old</textarea>
            <textarea id="answerEditor993"></textarea>
          </div>
        </section>
        <section class="TiMu" id="question100" data="1">
          $choiceStem
          <label><input type="checkbox" name="drink" value="tea">A. 茶</label>
          <label><input type="checkbox" name="drink" value="stone">B. 石头</label>
          <label><input type="checkbox" name="drink" value="water">C. 水</label>
        </section>
        <button type="submit" id="submit">提交</button>
        <button type="button" id="history">查看批阅</button>
      </form></div>
      <script>
        document.querySelector('#answerEditor992').value = 'my own edit';
        setTimeout(() => {
          document.querySelector('.blankItemDiv').insertAdjacentHTML('beforeend',
            '<textarea id="answerEditor994"></textarea>');
        }, 420);
        document.querySelector('#form1').onsubmit = event => {
          event.preventDefault();
          top.submissions++;
          location.href = ${jsonEncode('$review')};
        };
        document.querySelector('#history').onclick =
          () => location.href = ${jsonEncode('$review')};
      </script>
    ''';
    final reviewed =
        '''
      <div id="RightCon">
        <span class="ans_number">第1次作答</span>
        <button type="button" id="redo" onclick="redoTest()">重 做</button>
        <button type="button" id="back"
          onclick="location.href = '$following'">回看草稿</button>
        <section class="TiMu" id="question99" data="2">
          $stem
          <div class="correctAnswerBx" id="publicAnswers"></div>
          <div class="myAnswer">第三空：只是学生答案</div>
        </section>
        <section class="TiMu" id="question100" data="1">
          $choiceStem
          <ul class="Zy_ulTop"><li>A. 水</li><li>B. 石头</li><li>C. 茶</li></ul>
          <div class="correctAnswerBx"><span>正确答案</span><p>AC</p></div>
        </section>
      </div>
      <div id="workpop" hidden>
        <button type="button" id="popok">确定</button>
        <button type="button" id="popcancel">取消</button>
      </div>
      <script>
        function redoTest() { document.querySelector('#workpop').hidden = false; }
        document.querySelector('#popok').onclick = () => {
          top.redos = (top.redos ?? 0) + 1;
          location.href = ${jsonEncode('$retry')};
        };
        document.querySelector('#popcancel').onclick = () => {
          document.querySelector('#workpop').hidden = true;
        };
        setTimeout(() => document.querySelector('#publicAnswers').innerHTML =
          '<div class="correctAnswer">第一空：<p>historic; historical</p></div>' +
          '<div class="correctAnswer"><span>（2）</span><span>oriental</span></div>' +
          '<div class="correctAnswer" hidden>第三空：<p>unpublished</p></div>' +
          '<div class="correctAnswer">第四空：<p>ancient</p></div>', 180);
      </script>
    ''';
    String chapterWith(Uri module) =>
        '<script>window.submissions = 0; window.redos = 0;</script>'
        '<iframe id="nearby" src="$nearby" style="width:96%;height:140px"></iframe>'
        '<div style="height:2400px"></div>'
        '<iframe id="module" src="$module" style="width:96%;height:400px"></iframe>';
    String wrapperWith(Uri page) =>
        '<iframe id="quiz" src="$page" style="width:96%;height:390px"></iframe>';
    final fixtures = {
      chapter: chapterWith(wrapper),
      reopened: chapterWith(reopenedWrapper),
      wrapper: wrapperWith(work),
      reopenedWrapper: wrapperWith(review),
      work: editing,
      following: editing,
      retry: editing,
      nearby: editing,
      review: reviewed,
    };
    Future<InAppWebViewController> open(Uri entry) async {
      final found = Completer<InAppWebViewController>();
      await tester.pumpWidget(
        MaterialApp(
          home: SchoolBrowser(
            key: UniqueKey(),
            site: Site.chaoxing,
            entry: entry,
            store: store,
            environment: session.environment,
            onBrowserCreated: found.complete,
            interceptRequest: (request) async =>
                localPage(fixtures[Uri.tryParse('${request.url}')]),
          ),
        ),
      );
      await _waitUntil(tester, () async => found.isCompleted, '超星 WebView 初始化');
      return found.future;
    }

    var browser = await open(chapter);
    const quiz =
        'document.querySelector("#module")?.contentDocument?.querySelector("#quiz")?.contentDocument';
    Future<Object?> evaluate(String source) async =>
        parseWebValue(await browser.evaluateJavascript(source: source));
    Future<void> clickQuiz(String id) async {
      await evaluate('$quiz.querySelector("$id").click()');
    }

    const values =
        '[...quiz.querySelectorAll("textarea")].map(box => box.value)';
    Future<Object?> answers() =>
        evaluate('(() => { const quiz = $quiz; return quiz && $values; })()');
    await _waitUntil(
      tester,
      () async => await evaluate('!!$quiz?.querySelector("#submit")') == true,
      '首次作答页',
    );
    expect(await library.load(), isEmpty);
    expect(await evaluate('window.submissions'), 0);
    await clickQuiz('#submit');
    await _waitUntil(tester, () async {
      final remembered = (await library.load())['11:22:33:44'];
      return remembered?.blankCount == 3 && remembered?.choiceCount == 1;
    }, '提交后自动保存延迟显示的公布答案');
    expect(await evaluate('window.submissions'), 1);
    expect(await evaluate('window.redos'), 0);
    expect(find.text('公布答案与作答次数'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    browser = await open(reopened);
    await _waitUntil(
      tester,
      () async =>
          await evaluate(
            '!!$quiz?.querySelector("#redo") && !!window.studyAlarmWatchingReviews',
          ) ==
          true,
      '重开应用后加载原批阅页',
    );
    await clickQuiz('#redo');
    await clickQuiz('#popcancel');
    await clickQuiz('#back');
    await _waitUntil(
      tester,
      () async =>
          await evaluate('!!$quiz?.querySelector("#answerEditor994")') == true,
      '取消重做后回到一般作答页',
    );
    expect(await answers(), ['wrong', 'my own edit', '', '']);

    await clickQuiz('#history');
    await _waitUntil(
      tester,
      () async => await evaluate("!!$quiz?.querySelector('#redo')") == true,
      '再次加载批阅页',
    );
    await clickQuiz('#redo');
    await clickQuiz('#popok');
    await _waitUntil(tester, () async {
      final current = await answers();
      return current is List &&
          current.join('|') == 'historic|my own edit||ancient';
    }, '同一内嵌窗口重做时自动填入旧值和迟到的输入框');
    expect(
      await evaluate(
        '[...$quiz.querySelectorAll("input:checked")].map(input => input.value)',
      ),
      ['tea', 'water'],
    );
    expect(
      await evaluate(
        'document.querySelector("#nearby").contentDocument.querySelector("#answerEditor991").value',
      ),
      'wrong',
    );
    expect(await evaluate('window.redos'), 1);
    expect(await evaluate('window.submissions'), 0);
    expect(await evaluate('location.pathname'), chapter.path);
    expect(find.text('公布答案与作答次数'), findsNothing);

    await evaluate('''
      (() => {
        const quiz = $quiz;
        quiz.querySelector('#answerEditor991').value = 'wrong';
        quiz.querySelector('#RightCon').setAttribute('class', 'changed');
      })()
    ''');
    expect(await answers(), ['wrong', 'my own edit', '', 'ancient']);
    await tester.pump(const Duration(milliseconds: 250));
    expect(await answers(), ['wrong', 'my own edit', '', 'ancient']);

    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$review')));
    await _waitUntil(
      tester,
      () async =>
          await evaluate(
            '!!document.querySelector("#redo") && !!window.studyAlarmWatchingReviews',
          ) ==
          true,
      '独立批阅页',
    );
    await evaluate('document.querySelector("#redo").click()');
    await evaluate('document.querySelector("#popok").click()');
    await _waitUntil(
      tester,
      () async {
        final result = await evaluate(values.replaceFirst('quiz', 'document'));
        return result is List &&
            result.join('|') == 'historic|my own edit||ancient';
      },
      '从独立批阅页跳转的新作答页自动填入',
      diagnostic: () async =>
          '原站状态 ${await evaluate('JSON.stringify([location.pathname, !!window.studyAlarmWatchingReviews, document.querySelectorAll("textarea").length])')}，'
          '批阅缓存 ${(await library.load())['11:22:33:44']?.blankCount ?? 0} 个空',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('未公布答案时说明原站限制，不自动提交或消耗作答机会', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-ungraded-');
    final session = await SchoolSession.open(profile);
    final store = StudyStore(supportDirectory: profile);
    await store.open();
    final page = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/doHomeWorkNew',
      {'courseId': '11', 'classId': '22', 'knowledgeid': '33', 'workId': '44'},
    );
    final found = Completer<InAppWebViewController>();
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: page,
          store: store,
          environment: session.environment,
          targetQuizKey: '11:22:33:44',
          readPublishedAnswers: true,
          onBrowserCreated: found.complete,
          interceptRequest: (_) async => localPage('''
            <div id="RightCon">
              <div class="ceyan_name"><h3>待完成测验</h3></div>
              <form id="form1">
                <div class="TiMu" data="99">
                  <div class="Zy_TItle">Complete the word.</div>
                  <div class="blankItemDiv"><textarea id="answerEditor991"></textarea></div>
                  <input name="tiankongsize99" type="hidden" value="1">
                </div>
                <button type="submit">提交</button>
              </form>
            </div>
            <script>
              window.submitted = 0;
              document.getElementById("form1").onsubmit = event => {
                event.preventDefault(); submitted++;
              };
            </script>
          '''),
        ),
      ),
    );
    await _waitUntil(tester, () async => found.isCompleted, '超星 WebView 初始化');
    final browser = await found.future;
    await _waitFor(tester, find.text('公布答案与作答次数'));
    expect(find.textContaining('由课程设置决定'), findsOneWidget);
    expect(find.textContaining('此测验尚未显示可读取的正确答案'), findsOneWidget);
    expect(await PublishedReviewLibrary(profile).load(), isEmpty);
    expect(
      parseWebValue(
        await browser.evaluateJavascript(source: 'window.submitted'),
      ),
      0,
    );
    expect(
      parseWebValue(
        await browser.evaluateJavascript(
          source: 'document.getElementById("answerEditor991").value',
        ),
      ),
      '',
    );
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
    final choices = work.replace(queryParameters: {'workId': '77'});
    final choiceImage = base64Encode(_questionPng());
    final choiceFixture =
        '''
      <div id="RightCon"><form id="form1" onsubmit="window.submissions++;return false" action="/submit">
        <div class="TiMu" id="multi"><div class="Zy_TItle">选出所有元音。</div>
          <label><input type="checkbox" name="vowels" value="a">A. a</label>
          <label><input type="checkbox" name="vowels" value="e">B. e</label>
          <label id="consonant"><input type="checkbox" name="vowels" value="t">C. t</label>
        </div>
        <div class="TiMu" id="question29">
          <div class="Zy_TItle"><span class="newZy_TItle">判断题</span>北京是中国的首都。</div>
          <input id="answertype29" name="answertype29" type="hidden" value="3">
          <input id="answer29" name="answer29" type="hidden">
          <ul class="Zy_ulBottom">
            <li onclick="document.querySelector('#answer29').value='true'">正确 <img src="data:image/png;base64,$choiceImage" width="240" height="120"></li>
            <li onclick="document.querySelector('#answer29').value='false'">错误</li>
          </ul>
        </div>
        <div class="TiMu" data-type="0"><div class="Zy_TItle">选择颜色。</div>
          <label><input id="red" type="radio" name="color" value="red">A good idea</label>
          <label><input id="blue" type="radio" name="color" value="blue"><span class="answerLabel">B</span> <span class="font-cxsecret">蓝色</span></label>
        </div>
      </form></div><script>window.submissions=0;</script>
    ''';
    final fixtures = {
      math: classvivaPage,
      firstAttempt: classvivaCheckPage,
      laterAttempt: classvivaCheckPage,
      chapter: '<iframe src="$work"></iframe>',
      work: chaoxingPage,
      choices: choiceFixture,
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
      List<Map<String, Object>>? answers,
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
    final checkResult = await browser.callAsyncJavaScript(
      functionBody:
          'return await ($answerScript)({site:"classviva",operation:"nativePreview"});',
    );
    final checked = parseWebValue(checkResult?.value) as List;
    expect(checked.map((row) => (row as Map)['status']), [
      'passed',
      'failed',
      'passed',
    ]);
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
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$choices')));
    late List<Blank> questions;
    await _waitUntil(tester, () async {
      final result = await operate(Site.chaoxing, 'collect');
      if (result is! List || result.length != 3) return false;
      questions = result
          .map((row) => Blank.fromJson(Map<String, dynamic>.from(row as Map)))
          .toList();
      return true;
    }, '超星多选、原站判断题和单选题');
    expect(questions.map((question) => question.kind), [
      'multiple',
      'boolean',
      'single',
    ]);
    expect(
      questions[1].options.first.images.single.key,
      questions[1].images.single.key,
    );
    expect(questions[1].options.first.images.single.ready, isTrue);
    expect(questions[1].options.last.images, isEmpty);
    expect(questions[2].options.first.display, 'A. A good idea');
    expect(questions[2].options.first.images, isEmpty);
    expect(questions[2].options.last.display, 'B. [题图 1：原站显示的文字]');
    expect(
      questions[2].options.last.images.single.key,
      questions[2].images.single.key,
    );
    expect(questions[2].options.last.images.single.ready, isTrue);
    DraftAnswer select(Blank question, List<int> picks) => DraftAnswer(
      question,
      '',
      chosenOptions: picks.map((index) => question.options[index]).toList(),
    );
    final multi = select(questions[0], [0, 1]).toJson();
    final judgment = select(questions[1], [0]).toJson();
    final single = select(questions[2], [1]).toJson();
    await evaluate(
      "document.querySelector('#consonant').lastChild.textContent = 'C. x'",
    );
    expect(await operate(Site.chaoxing, 'fill', [multi]), 0);
    expect(
      await evaluate(
        'document.querySelectorAll("#multi input:checked").length',
      ),
      0,
    );
    await evaluate(
      "document.querySelector('#consonant').lastChild.textContent = 'C. t'; document.querySelector('#red').click();",
    );
    expect(await operate(Site.chaoxing, 'fill', [multi, judgment, single]), 2);
    expect(
      await evaluate(
        '[...document.querySelectorAll("#multi input:checked")].map(input => input.value)',
      ),
      ['a', 'e'],
    );
    expect(
      await evaluate('document.querySelector("#answer29").value === "true"'),
      isTrue,
    );
    expect(
      await evaluate(
        'document.querySelector("input[name=color]:checked").value',
      ),
      'red',
    );
    expect(await evaluate('window.submissions'), 0);
  });

  testWidgets('超星章节任务点连线题匹配右栏并通过原站下拉框填答', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-matching-');
    final session = await SchoolSession.open(profile);
    final script = await rootBundle.loadString('assets/answer.js');
    final quiz = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/doHomeWorkNew',
      {
        'courseId': '11',
        'clazzid': '22',
        'knowledgeid': '33',
        'workId': '44',
        'jobid': 'task-44',
      },
    );
    const fixture = '''
      <style>.chosen-results { display:none } .chosen-with-drop .chosen-results { display:block }</style>
      <div id="RightCon"><form id="form1" onsubmit="window.submissions++;return false">
        <div class="TiMu">
          <div class="Zy_TItle"><span class="newZy_TItle">【连线题】</span>对应含义。</div>
          <input type="hidden" id="answertype88" name="answertype88" value="11">
          <ul class="firstUlList"><li class="groupTitile">左栏</li><li>write</li><li>read</li><li>walk</li><li>listen</li></ul>
          <ul class="secondUlList"><li class="groupTitile">右栏</li>
            <li><i>A</i><div>阅读</div></li><li id="right-b"><i>B</i><div>写作</div></li><li><i>C</i><div>步行</div></li>
          </ul>
          <ul class="thirdUlList">
            <li class="lineOption"><select class="dept_select" name="line1">
              <option value="-1">—请选择—</option><option value="A">A</option><option value="B">B</option><option value="C">C</option>
            </select></li>
            <li class="lineOption"><select class="dept_select" name="line2" style="display:none">
              <option value="">请选择</option><option value="C">C</option><option value="A">A</option><option value="B">B</option>
            </select><div class="chosen-container chosen-container-single">
              <a class="chosen-single"><span>请选择</span></a>
              <ul class="chosen-results"><li class="active-result" data-option-array-index="1">C</li>
                <li class="active-result" data-option-array-index="2">A</li>
                <li class="active-result" data-option-array-index="3">B</li></ul>
            </div></li>
            <li class="lineOption"><select class="dept_select" name="line3">
              <option value="">请选择</option><option value="A">A</option><option value="B">B</option><option selected value="C">C</option>
            </select></li>
            <li class="lineOption"><select class="dept_select" name="line4" disabled>
              <option value="">请选择</option><option value="A">A</option><option value="B">B</option><option value="C">C</option>
            </select></li>
          </ul>
        </div>
      </form></div>
      <script>
        window.submissions = 0;
        window.changes = [];
        const form = document.querySelector('form');
        const widget = document.querySelector('.chosen-container');
        widget.querySelector('.chosen-single').addEventListener('mousedown', () =>
          widget.classList.toggle('chosen-with-drop'));
        widget.addEventListener('mouseup', event => {
          if (!event.target.matches('.active-result') || !widget.classList.contains('chosen-with-drop')) return;
          const select = form.elements.line2;
          select.selectedIndex = Number(event.target.dataset.optionArrayIndex);
          widget.querySelector('.chosen-single span').textContent = select.value;
          widget.classList.remove('chosen-with-drop');
          select.dispatchEvent(new Event('change', {bubbles: true}));
        });
        form.addEventListener('change', event => changes.push(event.target.name));
      </script>
    ''';
    final created = Completer<InAppWebViewController>();
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: quiz,
          store: StudyStore(supportDirectory: profile),
          environment: session.environment,
          onBrowserCreated: created.complete,
          interceptRequest: (request) async =>
              localPage(request.url.uriValue == quiz ? fixture : null),
        ),
      ),
    );
    await _waitUntil(tester, () async => created.isCompleted, '超星 WebView 初始化');
    final browser = await created.future;
    Future<Object?> evaluate(String source) async =>
        parseWebValue(await browser.evaluateJavascript(source: source));
    Future<Object?> operate(
      String operation, [
      Map<String, Object> extra = const {},
    ]) => evaluate(
      '($script)(${jsonEncode({'site': 'chaoxing', 'operation': operation, ...extra})})',
    );

    late List<Blank> fields;
    await _waitUntil(tester, () async {
      final rows = await operate('collect');
      if (rows is! List || rows.length != 2) return false;
      fields = rows
          .map((row) => Blank.fromJson(Map<String, dynamic>.from(row as Map)))
          .toList();
      return true;
    }, '超星连线题两个未答项');
    expect(fields.map((field) => field.number), [1, 2]);
    expect(fields.map((field) => field.group).toSet(), hasLength(1));
    expect(fields.first.total, 4);
    expect(fields.first.prompt, contains('左栏第 2 项：read'));
    expect(fields.first.options.map((option) => option.text), [
      '阅读',
      '写作',
      '步行',
    ]);

    final drafts = <String, Object>{
      'answers': [
        DraftAnswer(
          fields[0],
          '',
          chosenOptions: [fields[0].options[1]],
        ).toJson(),
        DraftAnswer(
          fields[1],
          '',
          chosenOptions: [fields[1].options[0]],
        ).toJson(),
      ],
    };
    await evaluate(
      'document.querySelector("#right-b div").textContent = "选项已变";',
    );
    expect(await operate('fill', drafts), 0);
    await evaluate('''
      const right = document.querySelector('#right-b');
      right.querySelector('div').textContent = '写作';
      right.parentNode.prepend(right);
    ''');
    expect(await operate('fill', drafts), 2);
    expect(
      await evaluate(
        'Array.from(new FormData(document.querySelector("form")).values()).slice(1)',
      ),
      ['B', 'A', 'C'],
    );
    expect(
      await evaluate(
        'document.querySelector(".chosen-single span").textContent',
      ),
      'A',
    );
    expect(await evaluate('window.changes'), ['line1', 'line2']);
    expect(await operate('fill', drafts), 0);
    expect(await evaluate('window.submissions'), 0);
    expect(await operate('collect', {'includeFilled': true}), hasLength(3));

    await evaluate('''
      const url = new URL(location.href);
      url.searchParams.delete('jobid');
      history.replaceState(null, '', url);
    ''');
    expect(await operate('collect', {'includeFilled': true}), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Classviva 填入后保留原生保存，最终提交返回 403 时可复制草稿', (tester) async {
    const modelAnswer = '(3-exp(-2))/(exp(-2)-4)';
    const formattedAnswer = '(3-e^(-2))/(e^(-2)-4)';
    const modelRepair = '(exp(-2)-3)/(4-exp(-2))';
    const formattedRepair = '(e^(-2)-3)/(4-e^(-2))';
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
      final prompt = message['content'] as String;
      prompts.add(prompt);
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode([
                  {
                    'id': 1,
                    'answer': prompt.contains('"previewError"')
                        ? modelRepair
                        : modelAnswer,
                  },
                ]),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final math = Uri.https(
      'classviva.hkust-gz.edu.cn',
      '/mod/quiz/attempt.php',
      {'attempt': '101'},
    );
    final otherAttempt = math.replace(queryParameters: {'attempt': '102'});
    final summary = math.replace(path: '/mod/quiz/summary.php');
    final save = Uri.https(math.host, '/mod/quiz/processattempt.php');
    final fixture = classvivaPage
        .replaceFirst('2 + 2 =', '把 $modelAnswer 写成 e 的幂：')
        .replaceFirst(
          '<form id="responseform">',
          '<form id="responseform" action="$save" method="post" enctype="multipart/form-data">'
              '<input type="hidden" name="sesskey" value="fixture-session">'
              '<input type="hidden" name="attempt" value="101">',
        )
        .replaceFirst(
          '</form>',
          '<button type="submit" id="save" name="next" value="1">保存答题</button></form>',
        );
    final summaryFixture =
        '''
      <form action="$save" method="post">
        <input type="hidden" name="finishattempt" value="1">
        <button type="submit" id="finish">提交全部答案</button>
      </form>
    ''';
    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    late InAppWebViewController browser;
    final requests = <String?>[];
    final summaryLoads = <String?>[];
    var rejectNextSummary = false;
    final store = PreviewStore(ai.port, supportDirectory: profile);
    await store.open();
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.classviva,
          entry: math,
          store: store,
          environment: session.environment,
          onBrowserCreated: (created) => browser = created,
          interceptRequest: (request) async {
            final uri = request.url.uriValue;
            if (uri == save) {
              requests.add(request.method);
              if (requests.length == 1) {
                return localPage(
                  '<script>location.replace(${jsonEncode('$summary')});</script>',
                );
              }
              return WebResourceResponse(
                data: utf8.encode(
                  '<h1>403 Forbidden</h1><h4>Cyber Security</h4>',
                ),
                contentType: 'text/html',
                contentEncoding: 'utf-8',
                statusCode: 403,
                reasonPhrase: 'Forbidden',
              );
            }
            if (uri == summary) {
              summaryLoads.add(request.method);
              if (rejectNextSummary) {
                rejectNextSummary = false;
                return WebResourceResponse(
                  statusCode: 403,
                  reasonPhrase: 'Forbidden',
                  contentType: 'text/html',
                  data: utf8.encode('<p>Forbidden</p>'),
                );
              }
              return localPage(summaryFixture);
            }
            if (uri == otherAttempt) {
              return localPage('<p id="other-attempt">另一条作答记录</p>$fixture');
            }
            return localPage(uri == math ? fixture : null);
          },
        ),
      ),
    );

    final webview = find.byType(InAppWebView);
    final generate = find.byTooltip('智能作答').hitTestable();
    final largeGenerate = find.text('智能作答').hitTestable();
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
    Future<Object?> evaluate(String source) async =>
        parseWebValue(await browser.evaluateJavascript(source: source));

    const formData = '''
      Object.fromEntries(new FormData(
        document.getElementById('responseform'),
        document.getElementById('save')
      ))
    ''';
    const field = 'document.querySelector(\'[name="q1_AnSwEr0002"]\')';
    expect(
      await evaluate('''
        (() => {
          const input = $field;
          input.focus();
          const inserted = document.execCommand('insertText', false, ${jsonEncode(formattedAnswer)});
          input.blur();
          return inserted;
        })()
      '''),
      isTrue,
    );
    final manual = await evaluate(formData);
    expect(manual, {
      'sesskey': 'fixture-session',
      'attempt': '101',
      'q1_AnSwEr0001': '2',
      'q1_AnSwEr0002': formattedAnswer,
      'next': '1',
    });
    await evaluate("$field.value = ''");

    final answerScript = await rootBundle.loadString('assets/answer.js');
    Future<Object?> operate(Map<String, Object?> args) => evaluate(
      '($answerScript)(${jsonEncode({'site': 'classviva', ...args})})',
    );
    await evaluate('$field.maxLength = 5');
    final blanks = await operate({'operation': 'collect'}) as List;
    final blank = Map<String, dynamic>.from(blanks.single as Map);
    expect(Blank.fromJson(blank).maxLength, 5);
    await evaluate('$field.maxLength = 4');
    expect(
      await operate({
        'operation': 'fill',
        'reportFilled': true,
        'answers': [
          {...blank, 'value': '12345'},
        ],
      }),
      isEmpty,
    );
    expect(await evaluate('$field.value'), '');
    await evaluate('$field.removeAttribute("maxlength")');

    Future<void> showPreview() async {
      final button = generate.evaluate().isNotEmpty ? generate : largeGenerate;
      await tester.tap(button);
      await waitUntil(() => preview.evaluate().isNotEmpty, 'AI 预览未显示');
      expect(find.textContaining(modelAnswer), findsOneWidget);
      expect(find.text(formattedAnswer), findsOneWidget);
    }

    await showPreview();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await evaluate('$field.value'), '');
    await showPreview();
    expect(prompts, hasLength(2));
    expect(prompts.every((prompt) => prompt.contains(modelAnswer)), isTrue);
    await tester.tap(find.text('填入原站'));
    await waitUntil(
      () => find.textContaining('已填入 1 个空').evaluate().isNotEmpty,
      'AI 确认写入后未反馈',
    );
    expect(await evaluate(formData), manual);
    await evaluate('''
      document.querySelector('[name="q1_WWpreview"]').addEventListener('click', () => {
        window.previewedAnswer = $field.value;
        $field.closest('.local_testopaqueqe').insertAdjacentHTML('beforeend',
          '<div class="outcome"><table class="attemptResults">' +
          '<tr><td>2</td><td class="ResultsWithoutError">Preview</td></tr>' +
          '<tr><td></td><td class="ResultsWithError">Invalid expression</td></tr>' +
          '</table></div>');
      });
    ''');
    await tester.tap(find.byTooltip('检查表达式'));
    await _waitFor(tester, find.text('原站表达式预览'));
    expect(find.textContaining('预览通过'), findsOneWidget);
    expect(find.textContaining('原站报错'), findsOneWidget);
    expect(await evaluate('window.previewedAnswer'), formattedAnswer);
    expect(requests, isEmpty);
    await tester.tap(find.text('重试失败项（1）'));
    await _waitFor(tester, find.text(formattedRepair));
    final retryPrompt = (jsonDecode(prompts.last) as List).single as Map;
    final retryField = (retryPrompt['fields'] as List).single as Map;
    expect(retryField['blank'], 2);
    expect(retryField['currentExpression'], formattedAnswer);
    expect(retryField['previewError'], contains('Invalid expression'));
    expect(find.text('将替换原答案：$formattedAnswer'), findsOneWidget);
    await tester.tap(find.text('填入原站'));
    await _waitUntil(
      tester,
      () async => await evaluate('$field.value') == formattedRepair,
      '仅修正预览失败的空',
    );
    await tester.pumpAndSettle();
    final undo = find.byTooltip('撤销上次 AI 填入');
    if (undo.evaluate().isNotEmpty) {
      await tester.tap(undo);
    } else {
      await tester.tap(find.byTooltip('网页操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('撤销上次 AI 填入'));
    }
    await _waitUntil(
      tester,
      () async => await evaluate('$field.value') == formattedAnswer,
      '撤销恢复原站表单',
    );
    expect(await evaluate(formData), manual);
    expect(requests, isEmpty);
    await evaluate('document.getElementById("save").click()');
    await _waitUntil(
      tester,
      () async =>
          ready.evaluate().isEmpty &&
          (await browser.getUrl())?.uriValue == summary &&
          await evaluate('!!document.getElementById("finish")') == true,
      'Classviva 提交确认页',
    );
    expect(requests, ['POST']);
    await evaluate('document.getElementById("finish").click()');
    await _waitUntil(
      tester,
      () async => find.textContaining('HTTP 403').evaluate().isNotEmpty,
      '最终提交的 403 横幅',
      diagnostic: () async =>
          '测试请求 $requests，确认页 $summaryLoads，当前地址 ${await browser.getUrl()}，'
          '导航状态 ${await evaluate('performance.getEntriesByType("navigation")[0]?.responseStatus')}，'
          '拒绝文档 ${await evaluate('document.title.includes("403") || document.body.textContent.includes("403 Forbidden")')}。',
    );
    expect(requests, ['POST', 'POST']);
    final copy = find.text('复制填入的答案');
    expect(copy, findsOneWidget);
    await tester.tap(copy);
    await _waitUntil(
      tester,
      () async => copied == '第 1 题 · 第 2 空  $formattedAnswer',
      '复制当前作答记录的 AI 草稿',
    );
    final summaryLoadsBeforeRecovery = summaryLoads.length;
    final returnButton = find.widgetWithText(TextButton, '回到测验页');
    expect(returnButton.hitTestable(), findsOneWidget);
    await tester.tap(returnButton);
    await _waitUntil(
      tester,
      () async =>
          summaryLoads.length > summaryLoadsBeforeRecovery &&
          ready.evaluate().isEmpty &&
          find.textContaining('HTTP 403').evaluate().isEmpty &&
          (await browser.getUrl())?.uriValue == summary,
      'Classviva 返回提交确认页',
      diagnostic: () async =>
          '当前地址 ${await browser.getUrl()}，确认页请求 $summaryLoads，'
          '403 提示 ${find.textContaining('HTTP 403').evaluate().length}，'
          '加载状态 ${ready.evaluate().length}，保存请求 $requests。',
    );
    expect(requests, ['POST', 'POST']);
    expect(summaryLoads.last, 'GET');
    Future<void> checkCopyAction({required bool available}) async {
      final menu = find.byTooltip('网页操作');
      if (menu.evaluate().isEmpty) {
        expect(
          find.byTooltip('复制 AI 草稿'),
          available ? findsOneWidget : findsNothing,
        );
        return;
      }
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('复制 AI 草稿'), available ? findsOneWidget : findsNothing);
      Navigator.of(tester.element(find.text('重新载入网页'))).pop();
      await tester.pumpAndSettle();
    }

    rejectNextSummary = true;
    await browser.reload();
    await _waitFor(tester, find.textContaining('HTTP 403'));
    await tester.tap(returnButton);
    await _waitUntil(
      tester,
      () async =>
          ready.evaluate().isEmpty &&
          find.textContaining('HTTP 403').evaluate().isEmpty &&
          await evaluate('!!document.getElementById("finish")') == true,
      '同一确认页恢复后清除 403',
      diagnostic: () async =>
          '当前地址 ${await browser.getUrl()}，确认页请求 $summaryLoads，保存请求 $requests，'
          '403 横幅 ${find.textContaining("HTTP 403").evaluate().length}，加载 ${ready.evaluate().length}，'
          '测试确认表单 ${await evaluate('!!document.getElementById("finish")')}。',
    );
    expect(requests, ['POST', 'POST']);
    await checkCopyAction(available: true);
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$otherAttempt')));
    await _waitUntil(
      tester,
      () async =>
          ready.evaluate().isEmpty &&
          (await browser.getUrl())?.uriValue == otherAttempt &&
          await evaluate('!!document.getElementById("other-attempt")') == true,
      'Classviva 另一条作答记录',
    );
    await checkCopyAction(available: false);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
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
          <p>According to Text B, $stem</p><img src="$_cdnImage" width="240" height="120">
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
    await _waitUntil(tester, () async => found.isCompleted, '超星 WebView 初始化');
    final browser = await found.future;
    final answerButton = find.widgetWithText(FilledButton, '智能作答');
    final compactButton = find.byTooltip('智能作答');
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
      await tapAnswerOption(tester, '仅 AI 填答');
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
        [
          for (final channel in color)
            closeTo(channel, Platform.isWindows ? 0 : 28),
        ],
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

  testWidgets('超星简答翻译识别整段编辑器，回看态不冒充可作答', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-essay-');
    final session = await SchoolSession.open(profile);
    final answerScript = await rootBundle.loadString('assets/answer.js');
    final work = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/doHomeWorkNew',
      {'courseId': '11', 'classId': '22', 'knowledgeid': '33', 'workId': '44'},
    );
    final review = work.replace(
      path: '/mooc-ans/work/selectWorkQuestionYiPiYue',
    );
    var fixture = chaoxingEssayPage;
    final created = Completer<InAppWebViewController>();
    final webview = HeadlessInAppWebView(
      webViewEnvironment: session.environment,
      initialUrlRequest: URLRequest(url: WebUri(work.toString())),
      initialSettings: InAppWebViewSettings(useShouldInterceptRequest: true),
      shouldInterceptRequest: (_, request) async {
        final uri = Uri.tryParse('${request.url}');
        return uri == work || uri == review
            ? localPage(fixture)
            : localPage(null);
      },
      onWebViewCreated: created.complete,
    );
    addTearDown(webview.dispose);
    await webview.run();
    final browser = await created.future.timeout(const Duration(seconds: 20));
    Future<Object?> operate(
      String operation, {
      List? answers,
    }) async => parseWebValue(
      await browser.evaluateJavascript(
        source:
            '($answerScript)(${jsonEncode({'site': 'chaoxing', 'operation': operation, 'answers': ?answers})})',
      ),
    );

    List? rows;
    await _waitUntil(tester, () async {
      final values = await operate('collect');
      if (values is List && values.isNotEmpty) rows = values;
      return rows != null;
    }, '简答题编辑器');
    expect(rows, hasLength(1));
    final row = rows!.single as Map;
    expect(row['kind'], 'essay');
    expect(row['questionId'], '991');
    expect(row['total'], 1);
    expect(row['label'], contains('【简答题】'));
    expect(row['prompt'], contains('清明'));
    expect(row['prompt'], isNot(contains('【第 1 空】')));
    final blank = Blank.fromJson(Map<String, dynamic>.from(row));
    expect(blank.isEssay, isTrue);
    expect(blank.maxLength, 12000);
    const translation =
        'Qingming is one of the twenty-four solar terms in China, generally '
        'around April 5th each year.';
    final draft = DraftAnswer(blank, translation).toJson();
    expect(await operate('fill', answers: [draft]), 1);
    expect(
      await browser.evaluateJavascript(
        source: 'UE.instants.essay.getContentTxt()',
      ),
      translation,
    );
    expect(
      await browser.evaluateJavascript(
        source: 'document.getElementById("answer991").value',
      ),
      translation,
    );
    expect(
      await browser.evaluateJavascript(
        source: 'document.getElementById("inpDiv991").textContent',
      ),
      translation,
    );
    expect(await browser.evaluateJavascript(source: 'window.submitted'), 0);
    final filled = (await operate('status') as List).single as Map;
    expect(filled['editable'], 1);
    expect(filled['filled'], isTrue);

    await browser.evaluateJavascript(
      source: 'UE.instants.essay.options = {readonly: true}',
    );
    expect(await operate('collect'), isEmpty);
    final readOnly = (await operate('status') as List).single as Map;
    expect(readOnly['editable'], 0);
    expect(readOnly['filled'], isFalse);
    expect(await operate('fill', answers: [draft]), 0);

    await browser.evaluateJavascript(source: 'delete UE.instants.essay');
    expect(await operate('collect'), isEmpty);
    final unready = (await operate('status') as List).single as Map;
    expect(unready['editable'], 0);
    expect(unready['essay'], isTrue);

    fixture = chaoxingEssayPage.replaceFirst(
      '<p>清明节',
      '<style>@font-face {font-family: Unavailable; '
          'src: url(data:font/woff2;base64,AAAA)} '
          '.font-cxsecret { font-family: Unavailable, sans-serif }</style>'
          '<p class="font-cxsecret">清明节',
    );
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri(work.toString())));
    Map? renderedRow;
    await _waitUntil(tester, () async {
      final values = await operate('collect');
      if (values is List && values.length == 1) {
        final candidate = values.single as Map;
        if (candidate['prompt'].toString().contains('原站显示的文字')) {
          renderedRow = candidate;
        }
      }
      return renderedRow != null;
    }, '翻译题原站字形');
    final rendered = Blank.fromJson(Map<String, dynamic>.from(renderedRow!));
    expect(
      (await browser.callAsyncJavaScript(
        functionBody:
            'try { await document.fonts.load("34px Unavailable"); '
            'return false; } catch (_) { return true; }',
      ))?.value,
      true,
    );
    expect(rendered.prompt, contains('Translate the passage into English.'));
    expect(rendered.prompt, isNot(contains('清明')));
    expect(rendered.images.single.ready, isTrue);
    final image = parseWebValue(
      (await browser.callAsyncJavaScript(
        functionBody:
            'return await ($answerScript)(${jsonEncode({'site': 'chaoxing', 'operation': 'image', 'imageKey': rendered.images.single.key})});',
      ))?.value,
    );
    final data = (image as Map)['data'] as String;
    final pixels = raster.decodePng(base64Decode(data.split(',').last))!;
    expect(pixels.any((pixel) => pixel.r < 100), isTrue);
    expect(
      await operate(
        'fill',
        answers: [DraftAnswer(rendered, translation).toJson()],
      ),
      1,
    );
    expect(await browser.evaluateJavascript(source: 'window.submitted'), 0);

    fixture = chaoxingEssayReviewPage;
    await browser.loadUrl(
      urlRequest: URLRequest(url: WebUri(review.toString())),
    );
    Object? status;
    await _waitUntil(tester, () async {
      final value = await operate('status');
      if (value is List && value.isNotEmpty) status = value;
      return status != null;
    }, '简答题回看状态');
    final current = (status as List).single as Map;
    expect(current['review'], isTrue);
    expect(current['editable'], 0);
    expect(current['essay'], isTrue);
    expect(await operate('collect'), isEmpty);
    expect(await browser.evaluateJavascript(source: 'window.submitted'), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('切换章节后 AI 读取当前简答与题图，旧草稿不能跨题填入', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-current-essay-',
    );
    final session = await SchoolSession.open(profile);
    final ai = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => ai.close(force: true));
    final received = <List>[];
    const translation =
        'Fish is indispensable on the table on the eve of the Spring Festival. '
        'Its Chinese pronunciation is identical to that of surplus.';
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
                'content': jsonEncode([
                  {'id': 1, 'answer': translation},
                ]),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final store = PreviewStore(ai.port)
      ..directory = profile
      ..vision = true;
    final chapter = Uri.https('mooc1.chaoxing.com', '/mycourse/studentstudy', {
      'courseId': '11',
      'chapterId': '33',
    });
    final initialWork = chapter.replace(
      path: '/mooc-ans/work/doHomeWorkNew',
      queryParameters: {
        'courseId': '11',
        'classId': '22',
        'knowledgeid': '33',
        'workId': '44',
      },
    );
    final currentWork = initialWork.replace(
      queryParameters: {
        'courseId': '11',
        'classId': '22',
        'knowledgeid': '66',
        'workId': '57232414',
        'oldWorkId': 'acfbcb707238439185596c1425eab5df',
        'workAnswerId': '55959932',
      },
    );
    final nextWork = currentWork.replace(
      queryParameters: {
        ...currentWork.queryParameters,
        'knowledgeid': '77',
        'workId': '57232415',
        'workAnswerId': '55959933',
      },
    );
    final png = _questionPng();
    final found = Completer<InAppWebViewController>();
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: chapter,
          store: store,
          environment: session.environment,
          targetQuizKey: '11:22:33:44',
          onBrowserCreated: found.complete,
          interceptRequest: (request) async {
            final url = '${request.url}';
            if (url == _cdnImage) {
              return WebResourceResponse(
                statusCode: 200,
                reasonPhrase: 'OK',
                contentType: 'image/png',
                data: png,
              );
            }
            return localPage(
              url == chapter.toString()
                  ? '<iframe src="$initialWork" style="width:96%;height:340px"></iframe>'
                  : url == initialWork.toString()
                  ? chaoxingEssayPage
                  : url == currentWork.toString() || url == nextWork.toString()
                  ? chaoxingCurrentEssayPage
                  : null,
            );
          },
        ),
      ),
    );
    await _waitUntil(tester, () async => found.isCompleted, '超星 WebView 初始化');
    final browser = await found.future;
    final script = await rootBundle.loadString('assets/answer.js');
    Future<List> collect({bool pinned = false}) async {
      final result = parseWebValue(
        await browser.evaluateJavascript(
          source:
              '($script)(${jsonEncode({'site': 'chaoxing', 'operation': 'collect', if (pinned) 'targetQuizKey': '11:22:33:44'})})',
        ),
      );
      return result is List ? result : [];
    }

    Future<Object?> read(String expression) async => parseWebValue(
      await browser.evaluateJavascript(
        source:
            '(() => { const current = document.querySelector("iframe")?.contentWindow; '
            'return current ? ($expression) : null; })()',
      ),
    );
    Future<void> navigate(Uri uri, String quiz) async {
      await browser.evaluateJavascript(
        source: 'document.querySelector("iframe").src = ${jsonEncode('$uri')}',
      );
      await _waitUntil(tester, () async {
        final rows = await collect();
        return rows.length == 1 &&
            (rows.single as Map)['quizKey'] == quiz &&
            ((rows.single as Map)['media'] as List).single['ready'] == true;
      }, '当前简答题与图片加载');
    }

    Future<void> generate() async {
      final compact = find.byTooltip('智能作答').hitTestable();
      final wide = find.widgetWithText(FilledButton, '智能作答').hitTestable();
      await _waitUntil(
        tester,
        () async =>
            find.byType(LinearProgressIndicator).evaluate().isEmpty &&
            (compact.evaluate().isNotEmpty || wide.evaluate().isNotEmpty),
        'AI 按钮可用',
      );
      await tapAnswerOption(tester, '仅 AI 填答');
      await _waitFor(tester, find.text('核对 1 个空的答案'));
      expect(find.text('第 1 题 · 【简答题】'), findsOneWidget);
      expect(find.text(translation), findsOneWidget);
    }

    await _waitUntil(tester, () async => (await collect()).length == 1, '初始作业');
    expect(await collect(pinned: true), hasLength(1));
    expect(await read('current.submitted'), 0);
    await navigate(currentWork, '11:22:66:57232414');
    expect(await collect(pinned: true), isEmpty);
    final current = (await collect()).single as Map;
    expect(current['questionId'], '405918908');
    expect(current['kind'], 'essay');
    expect(current['total'], 1);
    expect(current['prompt'], contains('[题图 1]'));
    expect(current['prompt'], isNot(contains('清明')));
    await generate();
    final message = received.single;
    final question =
        (jsonDecode(message.first['text'] as String) as List).single;
    expect(question['question'], contains('[题图 1]'));
    expect(
      message[1]['image_url']['url'],
      startsWith('data:image/png;base64,'),
    );
    expect(
      await read('current.UE.instants.ueditorInstance.getContentTxt()'),
      '',
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      await read('current.document.getElementById("answer405918908").value'),
      '',
    );
    expect(await read('current.submitted'), 0);

    await generate();
    await navigate(nextWork, '11:22:77:57232415');
    await tester.tap(find.text('填入原站'));
    await _waitUntil(
      tester,
      () async =>
          find.textContaining('没有可写入的空').evaluate().isNotEmpty ||
          find.textContaining('页面已切换').evaluate().isNotEmpty,
      '切题后拒绝旧草稿',
    );
    expect(
      await read('current.UE.instants.ueditorInstance.getContentTxt()'),
      '',
    );
    expect(await read('current.submitted'), 0);

    await generate();
    await tester.tap(find.text('填入原站'));
    await _waitFor(tester, find.textContaining('已填入 1 个空'));
    expect(
      await read('current.UE.instants.ueditorInstance.getContentTxt()'),
      translation,
    );
    expect(
      await read('current.document.getElementById("answer405918908").value'),
      translation,
    );
    expect(await read('current.submitted'), 0);
    expect(received, hasLength(3));
    await tapAnswerOption(tester, '仅 AI 填答');
    await _waitFor(tester, find.textContaining('当前支持的答题框已全部填写'));
    expect(received, hasLength(3));
    expect(await read('current.submitted'), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('回看页点击 AI 填答时说明需先重做且零提交', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-essay-ui-');
    final session = await SchoolSession.open(profile);
    final store = StudyStore(
      supportDirectory: profile,
      storageKeyPrefix: 'essay-ui-test-',
    );
    await store.open();
    await store.saveAi(
      const AiSettings('https://api.example.com/v1', 'test-model', ''),
    );
    addTearDown(() => store.saveAi(null));
    final review = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/selectWorkQuestionYiPiYue',
      {'courseId': '11', 'classId': '22', 'knowledgeid': '33', 'workId': '44'},
    );
    final found = Completer<InAppWebViewController>();
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: review,
          store: store,
          environment: session.environment,
          onBrowserCreated: found.complete,
          targetQuizKey: '11:22:33:44',
          interceptRequest: (_) async => localPage(chaoxingEssayReviewPage),
        ),
      ),
    );
    await _waitUntil(tester, () async => found.isCompleted, '超星 WebView 初始化');
    final browser = await found.future;
    await _waitUntil(
      tester,
      () async =>
          find.byType(LinearProgressIndicator).evaluate().isEmpty &&
          (find.byTooltip('智能作答').evaluate().isNotEmpty ||
              find.widgetWithText(FilledButton, '智能作答').evaluate().isNotEmpty),
      '简答回看页加载完成',
    );
    await tapAnswerOption(tester, '仅 AI 填答');
    await _waitFor(tester, find.textContaining('当前是已提交的批阅/回看页'));
    expect(find.textContaining('先在原站点「重做」'), findsOneWidget);
    expect(
      parseWebValue(
        await browser.evaluateJavascript(source: 'window.submitted'),
      ),
      0,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
