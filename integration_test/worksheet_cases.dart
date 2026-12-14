import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/answer_bank.dart';
import 'package:study_alarm/chaoxing_quick_answer.dart';
import 'package:study_alarm/chaoxing_review.dart';
import 'package:study_alarm/historical_answer_bank_page.dart';
import 'package:study_alarm/school_browser.dart';
import 'package:study_alarm/school_session.dart';
import 'package:study_alarm/sites.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/worksheet.dart';
import 'package:study_alarm/worksheet_flow.dart';

import '../test/answer_bank_fixture.dart';
import 'answer_webview_cases.dart'
    show PreviewStore, classvivaPage, localPage, tapAnswerOption;
import 'question_video_fixture.dart';

class _QuickAnswerSite extends SiteHttp {
  _QuickAnswerSite() : super(Site.chaoxing, (_) async => [], (_, _) async {});

  int reads = 0;

  @override
  Future<SitePage> fetch(
    Uri url, {
    Uri? from,
    Map<String, String>? form,
    Object? readQuery,
  }) async {
    expect(url.host, 'mobilelearn.chaoxing.com');
    expect(url.path, '/v2/apis/active/student/activelist');
    expect(url.queryParameters, {
      'fid': '4',
      'courseId': '1',
      'classId': '2',
      'showNotStartedActive': '1',
    });
    reads++;
    return SitePage(url, '''
      {"result":1,"data":{"activeList":[
        {"id":11,"activeType":4,"status":2},
        {"id":12,"activeType":4,"status":1},
        {"id":13,"activeType":4,"status":1},
        {"id":14,"activeType":2,"status":1}
      ]}}
    ''');
  }
}

Future<void> _until(
  WidgetTester tester,
  FutureOr<bool> Function() ready,
  String description, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final watch = Stopwatch()..start();
  do {
    await tester.pump(const Duration(milliseconds: 40));
    if (await ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 30));
  } while (watch.elapsed < timeout);
  fail('等待 $description 超时');
}

Future<InAppWebViewController> _open(
  WidgetTester tester,
  Site site,
  Uri entry,
  Map<Uri, String> pages, {
  int? aiPort,
  bool vision = false,
  bool preferWorksheet = false,
  String? targetQuizKey,
  Directory? profile,
  Uri? answerBankSite,
  ValueChanged<HistoricalBankResult>? onHistoricalBankRead,
  Map<Uri, WebResourceResponse> resources = const {},
  FutureOr<WebResourceResponse?> Function(WebResourceRequest)? intercept,
}) async {
  final directory =
      profile ?? await Directory.systemTemp.createTemp('study-worksheet-');
  final session = await SchoolSession.open(directory);
  final store = aiPort == null
      ? StudyStore(supportDirectory: directory)
      : (PreviewStore(aiPort, supportDirectory: directory)..vision = vision);
  await store.open();
  final browser = Completer<InAppWebViewController>();
  await tester.pumpWidget(
    MaterialApp(
      home: SchoolBrowser(
        site: site,
        entry: entry,
        preferWorksheet: preferWorksheet,
        targetQuizKey: targetQuizKey,
        onHistoricalBankRead: onHistoricalBankRead,
        store: store,
        answerBank: AnswerBank(site: answerBankSite ?? Uri.http('127.0.0.1:1')),
        environment: session.environment,
        onBrowserCreated: browser.complete,
        interceptRequest: (request) async =>
            (await intercept?.call(request)) ??
            resources[request.url.uriValue] ??
            localPage(pages[request.url.uriValue]),
      ),
    ),
  );
  await _until(
    tester,
    () => browser.isCompleted,
    'WebView 初始化',
    timeout: const Duration(seconds: 60),
  );
  return browser.future;
}

Future<Object?> _read(InAppWebViewController browser, String source) async =>
    parseWebValue(await browser.evaluateJavascript(source: source));

Future<void> _tapWorksheetAi(WidgetTester tester) async {
  final compact = find
      .byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == '智能作答',
      )
      .hitTestable();
  final wide = find.widgetWithText(FilledButton, '智能作答').hitTestable();
  Finder button() => compact.evaluate().isNotEmpty ? compact : wide;
  await _until(tester, () {
    final control = button().evaluate().firstOrNull?.widget;
    return switch (control) {
      FilledButton() => control.enabled,
      IconButton() => control.onPressed != null,
      _ => false,
    };
  }, '统一页 AI 填答入口');
  await tester.tap(button());
}

Future<void> _startWorksheet(WidgetTester tester) async {
  await _openWorksheetView(tester);
  await _until(
    tester,
    () => find.byType(WorksheetView).evaluate().isNotEmpty,
    '统一作答页打开',
  );
}

Future<void> _openWorksheetView(WidgetTester tester) async {
  final entry = find.widgetWithText(TextButton, '统一作答');
  await _until(
    tester,
    () {
      final button = entry.evaluate().firstOrNull?.widget;
      return button is TextButton && button.onPressed != null;
    },
    '统一作答入口',
    timeout: Duration(seconds: Platform.isAndroid ? 60 : 15),
  );
  await tester.tap(entry);
}

Future<void> _tapWrite(WidgetTester tester) async {
  final write = find
      .byWidgetPredicate(
        (widget) => switch (widget) {
          FilledButton(child: Text(data: '写入原站')) => widget.enabled,
          IconButton(tooltip: '写入原站') => widget.onPressed != null,
          _ => false,
        },
      )
      .hitTestable();
  await _until(tester, () => write.evaluate().isNotEmpty, '写入原站可用');
  await tester.tap(write);
}

Future<void> _write(WidgetTester tester, int count) async {
  await _tapWrite(tester);
  await _until(
    tester,
    () => find.textContaining('已写入 $count 项').evaluate().isNotEmpty,
    '原站确认写入',
  );
}

Future<void> _press(WidgetTester tester, String label) async {
  final control = find
      .byWidgetPredicate(
        (widget) =>
            widget is ButtonStyleButton &&
            widget.enabled &&
            widget.child is Text &&
            (widget.child! as Text).data == label,
      )
      .hitTestable();
  await _until(tester, () => control.evaluate().isNotEmpty, label);
  await tester.tap(control.first);
  await tester.pump();
}

void registerWorksheetTests() {
  testWidgets('批量补录历史作业保留已收录和跳过原因，确认前不上传', (tester) async {
    final bank = await AnswerBankFixture.start();
    addTearDown(bank.close);
    final site = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/selectWorkQuestionYiPiYue',
      {
        'courseId': '1',
        'classId': '2',
        'knowledgeid': '3',
        'workId': '4',
        'workAnswerId': '5',
      },
    );
    final second = site.replace(
      queryParameters: {...site.queryParameters, 'workAnswerId': '6'},
    );
    final third = site.replace(
      queryParameters: {...site.queryParameters, 'workAnswerId': '7'},
    );
    final works = [
      for (final (index, url) in [site, second, third].indexed)
        Work(
          id: 'history-$index',
          site: Site.chaoxing,
          title: '历史作业 ${index + 1}',
          course: '英语',
          state: WorkState.submitted,
          url: url,
        ),
    ];
    final profile = await Directory.systemTemp.createTemp(
      'study-history-batch-',
    );
    final session = await SchoolSession.open(profile);
    final store = StudyStore(supportDirectory: profile);
    await store.open();
    final paths = {
      for (final (index, url) in [site, second, third].indexed) url: index,
    };
    String page(int index) =>
        '''<div id="RightCon">
      <div class="ceyan_name"><h3>历史测验</h3><span>题量: 1</span><span>满分: 1</span></div>
      <div class="DividerBox"><span class="achievement">本次成绩${index == 2 ? 0 : 1}分</span></div>
      <div id="ZyBottom"><div class="TiMu" id="question${index + 1}">
        <div class="Zy_TItle"><span class="newZy_TItle">填空题</span>Complete statement ${index + 1}.</div>
        <div class="correctAnswer">第一空：answer ${index + 1}</div>
      </div></div></div>''';
    final client = AnswerBank(site: bank.site);
    HistoricalBankResult? first;
    await _open(
      tester,
      Site.chaoxing,
      site,
      {site: page(0)},
      targetQuizKey: '1:2:3:4',
      onHistoricalBankRead: (result) => first = result,
    );
    await _until(tester, () => first != null, '读取首个历史测试作业');
    expect(first!.records, hasLength(1));
    await client.sync(first!.records);
    await tester.pumpWidget(
      MaterialApp(
        home: HistoricalAnswerBankPage(
          works: works,
          bank: client,
          reader: (work, done) => SchoolBrowser(
            site: Site.chaoxing,
            entry: work.url!,
            store: store,
            environment: session.environment,
            targetQuizKey: '1:2:3:4',
            onHistoricalBankRead: done,
            interceptRequest: (request) async =>
                localPage(switch (paths[request.url.uriValue]) {
                  final int index => page(index),
                  _ => null,
                }),
          ),
        ),
      ),
    );
    await _press(tester, '全选未扫描');
    await _press(tester, '扫描所选（3）');
    await _until(
      tester,
      () => find.text('已扫描 3/3 份 · 可补录 1 题 · 已收录 1 题').evaluate().isNotEmpty,
      '批阅扫描和题库预检',
    );
    expect(find.textContaining('这次作答未满分'), findsOneWidget);
    expect(bank.writes, 1);
    await _press(tester, '上传 1 题');
    await _press(tester, '取消');
    expect(bank.writes, 1);
    await _press(tester, '上传 1 题');
    await _press(tester, '确认上传');
    await _until(tester, () => bank.writes == 2, '只上传新增的答案');
    expect(bank.sawAuthorization, false);
  });

  testWidgets('历史作业补录超星满分填空和多选，换序后仍可从题库获取', (tester) async {
    final bank = await AnswerBankFixture.start();
    addTearDown(bank.close);
    final editor = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/doHomeWorkNew',
      {
        'courseId': '31',
        'classId': '32',
        'knowledgeid': '33',
        'workId': '34',
        'workAnswerId': '35',
        'jobid': '36',
      },
    );
    final review = editor.replace(
      path: '/mooc-ans/work/selectWorkQuestionYiPiYue',
    );
    const fill =
        '<div class="Zy_TItle"><i class="fl">1</i><span class="newZy_TItle">填空题</span>Read and fill the two blanks.</div>';
    const choice = '<p>Select the two prime numbers.</p>';
    const ui =
        '<div class="ceyan_name"><h3>历史练习</h3><span>题量: 2</span><span>满分: 10</span></div>';
    final pages = {
      review:
          '''<div id="RightCon">$ui
        <div class="DividerBox"><span class="achievement" id="grade">本次成绩<i>9</i>分</span></div>
        <div id="ZyBottom"><div class="TiMu" id="question1">$fill
        <div class="myAllAnswerBx"><div class="myAnswerBx"><div class="myAnswer">第一空：<p>alpha</p></div><span class="marking_dui"></span></div>
         <div class="myAnswerBx"><div class="myAnswer">第二空：<p>beta</p></div><span class="marking_dui"></span></div></div>
        <div class="correctAnswerBx"><div class="correctAnswer">第一空：<p>alpha</p></div><div class="correctAnswer">第二空：<p>beta</p></div></div></div>
        <div class="TiMu singleQuesId" data="234">$choice
          <label><input type="checkbox" disabled>A. 2</label>
          <label><input type="checkbox" disabled>B. 4</label>
          <label><input type="checkbox" disabled>C. 7</label>
          <div class="correctAnswerBx">正确选项：Ａ、Ｃ</div></div></div>
        <button onclick="window.attempts++">重做</button>
        </div><script>window.attempts=0;</script>''',
      editor:
          '''<div id="RightCon">$ui<form id="form1">
        <div class="TiMu" id="question1">$fill<div class="blankItemDiv"><textarea id="answerEditor1"></textarea><textarea id="answerEditor2"></textarea></div></div>
        <div class="TiMu" id="question2">$choice
          <ul class="Zy_ulTop"><li><label><input type="checkbox">A. 7</label></li><li><label><input type="checkbox">B. 2</label></li><li><label><input type="checkbox">C. 4</label></li></ul>
        </div></form></div>''',
    };
    final browser = await _open(
      tester,
      Site.chaoxing,
      review,
      pages,
      answerBankSite: bank.site,
    );
    await _openWorksheetView(tester);
    await tapAnswerOption(tester, '补录到题库');
    await _until(
      tester,
      () => find.text('这次作答未满分').evaluate().isNotEmpty,
      '非满分跳过',
    );
    expect(bank.writes, 0);
    await _read(browser, "document.querySelector('#grade i').textContent='10'");
    await tapAnswerOption(tester, '补录到题库');
    await _press(tester, '取消');
    expect(bank.writes, 0);
    await tapAnswerOption(tester, '补录到题库');
    await _press(tester, '确认上传');
    await _until(tester, () => bank.writes == 2, '两题已补录');
    expect(await _read(browser, 'window.attempts'), 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final editing = await _open(
      tester,
      Site.chaoxing,
      editor,
      pages,
      answerBankSite: bank.site,
    );
    await _startWorksheet(tester);
    final view = tester.widget<WorksheetView>(find.byType(WorksheetView));
    final questions = AnswerBankQuestion.read(
      Site.chaoxing,
      '41:42:43:44',
      view.drafts,
    );
    final lookup = await AnswerBank(site: bank.site).lookup(questions);
    expect(
      lookup.answers.map((answer) => answer.value),
      containsAll(['alpha', 'beta']),
    );
    expect(
      lookup.answers
          .singleWhere((answer) => answer.blank.kind == 'multiple')
          .chosenOptions
          .map((option) => option.text),
      unorderedEquals(['2', '7']),
    );
    expect(
      await _read(editing, 'document.querySelectorAll("input:checked").length'),
      0,
    );
  });

  testWidgets('历史作业补录U校园逐题解析，不把舍入的100分当满分', (tester) async {
    final bank = await AnswerBankFixture.start();
    addTearDown(bank.close);
    final entry = Uri.https(
      'ucontent.unipus.cn',
      '/_explorationpc_default/pc.html',
    );
    const head =
        '<div class="pc-header-task-activity" id="history-task">必修作业</div>';
    const question =
        '<div class="question-abs-question"><div class="question-common-abs-scoop fill-blank-reply"><p>Complete the historical sentence.</p>';
    final editor = entry.replace(queryParameters: {'mode': 'editor'});
    final pages = {
      entry:
          '''$head<div id="content"></div><script>
        window.points=0.9998;
        window.analysisVisits=0;
        function summary(){
          document.querySelector('#content').innerHTML=
          '<div class="summary"><div class="summary-title"><span class="title">答题小结</span></div>'+
          '<div class="info-wrap"><div class="grap-info"><span class="grade">100</span></div></div>'+
          '<div class="title-box"><span class="title-default">共1道题，客观题1道</span></div>'+
          '<div class="answer-info"><div class="item-wrap"><span class="item-right" onclick="analysis()">1</span></div></div></div>';
          document.querySelector('.summary').__reactFiber\$fixture={return:{stateNode:{props:{summary:{userData:{courseAnswer:{submitInfo:{pass:true,state:{score_pct:window.points}}}}}}}}};
        }
        function analysis(){
          window.analysisVisits++;
          document.querySelector('#content').innerHTML=${jsonEncode('$question<span class="comp-abs-input input-user-answer answer-right"><input readonly value="verified"></span></div></div><div class="question-common-course-page"><a class="btn" onclick="summary()">查看答题小结</a></div>')};
        }
        summary();</script>''',
      editor:
          '$head$question<span class="comp-abs-input input-user-answer input-can-focus"><input></span></div></div>',
    };
    final browser = await _open(
      tester,
      Site.unipus,
      entry,
      pages,
      answerBankSite: bank.site,
    );
    await _openWorksheetView(tester);
    await tapAnswerOption(tester, '补录到题库');
    await _until(
      tester,
      () => find.text('这次作答未满分').evaluate().isNotEmpty,
      '舍入满分没有收录',
    );
    expect(await _read(browser, 'window.analysisVisits'), 0);
    await _read(browser, 'window.points=1;summary()');
    await tapAnswerOption(tester, '补录到题库');
    await _press(tester, '确认上传');
    await _until(tester, () => bank.writes == 1, '逐题解析的答案已收录');
    expect(await _read(browser, 'window.analysisVisits'), 1);
    expect(await _read(browser, "!!document.querySelector('.summary')"), true);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _open(tester, Site.unipus, editor, pages, answerBankSite: bank.site);
    await _startWorksheet(tester);
    final view = tester.widget<WorksheetView>(find.byType(WorksheetView));
    final scope = jsonEncode([
      entry.path,
      null,
      null,
      [],
      null,
      '',
      'history-task',
      '必修作业',
    ]);
    final questions = AnswerBankQuestion.read(Site.unipus, scope, view.drafts);
    final lookup = await AnswerBank(site: bank.site).lookup(questions);
    expect(lookup.answers.single.value, 'verified');
  });
  for (final forbidden in [false, true]) {
    testWidgets(
      forbidden
          ? '统一提交 Classviva 交卷返回 403，复制跨页答案并回到测验'
          : '统一提交 Classviva 分页、核对交卷并显示总分和逐题结果',
      (tester) async {
        final entry = Uri.https(
          'classviva.hkust-gz.edu.cn',
          '/mod/quiz/attempt.php',
          {'attempt': '401'},
        );
        final second = entry.replace(
          queryParameters: {'attempt': '401', 'page': '1'},
        );
        final summary = entry.replace(path: '/mod/quiz/summary.php');
        final process = Uri.https(entry.host, '/mod/quiz/processattempt.php');
        final review = entry.replace(path: '/mod/quiz/review.php');
        final landing = entry.replace(
          path: '/mod/quiz/view.php',
          queryParameters: {'id': '42'},
        );
        String editor(int nextPage) => '<body class="cmid-42">$classvivaPage'
            .replaceFirst('id="q1"', 'id="question-page-$nextPage"')
            .replaceFirst(
              '<form id="responseform">',
              '<form id="responseform" action="$process" method="post">'
                  '<input type="hidden" name="attempt" value="401">'
                  '<input type="hidden" name="sesskey" value="fixture">'
                  '<input type="hidden" name="nextpage" value="$nextPage">',
            )
            .replaceFirst(
              '</form>',
              '<button type="submit" name="next">'
                  '${nextPage == -1 ? '保存答题…' : '下一页'}</button></form>'
                  '<script>document.querySelector("#responseform").onsubmit=()=>'
                  'sessionStorage.setItem("answers$nextPage", '
                  'JSON.stringify([...document.querySelectorAll(".local_testopaqueqe input")].map(i=>i.value)));</script>',
            );
        final requests = <String?>[];
        final summaryRequests = <String?>[];
        var started = false;
        var reviewOpened = false;
        var reviewQuotaReads = 0;
        final browser = await _open(
          tester,
          Site.classviva,
          forbidden ? entry : landing,
          {
            entry: editor(1),
            second: editor(-1),
            summary:
                '''
              <body class="cmid-42"><main role="main"><h1>数学测验</h1>
                <table class="quizsummaryofattempt"><tbody><tr><td>1</td><td>答案已保存</td></tr></tbody></table>
                <form id="frm-finishattempt" action="$process" method="post">
                  <input name="attempt" type="hidden" value="401">
                  <input name="sesskey" type="hidden" value="fixture">
                  <input name="finishattempt" type="hidden" value="1">
                  <button type="submit" onclick="event.preventDefault(); const modal=document.querySelector('#confirm'); modal.hidden=false;modal.classList.add('show');">提交所有答案并结束</button>
                </form>
                <div id="confirm" class="modal" hidden>
                  <div class="modal-body">确定提交所有答案并结束作答？</div>
                  <div class="modal-footer">
                    <button data-action="cancel" onclick="this.closest('.modal').hidden=true;">取消</button>
                    <button data-action="save" onclick="document.querySelector('#frm-finishattempt').submit();">确认</button>
                  </div>
                </div>
              </main>
            ''',
            review: '''
              <body class="cmid-42"><main role="main"><table class="quizreviewsummary">
                <tr><th>状态</th><td>完成</td></tr><tr><th>成绩</th><td>2 / 5</td></tr>
              </table>
              <article class="que correct"><div class="info"><span class="qno">1</span><div class="grade">2 / 2</div></div><p class="qtext">Correct expression</p></article>
              <article class="que incorrect"><div class="info"><span class="qno">2</span><div class="grade">0 / 2</div></div><p class="qtext">Incorrect expression</p></article>
              <article class="que requiresgrading"><div class="info"><span class="qno">3</span></div><p class="qtext">Written solution</p></article>
              </main>
            ''',
          },
          preferWorksheet: !forbidden,
          intercept: (request) {
            final url = request.url.uriValue;
            if (url == entry) started = true;
            if (url == review) reviewOpened = true;
            if (url == landing) {
              if (reviewOpened) reviewQuotaReads++;
              return localPage('''
                <body id="page-mod-quiz-view"><main role="main">
                  <h1>数学测验</h1>
                  <div class="quizinfo">允许试答次数：5</div>
                  ${started ? '''
                    <table class="quizattemptsummary"><tbody>
                      <tr><td>1</td><td>${requests.length == 3 ? '完成' : '进行中'}</td></tr>
                    </tbody></table>
                  ''' : ''}
                  <form action="/mod/quiz/startattempt.php"
                    onsubmit="event.preventDefault(); location.href='$entry';">
                    <button type="submit">Attempt quiz</button>
                  </form>
                </main></body>
              ''');
            }
            if (url == summary) summaryRequests.add(request.method);
            if (url != process) return null;
            requests.add(request.method);
            if (requests.length == 3 && forbidden) {
              return WebResourceResponse(
                statusCode: 403,
                reasonPhrase: 'Forbidden',
                contentType: 'text/html',
                data: utf8.encode('<h1>403 Forbidden</h1>'),
              );
            }
            final next = switch (requests.length) {
              1 => second,
              2 => summary,
              _ => review,
            };
            return localPage(
              '<script>location.replace(${jsonEncode('$next')});</script>',
            );
          },
        );
        if (!forbidden) {
          await _until(
            tester,
            () => find.text('剩余作答次数：5 次').evaluate().isNotEmpty,
            '未开始时的剩余次数',
          );
          await _press(tester, 'Attempt quiz');
          await _until(
            tester,
            () => find.byType(WorksheetView).evaluate().isNotEmpty,
            '统一作答页打开',
          );
        } else {
          await _startWorksheet(tester);
        }
        if (!forbidden) {
          await _until(
            tester,
            () => find.text('剩余作答次数：4 次').evaluate().isNotEmpty,
            '作答中显示还能新开几次',
          );
        }
        await tester.enterText(find.byType(TextFormField).last, 'draft one');
        await _press(tester, '下一页');
        await _until(
          tester,
          () => find.text('核对测验').evaluate().isNotEmpty,
          '第二页题目和测验核对入口',
        );
        expect(
          await _read(
            browser,
            'JSON.parse(sessionStorage.getItem("answers1"))',
          ),
          ['2', 'draft one'],
        );
        await tester.enterText(find.byType(TextFormField).last, 'draft two');
        await _press(tester, '核对测验');
        await _press(tester, '核对测验');
        await _until(
          tester,
          () => find.text('确认交卷').evaluate().isNotEmpty,
          '平台交卷确认页',
        );
        expect(requests, ['POST', 'POST']);
        expect(
          await _read(
            browser,
            'JSON.parse(sessionStorage.getItem("answers-1"))',
          ),
          ['2', 'draft two'],
        );
        await _press(tester, '确认交卷');
        await _press(tester, '取消提交');
        expect(requests, ['POST', 'POST']);
        await _press(tester, '确认交卷');
        await _press(tester, '确认平台提示并提交');
        if (forbidden) {
          await _until(
            tester,
            () => find.textContaining('HTTP 403').evaluate().isNotEmpty,
            '提交被拒绝及恢复操作',
          );
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          String? copied;
          messenger.setMockMethodCallHandler(SystemChannels.platform, (
            call,
          ) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
          addTearDown(() {
            messenger.setMockMethodCallHandler(SystemChannels.platform, null);
          });
          expect(find.text('确认平台提示并提交'), findsNothing);
          await _press(tester, '复制填入的答案');
          expect(copied, contains('draft one'));
          expect(copied, contains('draft two'));
          final beforeRecovery = summaryRequests.length;
          await _press(tester, '回到测验页');
          await _until(
            tester,
            () => summaryRequests.length > beforeRecovery,
            '通过 GET 返回测验核对页',
          );
          expect(summaryRequests.last, 'GET');
        } else {
          await _until(tester, () => requests.length == 3, '平台收到最终交卷 POST');
          await _until(
            tester,
            () async => await _read(browser, 'location.href') == '$review',
            '平台打开本次批阅页',
          );
          await _until(
            tester,
            () => find.text('本次得分 2 / 5').evaluate().isNotEmpty,
            '总分',
          );
          await _until(
            tester,
            () =>
                reviewQuotaReads > 0 &&
                find.text('剩余作答次数：4 次').evaluate().isNotEmpty,
            '交卷后重新读取剩余次数',
          );
          expect(find.text('正确'), findsOneWidget);
          expect(find.text('错误'), findsOneWidget);
          expect(find.text('待批阅'), findsOneWidget);
        }
        expect(requests, ['POST', 'POST', 'POST']);
      },
    );
  }

  for (final popup in ['章节外层', '测验内层', '旧版确认框', '跨子域题页', '双层跨子域题页']) {
    testWidgets('统一提交超星章节任务点，$popup 确认后显示成绩和重做次数', (tester) async {
      final topPopup = popup == '章节外层';
      final legacy = popup == '旧版确认框';
      final nested = popup == '双层跨子域题页';
      final fullMarks = popup == '跨子域题页';
      final bank = fullMarks ? await AnswerBankFixture.start() : null;
      if (bank != null) addTearDown(bank.close);
      final cache = await Directory.systemTemp.createTemp(
        'study-review-cache-',
      );
      final crossOrigin = nested || popup == '跨子域题页';
      final entry = Uri.https(
        'mooc1.chaoxing.com',
        '/ananas/modules/work/index.html',
      );
      final parameters = {
        'courseId': '1',
        'classId': '2',
        'knowledgeid': '3',
        'oldWorkId': '4',
        'workId': '5',
        'workAnswerId': '6',
        'jobid': '7',
      };
      final work = entry.replace(
        host: crossOrigin ? 'mooc2-ans.chaoxing.com' : entry.host,
        path: '/mooc-ans/work/doHomeWorkNew',
        queryParameters: parameters,
      );
      final review = work.replace(
        path: '/mooc-ans/work/selectWorkQuestionYiPiYue',
        queryParameters: {...parameters, 'workAnswerId': '12'},
      );
      final other = review.replace(
        queryParameters: {...parameters, 'workAnswerId': '99'},
      );
      final sibling = work.replace(
        queryParameters: {
          ...parameters,
          'oldWorkId': '8',
          'workId': '9',
          'workAnswerId': '10',
          'jobid': '11',
        },
      );
      final retry = work.replace(
        queryParameters: {...parameters, 'workAnswerId': '13'},
      );
      final wrapper = entry.replace(
        host: 'mooc12.chaoxing.com',
        path: '/knowledge/cards',
      );
      const workPopup = '''
        <div id="workpop" class="maskDiv" style="display:none">
          <p id="popcontent"></p>
          <a id="popok" href="javascript:;" role="button">确定</a>
          <a id="popno" href="javascript:;" role="button">取消</a>
        </div>
        <script>
          function workPop(message, accept, cancel, onAccept, onCancel) {
            const popup = document.querySelector('#workpop');
            popup.querySelector('#popcontent').textContent = message;
            const ok = popup.querySelector('#popok');
            const no = popup.querySelector('#popno');
            ok.textContent = accept;
            no.textContent = cancel;
            ok.onclick = () => { onAccept?.(); popup.style.display = 'none'; };
            no.onclick = () => { onCancel?.(); popup.style.display = 'none'; };
            popup.style.display = 'block';
          }
        </script>
      ''';
      const tenAnswers = ['d', 'a', 'i', 'h', 'g', 'l', 'e', 'k', 'f', 'c'];
      final textareas = nested
          ? [
              for (var index = 1; index <= tenAnswers.length; index++)
                '<textarea id="answerEditor$index"></textarea>',
            ].join()
          : '<textarea id="answerEditor1"></textarea>';
      final answerMarkup = nested
          ? '<div class="correctAnswer">'
                '正确答案：<br>'
                '${[for (final (index, answer) in tenAnswers.indexed) '第${'一二三四五六七八九十'[index]}空： $answer'].join('<br>')}'
                '</div>'
          : '<div class="correctAnswer"><span>第一空：</span><p>published answer</p></div>';
      final editor =
          '''
        <div id="RightCon"><div class="ceyan_name"><h3>章节任务点</h3></div>
          <form id="form1" method="post" action="addStudentWorkNewWeb">
            <div class="TiMu" data="2">
              <div class="Zy_TItle"><i class="fl">1</i><p>Complete the sentence.</p></div>
              <div class="blankItemDiv">$textareas</div>
            </div>
          </form>
          <a class="btnSubmit" href="javascript:void(0)" onclick="btnBlueSubmit()">提交</a>
        </div>
      ''';
      final browser = await _open(
        tester,
        Site.chaoxing,
        entry,
        profile: cache,
        answerBankSite: bank?.site,
        {
          entry:
              '''
          ${topPopup ? workPopup : ''}
          ${crossOrigin ? '''
            <script>
              addEventListener('message', event => {
                if (event.origin === '${work.origin}' && event.data === 'published-fixture') {
                  window.fixtureAnswersVisible = true;
                }
                if (event.origin !== '${work.origin}' || !event.data.fixtureSubmitted) return;
                window.submitted = (window.submitted ?? 0) + 1;
                window.given = event.data.answer;
              });
            </script>
          ''' : ''}
          <iframe src="${nested ? wrapper : work}" style="height:450px;width:98%"></iframe>
          <iframe src="$other" style="height:110px;width:98%"></iframe>
          ${topPopup ? '<iframe src="$sibling" style="height:110px;width:98%"></iframe>' : ''}
        ''',
          if (topPopup)
            sibling:
                '''
              $editor
              <script>
                function btnBlueSubmit() {
                  top.workPop('确认提交另一份测验？', '确定', '取消',
                    () => top.siblingSubmitted = true);
                }
              </script>
            ''',
          if (nested)
            wrapper:
                '<iframe src="$work" style="height:390px;width:98%"></iframe>',
          work:
              '''
          $editor
          $workPopup
          <div id="confirmSubWin" hidden>
            <p id="tipContent">确认提交？</p>
            <a href="javascript:void(0)" onclick="submitCheckTimes()">确定</a>
            <button id="nextFocusButton" onclick="this.parentElement.hidden=true;">取消</button>
          </div>
          <script>
            const showWorkPop = ${topPopup ? 'top.workPop' : 'workPop'};
            function btnBlueSubmit() {
              setTimeout(() => {
                if (document.querySelector('#answerEditor1').value === 'too long') {
                  const toast = document.createElement('div');
                  toast.id = 'dialogToast';
                  toast.textContent = '提交失败，简答题字数超出范围！';
                  document.body.append(toast);
                  setTimeout(() => toast.remove(), 2000);
                  return;
                }
                ${legacy ? "document.querySelector('#confirmSubWin').hidden = false" : "showWorkPop('您还有未做完的填空题，确认提交吗？', '提交', '取消', submitCheckTimes)"};
              }, 60);
            }
            function submitCheckTimes() {
              const given = document.querySelector('#answerEditor1').value;
              ${crossOrigin ? '''
              top.postMessage({fixtureSubmitted: true, answer: given}, '${entry.origin}');
              ''' : '''
              top.submitted = (top.submitted ?? 0) + 1;
              top.given = given;
              '''}
              const review = () => location.href = ${jsonEncode('$review')};
              ${topPopup
                  ? "setTimeout(() => showWorkPop('未达到及格线，请重做', '确定', '取消', () => top.left = true, review), 60)"
                  : crossOrigin
                  ? 'setTimeout(review, 600)'
                  : 'review()'};
            }
          </script>
        ''',
          review:
              '''
          $workPopup
          <div id="RightCon"><div class="ceyan_name"><h3>章节任务点</h3>
            ${fullMarks ? '<span>满分: 10</span>' : ''}</div>
            <div class="DividerBox"><span class="ans_number">第2次作答</span>
              <span class="achievement">本次成绩<i>10</i>分</span>
              ${legacy ? '' : '<span>还可重做 ${topPopup || nested ? 1 : 0} 次</span>'}</div>
            <a href="javascript:;" onclick="redoTest()">重做</a>
            <div class="TiMu" data="2">
              <div class="Zy_TItle"><i class="fl">1</i><p>${nested ? 'Complete<br>the sentence.' : 'Complete the sentence.'}（${fullMarks ? '10' : '16.0'}分）</p></div>
              <div class="newAnswerScore"><span class="scoreNum">10.0</span>分</div>
              <div class="CorrectOrNot"><span class="marking_dui"></span></div>
              <div class="correctAnswerBx">${nested ? '' : answerMarkup}</div>
            </div>
          </div>
          <script>
            function redoTest() {
              workPop('之前答题内容会保留，确认重做？', '确定', '取消', () => {
                ${nested ? '' : 'top.restarted = (top.restarted ?? 0) + 1;'}
                setTimeout(() => location.href = ${jsonEncode('$retry')}, 550);
              });
              ${nested ? '''
              setTimeout(() => {
                document.querySelector('.correctAnswerBx').innerHTML = ${jsonEncode(answerMarkup)};
                top.postMessage('published-fixture', '${entry.origin}');
              }, 250);
              ''' : ''}
            }
          </script>
        ''',
          other: '<div id="RightCon"><div class="DividerBox"><span class="achievement">本次成绩99分</span></div></div>',
          retry: editor,
        },
      );
      WorksheetFlowPage? siblingPage;
      Future<Object?> readSibling({WorksheetAction? action}) async {
        final answer = await rootBundle.loadString('assets/answer.js');
        final worksheet = await rootBundle.loadString(
          'assets/worksheet_flow.js',
        );
        final parameters = jsonEncode({
          'site': 'chaoxing',
          'operation': 'worksheetFlow',
          'targetQuizKey': '1:2:3:8',
          'flow': {
            ...?siblingPage?.toRequest(action: action),
            if (action != null)
              'expiresAt': DateTime.now().millisecondsSinceEpoch + 5000,
          },
        });
        return _read(browser, '($answer)($parameters, undefined, $worksheet)');
      }

      if (topPopup) {
        await _until(tester, () async {
          siblingPage = WorksheetFlowPage.fromWeb(await readSibling());
          return siblingPage?.supports(WorksheetAction.submit) == true;
        }, '同页另一份测验有独立提交入口');
        expect(await readSibling(action: WorksheetAction.submit), isTrue);
        expect(
          WorksheetFlowPage.fromWeb(await readSibling())?.phase,
          WorksheetPhase.confirm,
        );
        await _read(browser, 'document.querySelector("#popno").click()');
      }
      await _startWorksheet(tester);
      final field = find.byType(TextFormField);
      Future<void> submit() async {
        await _press(tester, '提交作答');
        await _press(tester, '确认提交');
      }

      if (topPopup) {
        await tester.enterText(field, 'too long');
        await submit();
        await _until(
          tester,
          () => find.text('提交失败，简答题字数超出范围！').evaluate().isNotEmpty,
          '原站校验错误',
        );
        await _press(tester, '继续作答');
        expect(await _read(browser, 'window.submitted ?? 0'), 0);
      }
      await tester.enterText(field.first, 'my answer');
      await submit();
      if (topPopup) {
        await _until(
          tester,
          () => find.text('确认平台提示并提交').evaluate().isNotEmpty,
          '当前测验打开外层确认框',
        );
        expect(
          WorksheetFlowPage.fromWeb(await readSibling())?.phase,
          WorksheetPhase.editor,
        );
        expect(
          await _read(browser, 'window.siblingSubmitted ?? false'),
          isFalse,
        );
      }
      await _press(tester, '取消提交');
      await _until(tester, () => field.evaluate().isNotEmpty, '取消后返回作答');
      expect(find.text('my answer'), findsOneWidget);
      expect(await _read(browser, 'window.submitted ?? 0'), 0);
      await submit();
      await _press(tester, '确认平台提示并提交');
      if (topPopup) await _press(tester, '查看本次成绩');
      await _until(
        tester,
        () => find
            .text(fullMarks ? '本次得分 10 / 10' : '本次得分 10 分')
            .evaluate()
            .isNotEmpty,
        '测验成绩',
      );
      expect(await _read(browser, 'window.given'), 'my answer');
      expect(await _read(browser, 'window.submitted'), 1);
      expect(await _read(browser, 'window.left ?? false'), false);
      expect(find.text(fullMarks ? '正确' : '部分正确'), findsOneWidget);
      expect(
        find.text(fullMarks ? '10.0 / 10' : '10.0 / 16.0'),
        findsOneWidget,
      );
      if (fullMarks) {
        await _until(
          tester,
          () => find.text('已同步 1 组已核验答案到题库。').evaluate().isNotEmpty,
          '新作答编号的超星满分已进入题库同步',
        );
        expect(jsonDecode(bank!.files.values.single)['answers'], [
          'published answer',
        ]);
        expect(bank.sawAuthorization, isFalse);
      } else {
        expect(find.text('重试同步题库'), findsNothing);
      }
      expect(find.textContaining('99 分'), findsNothing);
      final remaining = legacy
          ? '剩余重做次数待确认'
          : '剩余重做 ${topPopup || nested ? 1 : 0} 次';
      expect(find.text(remaining), findsOneWidget);
      if (nested) {
        final library = PublishedReviewLibrary(cache);
        expect(await library.load(), isEmpty);
        await _press(tester, '重做');
        await _until(
          tester,
          () => find.text('确认重做').evaluate().isNotEmpty,
          '重做确认',
        );
        await _until(
          tester,
          () async =>
              await _read(browser, 'window.fixtureAnswersVisible') == true,
          '重做确认出现后发布十个空的答案',
        );
        await _press(tester, '确认重做');
        final worksheet = find.byType(WorksheetView);
        await _until(
          tester,
          () =>
              worksheet.evaluate().isNotEmpty &&
              tester.widget<WorksheetView>(worksheet).drafts.length == 10,
          '重做后十个填空已加载',
        );
        final saved = (await library.load()).values.single;
        expect(saved.blankCount, 10);
        expect(
          saved.questions.single.answers.values.map((values) => values.single),
          tenAnswers,
        );
        expect(
          tester
              .widget<WorksheetView>(worksheet)
              .drafts
              .map((draft) => draft.text),
          tenAnswers,
        );
        expect(await _read(browser, 'window.submitted'), 1);
        return;
      }
      if (!topPopup) {
        expect(find.text('重做'), legacy ? findsOneWidget : findsNothing);
        return;
      }
      await tapAnswerOption(tester, '获取答案');
      await _until(
        tester,
        () => find.text('已在本机保存 1 项原站公布答案。').evaluate().isNotEmpty,
        '批阅页手动保存公布答案',
      );
      await _press(tester, '重做');
      await _press(tester, '返回批阅');
      await _until(
        tester,
        () => find.text(remaining).evaluate().isNotEmpty,
        '原批阅页',
      );
      expect(await _read(browser, 'window.restarted ?? 0'), 0);
      await _press(tester, '重做');
      await _press(tester, '确认重做');
      await _until(tester, () => field.evaluate().isNotEmpty, '重做后打开统一作答');
      expect(find.text('published answer'), findsOneWidget);
      expect(await _read(browser, 'window.restarted'), 1);
      expect(await _read(browser, 'window.submitted'), 1);
    });
  }

  testWidgets('统一提交 U校园必修，用提交入口并显示答题小结', (tester) async {
    final entry = Uri.https(
      'ucontent.unipus.cn',
      '/_explorationpc_default/pc.html',
    );
    final browser = await _open(tester, Site.unipus, entry, {
      entry: '''
        <div class="pc-header-task-activity">必修练习</div>
        <div class="pc-body-tip"><span class="pc-body-tip-reuired">必修</span></div>
        <main class="question-abs-question">
          <div class="question-common-abs-scoop fill-blank-reply">
            <p>Complete this sentence.</p>
            <span class="comp-abs-input input-user-answer input-can-focus"><input id="answer"></span>
          </div>
          <div class="btn-view"><button class="submit-btn" onclick="window.steps++">确定</button></div>
        </main>
        <div class="question-common-course-page">
          <a class="btn" onclick="confirmSubmit()">提 交</a>
          <a id="duplicate-submit" class="btn" onclick="window.otherSubmissions++">提交</a>
        </div>
        <button type="button" onclick="window.otherSubmissions++">提交</button>
        <script>
          window.steps=0;
          window.submissions=0;
          window.otherSubmissions=0;
          function confirmSubmit(){
            document.body.insertAdjacentHTML('beforeend',
              '<div class="ant-modal-confirm system-info-cloud-modal"><div class="ant-modal-confirm-content">本单元仅记录第一次作答的得分，确定提交吗？</div>'+
              '<div class="ant-modal-confirm-btns"><button>取 消</button>'+
              '<button class="ant-btn-primary" onclick="submitAnswer()">确 定</button></div></div>');
          }
          function submitAnswer(){
            window.submissions++;
            window.given=document.querySelector('#answer').value;
            document.querySelector('.ant-modal-confirm').remove();
            document.querySelector('main').outerHTML=
              '<div class="summary"><div class="summary-title"><span class="title">答题小结</span></div>'+
              '<div class="info-wrap"><div class="grap-info"><span class="grade">0</span>分</div></div>'+
              '<div class="answer-info"><div class="subtitle-wrap">已作答 3 题</div><div class="item-wrap">'+
              '<span class="item-wrong">1</span><span class="item-half_right">2</span><span class="item-done">3</span></div></div></div>';
          }
        </script>
      ''',
    });
    final answer = await rootBundle.loadString('assets/answer.js');
    final flow = await rootBundle.loadString('assets/worksheet_flow.js');
    WorksheetFlowPage? page;
    await _until(tester, () async {
      page = WorksheetFlowPage.fromWeb(
        await _read(
          browser,
          '($answer)({site:"unipus",operation:"worksheetFlow"}, undefined, $flow)',
        ),
      );
      return page?.supports(WorksheetAction.step) == true;
    }, 'U校园必修题和单题确认按钮');
    expect(page!.supports(WorksheetAction.submit), isFalse);
    await _read(
      browser,
      'document.querySelector("#duplicate-submit").remove()',
    );
    await _startWorksheet(tester);
    await tester.enterText(find.byType(TextFormField), 'my U answer');
    await _press(tester, '提交作答');
    await _press(tester, '确认提交');
    await _until(
      tester,
      () => find.textContaining('仅记录第一次').evaluate().isNotEmpty,
      'U校园确认',
    );
    expect(await _read(browser, 'window.submissions'), 0);
    await _press(tester, '确认平台提示并提交');
    await _until(
      tester,
      () => find.text('本次得分 0 分').evaluate().isNotEmpty,
      'U校园答题成绩',
    );
    expect(find.text('错误'), findsOneWidget);
    expect(find.text('部分正确'), findsOneWidget);
    expect(find.text('已作答'), findsOneWidget);
    expect(await _read(browser, 'window.given'), 'my U answer');
    expect(
      await _read(
        browser,
        '[window.steps, window.submissions, window.otherSubmissions]',
      ),
      [0, 1, 0],
    );
  });

  testWidgets('统一提交 U校园必修，确认满分后同步题库并取回答案', (tester) async {
    final bank = await AnswerBankFixture.start();
    addTearDown(bank.close);
    final entry = Uri.https(
      'ucontent.unipus.cn',
      '/_explorationpc_default/pc.html',
    );
    final pages = {
      entry: '''
        <div class="pc-header-task-activity">必修练习</div>
        <div class="pc-body-tip"><span class="pc-body-tip-reuired">必修</span></div>
        <main class="question-abs-question">
          <div class="question-common-abs-scoop fill-blank-reply">
            <p id="prompt">Complete this sentence.</p>
            <span class="comp-abs-input input-user-answer input-can-focus"><input id="answer"></span>
          </div>
          <div class="btn-view"><button class="submit-btn" onclick="window.steps++">确定</button></div>
        </main>
        <div class="question-common-course-page">
          <a class="btn" id="next" onclick="nextQuestion()">下一题</a>
          <a class="btn" onclick="confirmSubmit()">提 交</a>
        </div>
        <script>
          window.steps=0;
          window.submissions=0;
          function nextQuestion(){
            window.firstReply=document.querySelector('#answer').value;
            document.querySelector('#answer').value='';
            document.querySelector('#prompt').textContent='Complete the second sentence.';
            document.querySelector('#next').remove();
          }
          function confirmSubmit(){
            document.body.insertAdjacentHTML('beforeend',
              '<div class="ant-modal-confirm"><div class="ant-modal-confirm-title">确定要提交本次作答吗？</div>'+
              '<div class="ant-modal-confirm-btns"><button>取 消</button>'+
              '<button class="ant-btn-primary" onclick="submitAnswer()">确 定</button></div></div>');
          }
          function submitAnswer(){
            window.submissions++;
            window.given=document.querySelector('#answer').value;
            document.querySelector('.ant-modal-confirm').remove();
            document.querySelector('main').outerHTML=
              '<div class="summary"><div class="summary-title"><span class="title">答题小结</span></div>'+
              '<div class="info-wrap"><div class="grap-info"><span class="grade">100</span>分</div></div>'+
              '<div class="title-box"><div class="title-default">共2道题，客观题2道</div></div>'+
              '<div class="answer-info"><div class="subtitle-wrap">已作答 2 题</div><div class="item-wrap">'+
              '<span class="item-right">1</span><span class="item-right">2</span></div></div></div>';
            document.querySelector('.summary').__reactFiber\$fixture={return:{stateNode:{props:{summary:{userData:{courseAnswer:{submitInfo:{pass:true,state:{score_pct:1}}}}}}}}};
          }
        </script>
      ''',
    };
    final browser = await _open(
      tester,
      Site.unipus,
      entry,
      pages,
      answerBankSite: bank.site,
    );
    await _startWorksheet(tester);
    await tester.enterText(find.byType(TextFormField), 'first page answer');
    await tester.tap(find.byTooltip('下一题'));
    await _until(tester, () {
      final widget = find.byType(WorksheetView).evaluate().firstOrNull?.widget;
      return widget is WorksheetView &&
          widget.drafts.single.blank.prompt.contains(
            'Complete the second sentence.',
          );
    }, '下一题题目与输入框');
    await tester.enterText(find.byType(TextFormField), 'second page answer');
    await _press(tester, '提交作答');
    await _press(tester, '确认提交');
    await _until(
      tester,
      () => find.textContaining('确定要提交本次作答吗').evaluate().isNotEmpty,
      'U校园标题式确认',
    );
    expect(await _read(browser, 'window.submissions'), 0);
    bank.allowWrite = false;
    await _press(tester, '确认平台提示并提交');
    await _until(
      tester,
      () => find.text('重试同步题库').evaluate().isNotEmpty,
      '自动上传失败后保留待同步答案',
    );
    expect(bank.writes, 0);
    bank.allowWrite = true;
    await _press(tester, '重试同步题库');
    await _until(
      tester,
      () => find.text('已同步 2 组已核验答案到题库。').evaluate().isNotEmpty,
      'U校园答题成绩',
    );
    expect(find.text('本次得分 100 分'), findsOneWidget);
    expect(find.text('正确'), findsNWidgets(2));
    expect(await _read(browser, 'window.firstReply'), 'first page answer');
    expect(await _read(browser, 'window.given'), 'second page answer');
    expect(await _read(browser, '[window.steps, window.submissions]'), [0, 1]);
    expect(
      bank.files.values.map(
        (body) => (jsonDecode(body)['answers'] as List).single,
      ),
      unorderedEquals(['first page answer', 'second page answer']),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final next = await _open(
      tester,
      Site.unipus,
      entry,
      pages,
      answerBankSite: bank.site,
    );
    await _startWorksheet(tester);
    await _tapWorksheetAi(tester);
    await _until(
      tester,
      () => find.text('核对 1 个空的答案').evaluate().isNotEmpty,
      '题库草稿预览',
    );
    await _press(tester, '添加到草稿');
    await _until(
      tester,
      () => find.text('已添加 1 项草稿，可以修改后写入原站。').evaluate().isNotEmpty,
      '题库答案添加到草稿',
    );
    expect(
      tester
          .widget<WorksheetView>(find.byType(WorksheetView))
          .drafts
          .single
          .text,
      'first page answer',
    );
    expect(await _read(next, 'document.querySelector("#answer").value'), '');
    expect(await _read(next, 'window.submissions'), 0);
    await tapAnswerOption(tester, '从题库获取答案');
    await _until(
      tester,
      () => find.text('这些题已有答案或草稿，当前仅供核对，不会覆盖。').evaluate().isNotEmpty,
      '题库二次读取仅预览',
    );
    expect(find.text('添加到草稿'), findsNothing);
    await _press(tester, '关闭');
    expect(bank.sawAuthorization, isFalse);
  });

  testWidgets('智能作答只向 AI 发送题库未命中的题', (tester) async {
    final bank = await AnswerBankFixture.start();
    addTearDown(bank.close);
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final received = <Map>[];
    api.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final groups =
          jsonDecode(payload['messages'].last['content'] as String) as List;
      received.addAll(groups.cast<Map>());
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode([
                  for (final group in groups.cast<Map>())
                    for (final field in (group['fields'] as List).cast<Map>())
                      {'id': field['id'], 'answer': 'model answer'},
                ]),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final entry = Uri.https(
      'ucontent.unipus.cn',
      '/fixture/mixed-bank/pc.html',
    );
    final browser = await _open(
      tester,
      Site.unipus,
      entry,
      {
        entry: '''
        <div class="pc-header-task-activity">必修练习</div>
        <div class="pc-body-tip"><span class="pc-body-tip-reuired">必修</span></div>
        <main class="question-abs-question">
          <div class="question-common-abs-scoop fill-blank-reply"><p>Complete the known sentence.</p>
            <span class="comp-abs-input input-user-answer input-can-focus"><input id="known" value="bank answer"></span></div>
          <div class="question-common-abs-scoop fill-blank-reply"><p>Complete the new sentence.</p>
            <span class="comp-abs-input input-user-answer input-can-focus"><input id="unknown"></span></div>
        </main>
      ''',
      },
      aiPort: api.port,
      answerBankSite: bank.site,
    );
    await _startWorksheet(tester);
    final drafts = tester
        .widget<WorksheetView>(find.byType(WorksheetView))
        .drafts;
    final records = AnswerBankQuestion.read(
      Site.unipus,
      'other-account',
      drafts,
    ).map((question) => question.submitted()).nonNulls.toList();
    expect(records, hasLength(1));
    await AnswerBank(site: bank.site).sync(records);
    await _read(browser, 'document.querySelector("#known").value=""');
    await _tapWorksheetAi(tester);
    await _until(
      tester,
      () => find.text('核对 2 个空的答案').evaluate().isNotEmpty,
      '合并题库和 AI 预览',
    );
    expect(received.single['question'], contains('Complete the new sentence.'));
    expect(find.text('共享题库 1 项'), findsOneWidget);
    await _press(tester, '添加到草稿');
    await _until(
      tester,
      () => find.textContaining('已添加 2 项草稿').evaluate().isNotEmpty,
      '混合建议写入草稿',
    );
    expect(
      await _read(
        browser,
        '[...document.querySelectorAll("input")].map(node=>node.value)',
      ),
      ['', ''],
    );
  });

  testWidgets('统一作答 U校园先关闭课程信息提示，再显示未答完拦截', (tester) async {
    final entry = Uri.https(
      'ucontent.unipus.cn',
      '/_explorationpc_default/pc.html',
    );
    final browser = await _open(tester, Site.unipus, entry, {
      entry: '''
        <div class="pc-header-task-activity">必修练习</div>
        <div class="pc-body-tip"><span class="pc-body-tip-reuired">必修</span></div>
        <div id="courseInfo" class="ant-modal-confirm system-info-cloud-modal">
          <div class="ant-modal-confirm-content">本单元学习时间：无限制 是否必修：必修</div>
          <div class="ant-modal-confirm-btns">
            <button class="ant-btn ant-btn-primary system-info-cloud-ok-button"
              onclick="this.closest('#courseInfo').remove(); window.dismissed++">我知道了</button>
          </div>
        </div>
        <main class="question-abs-question">
          <div class="question-common-abs-scoop fill-blank-reply">
            <p>Complete this sentence.</p>
            <span class="comp-abs-input input-user-answer input-can-focus"><input id="answer"></span>
          </div>
          <div class="btn-view"><button class="submit-btn">确定</button></div>
        </main>
        <div class="question-common-course-page"><a class="btn" onclick="showIncomplete()">提 交</a></div>
        <script>
          window.dismissed=0;
          window.submissions=0;
          function showIncomplete(){
            document.body.insertAdjacentHTML('beforeend',
              '<div id="incomplete" class="ant-modal-confirm system-info-cloud-modal">'+
              '<div class="ant-modal-confirm-content">还有1道题没有作答，请完成后提交。</div>'+
              '<div class="ant-modal-confirm-btns">'+
              '<button class="ant-btn ant-btn-primary system-info-cloud-ok-button">我知道了</button></div></div>');
          }
        </script>
      ''',
    });
    await _startWorksheet(tester);
    await _until(
      tester,
      () => find.textContaining('Complete this sentence').evaluate().isNotEmpty,
      'U校园题目',
    );
    expect(await _read(browser, 'window.dismissed'), 1);
    await tester.enterText(find.byType(TextFormField), 'my U answer');
    await _press(tester, '提交作答');
    await _press(tester, '确认提交');
    await _until(
      tester,
      () => find.textContaining('还有1道题没有作答').evaluate().isNotEmpty,
      'U校园未答完提示',
    );
    expect(find.text('返回作答'), findsOneWidget);
    expect(await _read(browser, 'window.submissions'), 0);
    expect(
      await _read(browser, 'document.querySelector("#incomplete") ? 1 : 0'),
      1,
    );
  });

  testWidgets('统一作答 Classviva 回显手填和 AI 草稿，核对后写入原站', (tester) async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    var requests = 0;
    api.listen((request) async {
      await request.drain<void>();
      requests++;
      request.response.write(
        '{"choices":[{"message":{"content":"[{\\"id\\":1,\\"answer\\":\\"4\\"}]"}}]}',
      );
      await request.response.close();
    });
    final page = Uri.https(
      'classviva.hkust-gz.edu.cn',
      '/mod/quiz/attempt.php',
      {'attempt': '123'},
    );
    final browser = await _open(tester, Site.classviva, page, {
      page:
          '$classvivaPage'
          '<script>window.submissions=0;document.forms[0].onsubmit=event=>{'
          'event.preventDefault();window.submissions++;};</script>',
    }, aiPort: api.port);
    const values =
        '[...document.querySelectorAll("input")].map(node=>node.value)';
    await _startWorksheet(tester);
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(2));
    expect(tester.widget<TextFormField>(fields.first).initialValue, '2');
    await tester.enterText(fields.first, '3');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await _tapWorksheetAi(tester);
    await _until(
      tester,
      () => find.text('添加到草稿').evaluate().isNotEmpty,
      'AI 草稿预览',
    );
    await tester.tap(find.text('添加到草稿'));
    await tester.pumpAndSettle();
    await _until(
      tester,
      () => tester.widget<TextFormField>(fields.last).initialValue == '4',
      'AI 草稿进入统一页',
    );
    expect(requests, 1);
    expect(await _read(browser, values), ['2', '']);
    await tester.tap(find.byTooltip('返回原站'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回统一作答'));
    await _until(tester, () => fields.evaluate().length == 2, '返回统一作答');
    expect(find.text('3'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    await _write(tester, 2);
    expect(await _read(browser, values), ['3', '4']);
    expect(await _read(browser, 'window.submissions'), 0);
    await tester.tap(find.byTooltip('返回原站'));
    await tester.pumpAndSettle();
    expect(await _read(browser, values), ['3', '4']);
    await _startWorksheet(tester);
    await tester.enterText(fields.last, '');
    await _write(tester, 1);
    expect(await _read(browser, values), ['3', '']);
    await tester.enterText(fields.first, '5');
    await _read(browser, 'document.querySelector("input").value="6"');
    await _tapWrite(tester);
    await _until(
      tester,
      () => find.textContaining('1 项待核对').evaluate().isNotEmpty,
      '原站手填答案保护',
    );
    expect(await _read(browser, values), ['6', '']);
    expect(await _read(browser, 'window.submissions'), 0);
  });

  testWidgets('Classviva 混合下拉和算式可显示公式、流式填答并逐项写回', (tester) async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final finish = Completer<void>();
    final input = Completer<Map>();
    api.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      input.complete(payload);
      final response = request.response
        ..bufferOutput = false
        ..headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
      response.write(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'reasoning_content': '正在核对连续性和极限'},
            },
          ],
        })}\n\n',
      );
      await response.flush();
      await finish.future;
      response.write(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': '[{"id":1,"optionIds":[1]},{"id":2,"answer":"2"},{"id":3,"optionIds":[2]}]'},
            },
          ],
        })}\n\ndata: [DONE]\n\n',
      );
      await response.close();
    });
    final page = Uri.https(
      'classviva.hkust-gz.edu.cn',
      '/mod/quiz/attempt.php',
      {'attempt': '681'},
    );
    final browser = await _open(tester, Site.classviva, page, {
      page: r'''
      <form id="responseform"><div class="que" id="test-question"><div class="qtext">
        <div class="local_testopaqueqe">函数在区间上
        <select name="q1:1_AnSwEr0001"><option value="?">?</option><option value="yes">是</option><option value="no">不是</option></select>连续，
        <script type="math/tex; mode=display">\lim\_{x\rightarrow+\infty}\frac{2x+5}{\ln(3+3e^x)}</script> 为
        <input class="codeshard" name="q1:1_AnSwEr0002">，两个值
        <select name="q1:1_AnSwEr0003"><option value="">?</option><option value="different">不等</option><option value="same">相等</option></select>。
        </div></div></div></form>
    ''',
    }, aiPort: api.port);
    await _startWorksheet(tester);
    final dropdowns = find.byType(DropdownButton<String>);
    expect(dropdowns, findsNWidgets(2));
    expect(find.byType(Math), findsOneWidget);
    await _tapWorksheetAi(tester);
    await _until(
      tester,
      () => find.text('正在核对连续性和极限', findRichText: true).evaluate().isNotEmpty,
      '可见的流式思考',
    );
    final request = await input.future;
    expect(request['stream'], isTrue);
    final messages = request['messages'] as List;
    final question =
        (jsonDecode(messages.last['content'] as String) as List).single as Map;
    final fields = question['fields'] as List;
    expect(fields[0]['options'][0]['text'], '是');
    expect(fields[1]['options'], isNull);
    expect(fields[2]['options'][1]['text'], '相等');
    finish.complete();
    await _until(
      tester,
      () => find.text('添加到草稿').evaluate().isNotEmpty,
      '混合答案草稿',
    );
    expect(find.text('查看模型思考过程'), findsWidgets);
    expect(find.text('正在核对连续性和极限', findRichText: true), findsNothing);
    await tester.tap(find.text('添加到草稿'));
    await tester.pumpAndSettle();
    await _write(tester, 3);
    expect(
      await _read(
        browser,
        '[...document.querySelectorAll("select,input")].map(node=>node.value)',
      ),
      ['yes', '2', 'same'],
    );
  });

  testWidgets('统一作答 超星多选回显和修改，旧草稿不可写入替换后的测验', (tester) async {
    final chapter = Uri.https('mooc1.chaoxing.com', '/mycourse/studentstudy');
    final quiz = chapter.replace(path: '/mooc-ans/work/doHomeWorkNew');
    const fixture = '''
      <div id="RightCon"><form id="form1">
        <div class="TiMu"><div class="Zy_TItle">请选择元音。</div>
          <label><input type="checkbox" value="a">A. a</label>
          <label><input type="checkbox" checked value="e">B. e</label>
          <label><input type="checkbox" value="t">C. t</label>
        </div>
      </form></div>
    ''';
    final browser = await _open(tester, Site.chaoxing, chapter, {
      chapter: '<iframe src="$quiz" style="width:100%;height:480px"></iframe>',
      quiz: fixture,
    });
    const quizForm =
        'document.querySelector("iframe").contentDocument.forms[0]';
    const picked =
        '[...$quizForm.querySelectorAll("input:checked")].map(input=>input.value)';
    await _until(
      tester,
      () async => (await _read(browser, picked)) is List,
      '内嵌测验',
    );
    await _startWorksheet(tester);
    final first = find.widgetWithText(CheckboxListTile, 'A. a');
    final second = find.widgetWithText(CheckboxListTile, 'B. e');
    expect(tester.widget<CheckboxListTile>(first).value, isFalse);
    expect(tester.widget<CheckboxListTile>(second).value, isTrue);
    await tester.tap(first);
    await tester.tap(second);
    await tester.pump();
    expect(await _read(browser, picked), ['e']);
    await _write(tester, 1);
    expect(await _read(browser, picked), ['a']);
    await tester.tap(second);
    await tester.pump();
    await _read(
      browser,
      '(() => {const form=$quizForm; form.replaceWith(form.cloneNode(true));})()',
    );
    await _tapWrite(tester);
    await _until(
      tester,
      () => find.textContaining('1 项待核对').evaluate().isNotEmpty,
      '旧测验草稿拒写',
    );
    expect(await _read(browser, picked), ['a']);
  });

  testWidgets('超星自动抢答等候老师开放，检查回执并跳过文字抢答', (tester) async {
    final profile = await Directory.systemTemp.createTemp(
      'study-quick-answer-',
    );
    final session = await SchoolSession.open(profile);
    final client = _QuickAnswerSite();
    final result = <String, String>{};
    final opened = <String>[];
    final monitor = ChaoxingQuickAnswer(
      session: session,
      connect: (_) => client,
      onResult: (activity, outcome) => result[activity.key] = outcome,
      attemptTimeout: const Duration(milliseconds: 700),
      interceptRequest: (request) async {
        if (request.url.path != '/page/answer/stuAnswer') return localPage('');
        final id = request.url.queryParameters['activeId']!;
        final attempt = opened.where((openedId) => openedId == id).length + 1;
        opened.add(id);
        return localPage('''
          <main id="quickAnswer">
            <div id="answerButton">
              ${id == '13' ? '<textarea></textarea>' : ''}
              <button id="qiangdabutton" class="btn-quick enable"
                onclick="getAnswerPage.stuAnswerPrepare()">准备</button>
            </div>
            <div id="qiangdaSuccessed" aria-hidden="true"></div>
          </main>
          <script>
            const button = document.querySelector('#qiangdabutton');
            window.getAnswerPage = {
              \$el: document.querySelector('#quickAnswer'),
              pptActive: {id: '$id', status: 1},
              isHaveAuthAnswer: 1,
              ifAnswerNeedEnter: ${id == '13' ? 1 : 0},
              ifWatiStuInPosition: 1,
              ifInPosttion: 0,
              teacherOpenAnswer: 0,
              stuAnswerPrepare() {
                this.ifInPosttion = 1;
                button.hidden = true;
                setTimeout(() => {
                  this.teacherOpenAnswer = 1;
                  button.hidden = false;
                  button.textContent = '抢';
                  button.setAttribute('onclick', 'getAnswerPage.answer()');
                }, ${id == '12' && attempt == 1 ? 1500 : 100});
              },
              answer() {
                if (!this.ifInPosttion || !this.teacherOpenAnswer || this.ifAnswerNeedEnter) return;
                const receipt = document.querySelector('#qiangdaSuccessed');
                receipt.setAttribute('aria-label', '抢答成功');
                receipt.setAttribute('aria-hidden', 'false');
              }
            };
          </script>
        ''');
      },
    );
    addTearDown(monitor.dispose);
    monitor.start((
      page: Uri.https(
        'mobilelearn.chaoxing.com',
        '/page/active/stuActiveList',
        {'courseid': '1', 'clazzid': '2', 'cpi': '3', 'ut': 's', 'fid': '4'},
      ),
      title: '课堂',
      fid: '4',
    ));
    try {
      await _until(
        tester,
        () => result.length == 2,
        '两项抢答结果',
        timeout: const Duration(seconds: 70),
      );
    } catch (_) {
      fail(
        '等待两项抢答结果超时：result=$result opened=$opened '
        'reads=${client.reads} state=${monitor.state}',
      );
    }
    expect(result, {'2:12': '原站确认抢答成功', '2:13': '需要先输入答案，请打开原站'});
    await _until(
      tester,
      () => client.reads >= 2,
      '重复读取活动列表',
      timeout: const Duration(seconds: 20),
    );
    expect(opened.where((id) => id == '12').length, greaterThan(1));
    expect(opened.where((id) => id == '13'), ['13']);
    monitor.stop();
    expect(monitor.until, isNull);
  });

  testWidgets('超星共用选项按每空选项代码读取与写回', (tester) async {
    final page = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/doHomeWorkNew',
    );
    final browser = await _open(tester, Site.chaoxing, page, {
      page: '''
        <div id="RightCon"><form id="form1"><div class="TiMu">
          <input type="hidden" id="answertype101" name="answertype101" value="20">
          <div class="Zy_TItle">The sky is <span class="drag-blank-fill">__</span>
            and grass is <span class="drag-blank-fill">__</span>.</div>
          <div class="commonTm">
            <ul class="mark_letter"><li>A. Blue</li><li>B. Green</li><li>C. Red</li></ul>
            <div class="B-answerCon"><input type="hidden" value="C">
              <label><span class="num_option">B</span></label>
              <label><span class="num_option">A</span></label>
              <label><span class="num_option check_answer">C</span></label></div>
            <div class="B-answerCon"><input type="hidden">
              <label><span class="num_option">C</span></label>
              <label><span class="num_option">B</span></label>
              <label><span class="num_option">A</span></label></div>
          </div>
        </div></form></div>
        <script>
          document.querySelectorAll('.B-answerCon').forEach(box => {
            box.onclick = event => {
              if (!event.target.matches('.num_option')) return;
              for (const option of box.querySelectorAll('.num_option')) {
                option.classList.toggle('check_answer', option === event.target);
              }
              box.querySelector('input').value = event.target.textContent;
              const index = [...document.querySelectorAll('.B-answerCon')].indexOf(box);
              document.querySelectorAll('.drag-blank-fill')[index].textContent = event.target.textContent;
            };
          });
        </script>
      ''',
    });
    await _startWorksheet(tester);
    final drafts = tester
        .widget<WorksheetView>(find.byType(WorksheetView))
        .drafts;
    expect(drafts, hasLength(2));
    expect(drafts.first.blank.prompt, contains('【第 1 空】'));
    expect(drafts.first.blank.prompt, contains('【第 2 空】'));
    expect(drafts.first.selection.single, drafts.first.blank.options[2].key);
    final first = find.widgetWithText(RadioListTile<String>, 'A. Blue').first;
    final second = find.widgetWithText(RadioListTile<String>, 'B. Green').last;
    await tester.tap(first);
    await tester.ensureVisible(second);
    await tester.tap(second);
    await tester.pump();
    await _write(tester, 2);
    expect(
      await _read(
        browser,
        '[...document.querySelectorAll(".B-answerCon input")].map(node => node.value)',
      ),
      ['A', 'B'],
    );
  });

  testWidgets('超星阅读理解按子题采集与写回，AI 读取对应原文', (tester) async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final requests = <Map>[];
    api.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final content = (body['messages'] as List).last['content'];
      final groups = (jsonDecode(content as String) as List).cast<Map>();
      requests.addAll(groups);
      final answers = [
        for (final group in groups)
          for (final field in (group['fields'] as List).cast<Map>())
            {
              'id': field['id'],
              'optionIds': [1],
            },
      ];
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': jsonEncode(answers)},
            },
          ],
        }),
      );
      await request.response.close();
    });
    final chapter = Uri.https('mooc1.chaoxing.com', '/mycourse/studentstudy');
    final quiz = chapter.replace(
      path: '/mooc-ans/work/doHomeWorkNew',
      queryParameters: {
        'courseId': '11',
        'classId': '22',
        'knowledgeid': '33',
        'workId': '44',
        'workAnswerId': '51',
        'jobid': '61',
      },
    );
    const passage = 'The tide brought new life to the island.';
    const otherPassage =
        'The narrator takes a train through the mountains and describes the changing colors of the surrounding forest.';
    const readingId = 'a123456789abcdef0-b234-c345-d456-e56789012345';
    String child(
      int parent,
      int question,
      String prompt, {
      String existing = '',
    }) =>
        '''
      <div class="readingItem$parent" data="$question" itemId="$question" qtype="0">
        <div class="Zy_TItle"><span class="newZy_TItle">【单选题】</span><p>$prompt</p></div>
        <input type="hidden" id="answer$question" value="$existing">
        <ul class="Zy_ulTop">
          <li qid="$question" onclick="addChoice(this)"><i class="num_option choice$question" data="C">A</i> The coast</li>
          <li qid="$question" onclick="addChoice(this)"><i class="num_option choice$question" data="A">B</i> The desert</li>
        </ul>
      </div>''';
    final browser = await _open(
      tester,
      Site.chaoxing,
      chapter,
      {
        chapter:
            '<iframe id="quiz" src="$quiz" style="width:100%;height:520px"></iframe>',
        quiz:
            '''
        <div id="RightCon"><div class="ceyan_name"><h3>U5 reading skill</h3></div>
        <form id="form1" action="/mooc-ans/work/addStudentWorkNewWeb" method="post">
          <div class="TiMu readComprehensionQues" data="301">
            <div class="Zy_TItle"><i class="fl">1</i><span class="newZy_TItle">【阅读理解】</span><p>${passage.replaceFirst('tide', '<strong>tide</strong>')}</p></div>
            <input type="hidden" id="answer301" value="parent">
            ${child(301, 311, 'According to the passage, what does the writer observe in paragraph 1?')}
            ${child(301, 312, 'Which place has an island?', existing: 'A')}
          </div>
          <div class="TiMu">
            <div class="Zy_TItle"><p>$otherPassage</p></div>
            <div class="readComprehensionQues" data="302">
              <div class="readcomprehension_content"><div class="readCompreHensionItem">
                <div class="newZy_TItle">(1) [单选题] 2 (2分)</div>
                <div>What does the narrator see in the passage?</div>
                <div class="next-section"><div class="newZy_TItle">(2) [单选题]</div><p>Next child passage should not be attached.</p></div>
                <ul class="Cy_ulTop choice Zy_ulTop readingItem302" data="$readingId" itemId="321" qtype="0">
                  <li qid="$readingId" qtype="15" onclick="addChoice(this)"><i class="num_option choice$readingId" data="C">A</i> The mountains</li>
                  <li qid="$readingId" qtype="15" onclick="addChoice(this)"><i class="num_option choice$readingId" data="A">B</i> The city</li>
                </ul>
                <input type="hidden" id="answer$readingId" name="answer$readingId">
              </div></div>
            </div>
          </div>
          <button type="submit" class="btnSubmit">提交</button>
        </form></div>
        <script>
          window.submissions=0;
          document.forms[0].onsubmit=event=>{event.preventDefault();window.submissions++;};
          function addChoice(row) {
            document.getElementById('answer'+row.getAttribute('qid')).value=row.querySelector('i').getAttribute('data');
          }
        </script>''',
      },
      aiPort: api.port,
      targetQuizKey: '11:22:33:44',
    );
    await _startWorksheet(tester);
    final initial = tester
        .widget<WorksheetView>(find.byType(WorksheetView))
        .drafts;
    expect(initial.map((draft) => draft.blank.questionId), [
      '311',
      '312',
      readingId,
    ]);
    expect(initial.every((draft) => draft.blank.kind == 'single'), isTrue);
    expect(initial[1].selection.single, initial[1].blank.options[1].key);
    expect(initial.first.blank.options.first.display, 'A. The coast');
    expect(initial.first.blank.prompt, contains(passage));
    expect(initial.first.blank.boundReadingPassage, isTrue);
    expect(initial.first.blank.prompt, isNot(contains(otherPassage)));
    expect(initial.last.blank.prompt, contains(otherPassage));
    expect(initial.last.blank.prompt, contains('What does the narrator see'));
    expect(initial.last.blank.prompt, isNot(contains('The city')));
    expect(initial.last.blank.prompt, isNot(contains('Next child passage')));
    final script = await rootBundle.loadString('assets/answer.js');
    final inspection = await _read(
      browser,
      '($script)({operation: "inspectAssignment", site: "chaoxing"})',
    );
    final questions = ((inspection as List).single as Map)['questions'] as List;
    expect(questions.map((question) => question['text']), [
      contains('what does the writer observe in paragraph 1?'),
      contains('Which place has an island?'),
      contains('The mountains'),
    ]);
    await _tapWorksheetAi(tester);
    await _press(tester, '添加到草稿');
    expect(requests, hasLength(2));
    expect(requests.first['question'], contains(passage));
    expect(requests.first.containsKey('needsSource'), isFalse);
    expect(requests.first['question'], contains('原文标注的词语：tide'));
    expect(requests.last['question'], contains(otherPassage));
    expect(
      requests.any(
        (question) => question['question'].toString().contains(
          'Which place has an island?',
        ),
      ),
      isFalse,
    );
    const frame = 'document.querySelector("#quiz")';
    Future<Object?> values() => _read(
      browser,
      '[...$frame.contentDocument.querySelectorAll("input[id^=answer]")].map(input => input.value)',
    );
    await _until(tester, () {
      final view = tester.widget<WorksheetView>(find.byType(WorksheetView));
      return view.drafts.where((draft) => draft.changed).length == 2;
    }, '两道未答子题加入草稿');
    expect(await values(), ['parent', '', 'A', '']);
    await _write(tester, 2);
    expect(await values(), ['parent', 'C', 'A', 'C']);
    expect(await _read(browser, '$frame.contentWindow.submissions'), 0);
    expect(
      tester
          .widget<WorksheetView>(find.byType(WorksheetView))
          .drafts
          .every((draft) => draft.answered && !draft.changed),
      isTrue,
    );
  });

  testWidgets('超星带 PDF 的阅读题改动标注词后拒绝写入旧草稿', (tester) async {
    final quiz = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/doHomeWorkNew',
      {'courseId': '1', 'classId': '2', 'workId': '4', 'workAnswerId': '9'},
    );
    final viewer = quiz.replace(
      path: '/ananas/modules/pdf/index.html',
      queryParameters: {},
    );
    final browser = await _open(tester, Site.chaoxing, quiz, {
      viewer: '<p>Handout preview</p>',
      quiz:
          '''
        <div id="RightCon"><form id="form1">
          <section class="TiMu readComprehensionQues" data="301">
            <div class="Zy_TItle"><p id="passage">The neighbors gave <b>Lara</b> a lantern.</p></div>
            <div class="readingItem301" data="311" itemid="311" qtype="0">
              <div class="Zy_TItle">What does the marked word refer to?
                <iframe objectid="fixture-pdf" src="$viewer"></iframe>
              </div>
              <input type="hidden" id="answer311">
              <ul class="Zy_ulTop">
                <li qid="311" onclick="addChoice(this)"><i class="num_option choice311" data="A">A</i>A person</li>
                <li qid="311" onclick="addChoice(this)"><i class="num_option choice311" data="B">B</i>An object</li>
              </ul>
            </div>
          </section>
        </form></div>
        <script>
          function addChoice(row) {
            document.querySelector('#answer311').value = row.querySelector('i').getAttribute('data');
          }
        </script>''',
    });
    await _startWorksheet(tester);
    final draft = tester
        .widget<WorksheetView>(find.byType(WorksheetView))
        .drafts
        .single;
    expect(draft.blank.prompt, contains('原文标注的词语：Lara'));
    expect(draft.blank.prompt, contains('配套文档'));
    await tester.tap(find.text(draft.blank.options.first.display));
    await tester.pump();
    expect(draft.changed, isTrue);
    await _read(
      browser,
      'document.querySelector("#passage").innerHTML = "The neighbors gave Lara a <b>lantern</b>."',
    );
    expect(
      await _read(browser, 'document.querySelector("#passage b").textContent'),
      'lantern',
    );

    await _tapWrite(tester);
    await _until(
      tester,
      () => find.textContaining('1 项待核对').evaluate().isNotEmpty,
      '原文标注改变后拒绝旧草稿',
    );
    expect(
      await _read(browser, 'document.querySelector("#answer311").value'),
      '',
    );
  });

  testWidgets('超星底部 PDF 迟加载后仍能写入六道判断题并进入提交确认', (tester) async {
    const host = 'mooc1.chaoxing.com';
    final card = Uri.https(host, '/knowledge/cards');
    final work = Uri.https(host, '/ananas/modules/work/index.html');
    final quiz = Uri.https(host, '/mooc-ans/work/doHomeWorkNew', {
      'courseId': '1',
      'classId': '2',
      'knowledgeid': '3',
      'workId': '4',
      'workAnswerId': '9',
      'jobid': 'quiz-job',
    });
    final viewer = Uri.https(host, '/ananas/modules/pdf/index.html');
    final screen = Uri.https(host, '/mooc-ans/screen/file');
    const page = 'https://p.ananas.chaoxing.com/fixture-page.png';
    final questions = [
      for (final (index, stem) in const [
        'Statement one.',
        'A repeated statement.',
        'A repeated statement.',
        'Statement four.',
        'Statement five.',
        'Statement six.',
      ].indexed)
        '''<div id="question10$index" class="TiMu" data="3">
          <div class="Zy_TItle font-cxsecret">$stem</div>
          <input type="hidden" id="answer10$index" name="answer10$index">
          <ul class="Zy_ulBottom">
            <li class="font-cxsecret" qid="10$index" role="radio" onclick="addChoice(this)">
              <label><span class="num_option choice10$index" data="true">A</span></label> <a>对</a>
            </li>
            <li class="font-cxsecret" qid="10$index" role="radio" onclick="addChoice(this)">
              <label><span class="num_option choice10$index" data="false">B</span></label> <a>错</a>
            </li>
          </ul>
        </div>''',
    ].join();
    final browser = await _open(tester, Site.chaoxing, card, {
      card:
          '''
        <div><iframe id="work" class="ans-work-module" src="$work" height="450"></iframe></div>
        <div><iframe id="pdf" objectid="fixture-pdf" src="$viewer"></iframe></div>''',
      work: '<iframe id="frame_content" src="$quiz" height="420"></iframe>',
      viewer: '<iframe id="panView" src="$screen"></iframe>',
      screen: '<div>PDF preview waiting</div>',
      quiz:
          '''
        <div id="RightCon"><div class="ceyan_name"><h3>U5 optional task</h3></div>
        <form id="form1" action="/mooc-ans/work/addStudentWorkNewWeb" method="post">
          $questions<button class="btnSubmit" type="submit">提交</button>
        </form></div>
        <script>
          function addChoice(row) {
            document.getElementById('answer' + row.getAttribute('qid')).value =
              row.querySelector('.num_option').getAttribute('data');
          }
          window.submitChecks = 0;
          document.querySelector('form').onsubmit = event => {
            event.preventDefault();
            window.submitChecks++;
            const incomplete = [...event.target.querySelectorAll('input[name^="answer"]')]
              .some(input => !input.value);
            document.body.insertAdjacentHTML('beforeend',
              '<div id="workpop"><p id="popcontent">' +
              (incomplete ? '还有未作答' : '确认提交？') +
              '</p><button id="popok">确定</button><button id="popno">取消</button></div>');
          };
        </script>''',
    }, targetQuizKey: '1:2:3:4');
    await _startWorksheet(tester);
    final drafts = tester
        .widget<WorksheetView>(find.byType(WorksheetView))
        .drafts;
    expect(drafts, hasLength(6));
    expect(drafts[1].blank.prompt, drafts[2].blank.prompt);
    expect(
      drafts.every((draft) => draft.blank.prompt.contains('配套文档')),
      isTrue,
    );
    for (final (index, draft) in drafts.indexed) {
      draft.selection.add(draft.blank.options[index % 2].key);
    }
    await tester.pump();

    const screenWindow =
        'document.querySelector("#pdf").contentDocument.querySelector("#panView").contentWindow';
    await _read(
      browser,
      '$screenWindow.studyAlarmDocumentPageUrls = () => ["$page"]; true',
    );
    final answer = await rootBundle.loadString('assets/answer.js');
    final live = await _read(
      browser,
      '($answer)({site:"chaoxing",operation:"worksheet"})',
    ) as List;
    expect(live, hasLength(6));
    expect((live.first as Map)['mediaKey'], isNot(drafts.first.blank.mediaKey));

    await tester.tap(find.byTooltip('返回原站'));
    await tester.pumpAndSettle();
    await _openWorksheetView(tester);
    await _until(
      tester,
      () => find.byType(WorksheetView).evaluate().isNotEmpty,
      '材料更新后重新打开统一作答',
    );
    final reopened = tester.widget<WorksheetView>(find.byType(WorksheetView));
    expect(
      reopened.drafts.every((draft) => draft.selection.isNotEmpty),
      isTrue,
    );

    const quizWindow =
        'document.querySelector("#work").contentDocument.querySelector("#frame_content").contentWindow';
    await _write(tester, 6);
    await _press(tester, '提交作答');
    await _press(tester, '确认提交');
    await _until(
      tester,
      () => find.text('确认平台提示并提交').evaluate().isNotEmpty,
      '六题写入后显示原站确认',
    );
    expect(
      await _read(
        browser,
        '[...$quizWindow.document.querySelectorAll("input[name^=answer]")].map(input => input.value)',
      ),
      ['true', 'false', 'true', 'false', 'true', 'false'],
    );
    expect(
      await _read(
        browser,
        '$quizWindow.document.querySelector("#popcontent").textContent',
      ),
      '确认提交？',
    );
    expect(await _read(browser, '$quizWindow.submitChecks'), 1);
  });

  testWidgets('超星统一作答和 AI 核对不重复显示选项编号', (tester) async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    Map? requestBody;
    api.listen((request) async {
      requestBody = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      request.response.write(
        '{"choices":[{"message":{"content":"[{\\"id\\":1,\\"optionIds\\":[1]}]"}}]}',
      );
      await request.response.close();
    });
    final entry = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/doHomeWorkNew',
    );
    final browser = await _open(tester, Site.chaoxing, entry, {
      entry: '''
        <div id="RightCon"><form id="form1">
          <div class="TiMu"><div class="Zy_TItle">The sun rises in the east.</div>
            <ul class="Zy_ulTop">
              <li><i>A</i> <input type="radio" name="truth" value="T">T</li>
              <li><label><input type="radio" name="truth" value="F">B F</label></li>
              <li><label><input type="radio" name="truth" value="N">C. N</label></li>
            </ul>
          </div>
        </form></div>
      ''',
    }, aiPort: api.port);
    await _startWorksheet(tester);
    const displays = ['A. T', 'B. F', 'C. N'];
    for (final display in displays) {
      expect(find.text(display), findsOneWidget);
    }
    expect(find.text('B. B F'), findsNothing);

    await _tapWorksheetAi(tester);
    await _until(
      tester,
      () => find.text('核对 1 项答案').evaluate().isNotEmpty,
      'AI 选项核对',
    );
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('A. T')),
      findsOneWidget,
    );
    final messages = requestBody!['messages'] as List;
    final question =
        (jsonDecode(messages.last['content'] as String) as List).single as Map;
    final options = question['options'] as List;
    expect(options.map((option) => (option as Map)['text']), displays);

    await _press(tester, '添加到草稿');
    expect(
      await _read(browser, 'document.querySelector("input:checked")?.value'),
      isNull,
    );
    await _write(tester, 1);
    expect(
      await _read(browser, 'document.querySelector("input:checked").value'),
      'T',
    );
  });

  testWidgets('超星公布字母的多选答案可在原站和统一作答中核对填入', (tester) async {
    final profile = await Directory.systemTemp.createTemp('study-letters-');
    final session = await SchoolSession.open(profile);
    final store = StudyStore(supportDirectory: profile);
    await store.open();
    final review = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/selectWorkQuestionYiPiYue',
      {'courseId': '11', 'classId': '22', 'knowledgeid': '33', 'workId': '44'},
    );
    final work = review.replace(path: '/mooc-ans/work/doHomeWorkNew');
    const stem = '<div class="Zy_TItle">Choose all examples.</div>';
    final rows = 'ABCDEFGH'
        .split('')
        .map(
          (letter) =>
              '''
            <li onclick="toggle('$letter')">
              <span class="answerBg">$letter</span><p>Example $letter</p>
            </li>''',
        )
        .join();
    final pages = {
      review:
          '''
        <div id="RightCon"><div class="TiMu" id="question100" data="1">
          $stem<div class="correctAnswer">正确答案：BCEH</div>
        </div></div>
      ''',
      work:
          '''
        <div id="RightCon"><form id="form1" onsubmit="submissions++; return false">
          <div class="TiMu" id="question100" data="1">
            $stem<input type="hidden" name="answer100" id="answer100">
            <ul class="Zy_ulTop">$rows</ul>
          </div><button type="submit">提交</button>
        </form></div>
        <script>
          window.submissions = 0;
          function toggle(letter) {
            const input = document.querySelector('#answer100');
            const selected = new Set(input.value);
            if (!selected.delete(letter)) selected.add(letter);
            input.value = [...selected].sort().join('');
          }
        </script>
      ''',
    };
    final created = Completer<InAppWebViewController>();
    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBrowser(
          site: Site.chaoxing,
          entry: review,
          store: store,
          environment: session.environment,
          readPublishedAnswers: true,
          targetQuizKey: '11:22:33:44',
          onBrowserCreated: created.complete,
          interceptRequest: (request) async =>
              localPage(pages[request.url.uriValue]),
        ),
      ),
    );
    await _until(tester, () => created.isCompleted, '超星 WebView 初始化');
    final browser = await created.future;
    final saved = find.text('公布答案与作答次数');
    await _until(tester, () => saved.evaluate().isNotEmpty, '公布选项已保存');
    expect(find.text('BCEH'), findsOneWidget);
    await tester.tap(find.text('返回题页'));
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$work')));
    const current = 'document.querySelector("#answer100")?.value';
    await _until(
      tester,
      () async => await _read(browser, current) == '',
      '作答页',
    );

    final orderNotice = find.textContaining('本机只保存了选项字母 BCEH');
    await tapAnswerOption(tester, '获取答案');
    await _until(tester, () => orderNotice.evaluate().isNotEmpty, '核对四个公布选项');
    expect(
      find.text('B. Example B\nC. Example C\nE. Example E\nH. Example H'),
      findsOneWidget,
    );
    expect(await _read(browser, current), '');
    await tester.tap(find.text('填入原站'));
    await _until(
      tester,
      () async => await _read(browser, current) == 'BCEH',
      '四个选项写入',
    );
    expect(await _read(browser, 'window.submissions'), 0);

    await _read(
      browser,
      '$current; document.querySelector("#answer100").value=""',
    );
    await _startWorksheet(tester);
    await tapAnswerOption(tester, '获取答案');
    await _until(tester, () => orderNotice.evaluate().isNotEmpty, '统一作答核对');
    await tester.tap(find.text('添加到草稿'));
    await _until(
      tester,
      () => find.textContaining('已添加 1 项公布答案').evaluate().isNotEmpty,
      '公布答案进入草稿',
    );
    await tapAnswerOption(tester, '获取答案');
    await _until(
      tester,
      () => find.text('这些题已有答案或草稿，当前仅供核对，不会覆盖。').evaluate().isNotEmpty,
      '重复查询本机公布答案',
    );
    expect(find.text('添加到草稿'), findsNothing);
    await _press(tester, '关闭');
    expect(await _read(browser, current), '');
    await _write(tester, 1);
    expect(await _read(browser, current), 'BCEH');
    expect(await _read(browser, 'window.submissions'), 0);
  });

  testWidgets('统一作答 超星目录等待编辑器并读取前一测验的表格', (tester) async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final requests = <Map>[];
    api.listen((request) async {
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
    final chapter = Uri.https('mooc1.chaoxing.com', '/mycourse/studentstudy');
    final preceding = chapter.replace(
      path: '/mooc-ans/work/doHomeWorkNew',
      queryParameters: {
        'courseId': '11',
        'classId': '22',
        'knowledgeid': '33',
        'workId': '44',
      },
    );
    final target = preceding.replace(
      queryParameters: {...preceding.queryParameters, 'workId': '45'},
    );
    const tableImage =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ZkAAAAASUVORK5CYII=';
    final browser = await _open(
      tester,
      Site.chaoxing,
      chapter,
      {
        chapter:
            '''
          <iframe src="$preceding" style="width:98%;height:1350px"></iframe>
          <iframe id="target" src="$target" style="width:98%;height:500px"></iframe>
        ''',
        preceding:
            '''
          <div id="RightCon"><form id="form1">
            <div class="TiMu">
              <div class="Zy_TItle">
                Complete the following table.
                <img src="$tableImage" alt="Word forms">
              </div>
              <div class="blankItemDiv"><textarea id="answerEditor1"></textarea></div>
            </div>
          </form></div>
        ''',
        target: '''
          <div id="RightCon">
            <div class="ceyan_name"><h3>Word building 2</h3></div>
            <form id="form1"></form>
          </div>
          <script>
            const form = document.getElementById('form1');
            const query = form.querySelectorAll.bind(form);
            window.editorRead = false;
            form.querySelectorAll = selector => {
              if (selector.startsWith('.TiMu')) window.editorRead = true;
              return query(selector);
            };
          </script>
        ''',
      },
      aiPort: api.port,
      vision: true,
      preferWorksheet: true,
      targetQuizKey: '11:22:33:45',
    );
    const source = 'document.getElementById("target").contentWindow';
    await _until(
      tester,
      () async => await _read(browser, '$source?.editorRead') == true,
      '目录已开始读取还未加载的编辑器',
    );
    expect(find.text('写入原站'), findsNothing);
    const editor = '''
      <div class="TiMu">
        <div class="Zy_TItle">Use an adjective from the above table.</div>
        <div class="blankItemDiv"><textarea id="answerEditor2"></textarea></div>
      </div>
    ''';
    await _read(
      browser,
      '$source.document.forms[0].innerHTML = ${jsonEncode(editor)}',
    );
    await _until(
      tester,
      () => find.text('写入原站').evaluate().isNotEmpty,
      '目录自动打开指定测验',
    );
    expect(find.textContaining('from the above table'), findsOneWidget);
    await _read(browser, 'window.scrollTo(0, 0)');
    expect(
      await _read(
        browser,
        'document.getElementById("target").getBoundingClientRect().top > innerHeight',
      ),
      isTrue,
    );
    await _tapWorksheetAi(tester);
    await _until(
      tester,
      () => find.text('添加到草稿').evaluate().isNotEmpty,
      '引用前一份测验表格的 AI 草稿',
    );
    expect(find.text('historical'), findsOneWidget);
    final content = requests.single['messages'][1]['content'] as List;
    final question =
        (jsonDecode(content.first['text'] as String) as List).single;
    expect(question['question'], contains('from the above table'));
    expect(question['question'], contains('题组配套材料：'));
    expect(content.last['image_url']['url'], startsWith('data:image/png'));
  });

  testWidgets('手动打开超星统一作答时区分未识别题型和延迟编辑器', (tester) async {
    final quiz = Uri.https(
      'mooc1.chaoxing.com',
      '/mooc-ans/work/doHomeWorkNew',
      {'courseId': '11', 'classId': '22', 'knowledgeid': '33', 'workId': '44'},
    );
    final browser = await _open(tester, Site.chaoxing, quiz, {
      quiz: '''
        <div id="RightCon"><form id="form1">
          <div class="TiMu"><div class="Zy_TItle">An unsupported exercise.</div>
            <button type="button">Original control</button>
          </div>
        </form></div>
      ''',
    });
    await _openWorksheetView(tester);
    await _until(
      tester,
      () => find.textContaining('没有识别到可写入的控件').evaluate().isNotEmpty,
      '已载入但无法识别的题型提示',
    );
    await _read(browser, '''
      document.querySelector('.TiMu').innerHTML = `
        <div class="Zy_TItle">Complete this sentence.</div>
        <div class="blankItemDiv"><textarea hidden id="answerEditor7"></textarea></div>`;
      const form = document.getElementById('form1');
      const originalQuery = form.querySelectorAll.bind(form);
      form.querySelectorAll = selector => {
        if (selector.startsWith('.TiMu')) window.readEditor = true;
        return originalQuery(selector);
      };
    ''');
    await _openWorksheetView(tester);
    await _until(
      tester,
      () async => await _read(browser, 'window.readEditor === true') == true,
      '正在等待延迟编辑器',
    );
    expect(find.byType(WorksheetView), findsNothing);
    await _read(
      browser,
      'document.getElementById("answerEditor7").hidden=false',
    );
    await _until(
      tester,
      () => find.byType(WorksheetView).evaluate().isNotEmpty,
      '编辑器就绪后自动进入统一作答',
    );
    expect(find.byType(TextFormField), findsOneWidget);
  });

  for (final withQuiz in [false, true]) {
    testWidgets('超星视频任务在统一作答页内播放并刷新进度（${withQuiz ? '同页测验' : '仅视频'}）', (
      tester,
    ) async {
      final chapter = Uri.https('mooc1.chaoxing.com', '/mycourse/studentstudy');
      final card = chapter.replace(path: '/mooc-ans/knowledge/cards');
      final otherCard = card.replace(queryParameters: {'num': '1'});
      final video = chapter.replace(path: '/ananas/modules/video/index.html');
      final quiz = chapter.replace(path: '/mooc-ans/work/doHomeWorkNew');
      final task =
          '''
          <div id="video-task" class="ans-attach-ct videoContainer">
            <div class="ans-job-icon ans-job-video">任务点</div>
            <iframe class="ans-insertvideo-online" src="$video"></iframe>
          </div>
        ''';
      final browser = await _open(tester, Site.chaoxing, chapter, {
        chapter:
            '''
            <div id="coursetree">
              <div id="cur100" class="posCatalog_select posCatalog_active">
                <input class="jobUnfinishCount" type="hidden" value="2">
              </div>
              <div id="cur101" class="posCatalog_select"><span class="icon_Completed"></span></div>
            </div>
            <iframe hidden src="$otherCard"></iframe>
            <iframe id="card" src="$card" style="width:98%;height:1500px"></iframe>
          ''',
        otherCard: task,
        card:
            '''
            <div style="height:750px">章节前置内容</div>
            $task
            <div class="ans-attach-ct"><iframe src="$video"></iframe></div>
            ${withQuiz ? '<iframe src="$quiz" width="350" height="350"></iframe>' : ''}
          ''',
        video: '''
            <video controls></video>
            <script>window.playerInstance = crypto.randomUUID();</script>
          ''',
        quiz: '''
            <div id="RightCon"><form id="form1">
              <div class="TiMu"><div class="Zy_TItle">请填写一个单词。</div>
                <div class="blankItemDiv"><textarea id="answerEditor1"></textarea></div>
              </div>
            </form></div>
          ''',
      }, preferWorksheet: withQuiz);
      Future<void> tapButton(String label) async {
        final button = find.widgetWithText(TextButton, label).hitTestable();
        await _until(
          tester,
          () =>
              button.evaluate().firstOrNull?.widget is TextButton &&
              (button.evaluate().first.widget as TextButton).enabled,
          label,
        );
        await tester.tap(button);
      }

      if (!withQuiz) await tapButton('统一作答');
      const taskNode =
          'document.querySelector("#card").contentDocument.querySelector("#video-task")';
      const player = '$taskNode.querySelector("iframe").contentWindow';
      final initial = find.text('视频任务点 · 0/1 已完成').hitTestable();
      await _until(tester, () => initial.evaluate().isNotEmpty, '只识别当前标签的任务点');
      expect(find.text('章节还有 2 个待完成任务点'), findsOneWidget);
      expect(find.text('请填写一个单词。'), withQuiz ? findsOneWidget : findsNothing);
      final instance = await _read(browser, '$player.playerInstance');
      expect(instance, isA<String>());
      await tapButton('在统一页播放');
      await _until(
        tester,
        () async =>
            await _read(
              browser,
              'document.querySelector("#card").contentDocument.documentElement.hasAttribute("data-study-alarm-chapter-video")',
            ) ==
            true,
        '统一页隔离并显示当前视频播放器',
      );
      expect(await _read(browser, '$player.playerInstance'), instance);
      expect(
        await _read(browser, '$player.document.querySelector("video").paused'),
        true,
      );
      final back = find.byTooltip('返回并刷新视频进度').hitTestable();
      await tester.tap(back);
      await _until(tester, () => initial.evaluate().isNotEmpty, '没有原站确认时仍未完成');
      await tapButton('在统一页播放');
      await _until(tester, () => back.evaluate().isNotEmpty, '重新打开统一视频播放器');
      final completed = find.text('视频任务点 · 1/1 已完成').hitTestable();
      await _read(browser, '$taskNode.classList.add("ans-job-finished")');
      await tester.tap(back);
      await _until(tester, () => completed.evaluate().isNotEmpty, '读取原站的完成标记');
      expect(find.text('章节任务点已全部完成'), findsNothing);
      await tapButton('在统一页播放');
      await _until(tester, () => back.evaluate().isNotEmpty, '再次核对视频任务状态');
      await _read(browser, '''
        document.getElementById('cur100').innerHTML = '<span class="icon_Completed"></span>';
      ''');
      await tester.tap(back);
      await _until(
        tester,
        () => find.text('章节任务点已全部完成').evaluate().isNotEmpty,
        '原站当前章节出现勾后才确认整章完成',
      );
      expect(await _read(browser, '$player.playerInstance'), instance);
      expect(find.text('请填写一个单词。'), withQuiz ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('超星视频任务隔离外层章节页，隐藏目录和标签栏并撑满播放器', (tester) async {
    final chapter = Uri.https('mooc1.chaoxing.com', '/mycourse/studentstudy');
    final card = chapter.replace(path: '/mooc-ans/knowledge/cards');
    final video = chapter.replace(path: '/ananas/modules/video/index.html');
    final browser = await _open(tester, Site.chaoxing, chapter, {
      chapter:
          '''
        <div id="coursetree">
          <div id="cur100" class="posCatalog_select posCatalog_active">
            <input class="jobUnfinishCount" type="hidden" value="1">
          </div>
        </div>
        <div class="prev_title_pos"><div class="prev_title">第三课时</div></div>
        <div class="prev_list" id="prev_tab">
          <ul class="prev_ul"><li class="active" id="dct1"><span class="spanText">Text B</span></li></ul>
        </div>
        <div class="course_main" id="qqqq">
          <iframe height="500px" id="iframe" info="card" src="$card"></iframe>
        </div>
      ''',
      card:
          '''
        <div style="height:750px">章节前置内容</div>
        <div id="video-task" class="ans-attach-ct videoContainer">
          <div class="ans-job-icon ans-job-video">任务点</div>
          <iframe class="ans-insertvideo-online" src="$video"></iframe>
        </div>
      ''',
      video: '''
        <video controls></video>
        <script>window.playerInstance = crypto.randomUUID();</script>
      ''',
    });

    Future<void> tapButton(String label) async {
      final button = find.widgetWithText(TextButton, label).hitTestable();
      await _until(
        tester,
        () =>
            button.evaluate().firstOrNull?.widget is TextButton &&
            (button.evaluate().first.widget as TextButton).enabled,
        label,
      );
      await tester.tap(button);
    }

    const cardDoc = 'document.querySelector("#iframe").contentDocument';
    const taskNode = '$cardDoc.querySelector("#video-task")';

    // _chapterVideos is only read while opening the unified worksheet.
    await tapButton('统一作答');
    final initial = find.text('视频任务点 · 0/1 已完成').hitTestable();
    await _until(tester, () => initial.evaluate().isNotEmpty, '读取真实结构的视频任务点');

    await tapButton('在统一页播放');
    await _until(
      tester,
      () async =>
          await _read(
            browser,
            'document.documentElement.hasAttribute("data-study-alarm-chapter-video")',
          ) ==
          true,
      '隔离一直延伸到外层章节页',
    );

    expect(
      await _read(
        browser,
        'document.getElementById("coursetree").offsetParent',
      ),
      isNull,
      reason: '外层课程目录必须隐藏',
    );
    expect(
      await _read(browser, 'document.getElementById("prev_tab").offsetParent'),
      isNull,
      reason: '外层标签栏必须隐藏',
    );
    expect(
      await _read(
        browser,
        'document.getElementById("prev_title_pos").offsetParent',
      ),
      isNull,
      reason: '外层章节标题必须隐藏',
    );
    expect(
      await _read(
        browser,
        'document.querySelector("#iframe").hasAttribute("data-study-alarm-video-pane")',
      ),
      true,
      reason: '外层 iframe 必须成为播放器面板',
    );
    expect(
      await _read(browser, 'document.querySelector("#iframe").style.height'),
      isNot('500px'),
      reason: '外层固定高度必须被覆盖',
    );
    expect(
      await _read(browser, '$taskNode.offsetParent'),
      isNotNull,
      reason: '视频任务块必须可见',
    );
    expect(
      await _read(
        browser,
        '$cardDoc.querySelector(".ans-job-icon").offsetParent',
      ),
      isNotNull,
    );

    final back = find.byTooltip('返回并刷新视频进度').hitTestable();
    await tester.tap(back);
    await _until(tester, () => initial.evaluate().isNotEmpty, '返回后恢复原站布局');

    expect(
      await _read(
        browser,
        'document.getElementById("coursetree").offsetParent',
      ),
      isNotNull,
      reason: '还原后课程目录必须恢复',
    );
    expect(
      await _read(browser, 'document.getElementById("prev_tab").offsetParent'),
      isNotNull,
      reason: '还原后标签栏必须恢复',
    );
    expect(
      await _read(
        browser,
        'document.documentElement.hasAttribute("data-study-alarm-chapter-video")',
      ),
      false,
      reason: '还原后外层隔离标记必须移除',
    );
    expect(
      await _read(
        browser,
        'document.querySelector("#iframe").hasAttribute("data-study-alarm-video-pane")',
      ),
      false,
    );
    expect(
      await _read(
        browser,
        '$cardDoc.documentElement.hasAttribute("data-study-alarm-chapter-video")',
      ),
      false,
      reason: '还原后内层隔离标记必须移除',
    );
    expect(
      await _read(
        browser,
        '$cardDoc.getElementById("study-alarm-chapter-video-style")',
      ),
      isNull,
    );
  });

  testWidgets('统一作答 U校园下拉和选择回显，同网址换题保护草稿', (tester) async {
    final page = Uri.https(
      'ucontent.unipus.cn',
      '/_explorationpc_default/pc.html',
    );
    const fixture = '''
      <div class="pc-header-task-activity">第一项必修</div>
      <div class="pc-body-tip"><span class="pc-body-tip-reuired">必修</span></div>
      <main class="question-abs-question">
        <section class="uls-sc__question"><div class="uls-sc__stem-card">Pick a color.</div>
          <div class="uls-sc__option selected" role="button"><span class="uls-sc__option-text">Blue</span></div>
          <div class="uls-sc__option" role="button"><span class="uls-sc__option-text">Green</span></div>
        </section>
        <section class="uls-ds"><p>Choose a place.</p>
          <span class="uls-ds__blank-slot" data-blank-index="0">
            <span class="uls-ds__select-shell">
              <button id="place" class="uls-ds__select-trigger" aria-expanded="false"><span class="uls-ds__select-value">Library</span></button>
            </span>
          </span>
        </section>
      </main>
      <div class="btn-view"><button id="submit" class="submit-btn">确定</button></div>
      <script>
        window.submissions=0;
        document.querySelector('#submit').onclick=()=>window.submissions++;
        const options=[...document.querySelectorAll('.uls-sc__option')];
        for (const option of options) {
          option.onclick=()=>setTimeout(()=>options.forEach(row=>row.classList.toggle('selected', row===option)), 50);
        }
        const trigger=document.querySelector('#place');
        trigger.onclick=()=>setTimeout(()=>{
          const open=trigger.getAttribute('aria-expanded')==='true';
          if (open) {
            document.querySelector('.uls-ds__menu--portal').remove();
            trigger.setAttribute('aria-expanded', 'false');
            return;
          }
          const menu=document.createElement('div');
          menu.className='uls-ds__menu--portal';
          for (const name of ['Library','Museum']) {
            const option=document.createElement('button');
            option.className='uls-ds__menu-item';
            option.textContent=name;
            option.onclick=()=>setTimeout(()=>{
              trigger.firstElementChild.textContent=name;
              trigger.setAttribute('aria-expanded','false');
              menu.remove();
            }, 50);
            menu.append(option);
          }
          document.body.append(menu);
          trigger.setAttribute('aria-expanded','true');
        }, 50);
      </script>
    ''';
    final browser = await _open(tester, Site.unipus, page, {page: fixture});
    await _startWorksheet(tester);
    RadioGroup<String> group() =>
        tester.widget(find.byType(RadioGroup<String>));
    final blue = find.widgetWithText(RadioListTile<String>, 'A. Blue');
    expect(
      group().groupValue,
      tester.widget<RadioListTile<String>>(blue).value,
    );
    await tester.tap(find.text('B. Green'));
    await tester.tap(find.byTooltip('下一题'));
    await tester.pump();
    final library = find.widgetWithText(RadioListTile<String>, 'A. Library');
    expect(
      group().groupValue,
      tester.widget<RadioListTile<String>>(library).value,
    );
    await tester.tap(find.text('B. Museum'));
    await tester.pump();
    await _write(tester, 2);
    expect(
      await _read(browser, 'document.querySelector(".selected").textContent'),
      'Green',
    );
    expect(
      await _read(
        browser,
        'document.querySelector(".uls-ds__select-value").textContent',
      ),
      'Museum',
    );
    await tester.tap(find.text('A. Library'));
    await tester.pump();
    await _read(
      browser,
      'document.querySelector(".pc-header-task-activity").textContent="第二项必修"',
    );
    await _until(
      tester,
      () => find.textContaining('原站题页已切换').evaluate().isNotEmpty,
      '同网址任务切换',
    );
    final write = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == '写入原站',
    );
    expect(tester.widget<IconButton>(write).onPressed, isNull);
    expect(
      await _read(
        browser,
        'document.querySelector(".uls-ds__select-value").textContent',
      ),
      'Museum',
    );
    expect(await _read(browser, 'window.submissions'), 0);
  });

  testWidgets('U校园选词读取延迟展开的原文和听力，只绑定本题组', (tester) async {
    final page = Uri.https('ucontent.unipus.cn', '/fixture/transcript/pc.html');
    const clip = 'https://ucontent.unipus.cn/fixture/reading.mp3';
    final browser = await _open(tester, Site.unipus, page, {
      page:
          '''
        <div class="pc-header-task-activity">听力必修</div>
        <main class="question-abs-question">
          <section class="uls-bc">
            <button id="script" aria-expanded="false" aria-controls="passage">Script</button>
            <div class="u-ls-audio-bar" data-src="$clip">&nbsp;</div>
            <p>Listen to the passage and pick a word.
              <span class="uls-bc__blank-slot"><button class="uls-bc__blank">Choose</button></span></p>
            <button class="uls-bc__option"><span class="uls-bc__option-label">A</span>
              <span class="uls-bc__option-text">Library</span></button>
            <button class="uls-bc__option"><span class="uls-bc__option-label">B</span>
              <span class="uls-bc__option-text">Museum</span></button>
          </section>
          <section class="question-common-abs-fill-blank"><p>Enter a separate answer.</p><input></section>
        </main>
        <script>
          const script = document.querySelector('#script');
          script.onclick = () => {
            script.setAttribute('aria-expanded', 'true');
            setTimeout(() => {
              const passage = document.createElement('p');
              passage.id = 'passage';
              passage.textContent = 'We met at the library on Tuesday.';
              script.after(passage);
            }, 150);
          };
          const blank = document.querySelector('.uls-bc__blank');
          blank.onclick = () => blank.classList.add('is-active');
          for (const word of document.querySelectorAll('.uls-bc__option')) {
            word.onclick = () => {
              if (!blank.classList.contains('is-active')) return;
              blank.className = 'uls-bc__blank has-value';
              blank.innerHTML = '<span class="uls-bc__blank-text">' +
                word.querySelector('.uls-bc__option-text').textContent + '</span> ×';
            };
          }
        </script>
      ''',
    });
    await _startWorksheet(tester);
    final drafts = tester
        .widget<WorksheetView>(find.byType(WorksheetView))
        .drafts;
    expect(drafts, hasLength(2));
    final bank = drafts.singleWhere((draft) => draft.blank.isChoice);
    final text = drafts.singleWhere((draft) => !draft.blank.isChoice);
    expect(bank.blank.prompt, contains('We met at the library on Tuesday.'));
    expect(bank.blank.clips.single.sources.single.toString(), clip);
    expect(text.blank.prompt, isNot(contains('We met at the library')));
    expect(text.blank.clips, isEmpty);
    await tester.tap(find.text('A. Library'));
    await tester.pump();
    await _write(tester, 1);
    expect(
      await _read(
        browser,
        'document.querySelector(".uls-bc__blank-text").textContent',
      ),
      'Library',
    );
  });

  testWidgets('统一作答 U校园读取无提交按钮的必修题，跳过批阅和非必修', (tester) async {
    final page = Uri.https(
      'ucontent.unipus.cn',
      '/_explorationpc_default/pc.html',
    );
    const clip = 'https://ucontent.cdn.unipus.cn/worksheet-listening.mp3';
    const video = 'https://ucontent.cdn.unipus.cn/worksheet-viewing.mp4';
    const fixture =
        '''
      <div class="pc-header-task-activity">必修练习</div>
      <span id="requirement" class="pc-body-tip-reuired">必修</span>
      <main class="question-abs-basic-scoop-content question-abs-question">
        <div class="layout-direction-container"><div class="abs-direction">Use one word per blank.</div></div>
        <div class="layoutBody-container has-material has-reply">
          <div class="question-common-abs-material">
            <div class="u-ls-audio-bar">00:00 / 02:02</div>
            <div class="audio-control-bar">
              <span class="startTime">00:00</span><span class="endTime">01:44</span><span class="playSpeed">1.0x</span>
            </div>
            <p>Argentinian means a person from Argentina.</p>
            <div class="video-js">
              <video src="$video" preload="none" width="160" height="90"></video>
              <div class="vjs-control-bar">Video Player is loading. Current Time 0:00.</div>
            </div>
          </div>
          <div class="question-common-abs-reply">
            <div class="question-common-abs-scoop comp-scoop-reply fill-blank-reply">
              Complete the dialogue.
              <span class="scoop-input-wrapper"><span class="comp-abs-input input-user-answer input-can-focus"><input id="answer"></span></span>
              <span class="scoop-input-wrapper"><span class="comp-abs-input input-user-answer input-can-focus"><input></span></span>
              <span class="scoop-input-wrapper"><span class="comp-abs-input input-user-answer input-can-focus"><input></span></span>
              <span class="scoop-input-wrapper"><span class="comp-abs-input input-user-answer input-can-focus"><input></span></span>
              <span class="scoop-input-wrapper"><span class="comp-abs-input input-user-answer input-can-focus"><input></span></span>
              <span class="scoop-input-wrapper"><span class="comp-abs-input input-user-answer input-can-focus"><input id="last-answer"></span></span>
              <span class="scoop-input-wrapper"><span class="comp-abs-input input-user-answer"><input readonly value="reviewed"></span></span>
            </div>
          </div>
        </div>
        <section class="uls-sc__question"><div class="uls-sc__stem-card">Reviewed question</div>
          <div class="uls-sc__option" role="button" tabindex="-1">True</div>
          <div class="uls-sc__option" role="button" tabindex="-1">False</div>
        </section>
      </main>
      <script>
        const audio = document.querySelector(".u-ls-audio-bar");
        audio["__reactFiber\$fixture"] = {return: {memoizedProps: {src: "$clip"}}};
        for (const input of document.querySelectorAll(".comp-abs-input input")) {
          const mirror = document.createElement("div");
          mirror.className = "placeholder";
          mirror.textContent = input.value;
          input.before(mirror);
          input.addEventListener("input", () => {
            mirror.textContent = input.value;
            audio.textContent = "00:01 / 02:02";
          });
        }
      </script>
    ''';
    final browser = await _open(tester, Site.unipus, page, {page: fixture});
    await _startWorksheet(tester);
    expect(find.textContaining('Complete the dialogue.'), findsOneWidget);
    expect(find.textContaining('Use one word per blank.'), findsOneWidget);
    expect(find.text('1 / 1'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(6));
    final worksheet = tester.widget<WorksheetView>(find.byType(WorksheetView));
    for (final draft in worksheet.drafts) {
      expect(draft.blank.clips.expand((clip) => clip.sources), [video, clip]);
      expect(draft.blank.prompt, contains('[视频题干]'));
      expect(draft.blank.prompt, isNot(contains('Video Player is loading')));
      expect(draft.blank.prompt, contains('a person from Argentina'));
      expect(draft.blank.prompt, isNot(contains('00:00')));
      expect(draft.blank.prompt, isNot(contains('01:44')));
      expect(draft.blank.prompt, isNot(contains('1.0x')));
    }
    final secondMarker = find.byTooltip('定位第 2 空');
    expect(secondMarker, findsOneWidget);
    await tester.tap(secondMarker);
    await tester.pumpAndSettle();
    final secondEditor = find.byType(EditableText).at(1);
    expect(
      tester.widget<EditableText>(secondEditor).focusNode.hasFocus,
      isTrue,
    );
    const answers = ['example', 'second', 'third', 'fourth', 'fifth', 'ending'];
    for (final (index, value) in answers.indexed) {
      final field = find.byType(TextFormField).at(index);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }
    await _write(tester, answers.length);
    expect(
      await _read(
        browser,
        '[...document.querySelectorAll(".comp-abs-input input")].map(input => input.value)',
      ),
      [...answers, 'reviewed'],
    );

    await tester.tap(find.byTooltip('返回原站'));
    await tester.pumpAndSettle();
    await _startWorksheet(tester);
    expect(find.text('已答 6 / 6 项'), findsOneWidget);
    final reopened = tester.widget<WorksheetView>(find.byType(WorksheetView));
    expect(reopened.drafts.map((draft) => draft.blank.prompt), [
      for (final draft in worksheet.drafts) draft.blank.prompt,
    ]);
    await tester.tap(find.byTooltip('返回原站'));
    await tester.pumpAndSettle();
    await _read(
      browser,
      'document.querySelector("#requirement").className="pc-body-tip-disReuired"',
    );
    await tester.tap(find.widgetWithText(TextButton, '统一作答'));
    await _until(
      tester,
      () => find.textContaining('此任务为非必修').evaluate().isNotEmpty,
      '非必修提示',
    );
    expect(find.text('写入原站'), findsNothing);
  });

  testWidgets('U校园目录在同网址任务标识更新后重新读取统一作答', (tester) async {
    final directory = Uri.https(
      'uai.unipus.cn',
      '/app/cmgt/resource-detail/42',
    );
    final entry = directory.replace(fragment: 'study-task-u1g1/u1');
    final exercise = Uri.https('ucontent.unipus.cn', '/fixture/pc.html');
    final browser = await _open(tester, Site.unipus, entry, {
      directory: '<a data-task-id="u1g1" href="$exercise">Task 1</a>',
      exercise: '''
        <div class="pc-header-task-activity">正在准备任务</div>
        <main class="question-abs-question">
          <section class="uls-ds">Loading the exercise.
            <span class="uls-ds__blank-slot" data-blank-index="0">
              <button type="button" class="uls-ds__select-trigger" aria-expanded="false">Choose</button>
            </span>
          </section>
        </main>
        <script>
          document.querySelector('.uls-ds__select-trigger').onclick = () => {
            document.querySelector('.pc-header-task-activity').textContent = 'Task 1';
            document.querySelector('main').innerHTML = `
              <div class="question-common-abs-fill-blank">
                Complete the current exercise. <input id="ready-answer">
              </div>`;
          };
        </script>
      ''',
    }, preferWorksheet: true);
    await _until(
      tester,
      () async => (await browser.getUrl())?.uriValue == exercise,
      '目录直达必修任务',
    );
    await _until(
      tester,
      () async =>
          await _read(browser, '!!document.querySelector("#ready-answer")') ==
          true,
      '原站更新任务标识',
    );
    await _until(
      tester,
      () => find
          .textContaining('Complete the current exercise.')
          .evaluate()
          .isNotEmpty,
      '无需切到原站即可打开统一作答',
    );
    expect(find.byType(TextFormField), findsOneWidget);
    expect(find.text('正在打开统一作答…'), findsNothing);
    expect((await browser.getUrl())?.uriValue, exercise);
  });

  testWidgets('U校园题组重排后统一作答按题干重新绑定 AI 草稿', (tester) async {
    final exercise = Uri.https(
      'ucontent.unipus.cn',
      '/fixture/rotated-groups/pc.html',
    );
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final batches = <int>[];
    api.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final groups =
          jsonDecode(payload['messages'].last['content'] as String) as List;
      batches.add(
        groups.fold<int>(
          0,
          (sum, group) => sum + (group['fields'] as List).length,
        ),
      );
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode([
                  for (final group in groups.cast<Map>())
                    for (final field in (group['fields'] as List).cast<Map>())
                      if ((group['options'] as List?)?.isNotEmpty == true)
                        {
                          'id': field['id'],
                          'optionIds': [1],
                        }
                      else
                        {'id': field['id'], 'answer': 'draft ${field['id']}'},
                ]),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final browser = await _open(
      tester,
      Site.unipus,
      exercise,
      {
        exercise: '''
        <div class="pc-header-task-activity">Viewing Task 1</div>
        <main class="question-abs-question">
          <section class="question-common-abs-choice multipleChoice">
            <p>Choose the correct answer.</p>
            <div class="option-wrap">
              <div class="option isNotReview"><span class="caption">A</span><span class="content">First</span></div>
              <div class="option isNotReview"><span class="caption">B</span><span class="content">Second</span></div>
            </div>
          </section>
          <div class="question-common-abs-fill-blank">
            Complete the sentence. <input class="input-user-answer" maxlength="20">
          </div>
          <button id="submit" type="button">提交</button>
        </main>
      ''',
      },
      preferWorksheet: true,
      aiPort: api.port,
    );
    await _until(
      tester,
      () => find.byType(WorksheetView).evaluate().isNotEmpty,
      '统一作答读取题组',
    );
    expect(
      tester.widget<WorksheetView>(find.byType(WorksheetView)).drafts,
      hasLength(2),
    );

    await _read(browser, '''
      delete document.studyAlarmUnipusGroups;
      document.querySelector('main').insertAdjacentHTML('afterbegin', `
        <section class="question-common-abs-choice">
          <p>Choose the newly loaded item.</p>
          <div class="option-wrap">
            <div class="option isNotReview"><span class="caption">A</span><span class="content">One</span></div>
            <div class="option isNotReview"><span class="caption">B</span><span class="content">Two</span></div>
          </div>
        </section>`);
    ''');
    await _tapWorksheetAi(tester);
    await _until(
      tester,
      () => find.text('核对 3 项答案').evaluate().isNotEmpty,
      '重排后重新生成完整草稿',
    );
    expect(batches, [3]);
    await tester.tap(find.text('添加到草稿'));
    await _until(
      tester,
      () => find.textContaining('已添加 3 项 AI 草稿').evaluate().isNotEmpty,
      '重排后的草稿写回统一页',
    );
    final drafts = tester
        .widget<WorksheetView>(find.byType(WorksheetView))
        .drafts;
    expect(drafts.where((draft) => draft.changed), hasLength(3));
    final choices = drafts.where((draft) => draft.blank.isChoice).toList();
    expect(choices.map((draft) => draft.blank.prompt), [
      contains('Choose the newly loaded item.'),
      contains('Choose the correct answer.'),
    ]);
    expect(choices.map((draft) => draft.selection.single), [
      choices[0].blank.options.first.key,
      choices[1].blank.options.first.key,
    ]);
    expect(await _read(browser, 'window.submissions ?? 0'), 0);
  });

  testWidgets('U校园统一词卡显示同一张词卡的朗读词、发音和释义', (tester) async {
    final page = Uri.https('ucontent.unipus.cn', '/fixture/vocabulary/pc.html');
    String card(String word, String phonetic, {bool active = false}) =>
        '''
      <div class="swiper-vocabulary-slide ${active ? 'swiper-slide-active' : ''}">
        <div class="vocabulary"><div class="question-vocabulary-base">
          <div class="vocWord">$word</div>
          <span class="soundmark">$phonetic</span>
          <span class="sound"><button class="audio-control-trumpet" onclick="window.pronounced = '$word'">Play</button></span>
        </div></div>
        <div class="vocabularyIntro"><div class="question-vocabulary-intro">
          <div class="exp">释义 令人难忘的 例句 A memorable evening.</div>
          <div class="practice"><span class="practice-recorder">
            <button class="pure-record-fill-icon">Record</button>
          </span></div>
        </div></div>
      </div>
    ''';
    final browser = await _open(tester, Site.unipus, page, {
      page:
          '''
        <div class="pc-header-task-activity">Before you listen</div>
        <main class="question-vocabulary">
          <div>${card('unforgettable', '/ˌʌnfəˈɡetəbl/', active: true)}${card('memorable', '/ˈmemərəbl/')}</div>
          <div class="vocActions">
            <button class="prev disabled" onclick="go(0)">上一个</button>
            <button class="next" onclick="go(1)">下一个</button>
          </div>
        </main>
        <script>
          function go(index) {
            const slides = document.querySelectorAll('.swiper-vocabulary-slide');
            slides.forEach((slide, position) => slide.classList.toggle('swiper-slide-active', index === position));
            document.querySelector('.prev').classList.toggle('disabled', index === 0);
            document.querySelector('.next').classList.toggle('disabled', index === 1);
          }
        </script>
      ''',
    }, preferWorksheet: true);
    await _until(
      tester,
      () => find.text('unforgettable').evaluate().isNotEmpty,
      '当前词卡的朗读词',
    );
    expect(find.text('/ˌʌnfəˈɡetəbl/'), findsOneWidget);
    expect(find.textContaining('释义 令人难忘的'), findsOneWidget);
    expect(find.text('memorable'), findsNothing);
    Future<void> tapWordAction(String label) async {
      final button = find.widgetWithText(FilledButton, label);
      await _until(tester, () {
        final control = button.evaluate().firstOrNull?.widget;
        return control is FilledButton && control.enabled;
      }, label);
      await tester.ensureVisible(button);
      await tester.tap(button);
    }

    await tapWordAction('播放范读');
    await _until(
      tester,
      () async => await _read(browser, 'window.pronounced') == 'unforgettable',
      '原站词卡发音',
    );
    await tapWordAction('下一个词');
    await _until(
      tester,
      () => find.text('memorable').evaluate().isNotEmpty,
      '切换到下一个词',
    );
    expect(find.text('unforgettable'), findsNothing);
    await tapWordAction('上一个词');
    await _until(
      tester,
      () => find.text('unforgettable').evaluate().isNotEmpty,
      '返回上一个词',
    );
  });

  testWidgets('U校园纯视频在统一页使用原播放器，退出保留播放实例', (tester) async {
    final page = Uri.https('ucontent.unipus.cn', '/fixture/video/pc.html');
    final clip = page.replace(path: '/fixture/sample.mp4');
    final browser = await _open(
      tester,
      Site.unipus,
      page,
      {
        page:
            '''
        <header id="site-header"><div class="pc-header-task-activity">Video task</div></header>
        <main class="question-abs-question">
          <aside id="site-directory">原站目录</aside>
          <div class="question-video-player" id="native-player">
            <video controls muted playsinline src="$clip"></video>
          </div>
        </main>
        <script>
          window.initialVideo = document.querySelector('video');
          window.nativePlays = 0;
          window.initialVideo.addEventListener('play', () => window.nativePlays++);
        </script>
      ''',
      },
      preferWorksheet: true,
      resources: {
        clip: WebResourceResponse(
          statusCode: 200,
          reasonPhrase: 'OK',
          contentType: 'video/mp4',
          data: questionVideoFixture(),
        ),
      },
    );
    final source = find.byTooltip('查看原站').hitTestable();
    await _until(
      tester,
      () => find.textContaining('观看进度由平台记录').evaluate().isNotEmpty,
      '统一视频页已打开',
    );
    expect(find.byTooltip('智能作答'), findsNothing);
    expect(
      await _read(
        browser,
        'document.querySelector("video") === window.initialVideo',
      ),
      true,
    );
    expect(
      await _read(
        browser,
        'document.getElementById("site-directory").getClientRects().length',
      ),
      0,
    );
    expect(
      await _read(
        browser,
        'document.getElementById("native-player").getBoundingClientRect().width > 0',
      ),
      true,
    );
    await _read(browser, 'void window.initialVideo.play().catch(() => {})');
    await _until(
      tester,
      () async => await _read(browser, 'window.nativePlays') == 1,
      '原站播放器保留播放事件',
    );
    await tester.tap(source);
    await _until(
      tester,
      () => find.text('统一作答').evaluate().isNotEmpty,
      '恢复原站布局',
    );
    expect(
      await _read(
        browser,
        'document.querySelector("video") === window.initialVideo',
      ),
      true,
    );
    expect(
      await _read(
        browser,
        'document.getElementById("site-directory").getClientRects().length > 0',
      ),
      true,
    );
  });

  testWidgets('U校园目录读取失败后可在同一题页重试', (tester) async {
    final exercise = Uri.https('ucontent.unipus.cn', '/fixture/retry/pc.html');
    final browser = await _open(tester, Site.unipus, exercise, {
      exercise: '''
        <div class="pc-header-task-activity">Task 2</div>
        <main class="question-abs-question"></main>
      ''',
    }, preferWorksheet: true);
    final retry = find.text('重试读取');
    await _until(tester, () => retry.evaluate().isNotEmpty, '题页读取失败后可重试');
    expect(find.text('正在打开统一作答…'), findsNothing);
    expect(find.text('查看原站'), findsOneWidget);

    await _read(browser, '''
      document.querySelector('main').innerHTML = `
        <div class="question-common-abs-fill-blank">
          Type a word. <input>
        </div>`;
    ''');
    await tester.tap(retry);
    await _until(
      tester,
      () => find.text('写入原站').evaluate().isNotEmpty,
      '原任务重新读取成功',
    );
    expect((await browser.getUrl())?.uriValue, exercise);
    expect(find.byType(TextFormField), findsOneWidget);
  });

  testWidgets('U校园统一作答对预置听力配对生成整组 AI 草稿并校验写回', (tester) async {
    final exercise = Uri.https(
      'ucontent.unipus.cn',
      '/fixture/sequence/pc.html',
    );
    const clip = 'https://ucontent.cdn.unipus.cn/worksheet-listening.mp3';
    final captions = Uri.parse('$clip.vtt');
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final requests = <Map>[];
    final choices = [
      [3, 2],
      [3, 3, 1],
      [3, 2, 1],
      [3, 2, 1],
    ];
    api.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      final order = choices[requests.length];
      requests.add(jsonDecode(body) as Map);
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode([
                  for (final (index, option) in order.indexed)
                    {
                      'id': index + 1,
                      'optionIds': [option],
                      'transcriptIds': [index + 1],
                    },
                ]),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final browser = await _open(
      tester,
      Site.unipus,
      exercise,
      {
        exercise:
            '''
        <div class="pc-header-task-activity">Listening Task 2</div>
        <main class="question-abs-question">
          <div class="abs-direction">Listen and match the sentence endings.</div>
          <div class="question-common-abs-material">
            <audio controls preload="none" src="$clip">
              <track kind="captions" src="$captions">
            </audio>
          </div>
          <div class="question-common-abs-reply">
            <div class="sequence-view">
              <div class="sortable-list-wrapper">
                <div class="sortable-list-question-no">1. She called from...</div>
                <div class="sequence-reply-view-item-text"><span>A.</span><span>The library</span></div>
                <div class="sortable-list-question-no">2. He studied at...</div>
                <div class="sequence-reply-view-item-text"><span>B.</span><span>The school</span></div>
                <div class="sortable-list-question-no">3. They waited at...</div>
                <div class="sequence-reply-view-item-text"><span>C.</span><span>The station</span></div>
              </div>
            </div>
          </div>
          <button type="button" onclick="window.submissions++">Submit</button>
        </main>
        <script>
          window.submissions = 0;
          window.moves = 0;
          window.moveLimit = null;
          const list = document.querySelector('.sortable-list-wrapper');
          const stems = [...list.querySelectorAll('.sortable-list-question-no')];
          const rows = [...list.querySelectorAll('.sequence-reply-view-item-text')];
          rows.forEach((row, index) => row.sortableInfo = {index, disabled: false});
          window.nativeSort = ({oldIndex, newIndex}) => {
            if (window.moveLimit === window.moves) return;
            const order = rows.map(row => row.innerHTML);
            order.splice(newIndex, 0, order.splice(oldIndex, 1)[0]);
            rows.forEach((row, index) => row.innerHTML = order[index]);
            window.moves++;
          };
          list['__reactFiber\$fixture'] = {memoizedProps: {
            itemsData: stems, options: rows, onSortEnd: window.nativeSort
          }};
          window.nativeOrder = () => rows.map(row => row.firstElementChild.textContent);
          window.rotateWorksheetBinding = () => {
            delete document.studyAlarmWorksheetTokens;
            return ++window.rounds;
          };
          window.rounds = 0;
        </script>
      ''',
      },
      preferWorksheet: true,
      aiPort: api.port,
      resources: {
        captions: WebResourceResponse(
          contentType: 'text/vtt',
          contentEncoding: 'utf-8',
          statusCode: 200,
          reasonPhrase: 'OK',
          data: Uint8List.fromList(
            utf8.encode('''
WEBVTT

00:00:00.000 --> 00:00:02.000
<v Woman>She called from the station.</v>

00:00:02.000 --> 00:00:04.000
<v Man>He studied at the school.</v>

00:00:04.000 --> 00:00:06.000
<v Woman>They waited at the library.</v>
'''),
          ),
        ),
      },
    );
    await _until(
      tester,
      () => find.byType(WorksheetView).evaluate().isNotEmpty,
      '目录直接打开配对题',
    );
    expect(find.textContaining('Listen and match'), findsOneWidget);
    expect(find.textContaining('She called from'), findsOneWidget);
    final worksheet = tester.widget<WorksheetView>(find.byType(WorksheetView));
    expect(worksheet.drafts, hasLength(3));
    for (final draft in worksheet.drafts) {
      expect(draft.editable, isTrue);
      expect(draft.blank.clips.single.sources, contains(clip));
      expect(draft.blank.options.map((option) => option.label), [
        'A',
        'B',
        'C',
      ]);
    }

    expect(await _read(browser, 'window.rotateWorksheetBinding()'), 1);

    Future<void> askAi() => _tapWorksheetAi(tester);

    for (final length in [1, 2]) {
      await askAi();
      await _until(
        tester,
        () => find.text('3 项保留未填').evaluate().isNotEmpty,
        '阻止不完整或重复选项的 AI 草稿',
      );
      expect(requests, hasLength(length));
      expect(find.text('添加到草稿'), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, '关闭'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('查看原站'));
    await tester.pumpAndSettle();
    expect(find.text('统一作答'), findsOneWidget);
    await askAi();
    await _until(
      tester,
      () => find.text('核对 3 项答案').evaluate().isNotEmpty,
      '原站视图的 AI 填答进入统一作答配对预览',
    );
    expect(requests, hasLength(3));
    final question =
        (jsonDecode(requests.last['messages'].last['content']) as List).single
            as Map;
    expect(question['kind'], 'matching');
    expect(question['fields'], hasLength(3));
    expect(question['options'], hasLength(3));
    expect(question['question'], contains('She called from'));
    expect(question['question'], contains('He studied at'));
    expect(question['question'], contains('They waited at'));
    expect(
      question['transcripts'].single['text'],
      contains('She called from the station.'),
    );
    expect(question['transcriptSegments'], hasLength(3));
    await tester.tap(find.text('添加到草稿'));
    await _until(
      tester,
      () => find.textContaining('已添加 2 项 AI 草稿').evaluate().isNotEmpty,
      'AI 配对进入草稿',
    );
    expect(await _read(browser, 'window.nativeOrder()'), ['A.', 'B.', 'C.']);
    expect(await _read(browser, 'window.moves'), 0);
    await _write(tester, 2);
    expect(await _read(browser, 'window.nativeOrder()'), ['C.', 'B.', 'A.']);
    expect(await _read(browser, 'window.moves'), 2);

    final library = find
        .widgetWithText(RadioListTile<String>, 'A. The library')
        .first;
    await tester.ensureVisible(library);
    await tester.tap(library);
    await tester.pump();
    await askAi();
    await _until(
      tester,
      () => find.textContaining('已保留现有草稿').evaluate().isNotEmpty,
      '手调配对保留为整组',
    );
    expect(requests, hasLength(3));
    await _read(browser, 'window.moveLimit = 3');
    await _tapWrite(tester);
    await _until(
      tester,
      () => find.textContaining('已确认写入 1 项，2 项待核对').evaluate().isNotEmpty,
      '部分写回后保留剩余两项配对',
    );
    expect(await _read(browser, 'window.nativeOrder()'), ['A.', 'C.', 'B.']);
    await _read(browser, 'window.moveLimit = null');
    await _write(tester, 2);
    expect(await _read(browser, 'window.nativeOrder()'), ['A.', 'B.', 'C.']);

    await askAi();
    await _until(
      tester,
      () => find.text('核对 3 项答案').evaluate().isNotEmpty,
      '再次生成配对预览',
    );
    expect(requests, hasLength(4));
    await _read(browser, 'window.nativeSort({oldIndex: 2, newIndex: 1})');
    await tester.tap(find.text('添加到草稿'));
    await _until(
      tester,
      () => find.textContaining('原站配对已变化').evaluate().isNotEmpty,
      '原站排列变化后拒绝 AI 草稿',
    );
    expect(worksheet.drafts.where((draft) => draft.changed), isEmpty);
    final station = find
        .widgetWithText(RadioListTile<String>, 'C. The station')
        .first;
    await tester.ensureVisible(station);
    await tester.tap(station);
    await _read(browser, 'window.nativeSort({oldIndex: 2, newIndex: 0})');
    await _tapWrite(tester);
    await _until(
      tester,
      () => find.textContaining('2 项待核对').evaluate().isNotEmpty,
      '原站排列变化后拒绝旧草稿',
    );
    expect(await _read(browser, 'window.nativeOrder()'), ['B.', 'A.', 'C.']);
    expect(await _read(browser, 'window.moves'), 6);
    expect(await _read(browser, 'window.submissions'), 0);
  });
}
