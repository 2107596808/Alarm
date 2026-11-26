import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'answer.dart';
import 'chaoxing_review.dart';
import 'chapter_progress.dart';
import 'materials.dart';
import 'materials_page.dart';
import 'question_images.dart';
import 'question_media.dart';
import 'question_media_frame.dart';
import 'school_login.dart';
import 'school_session.dart';
import 'sites.dart';
import 'study.dart';
import 'unipus.dart';
import 'web_value.dart';

export 'web_value.dart' show parseWebValue;

class SchoolBrowser extends StatefulWidget {
  const SchoolBrowser({
    super.key,
    required this.site,
    required this.entry,
    required this.store,
    this.environment,
    this.session,
    this.login,
    this.interceptRequest,
    this.courseTitle,
    this.chapterTitle,
    this.targetQuizKey,
    this.readPublishedAnswers = false,
    this.onBrowserCreated,
  });

  final Site site;
  final Uri entry;
  final StudyStore store;
  final WebViewEnvironment? environment;
  final SchoolSession? session;
  final SchoolLogin? login;
  final Future<WebResourceResponse?> Function(WebResourceRequest)?
  interceptRequest;
  final String? courseTitle;
  final String? chapterTitle;
  final String? targetQuizKey;
  final bool readPublishedAnswers;
  final ValueChanged<InAppWebViewController>? onBrowserCreated;

  @override
  State<SchoolBrowser> createState() => _SchoolBrowserState();
}

enum _BrowserAction { back, reload, copyDrafts, undoDrafts }

typedef _EvidencePlayback = ({
  DraftAnswer draft,
  TranscriptCitation citation,
  bool replay,
});

typedef _ClassvivaEdit = ({
  DraftAnswer draft,
  String previous,
  DraftAnswer? previousDraft,
});

class _MathCheck {
  _MathCheck(Map row)
    : id = row['id'] as String,
      label = row['label'] as String,
      prompt = row['prompt'] as String,
      mediaKey = row['mediaKey'] as String,
      value = row['value'] as String,
      status = row['status'] as String,
      detail = row['detail'] as String;

  final String id, label, prompt, mediaKey, value, status, detail;

  bool matches(Blank blank) =>
      blank.id == id &&
      blank.prompt == prompt &&
      blank.mediaKey == mediaKey &&
      blank.existing == value;
}

class _SchoolBrowserState extends State<SchoolBrowser> {
  static const _webViewChannel = MethodChannel('study_alarm/web_view');
  static const _classvivaAttempt = '/mod/quiz/attempt.php';
  static const _classvivaSummary = '/mod/quiz/summary.php';
  static const _classvivaProcess = '/mod/quiz/processattempt.php';
  late final _unipusUnit = widget.site == Site.unipus
      ? unipusTargetUnit(widget.entry)
      : null;
  Uri get _entry =>
      _unipusUnit == null ? widget.entry : widget.entry.removeFragment();
  bool selectedUnipusUnit = false;
  InAppWebViewController? controller;
  Uri? currentPage;
  String? error;
  Uri? pendingAndroidHttpError;
  bool classvivaSaveForbidden = false;
  String? classvivaFailureStage;
  Uri? classvivaReturnPage;
  Uri? classvivaDraftPage;
  final classvivaDrafts = <String, DraftAnswer>{};
  List<_ClassvivaEdit> classvivaEdits = [];
  bool loading = true;
  bool busy = false;
  bool selectedCard = false;
  bool requestedAnswers = false;
  String? chapterStatus;
  int pageGeneration = 0;
  Completer<Object?>? _unipusPageOperation;
  AnswerCancellation? _answerRequest;
  DialogRoute<Object>? _answerReview;
  Object? _microphoneRequest;
  DialogRoute<bool>? _microphonePrompt;
  bool transcribing = false;
  VoidCallback? resumeAnswerReview;
  String? playbackStatus;
  final questionTranscripts = <String, MediaTranscript>{};
  bool signingIn = false;
  bool automaticLoginStopped = false;
  late final _login =
      widget.login ??
      SchoolLogin(
        widget.store,
        session: widget.session,
        environment: widget.environment,
      );
  late final _answerScript = rootBundle.loadString('assets/answer.js');

  void _cancelUnipusPageOperation() {
    _unipusPageOperation?.complete(null);
    _unipusPageOperation = null;
  }

  AnswerCancellation _beginAnswer() {
    final request = AnswerCancellation();
    setState(() {
      _answerRequest = request;
      busy = true;
      resumeAnswerReview = null;
    });
    return request;
  }

  void _finishAnswer(AnswerCancellation request) {
    if (!mounted || _answerRequest != request) return;
    setState(() {
      _answerRequest = null;
      busy = false;
    });
  }

  void _invalidateAnswerPage() {
    _cancelUnipusPageOperation();
    if (_answerReview case final route? when route.isActive) {
      route.navigator?.removeRoute(route);
    }
    _cancelMicrophoneRequest();
    setState(() {
      pageGeneration++;
      if (_answerRequest case final request?) {
        request.cancel();
        _answerRequest = null;
        busy = false;
      }
      questionTranscripts.clear();
      transcribing = false;
      resumeAnswerReview = null;
      playbackStatus = null;
    });
  }

  @override
  void dispose() {
    _cancelUnipusPageOperation();
    _answerRequest?.cancel();
    super.dispose();
  }

  void feedback(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  bool _isClassvivaPage(Uri? page) =>
      page != null &&
      widget.site == Site.classviva &&
      page.host == classvivaHost &&
      widget.site.permits(page);

  bool _isUnipusExercise(Uri? page) =>
      page != null &&
      widget.site == Site.unipus &&
      widget.site.permits(page) &&
      page.host == 'ucontent.unipus.cn' &&
      page.path.endsWith('/pc.html');

  bool _isUnipusMicrophone(PermissionRequest request) =>
      Site.unipus.permits(request.origin) &&
      request.origin.host == 'ucontent.unipus.cn' &&
      request.resources.length == 1 &&
      request.resources.single == PermissionResourceType.MICROPHONE;

  void _cancelMicrophoneRequest() {
    _microphoneRequest = null;
    final prompt = _microphonePrompt;
    _microphonePrompt = null;
    if (prompt != null && prompt.isActive) {
      prompt.navigator?.removeRoute(prompt);
    }
  }

  Future<PermissionResponse> _requestPermission(
    InAppWebViewController browser,
    PermissionRequest request,
  ) async {
    final denied = PermissionResponse(
      resources: request.resources,
      action: PermissionResponseAction.DENY,
    );
    bool visibleExercise() =>
        mounted &&
        identical(controller?.platform, browser.platform) &&
        !loading &&
        _isUnipusExercise(currentPage) &&
        ModalRoute.of(context)?.isCurrent == true &&
        switch (WidgetsBinding.instance.lifecycleState) {
          AppLifecycleState.hidden ||
          AppLifecycleState.paused ||
          AppLifecycleState.detached => false,
          _ => true,
        };
    if (!_isUnipusMicrophone(request) ||
        !visibleExercise() ||
        _microphoneRequest != null) {
      return denied;
    }
    final token = Object();
    final page = currentPage;
    Future<bool> stillCurrent() async =>
        _microphoneRequest == token &&
        visibleExercise() &&
        (await browser.getUrl())?.uriValue == page &&
        _microphoneRequest == token &&
        visibleExercise();
    _microphoneRequest = token;
    try {
      if (!await stillCurrent() || !mounted) return denied;
      final prompt = DialogRoute<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('允许 U校园使用麦克风？'),
          content: const Text('录音由当前原站练习处理，用于跟读作答。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('拒绝'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('允许麦克风'),
            ),
          ],
        ),
      );
      _microphonePrompt = prompt;
      final accepted = await Navigator.of(context).push(prompt);
      if (accepted != true || !await stillCurrent()) return denied;
      if (Platform.isAndroid) {
        final granted = await _webViewChannel.invokeMethod<bool>(
          'requestMicrophonePermission',
        );
        if (granted != true) {
          if (await stillCurrent()) feedback('请在系统设置中允许学习台使用麦克风，再回到原站跟读。');
          return denied;
        }
        if (!await stillCurrent()) return denied;
      }
      return PermissionResponse(
        resources: [PermissionResourceType.MICROPHONE],
        action: PermissionResponseAction.GRANT,
      );
    } catch (_) {
      return denied;
    } finally {
      if (_microphoneRequest == token) {
        _microphoneRequest = null;
        _microphonePrompt = null;
      }
    }
  }

  bool _keepsClassvivaDrafts(Uri? page) {
    final draftPage = classvivaDraftPage;
    if (page == null || draftPage == null || !_isClassvivaPage(page)) {
      return false;
    }
    if (page.path == _classvivaProcess) return true;
    if (page.path != _classvivaAttempt && page.path != _classvivaSummary) {
      return false;
    }
    final attempt = draftPage.queryParameters['attempt'];
    return page.removeFragment() == draftPage ||
        (attempt != null &&
            attempt.isNotEmpty &&
            page.queryParameters['attempt'] == attempt);
  }

  void _forgetClassvivaDraftsOutside(Uri? page) {
    if (classvivaDraftPage == null || _keepsClassvivaDrafts(page)) return;
    classvivaDrafts.clear();
    classvivaEdits = [];
    classvivaDraftPage = null;
  }

  bool get canCopyDrafts =>
      !loading &&
      !classvivaSaveForbidden &&
      classvivaDrafts.isNotEmpty &&
      _keepsClassvivaDrafts(currentPage);

  bool get canUndoDrafts =>
      !loading &&
      !classvivaSaveForbidden &&
      classvivaEdits.isNotEmpty &&
      currentPage?.removeFragment() == classvivaDraftPage;

  bool get canGoBack => !classvivaSaveForbidden || classvivaReturnPage != null;

  Future<void> _showBrowserActions(BuildContext anchor) async {
    if (classvivaDraftPage != null && !classvivaSaveForbidden) {
      final page = (await controller?.getUrl())?.uriValue;
      if (!mounted || !anchor.mounted) return;
      if (page != null && widget.site.permits(page) && page != currentPage) {
        setState(() {
          currentPage = page;
          _forgetClassvivaDraftsOutside(page);
        });
      }
    }
    final button = anchor.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(anchor).overlay!.context.findRenderObject()! as RenderBox;
    final menu = await showMenu<_BrowserAction>(
      context: anchor,
      position: RelativeRect.fromSize(
        button.localToGlobal(Offset.zero, ancestor: overlay) & button.size,
        overlay.size,
      ),
      items: [
        if (canUndoDrafts)
          PopupMenuItem(
            value: _BrowserAction.undoDrafts,
            enabled: !busy,
            child: const Text('撤销上次 AI 填入'),
          ),
        if (canCopyDrafts)
          const PopupMenuItem(
            value: _BrowserAction.copyDrafts,
            child: Text('复制 AI 草稿'),
          ),
        PopupMenuItem(
          value: _BrowserAction.back,
          enabled: canGoBack,
          child: const Text('上一网页'),
        ),
        PopupMenuItem(
          value: _BrowserAction.reload,
          enabled: !classvivaSaveForbidden,
          child: const Text('重新载入网页'),
        ),
      ],
    );
    if (!mounted) return;
    switch (menu) {
      case _BrowserAction.back:
        await _goBack();
      case _BrowserAction.reload:
        await controller?.reload();
      case _BrowserAction.copyDrafts:
        await _copyClassvivaDrafts();
      case _BrowserAction.undoDrafts:
        await _undoClassvivaEdits();
      case null:
        break;
    }
  }

  Future<void> _goBack() async {
    final browser = controller;
    if (browser == null) return;
    if (!classvivaSaveForbidden) {
      await browser.goBack();
      return;
    }
    final page = classvivaReturnPage;
    if (page == null) return;
    pendingAndroidHttpError = null;
    try {
      await browser.loadUrl(
        urlRequest: URLRequest(url: WebUri('$page'), method: 'GET'),
      );
    } catch (_) {
      feedback('无法打开测验页，请检查网络连接后重试。');
    }
  }

  Future<void> _fillLogin() async {
    final browser = controller;
    if (browser == null) return;
    try {
      final result = await _login.fill(widget.site, browser);
      feedback(result ? '账号已填入，请在原站完成登录。' : '请先保存账号密码，并打开该平台的密码登录表单。');
    } catch (_) {
      feedback('无法读取保存的账号或填入当前页面。');
    }
  }

  Future<void> _automaticLogin(InAppWebViewController browser, Uri? url) async {
    if (!mounted ||
        url == null ||
        signingIn ||
        automaticLoginStopped ||
        !isLoginUrl(widget.site, url)) {
      return;
    }
    setState(() => signingIn = true);
    final result = await _login.ensure(widget.site, browser: browser);
    if (!mounted) return;
    if (result.success && !isLoginUrl(widget.site, widget.entry)) {
      final current = (await browser.getUrl())?.uriValue;
      if (current?.removeFragment() != _entry.removeFragment()) {
        selectedCard = false;
        requestedAnswers = false;
        await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$_entry')));
      }
    }
    if (!mounted) return;
    setState(() {
      signingIn = false;
      if (!result.success && !result.disabled) error = result.message;
    });
  }

  Future<void> _openUnipusUnit(
    InAppWebViewController browser,
    WebUri? url,
  ) async {
    final unit = _unipusUnit;
    final page = url?.uriValue;
    if (unit == null ||
        selectedUnipusUnit ||
        page == null ||
        !Site.unipus.permits(page) ||
        page.host != _entry.host ||
        page.path != _entry.path) {
      return;
    }
    final generation = pageGeneration;
    for (var retry = 0; retry < 40 && mounted; retry++) {
      if (generation != pageGeneration || selectedUnipusUnit) return;
      try {
        if (await unipusTab(browser, unit, select: true) != null) {
          selectedUnipusUnit = true;
          return;
        }
      } catch (_) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (mounted && generation == pageGeneration) {
      feedback('已打开教材目录，请在原站选择对应单元。');
    }
  }

  Future<void> _openChapterCard(
    InAppWebViewController browser,
    WebUri? url,
  ) async {
    final card = int.tryParse(
      widget.entry.fragment.replaceFirst('chapter-card-', ''),
    );
    if (widget.site != Site.chaoxing ||
        card == null ||
        url?.path != '/mycourse/studentstudy' ||
        url?.host != widget.entry.host ||
        url?.queryParameters['chapterId'] !=
            widget.entry.queryParameters['chapterId'] ||
        selectedCard) {
      return;
    }
    for (var retry = 0; retry < 32 && mounted && !selectedCard; retry++) {
      try {
        final result = await browser.evaluateJavascript(
          source:
              '''
          (() => {
            if (location.origin !== ${jsonEncode(widget.entry.origin)} ||
                location.pathname !== '/mycourse/studentstudy' ||
                new URLSearchParams(location.search).get('chapterId') !==
                  ${jsonEncode(widget.entry.queryParameters['chapterId'])}) return 0;
            const card = document.getElementById('dct$card');
            if (!card) return 0;
            if (!card.classList.contains('active')) card.click();
            return 1;
          })()
        ''',
        );
        if (parseWebValue(result) == 1) {
          selectedCard = true;
          return;
        }
      } catch (_) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  Future<void> _openChapterQuiz(InAppWebViewController browser) async {
    if (widget.site != Site.chaoxing ||
        widget.targetQuizKey == null ||
        requestedAnswers) {
      return;
    }
    final generation = pageGeneration;
    for (var retry = 0; retry < 40 && mounted && !requestedAnswers; retry++) {
      if (generation != pageGeneration) return;
      try {
        final located = await _operate(browser, {'operation': 'locateQuiz'});
        if (located == true) {
          if (!mounted || generation != pageGeneration) return;
          requestedAnswers = true;
          if (widget.readPublishedAnswers) {
            await _publishedAnswers(currentPage: false);
          }
          return;
        }
      } catch (_) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (mounted && generation == pageGeneration && !requestedAnswers) {
      feedback('对应测验尚未加载完成，请在当前章节内找到该测验。');
    }
  }

  Future<void> _openMaterials(String courseId) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => MaterialsPage(
        library: widget.store.materials,
        courseId: courseId,
        courseTitle: courseId == materialCourseOnPage(widget.entry)
            ? widget.courseTitle
            : null,
      ),
    ),
  );

  String _chapterTitle(Map row) =>
      row['courseId'] == materialCourseOnPage(widget.entry) &&
          row['chapterId'] == widget.entry.queryParameters['chapterId']
      ? widget.chapterTitle ?? ''
      : '';

  Future<Uint8List?> _captureQuestion(InAppWebViewController browser) async {
    if (Platform.isAndroid) {
      return _webViewChannel.invokeMethod<Uint8List>('copyVisibleWebView');
    }
    return browser.takeScreenshot();
  }

  Future<Uint8List?> _readQuestionResource(
    InAppWebViewController browser,
    String source,
  ) async {
    final result = await browser.callDevToolsProtocolMethod(
      methodName: 'Page.getResourceTree',
    );
    if (result is! Map || result['frameTree'] is! Map) return null;
    var visited = 0;
    Future<Uint8List?> read(Map tree) async {
      if (++visited > 32) return null;
      final resources = tree['resources'] as List? ?? const [];
      if (resources.whereType<Map>().any((row) => row['url'] == source)) {
        final content = await browser.callDevToolsProtocolMethod(
          methodName: 'Page.getResourceContent',
          parameters: {'frameId': (tree['frame'] as Map)['id'], 'url': source},
        );
        if (content is Map &&
            content['base64Encoded'] == true &&
            content['content'] is String) {
          final encoded = content['content'] as String;
          if (encoded.length <= 16000000) return base64Decode(encoded);
        }
      }
      for (final child
          in (tree['childFrames'] as List? ?? []).whereType<Map>()) {
        final bytes = await read(child);
        if (bytes != null) return bytes;
      }
      return null;
    }

    return read(result['frameTree'] as Map);
  }

  Future<Object?> _operate(
    InAppWebViewController browser,
    Map<String, Object?> arguments, {
    bool currentPage = false,
  }) async {
    final generation = pageGeneration;
    final script = await _answerScript;
    final payload = jsonEncode({
      ...arguments,
      'site': widget.site.name,
      if (!currentPage && widget.targetQuizKey != null)
        'targetQuizKey': widget.targetQuizKey,
    });
    if (widget.site == Site.unipus &&
        (arguments['operation'] == 'collect' ||
            arguments['operation'] == 'fill')) {
      if (!mounted || loading || generation != pageGeneration) return null;
      final cancelled = Completer<Object?>();
      _unipusPageOperation = cancelled;
      try {
        return await Future.any([
          browser
              .callAsyncJavaScript(
                functionBody: 'return await ($script)($payload);',
              )
              .then((result) => parseWebValue(result?.value)),
          cancelled.future,
        ]);
      } finally {
        if (_unipusPageOperation == cancelled) _unipusPageOperation = null;
      }
    }
    return parseWebValue(
      await browser.evaluateJavascript(source: '($script)($payload)'),
    );
  }

  Future<void> _checkMath() async {
    final browser = controller;
    if (browser == null || busy) return;
    final generation = pageGeneration;
    var repairs = const <String, _MathCheck>{};
    setState(() => busy = true);
    try {
      final script = await _answerScript;
      final response = await browser
          .callAsyncJavaScript(
            functionBody:
                'return await ($script)({operation:"nativePreview",site:"classviva"});',
          )
          .timeout(const Duration(seconds: 15));
      if (!mounted || generation != pageGeneration) return;
      final result = parseWebValue(response?.value);
      if (response?.error != null) {
        feedback('无法启动原站预览。');
        return;
      }
      final rows = [
        if (result is List)
          for (final row in result.whereType<Map>()) _MathCheck(row),
      ];
      if (rows.isEmpty) {
        feedback('当前没有可检查的表达式。请先填写答案。');
        return;
      }
      final failed = {
        for (final row in rows)
          if (row.status == 'failed') row.id: row,
      };
      final retry = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('原站表达式预览'),
          content: SizedBox(
            width: 530,
            child: ListView(
              shrinkWrap: true,
              children: [
                const Text('预览用于检查表达式格式，作业评分以原站批阅为准。'),
                for (final row in rows)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${row.label} · ${switch (row.status) {
                        'passed' => '预览通过',
                        'failed' => '原站报错',
                        _ => '待核对',
                      }}',
                    ),
                    subtitle: SelectableText('${row.value}\n${row.detail}'),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('返回题页'),
            ),
            if (failed.isNotEmpty)
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text('重试失败项（${failed.length}）'),
              ),
          ],
        ),
      );
      if (retry == true) repairs = failed;
    } catch (_) {
      feedback('无法启动原站预览。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted && generation == pageGeneration && repairs.isNotEmpty) {
      await _answer(repairs: repairs);
    }
  }

  Future<void> _applyPreview(
    InAppWebViewController browser,
    AnswerPreview preview,
    int generation, {
    bool currentPage = false,
  }) async {
    if (!mounted) return;
    if (generation != pageGeneration) {
      feedback('页面已切换，请在当前题页重新生成答案。');
      return;
    }
    final dialog = DialogRoute<Object>(
      context: context,
      builder: (_) => _AnswerReview(preview),
    );
    _answerReview = dialog;
    final accepted = await Navigator.of(context).push(dialog);
    if (_answerReview == dialog) _answerReview = null;
    if (!mounted || generation != pageGeneration) return;
    if (accepted is _EvidencePlayback) {
      if (generation == pageGeneration) {
        final status = await _playEvidence(browser, accepted, generation);
        if (!mounted || generation != pageGeneration) return;
        setState(() {
          playbackStatus = status;
          resumeAnswerReview = () async {
            if (busy || generation != pageGeneration) return;
            final request = _beginAnswer();
            try {
              await _applyPreview(
                browser,
                preview,
                generation,
                currentPage: currentPage,
              );
            } finally {
              _finishAnswer(request);
            }
          };
        });
      }
      return;
    }
    if (accepted != true) return;
    if (generation != pageGeneration) {
      feedback('页面已切换，请在当前题页重新生成答案。');
      return;
    }
    if (preview.answers.any((draft) => draft.blank.clips.isNotEmpty)) {
      await _prepareQuestionMedia(browser);
      if (!mounted || generation != pageGeneration) return;
    }
    final classviva = widget.site == Site.classviva;
    final page = this.currentPage?.removeFragment();
    final result = await _operate(browser, {
      'operation': 'fill',
      'answers': preview.answers.map((draft) => draft.toJson()).toList(),
      if (classviva) 'reportFilled': true,
    }, currentPage: currentPage);
    if (!mounted || generation != pageGeneration) return;
    if (widget.site == Site.unipus) {
      await _reportUnipusFill(preview, result);
      return;
    }
    final changes = <String, String>{
      if (result is List)
        for (final row in result.whereType<Map>())
          if (row['id'] case final String id)
            if (row['previous'] case final String previous) id: previous,
    };
    if (classviva &&
        changes.isNotEmpty &&
        _isClassvivaPage(page) &&
        page?.path == _classvivaAttempt) {
      if (!_keepsClassvivaDrafts(page)) classvivaDrafts.clear();
      classvivaDraftPage = page;
      setState(() {
        classvivaEdits = [
          for (final draft in preview.answers)
            if (changes[draft.blank.id] case final previous?)
              (
                draft: draft,
                previous: previous,
                previousDraft: classvivaDrafts[draft.blank.id],
              ),
        ];
        for (final edit in classvivaEdits) {
          classvivaDrafts[edit.draft.blank.id] = edit.draft;
        }
      });
    }
    final filled = classviva
        ? changes.length
        : result is int
        ? result
        : 0;
    final hasChoices = preview.answers.any((answer) => answer.blank.isChoice);
    feedback(
      filled == 0
          ? (hasChoices
                ? '没有可写入的答案，题目、选项、作答次数或已有答案可能已变化。'
                : '没有可写入的空，题目、作答次数或已有答案可能已变化。')
          : classviva
          ? '已填入 $filled 个空。请核对后使用原站「保存答题」。'
          : hasChoices
          ? '已填入 $filled 项答案。${filled < preview.answers.length ? '其余题目或作答状态已变化。' : ''}请在原站检查并提交。'
          : '已填入 $filled 个空。请在原站检查并提交。',
    );
  }

  Future<void> _reportUnipusFill(AnswerPreview preview, Object? result) async {
    final rows = <String, Map>{
      if (result is List)
        for (final row in result.whereType<Map>())
          if (row['id'] case final String id) id: row,
    };
    final filled = rows.values.where((row) => row['complete'] == true).length;
    final remaining = preview.answers.length - filled;
    final partial = [
      for (final draft in preview.answers)
        if (rows[draft.blank.id] case final Map row
            when row['complete'] == false)
          (draft, row),
    ];
    if (partial.isEmpty) {
      feedback(
        filled == 0
            ? '原站未确认填入答案。请检查当前任务、已有答案和可用选项。'
            : '已确认填入 $filled 项。${remaining > 0 ? '另有 $remaining 项待核对。' : ''}请在原站核对并提交。',
      );
      return;
    }
    final dialog = DialogRoute<Object>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('多选题部分填入'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('已完整填入 $filled 项，另有 $remaining 项待核对。请在原站检查后提交。'),
              for (final (draft, row) in partial)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(draft.blank.label),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('原站已确认选中'),
                      for (final option in draft.chosenOptions)
                        if ((row['confirmed'] as List).contains(option.key))
                          Text(option.text),
                      if ((row['pending'] as List).isNotEmpty) ...[
                        const Text('待核对选项'),
                        for (final option in draft.chosenOptions)
                          if ((row['pending'] as List).contains(option.key))
                            Text(option.text),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    _answerReview = dialog;
    await Navigator.of(context).push(dialog);
    if (_answerReview == dialog) _answerReview = null;
  }

  Future<void> _undoClassvivaEdits() async {
    final browser = controller;
    if (browser == null ||
        busy ||
        classvivaEdits.isEmpty ||
        currentPage?.removeFragment() != classvivaDraftPage) {
      return;
    }
    final generation = pageGeneration;
    final edits = classvivaEdits;
    setState(() => busy = true);
    try {
      final result = await _operate(browser, {
        'operation': 'undoFill',
        'reportFilled': true,
        'answers': [
          for (final edit in edits)
            {
              ...edit.draft.toJson(),
              'value': edit.previous,
              'previousValue': edit.draft.value,
            },
        ],
      });
      if (!mounted || generation != pageGeneration) return;
      final restored = result is List
          ? result.whereType<Map>().map((row) => row['id']).toSet()
          : const <Object>{};
      for (final edit in edits.where(
        (edit) => restored.contains(edit.draft.blank.id),
      )) {
        final id = edit.draft.blank.id;
        final previousDraft = edit.previousDraft;
        if (previousDraft != null && previousDraft.value == edit.previous) {
          classvivaDrafts[id] = previousDraft;
        } else {
          classvivaDrafts.remove(id);
        }
      }
      setState(() => classvivaEdits = []);
      feedback(
        restored.isEmpty
            ? '答案已变化，没有执行撤销。'
            : '已撤销 ${restored.length} 个空。${restored.length < edits.length ? '已保留后来修改的内容。' : ''}',
      );
    } catch (_) {
      feedback('无法撤销本次填入。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _copyClassvivaDrafts() async {
    final page = (await controller?.getUrl())?.uriValue;
    if (!mounted || !_keepsClassvivaDrafts(page ?? classvivaReturnPage)) return;
    final text = classvivaDrafts.values
        .map((draft) => '${draft.blank.label}  ${draft.value}')
        .join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    feedback('已复制本次 AI 填入的答案。');
  }

  Future<void> _publishedAnswers({bool currentPage = true}) async {
    final browser = controller;
    if (browser == null || busy) return;
    final generation = pageGeneration;
    setState(() => busy = true);
    try {
      final result = await _operate(browser, {
        'operation': 'review',
      }, currentPage: currentPage);
      final reviews = [
        if (result is List)
          for (final row in result.whereType<Map>())
            if (PublishedReview.fromJson(row) case final PublishedReview review)
              review,
      ];
      if (reviews.isEmpty) {
        feedback('尚未读到对应的章节测验。请打开该测验所在的章节标签，等待题目或批阅结果加载后重试。');
        return;
      }
      final library = PublishedReviewLibrary(widget.store.directory);
      final graded = reviews.where(
        (review) =>
            review.questions.isNotEmpty || review.progress.lastAttempt != null,
      );
      if (graded.isNotEmpty) await library.remember(graded);
      final saved = await library.load();
      final collected = await _operate(browser, {
        'operation': 'collect',
        'includeFilled': true,
      }, currentPage: currentPage);
      final blanks = [
        if (collected is List)
          for (final row in collected.whereType<Map>())
            Blank.fromJson(
              Map<String, dynamic>.from(row),
              chapter: _chapterTitle(row),
            ),
      ];
      if (!mounted || generation != pageGeneration) return;
      setState(() {
        chapterStatus = reviews
            .map(
              (review) =>
                  (review.progress.lastAttempt != null ||
                              review.progress.remaining != null
                          ? review.progress
                          : saved[review.quizKey]?.progress ??
                                const ChapterProgress())
                      .label,
            )
            .join('\n');
      });
      if (blanks.isNotEmpty) {
        final preview = publishedAnswers(blanks, saved);
        if (preview.answers.isNotEmpty) {
          await _applyPreview(
            browser,
            preview,
            generation,
            currentPage: currentPage,
          );
          return;
        }
      }
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('公布答案与作答次数'),
          content: SizedBox(
            width: 510,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final review in reviews) ...[
                    Text(
                      review.title,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Text(review.progress.label),
                    const SizedBox(height: 8),
                    if ((saved[review.quizKey]?.blankCount ?? 0) > 0)
                      Text(
                        '已在本机保存 ${saved[review.quizKey]!.blankCount} 个空的公布答案。',
                      ),
                    if ((saved[review.quizKey]?.choiceCount ?? 0) > 0)
                      Text(
                        '已在本机保存 ${saved[review.quizKey]!.choiceCount} 道选择或判断题的公布答案。',
                      ),
                    const SizedBox(height: 8),
                    if (saved[review.quizKey]?.questions.isNotEmpty != true)
                      const Text(
                        '此测验尚未显示可读取的正确答案。若已经提交，请在原站打开「查看作答记录」中的批阅结果后重试。'
                        '提交后是否公开答案由课程设置决定；每次提交或重做都请留意最多 5 次（含首次）的限制。',
                      ),
                    if (saved[review.quizKey] case final PublishedReview cached)
                      for (final (index, question)
                          in cached.questions.indexed) ...[
                        if (cached.questions.length > 1)
                          Text('第 ${index + 1} 题'),
                        for (final entry in question.answers.entries)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text('第 ${entry.key} 空'),
                            subtitle: SelectableText(entry.value.join('；')),
                          ),
                        if (question.choice case final choice?)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('公布选项'),
                            subtitle: SelectableText(choice.text),
                          ),
                      ],
                    const SizedBox(height: 8),
                    Text(
                      review.progress.exhausted
                          ? '已达到已知作答上限。'
                          : review.progress.retryAvailable
                          ? '原站当前提供重做入口。点击原站「重做」后，再点「获取答案」核对并填入。'
                          : '当前未读到可用的重做入口。能否重做以原站显示为准。',
                    ),
                    const SizedBox(height: 16),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('返回题页'),
            ),
          ],
        ),
      );
    } catch (_) {
      feedback('无法读取或保存批阅答案，请检查当前题页后重试。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String> _playEvidence(
    InAppWebViewController browser,
    _EvidencePlayback request,
    int generation,
  ) async {
    try {
      await _prepareQuestionMedia(browser);
      final script = await _answerScript;
      if (!mounted || generation != pageGeneration) return '';
      final (draft: draft, citation: citation, replay: replay) = request;
      final segment = citation.segment;
      final args = jsonEncode({
        'operation': 'seekMedia',
        'site': widget.site.name,
        'playback': {
          'id': draft.blank.id,
          'prompt': draft.blank.prompt,
          'mediaKey': draft.blank.mediaKey,
          'clip': citation.clipNumber,
          'start': segment.start,
          if (replay) 'end': segment.end,
        },
      });
      final response = await browser
          .callAsyncJavaScript(
            functionBody:
                'return await ($script)($args, $questionMediaPlaybackScript);',
          )
          .timeout(const Duration(seconds: 5));
      return switch (parseWebValue(response?.value)) {
        'playing' => '正在重播 ${segment.time} 的对白。',
        'located' => '已定位到 ${segment.time}。',
        'manual' => '已定位到 ${segment.time}，请点击原播放器播放。',
        _ => '原播放器暂时无法定位到这条对白。',
      };
    } catch (_) {
      return '原播放器暂时无法定位到这条对白。';
    }
  }

  Future<void> _prepareQuestionMedia(InAppWebViewController browser) async {
    if (widget.site != Site.chaoxing) return;
    try {
      final script = await _answerScript;
      await browser
          .callAsyncJavaScript(
            functionBody:
                'return await ($script)({operation: "prepareMedia", site: "chaoxing"});',
          )
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // Inline media can still be collected if probing other frames fails.
    }
  }

  Future<MediaResource?> _downloadQuestionMedia(
    Uri uri,
    Uri? referrer,
    int limit,
  ) async {
    if (widget.interceptRequest case final intercept?) {
      final response = await intercept(
        WebResourceRequest(
          url: WebUri('$uri'),
          method: 'GET',
          isForMainFrame: false,
        ),
      );
      final bytes = response?.data;
      if (response?.statusCode != 200 ||
          bytes == null ||
          bytes.length > limit) {
        return null;
      }
      return (bytes: bytes, mimeType: response?.contentType);
    }
    return readSchoolMedia(
      uri,
      referrer,
      limit,
      userAgent: schoolUserAgent,
      cookies: widget.session?.cookies,
    );
  }

  Future<Map<String, String>> _collectTranscripts(
    Iterable<QuestionMedia> clips,
    AiSettings? settings,
    int generation,
  ) async {
    final errors = <String, String>{};
    final needed = <String, QuestionMedia>{
      for (final clip in clips)
        if (!questionTranscripts.containsKey(clip.key)) clip.key: clip,
    };
    if (needed.isEmpty || !mounted || generation != pageGeneration) {
      return errors;
    }
    setState(() => transcribing = true);
    try {
      for (final entry in needed.entries) {
        if (!mounted || generation != pageGeneration) break;
        try {
          final transcript = await transcribeQuestionMedia(
            entry.value,
            read: _downloadQuestionMedia,
            baseUrl: settings?.baseUrl ?? '',
            apiKey: settings?.apiKey ?? '',
            settings: settings?.transcription,
            isCurrent: () => mounted && generation == pageGeneration,
          );
          if (mounted && generation == pageGeneration) {
            questionTranscripts[entry.key] = transcript;
          }
        } on TranscriptionProblem catch (problem) {
          errors[entry.key] = problem.message;
        } catch (_) {
          errors[entry.key] = '无法读取此片段或连接转写服务。';
        }
      }
    } finally {
      if (mounted && generation == pageGeneration) {
        setState(() => transcribing = false);
      }
    }
    return errors;
  }

  Future<void> _showQuestionTranscripts() async {
    final browser = controller;
    if (browser == null || busy || loading) return;
    final generation = pageGeneration;
    setState(() => busy = true);
    try {
      final settings = await widget.store.aiSettings();
      await _prepareQuestionMedia(browser);
      if (!mounted || generation != pageGeneration) return;
      final data = await _operate(browser, {
        'operation': 'media',
      }, currentPage: true);
      final entries = [
        if (data is List)
          for (final row in data.whereType<Map>())
            for (final (index, clip)
                in (row['clips'] as List)
                    .whereType<Map>()
                    .map(QuestionMedia.fromJson)
                    .indexed)
              (
                label: "${row['label']} · ${clip.kind} ${index + 1}",
                clip: clip,
              ),
      ];
      if (entries.isEmpty) {
        feedback('当前题页未发现音视频，请等原站题目加载完成后重试。');
        return;
      }
      final errors = await _collectTranscripts(
        entries.map((entry) => entry.clip),
        settings,
        generation,
      );
      if (!mounted || generation != pageGeneration) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('题目转写'),
          content: SizedBox(
            width: 530,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final entry in entries) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(entry.label),
                    subtitle: switch (questionTranscripts[entry.clip.key]) {
                      final transcript? => _TranscriptText(transcript),
                      null => Text(errors[entry.clip.key] ?? '转写未完成。'),
                    },
                  ),
                  if (entry != entries.last) const Divider(),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    } catch (_) {
      feedback('无法读取当前题目的音视频。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _answer({Map<String, _MathCheck> repairs = const {}}) async {
    final browser = controller;
    if (browser == null || busy) return;
    final generation = pageGeneration;
    final request = _beginAnswer();
    bool active() => mounted && generation == pageGeneration;
    try {
      final settings = await widget.store.aiSettings();
      if (!active()) return;
      if (settings == null) {
        feedback('请先在应用的 AI 配置页保存服务地址和模型。');
        return;
      }
      Future<Object?> operate(Map<String, Object?> arguments) =>
          _operate(browser, arguments, currentPage: true);
      await _prepareQuestionMedia(browser);
      if (!active()) return;
      final values = await operate({
        'operation': 'collect',
        if (repairs.isNotEmpty) ...{
          'includeFilled': true,
          'fieldIds': repairs.keys.toList(),
        },
      });
      if (!active()) return;
      final collected = values is List
          ? values
                .whereType<Map>()
                .map(
                  (row) => Blank.fromJson(
                    Map<String, dynamic>.from(row),
                    chapter: _chapterTitle(row),
                  ),
                )
                .toList()
          : <Blank>[];
      final blanks = repairs.isEmpty
          ? collected
          : collected
                .where((blank) => repairs[blank.id]?.matches(blank) == true)
                .toList();
      if (blanks.isEmpty) {
        if (repairs.isNotEmpty) {
          feedback('待修正的输入已变化，请重新检查表达式。');
          return;
        }
        final pageStatus = await operate({'operation': 'status'});
        if (!active()) return;
        final status = switch (pageStatus) {
          final List rows when rows.isNotEmpty => rows.first,
          final Map row => row,
          _ => null,
        };
        if (status is Map && status['review'] == true) {
          feedback('当前是已提交的批阅/回看页，原站没有可编辑输入框。若教师允许重做，请先在原站点「重做」再生成答案。');
        } else if (status is Map && status['filled'] == true) {
          feedback('当前支持的答题框已全部填写，已保留你的答案。');
        } else if (status is Map && status['optional'] == true) {
          feedback('当前练习标为非必修。请在目录中选择带「必修」标记的任务。');
        } else if (status is Map && status['oral'] == true) {
          feedback('当前是录音练习，请在原站完成跟读。');
        } else if (status is Map && status['essay'] == true) {
          feedback('已识别简答题，但原站编辑器尚未就绪；请等题目加载完成后重试。');
        } else if (status is Map && status['editable'] == 0) {
          feedback('当前页面没有识别到可编辑答题框。请确认题目已完整加载。');
        } else {
          feedback('当前页面尚未填写、可处理的题为空，或答案已全部填好。请检查后重试。');
        }
        return;
      }
      final courseId = materialCourseOnPage(currentPage);
      final materials = <String, List<CourseMaterial>>{
        if (courseId != null &&
            blanks.any((blank) => blank.courseId == courseId))
          courseId: await widget.store.materials.load(courseId),
      };
      if (!active()) return;
      final images = settings.vision
          ? await readQuestionImages(
              blanks,
              operate: operate,
              screenshot: () => _captureQuestion(browser),
              readResource: Platform.isWindows
                  ? (source) => _readQuestionResource(browser, source)
                  : null,
            )
          : const <String, String>{};
      if (!active()) return;
      final mediaErrors = await _collectTranscripts(
        blanks.expand((blank) => blank.clips),
        settings,
        generation,
      );
      if (!active()) return;
      final preview = await draftAnswers(
        settings,
        widget.site,
        blanks,
        images: images,
        materials: materials,
        transcripts: questionTranscripts,
        mediaErrors: mediaErrors,
        cancellation: request,
        expressionErrors: {
          for (final blank in blanks)
            if (repairs[blank.id] case final repair?) blank.id: repair.detail,
        },
      );
      if (!active()) return;
      await _applyPreview(browser, preview, generation, currentPage: true);
    } on AiProblem catch (problem) {
      if (active()) feedback(problem.message);
    } catch (_) {
      if (active()) feedback('无法生成答案，请检查当前题目或 AI 服务连接。');
    } finally {
      _finishAnswer(request);
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 540;
    final unipusExercise = _isUnipusExercise(currentPage);
    final supportsAi =
        widget.site == Site.classviva ||
        widget.site == Site.chaoxing ||
        unipusExercise;
    final courseId = widget.site == Site.chaoxing
        ? materialCourseOnPage(currentPage)
        : null;
    final canCheckMath =
        _isClassvivaPage(currentPage) && currentPage?.path == _classvivaAttempt;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '返回学习台',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.site.title, style: const TextStyle(fontSize: 18)),
            if (currentPage != null)
              Text(
                chapterStatus ??
                    '${currentPage!.host}${widget.site == Site.chaoxing ? ' · 最多 5 次（含首次）' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '填入已保存的登录信息',
            icon: const Icon(Icons.key_outlined),
            onPressed: loading ? null : _fillLogin,
          ),
          if (courseId != null)
            IconButton(
              tooltip: '课程资料',
              icon: const Icon(Icons.menu_book_outlined),
              onPressed: loading || busy
                  ? null
                  : () => _openMaterials(courseId),
            ),
          if (widget.site == Site.chaoxing || unipusExercise)
            IconButton(
              tooltip: '题目转写',
              icon: const Icon(Icons.subtitles_outlined),
              onPressed: loading || busy ? null : _showQuestionTranscripts,
            ),
          if (canCheckMath)
            IconButton(
              tooltip: '检查表达式',
              icon: const Icon(Icons.fact_check_outlined),
              onPressed: loading || busy ? null : _checkMath,
            ),
          if (widget.site == Site.chaoxing)
            if (!compact)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Tooltip(
                  message: '获取答案',
                  child: OutlinedButton.icon(
                    onPressed: loading || busy ? null : _publishedAnswers,
                    icon: const Icon(
                      Icons.assignment_turned_in_outlined,
                      size: 17,
                    ),
                    label: const Text('获取答案'),
                  ),
                ),
              )
            else
              IconButton(
                tooltip: '获取答案',
                icon: const Icon(Icons.assignment_turned_in_outlined),
                onPressed: loading || busy ? null : _publishedAnswers,
              ),
          if (!compact) ...[
            if (canUndoDrafts)
              IconButton(
                tooltip: '撤销上次 AI 填入',
                icon: const Icon(Icons.undo_rounded),
                onPressed: busy ? null : _undoClassvivaEdits,
              ),
            if (canCopyDrafts)
              IconButton(
                tooltip: '复制 AI 草稿',
                icon: const Icon(Icons.copy_outlined),
                onPressed: _copyClassvivaDrafts,
              ),
            IconButton(
              tooltip: '上一网页',
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: canGoBack ? _goBack : null,
            ),
            IconButton(
              tooltip: '重新载入网页',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: classvivaSaveForbidden
                  ? null
                  : () => controller?.reload(),
            ),
          ],
          if (supportsAi && !compact)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.tonalIcon(
                onPressed: loading || busy ? null : _answer,
                icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                label: Text(
                  transcribing
                      ? '转写中'
                      : busy
                      ? '处理中'
                      : 'AI 填答',
                ),
              ),
            ),
          if (supportsAi && compact)
            IconButton(
              tooltip: transcribing
                  ? '正在转写音视频'
                  : busy
                  ? '正在处理答案'
                  : 'AI 填答',
              icon: const Icon(Icons.auto_awesome_rounded),
              onPressed: loading || busy ? null : _answer,
            ),
          if (compact)
            Builder(
              builder: (anchor) => IconButton(
                tooltip: '网页操作',
                icon: const Icon(Icons.more_vert),
                onPressed: () => _showBrowserActions(anchor),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (loading || signingIn || transcribing)
              LinearProgressIndicator(
                minHeight: 2,
                semanticsLabel: transcribing ? '正在转写题目音视频' : null,
              ),
            if (classvivaSaveForbidden)
              MaterialBanner(
                content: Text(
                  'Classviva 在${classvivaFailureStage ?? '处理作答'}时返回 HTTP 403。请回到测验页核对原站的作答状态。',
                ),
                actions: [
                  if (classvivaDrafts.isNotEmpty)
                    TextButton(
                      onPressed: _copyClassvivaDrafts,
                      child: const Text('复制填入的答案'),
                    ),
                  TextButton(
                    onPressed: classvivaReturnPage == null
                        ? () => Navigator.pop(context)
                        : _goBack,
                    child: Text(
                      classvivaReturnPage == null ? '返回学习台' : '回到测验页',
                    ),
                  ),
                ],
              )
            else if (error != null)
              MaterialBanner(
                content: Text(error!),
                actions: [
                  TextButton(
                    onPressed: () => setState(() => error = null),
                    child: const Text('关闭'),
                  ),
                ],
              ),
            if (resumeAnswerReview != null)
              MaterialBanner(
                content: Text(playbackStatus ?? ''),
                actions: [
                  TextButton(
                    onPressed: resumeAnswerReview,
                    child: const Text('回到核对'),
                  ),
                ],
              ),
            Expanded(
              child: InAppWebView(
                webViewEnvironment:
                    widget.session?.environment ?? widget.environment,
                initialUrlRequest: URLRequest(url: WebUri('$_entry')),
                initialUserScripts:
                    widget.site == Site.chaoxing || widget.site == Site.unipus
                    ? UnmodifiableListView([
                        UserScript(
                          source: widget.site == Site.chaoxing
                              ? questionMediaFrameScript
                              : unipusLessonScript,
                          injectionTime:
                              UserScriptInjectionTime.AT_DOCUMENT_START,
                          forMainFrameOnly: false,
                        ),
                      ])
                    : null,
                initialSettings: InAppWebViewSettings(
                  userAgent: schoolUserAgent,
                  useShouldOverrideUrlLoading: true,
                  useShouldInterceptRequest: widget.interceptRequest != null,
                  useWideViewPort: true,
                  loadWithOverviewMode: true,
                  builtInZoomControls: true,
                  displayZoomControls: false,
                  allowFileAccess: false,
                  allowContentAccess: false,
                  saveFormData: false,
                  supportMultipleWindows: true,
                  mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                ),
                shouldInterceptRequest: widget.interceptRequest == null
                    ? null
                    : (_, request) => widget.interceptRequest!(request),
                onWebViewCreated: (created) {
                  controller = created;
                  if (widget.site == Site.unipus) {
                    created.addJavaScriptHandler(
                      handlerName: 'studyAlarmUnipusTaskChanged',
                      callback: (_) {
                        if (mounted &&
                            !loading &&
                            _isUnipusExercise(currentPage)) {
                          _invalidateAnswerPage();
                        }
                      },
                    );
                  }
                  widget.onBrowserCreated?.call(created);
                },
                onPermissionRequest: _requestPermission,
                onPermissionRequestCanceled: (_, request) {
                  if (_isUnipusMicrophone(request)) _cancelMicrophoneRequest();
                },
                onUpdateVisitedHistory: (_, url, _) {
                  final page = url?.uriValue;
                  if (!mounted) return;
                  if (widget.site == Site.unipus && page != currentPage) {
                    if (!loading) _invalidateAnswerPage();
                    setState(() => currentPage = page);
                    return;
                  }
                  if (!_isClassvivaPage(page)) return;
                  setState(() {
                    currentPage = page;
                    _forgetClassvivaDraftsOutside(page);
                  });
                },
                onLoadStart: (_, url) {
                  if (mounted) {
                    _invalidateAnswerPage();
                    if (RegExp(
                      r'logout|signout',
                      caseSensitive: false,
                    ).hasMatch(url?.path ?? '')) {
                      automaticLoginStopped = true;
                    }
                    setState(() {
                      currentPage = url?.uriValue;
                      loading = true;
                      error = null;
                      chapterStatus = null;
                    });
                  }
                },
                onLoadStop: (browser, url) async {
                  if (mounted) {
                    setState(() {
                      currentPage = url?.uriValue;
                      loading = false;
                      if (widget.site == Site.classviva) {
                        final page = currentPage;
                        // Android may report HTTP errors before onLoadStart, then
                        // finish the error document. Consume that response once.
                        classvivaSaveForbidden =
                            page != null && page == pendingAndroidHttpError;
                        pendingAndroidHttpError = null;
                        if (classvivaSaveForbidden) return;
                        switch (_isClassvivaPage(page) ? page!.path : null) {
                          case _classvivaAttempt || _classvivaSummary:
                            classvivaReturnPage = page;
                          case _classvivaProcess:
                            break;
                          default:
                            classvivaReturnPage = null;
                        }
                        _forgetClassvivaDraftsOutside(page);
                      }
                    });
                  }
                  if (classvivaSaveForbidden) return;
                  if (url != null && widget.site.permits(url)) {
                    await widget.session?.checkpoint(
                      current: url.uriValue,
                      site: widget.site,
                    );
                  }
                  await _automaticLogin(browser, url?.uriValue);
                  await _openChapterCard(browser, url);
                  await _openUnipusUnit(browser, url);
                  await _openChapterQuiz(browser);
                },
                onReceivedHttpError: (_, request, response) {
                  final url = request.url.uriValue;
                  if (mounted &&
                      _isClassvivaPage(url) &&
                      request.isForMainFrame == true &&
                      response.statusCode == 403 &&
                      (url.path == _classvivaProcess ||
                          url.path == _classvivaSummary)) {
                    setState(() {
                      classvivaSaveForbidden = true;
                      classvivaFailureStage = url.path == _classvivaSummary
                          ? '打开提交确认页'
                          : switch (classvivaReturnPage?.path) {
                              _classvivaSummary => '最终提交',
                              _classvivaAttempt => '保存答题',
                              _ => null,
                            };
                      if (Platform.isAndroid) pendingAndroidHttpError = url;
                      loading = false;
                    });
                  }
                },
                onReceivedError: (_, request, failure) {
                  if (mounted &&
                      request.isForMainFrame == true &&
                      failure.type != WebResourceErrorType.CONNECTION_ABORTED) {
                    setState(() {
                      loading = false;
                      error = '原站加载失败，请检查连接后重试。';
                    });
                  }
                },
                onCreateWindow: (browser, request) async {
                  final link = request.request.url;
                  if (link != null && widget.site.permits(link)) {
                    await browser.loadUrl(urlRequest: URLRequest(url: link));
                  }
                  return false;
                },
                shouldOverrideUrlLoading: (_, request) async {
                  final link = request.request.url;
                  if (request.isForMainFrame != true ||
                      (link != null && widget.site.permits(link))) {
                    return NavigationActionPolicy.ALLOW;
                  }
                  feedback('此链接不属于当前平台的访问范围。');
                  return NavigationActionPolicy.CANCEL;
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TranscriptText extends StatelessWidget {
  const _TranscriptText(this.transcript);
  final MediaTranscript transcript;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        [
          transcript.fromCaptions ? '原站字幕' : '语音转写',
          if (!transcript.hasSpeakers) '无说话人标记',
        ].join(' · '),
      ),
      SelectableText(transcript.text),
    ],
  );
}

class _SpokenEvidence extends StatelessWidget {
  const _SpokenEvidence({
    required this.citation,
    required this.onPlayback,
    this.clipLabel,
  });

  final TranscriptCitation citation;
  final String? clipLabel;
  final ValueChanged<bool> onPlayback;

  @override
  Widget build(BuildContext context) {
    final segment = citation.segment;
    final location = [
      clipLabel,
      segment.time,
      segment.speaker,
    ].nonNulls.join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            location.isEmpty ? '对白依据' : '对白依据 · $location',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          SelectableText(segment.text),
          if (segment.start != null)
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => onPlayback(false),
                  child: const Text('跳到原播放器'),
                ),
                if (segment.end != null)
                  TextButton.icon(
                    onPressed: () => onPlayback(true),
                    icon: const Icon(Icons.replay),
                    label: const Text('重播这句'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _AnswerReview extends StatelessWidget {
  const _AnswerReview(this.preview);
  final AnswerPreview preview;

  @override
  Widget build(BuildContext context) {
    final count = preview.answers.length;
    final hasChoices = [
      ...preview.answers.map((draft) => draft.blank),
      ...preview.skipped.keys,
    ].any((blank) => blank.isChoice);
    final skipped = <String, List<Blank>>{};
    for (final entry in preview.skipped.entries) {
      skipped.putIfAbsent(entry.value, () => []).add(entry.key);
    }
    return AlertDialog(
      title: Text(
        hasChoices
            ? (count > 0 ? '核对 $count 项答案' : '${preview.skipped.length} 项保留未填')
            : (count > 0
                  ? '核对 $count 个空的答案'
                  : '${preview.skipped.length} 个空保留未填'),
      ),
      content: SizedBox(
        width: 530,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final entry in skipped.entries)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('${entry.key}（${entry.value.length} 个空）'),
                children: [
                  for (final blank in entry.value)
                    ListTile(title: Text(blank.label), dense: true),
                ],
              ),
            for (final draft in preview.answers) ...[
              ListTile(
                title: Text(draft.blank.label),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      draft.blank.prompt,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    SelectableText(draft.value),
                    if (draft.publishedOptions.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      const Text('依据：原站公布答案'),
                      if (draft.publishedOptions.length > 1)
                        Text('接受的词形：${draft.publishedOptions.join('；')}'),
                    ],
                    if (draft.previousValue?.trim().isNotEmpty == true)
                      Text('将替换原答案：${draft.previousValue}'),
                    for (final citation in draft.transcriptCitations)
                      _SpokenEvidence(
                        citation: citation,
                        clipLabel: draft.blank.clips.length > 1
                            ? '片段 ${citation.clipNumber}'
                            : null,
                        onPlayback: (replay) => Navigator.pop(context, (
                          draft: draft,
                          citation: citation,
                          replay: replay,
                        )),
                      ),
                    if (draft.transcripts.isNotEmpty &&
                        !preview.answers
                            .takeWhile((entry) => entry != draft)
                            .any(
                              (entry) =>
                                  entry.blank.questionKey ==
                                  draft.blank.questionKey,
                            ))
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: const Text('音视频转写'),
                        children: [
                          for (final transcript in draft.transcripts)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              subtitle: _TranscriptText(transcript),
                            ),
                        ],
                      ),
                    if (draft.sources.isNotEmpty)
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(bottom: 8),
                        title: Text('资料出处（${draft.sources.length}）'),
                        initiallyExpanded: draft.sourceQuotes.isNotEmpty,
                        children: [
                          for (final source in draft.sources)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${source.title} · ${source.excerpt.location}',
                              ),
                              subtitle: switch (draft.sourceQuotes[source]) {
                                final quote? => Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SelectableText(quote),
                                    if (quote != source.excerpt.text)
                                      ExpansionTile(
                                        tilePadding: EdgeInsets.zero,
                                        title: const Text('查看完整摘录'),
                                        children: [
                                          SelectableText(source.excerpt.text),
                                        ],
                                      ),
                                  ],
                                ),
                                null => SelectableText(source.excerpt.text),
                              },
                            ),
                        ],
                      ),
                  ],
                ),
                contentPadding: EdgeInsets.zero,
              ),
              if (draft != preview.answers.last) const Divider(),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(count > 0 ? '取消' : '关闭'),
        ),
        if (count > 0)
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('填入原站'),
          ),
      ],
    );
  }
}
