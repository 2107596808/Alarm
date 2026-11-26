import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show Endian;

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
      ..transcription = const TranscriptionSettings('mock-diarize');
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
    final aiButton = find.byTooltip('AI 填答').hitTestable();
    await tester.tap(
      aiButton.evaluate().isEmpty ? find.text('AI 填答') : aiButton,
    );
    await _waitUntil(
      tester,
      () async => find.text('核对 1 项答案').evaluate().isNotEmpty,
      '根据转写生成建议',
      diagnostic: () async =>
          '转写请求 ${uploads.length}，答题请求 ${prompts.length}，'
          '页面反馈 ${tester.widgetList<SnackBar>(find.byType(SnackBar)).map((bar) => (bar.content as Text).data).toList()}。',
    );
    expect(prompts, hasLength(3));
    expect(
      prompts.singleWhere((prompt) => prompt.contains('What did the man say?')),
      contains('说话人 2： By the river.'),
    );
    expect(
      prompts.singleWhere(
        (prompt) => prompt.contains('How did the woman respond?'),
      ),
      contains('说话人 2： By the river.'),
    );
    expect(
      prompts.singleWhere((prompt) => prompt.contains('Which word is a verb?')),
      isNot(contains('By the river.')),
    );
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
    await _waitFor(tester, find.text('公布答案与作答次数'));
    expect(find.text('词形练习'), findsOneWidget);
    expect(find.text('同章节另一份测验'), findsNothing);
    expect(find.text('historic；historical'), findsOneWidget);
    expect(find.text('oriental'), findsOneWidget);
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
    await tester.tap(find.byTooltip('获取答案'));
    await _waitFor(tester, find.text('核对 1 个空的答案'));
    expect(find.text('依据：原站公布答案'), findsOneWidget);
    expect(find.text('接受的词形：historic；historical'), findsOneWidget);
    expect(find.text('将替换原答案：wrong'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    const values =
        '[...document.querySelectorAll("textarea")].map(input => input.value)';
    expect(await evaluate(values), ['wrong', 'oriental']);
    await tester.tap(find.byTooltip('获取答案'));
    await _waitFor(tester, find.text('核对 1 个空的答案'));
    await evaluate(
      'document.getElementById("answerEditor991").value = "manual-edit"',
    );
    await tester.tap(find.text('填入原站'));
    await _waitFor(tester, find.textContaining('没有可写入的空'));
    expect(await evaluate(values), ['manual-edit', 'oriental']);
    await tester.tap(find.byTooltip('获取答案'));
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
    await tester.tap(find.byTooltip('获取答案'));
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
    await tester.tap(find.byTooltip('获取答案'));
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
    const choiceFixture = '''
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
            <li onclick="document.querySelector('#answer29').value='true'">正确</li>
            <li onclick="document.querySelector('#answer29').value='false'">错误</li>
          </ul>
        </div>
        <div class="TiMu"><div class="Zy_TItle">选择颜色。</div>
          <label><input id="red" type="radio" name="color" value="red">红色</label>
          <label><input id="blue" type="radio" name="color" value="blue">蓝色</label>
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
    final browser = await created.future.timeout(const Duration(seconds: 20));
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
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.classviva,
          entry: math,
          store: PreviewStore(ai.port),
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
    final browser = await found.future.timeout(const Duration(seconds: 20));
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
      final compact = find.byTooltip('AI 填答').hitTestable();
      final wide = find.widgetWithText(FilledButton, 'AI 填答').hitTestable();
      await _waitUntil(
        tester,
        () async =>
            find.byType(LinearProgressIndicator).evaluate().isEmpty &&
            (compact.evaluate().isNotEmpty || wide.evaluate().isNotEmpty),
        'AI 按钮可用',
      );
      await tester.tap(compact.evaluate().isNotEmpty ? compact : wide);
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
    await tester.tap(
      find.byTooltip('AI 填答').hitTestable().evaluate().isNotEmpty
          ? find.byTooltip('AI 填答').hitTestable()
          : find.widgetWithText(FilledButton, 'AI 填答').hitTestable(),
    );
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
    final browser = await found.future.timeout(const Duration(seconds: 20));
    await _waitUntil(
      tester,
      () async =>
          find.byType(LinearProgressIndicator).evaluate().isEmpty &&
          (find.byTooltip('AI 填答').evaluate().isNotEmpty ||
              find.widgetWithText(FilledButton, 'AI 填答').evaluate().isNotEmpty),
      '简答回看页加载完成',
    );
    final button = find.byTooltip('AI 填答').evaluate().isNotEmpty
        ? find.byTooltip('AI 填答')
        : find.widgetWithText(FilledButton, 'AI 填答');
    await tester.tap(button);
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
