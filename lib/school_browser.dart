import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io' show Directory, Platform;
import 'dart:math' show Random;
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:html/parser.dart' as html;
import 'package:path_provider/path_provider.dart';

import 'ai_governance.dart';
import 'answer.dart';
import 'answer_bank.dart';
import 'assignment_export.dart';
import 'chaoxing_frame.dart';
import 'chaoxing_review.dart';
import 'chapter_progress.dart';
import 'local_speech.dart';
import 'materials.dart';
import 'materials_page.dart';
import 'math_text.dart';
import 'question_images.dart';
import 'question_media.dart';
import 'question_media_frame.dart';
import 'question_media_processing.dart';
import 'settings.dart';
import 'school_login.dart';
import 'school_session.dart';
import 'sites.dart';
import 'study.dart';
import 'study_ui.dart';
import 'unipus.dart';
import 'web_value.dart';
import 'worksheet.dart';
import 'worksheet_flow.dart';

export 'web_value.dart' show parseWebValue;

class SchoolBrowser extends StatefulWidget {
  @visibleForTesting
  static bool hasNativeController(BuildContext context) =>
      context is StatefulElement &&
      context.state is _SchoolBrowserState &&
      (context.state as _SchoolBrowserState).controller != null;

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
    this.knownChaoxingQuizKeys = const {},
    this.readPublishedAnswers = false,
    this.preferWorksheet = false,
    this.onBrowserCreated,
    this.answerBank,
    this.onHistoricalBankRead,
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
  final Set<String> knownChaoxingQuizKeys;
  final bool readPublishedAnswers;
  final bool preferWorksheet;
  final ValueChanged<InAppWebViewController>? onBrowserCreated;
  final AnswerBank? answerBank;
  final ValueChanged<HistoricalBankResult>? onHistoricalBankRead;

  @override
  State<SchoolBrowser> createState() => _SchoolBrowserState();
}

enum _BrowserAction { back, reload, copyDrafts, undoDrafts, exportAssignment }

enum _AnswerStage {
  questions('正在读取题目'),
  answerBank('正在查询题库'),
  bankUpload('正在上传已确认的题库答案'),
  historicalBank('正在读取历史批阅'),
  worksheet('正在打开统一作答'),
  writeWorksheet('正在写入原站'),
  images('正在读取题图'),
  document('正在读取题图和配套文档'),
  frames('正在读取视频画面'),
  transcripts('正在转写题目音视频'),
  export('正在导出当前作业'),
  model('正在等待 AI 回复');

  const _AnswerStage(this.label);
  final String label;
}

typedef _EvidencePlayback = ({
  DraftAnswer draft,
  TranscriptCitation citation,
  bool replay,
});

typedef _ClassvivaEdit = ({
  DraftAnswer draft,
  String previous,
  int? previousIndex,
  DraftAnswer? previousDraft,
});

typedef _ChapterVideoTask = ({String id, bool completed});

class _ChaoxingRedo {
  _ChaoxingRedo(this.quizKey, this.slot, this.reviewInstance);

  final String quizKey, slot, reviewInstance;
  final expires = DateTime.now().add(const Duration(minutes: 2));
  String? editInstance;
}

class _Worksheet {
  _Worksheet(this.drafts, this.generation, this.page, {this.quizKey});

  List<WorksheetDraft> drafts;
  final int generation;
  final Uri? page;
  final String? quizKey;
  final images = AnswerCancellation();
  bool viewingSource = false;
  String? status;
  String? recordingAction;
  String? recordingImageKey;
  Future<Map<String, Uint8List>>? recordingImages;
  bool showRecording = false;
  bool get hasRecording => flow?.recordings.isNotEmpty == true;
  bool get recordingView => hasRecording && (drafts.isEmpty || showRecording);
  WorksheetFlowPage? flow;
}

class _WorksheetSubmission {
  _WorksheetSubmission(this.origin, this.title, {this.page});

  final WorksheetFlowPage origin;
  final String title;
  WorksheetFlowPage? page;
  String? waitingMessage;
  bool get waiting => waitingMessage != null;
  bool sentForGrading = false;
  _ChaoxingRedo? redo;
  int? httpStatus;
  String? problem;
  List<AnswerBankRecord> bankSubmitted = const [];
  List<AnswerBankQuestion> bankQuestions = const [];
  List<AnswerBankRecord> bankPending = const [];
  String? bankStatus;
  bool bankSyncing = false;
}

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
  static const _chaoxingBridgedOperations = {
    'collect',
    'worksheet',
    'review',
    'historicalBank',
    'status',
    'fill',
    'writeWorksheet',
    'worksheetFlow',
    'locateQuiz',
  };
  static const _classvivaAttempt = '/mod/quiz/attempt.php';
  static const _classvivaSummary = '/mod/quiz/summary.php';
  static const _classvivaProcess = '/mod/quiz/processattempt.php';
  static const _classvivaQuotaPages = {
    '/mod/quiz/view.php',
    _classvivaAttempt,
    _classvivaSummary,
    '/mod/quiz/review.php',
  };
  static const _questionReadTimeout = Duration(seconds: 10);
  static const _unipusWorksheetTimeout = Duration(seconds: 35);
  late final _unipusUnit = widget.site == Site.unipus
      ? unipusTargetUnit(widget.entry)
      : null;
  late final _unipusTask = widget.site == Site.unipus
      ? unipusTargetTask(widget.entry)
      : null;
  Uri get _entry =>
      widget.site == Site.unipus ? widget.entry.removeFragment() : widget.entry;
  bool selectedUnipusUnit = false;
  bool _openingUnipusTask = false;
  bool _selectedUnipusTask = false;
  bool _openingUnipusWorksheet = false;
  bool _offeredWorksheet = false;
  bool _scanningHistoricalBank = false;
  bool _historicalBankDone = false;
  bool _showOriginalPage = false;
  String? _unipusVideoTitle;
  bool _restoringUnipusVideo = false;
  List<_ChapterVideoTask> _chapterVideos = const [];
  ChaoxingChapterTasks? _chapterTasks;
  bool _chapterVideoOverview = false;
  bool _viewingChapterVideo = false;
  bool _refreshingChapterVideos = false;
  String? _chapterVideoSelection;
  late final _chaoxingFrameKey = () {
    final random = Random.secure();
    return List<int>.generate(32, (_) => random.nextInt(256));
  }();
  String? _chaoxingFrameScript;
  bool _framePreparationDone = false;
  String? _catalogMessage;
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
  QuizAttempts? _classvivaAttempts;
  bool loading = true;
  bool busy = false;
  bool selectedCard = false;
  bool requestedAnswers = false;
  String? chapterStatus;
  int pageGeneration = 0;
  int _structuralFailureCount = 0;
  bool _structuralFailurePaused = false;
  Completer<Object?>? _unipusPageOperation;
  AnswerCancellation? _answerRequest;
  _Worksheet? _worksheet;
  _WorksheetSubmission? _worksheetSubmission;
  final _unipusBankRecords = <String, AnswerBankRecord>{};
  (String, String)? _unipusBankTask;
  ({String title, String information, String action, Uri? review})?
  _classvivaLanding;
  bool _closingWorksheet = false;
  _AnswerStage? _answerStage;
  String? _answerModelProgress;
  final _thinking = ValueNotifier<String>('');
  DialogRoute<Object>? _answerReview;
  Object? _microphoneRequest;
  DialogRoute<bool>? _microphonePrompt;
  Timer? _recordingRefresh;
  bool _readingRecording = false;
  VoidCallback? resumeAnswerReview;
  String? playbackStatus;
  final questionTranscripts = <String, MediaTranscript>{};
  Object? _transcriptionCacheKey;
  static final _audioTranscripts = Expando<AudioTranscriptCache>();
  late final _cachedAudio = _audioTranscripts[widget.store] ??=
      AudioTranscriptCache();
  bool signingIn = false;
  bool automaticLoginStopped = false;
  ({Uri page, String message})? _loginChallenge;
  late final _login =
      widget.login ??
      SchoolLogin(
        widget.store,
        session: widget.session,
        environment: widget.environment,
      );
  late final _answerScript = rootBundle.loadString('assets/answer.js');
  late final _worksheetFlowScript = rootBundle.loadString(
    'assets/worksheet_flow.js',
  );
  late final _publishedReviews = PublishedReviewLibrary(widget.store.directory);
  late final _reviewToken = () {
    final random = Random.secure();
    return base64UrlEncode(List.generate(16, (_) => random.nextInt(256)));
  }();
  Future<void> _reviewEvents = Future.value();
  _ChaoxingRedo? _redo;

  void _cancelUnipusPageOperation() {
    _unipusPageOperation?.complete(null);
    _unipusPageOperation = null;
  }

  AnswerCancellation _beginAnswer({_AnswerStage? stage}) {
    final request = AnswerCancellation();
    setState(() {
      _answerRequest = request;
      _answerStage = stage;
      _answerModelProgress = null;
      busy = true;
      resumeAnswerReview = null;
    });
    return request;
  }

  void _finishAnswer(AnswerCancellation request) {
    if (!mounted || _answerRequest != request) return;
    _cancelUnipusPageOperation();
    setState(() {
      _answerRequest = null;
      _answerStage = null;
      _answerModelProgress = null;
      busy = false;
    });
  }

  void _cancelAnswer() {
    if (_answerRequest case final request?) {
      if (widget.site == Site.unipus &&
          _showCatalogStatus &&
          _answerStage == _AnswerStage.worksheet) {
        _worksheetMessage('已取消读取题目。', fromCatalog: true);
      }
      _finishAnswer(request);
      request.cancel();
    }
  }

  void _invalidateAnswerPage() {
    _cancelUnipusPageOperation();
    _recordingRefresh?.cancel();
    _worksheet?.images.cancel();
    if (_answerReview case final route? when route.isActive) {
      route.navigator?.removeRoute(route);
    }
    _cancelMicrophoneRequest();
    setState(() {
      pageGeneration++;
      _structuralFailureCount = 0;
      _structuralFailurePaused = false;
      _unipusVideoTitle = null;
      _restoringUnipusVideo = false;
      _chapterVideos = const [];
      _chapterTasks = null;
      _chapterVideoOverview = false;
      if (_viewingChapterVideo) _showOriginalPage = true;
      _viewingChapterVideo = false;
      _refreshingChapterVideos = false;
      _chapterVideoSelection = null;
      _thinking.value = '';
      if (_answerRequest case final request?) {
        request.cancel();
        _answerRequest = null;
        _answerStage = null;
        _answerModelProgress = null;
        busy = false;
      }
      questionTranscripts.clear();
      resumeAnswerReview = null;
      playbackStatus = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _framePreparationDone = widget.site != Site.chaoxing;
    if (!_framePreparationDone) {
      unawaited(_prepareChaoxingFrameScript());
    }
  }

  Future<void> _prepareChaoxingFrameScript() async {
    try {
      final answer = await _answerScript;
      final worksheetFlow = await _worksheetFlowScript;
      if (!mounted) return;
      setState(() {
        _chaoxingFrameScript = chaoxingFrameHandlerScript(
          answer,
          worksheetFlow,
          base64Encode(_chaoxingFrameKey),
        );
        _framePreparationDone = true;
      });
    } catch (error) {
      debugPrint('Chaoxing frame script: $error');
      if (mounted) setState(() => _framePreparationDone = true);
    }
  }

  @override
  void dispose() {
    _cancelUnipusPageOperation();
    _recordingRefresh?.cancel();
    _cancelMicrophoneRequest();
    _answerRequest?.cancel();
    _thinking.dispose();
    _worksheet?.images.cancel();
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

  bool get _canExportAssignment {
    final page = currentPage;
    if (page == null || !widget.site.permits(page)) return false;
    return switch (widget.site) {
      Site.classviva =>
        _isClassvivaPage(page) &&
            const {
              _classvivaAttempt,
              '/mod/quiz/review.php',
              '/mod/quiz/reviewquestion.php',
            }.contains(page.path),
      Site.chaoxing =>
        page.path.endsWith('/mycourse/studentstudy') ||
            page.path.endsWith('/knowledge/cards') ||
            page.path.startsWith('/mooc-ans/work/'),
      Site.unipus => _isUnipusExercise(page),
      Site.gdut => false,
    };
  }

  bool get _canOpenWorksheet => switch (widget.site) {
    Site.classviva =>
      _isClassvivaPage(currentPage) &&
          const {
            _classvivaAttempt,
            _classvivaSummary,
            '/mod/quiz/review.php',
          }.contains(currentPage?.path),
    Site.chaoxing => _watchesChaoxingReviews,
    Site.unipus => _isUnipusExercise(currentPage),
    Site.gdut => false,
  };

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
      final remembered = await widget.store.unipusMicrophoneAllowed();
      if (!await stillCurrent() || !mounted) return denied;
      if (!remembered) {
        final prompt = DialogRoute<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('允许 U校园使用麦克风？'),
            content: const Text('录音由 U校园处理并评分。学习台会记住授权，你可以在「平台」撤回。'),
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
      }
      if (Platform.isAndroid) {
        final granted = await _webViewChannel.invokeMethod<bool>(
          'requestMicrophonePermission',
        );
        if (granted != true) {
          if (await stillCurrent()) feedback('请在系统设置中允许学习台使用麦克风，再试一次。');
          return denied;
        }
        if (!await stillCurrent()) return denied;
      }
      if (!remembered) {
        try {
          await widget.store.saveUnipusMicrophonePermission(true);
        } catch (_) {
          if (await stillCurrent()) feedback('本次已授权，暂时无法记住麦克风权限。');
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
        if (_canExportAssignment)
          PopupMenuItem(
            value: _BrowserAction.exportAssignment,
            enabled: !loading && !busy,
            child: const Text('导出当前作业'),
          ),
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
      case _BrowserAction.exportAssignment:
        await _exportAssignment();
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
    await _returnToClassvivaQuiz(dismissSubmission: false);
  }

  Future<void> _returnToClassvivaQuiz({bool dismissSubmission = true}) async {
    final browser = controller;
    final page = classvivaReturnPage;
    if (browser == null || page == null) {
      feedback('没有可返回的 Classviva 测验页，请从原站重新打开作业。');
      return;
    }
    pendingAndroidHttpError = null;
    setState(() {
      if (dismissSubmission) _worksheetSubmission = null;
      classvivaSaveForbidden = false;
      classvivaFailureStage = null;
    });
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
    if (!mounted || url == null || signingIn || automaticLoginStopped) {
      return;
    }
    if (!isLoginUrl(widget.site, url)) return;
    setState(() => signingIn = true);
    try {
      final result = await _login.ensure(widget.site, browser: browser);
      if (!mounted) return;
      if (result.success && !isLoginUrl(widget.site, widget.entry)) {
        await _resumeAfterLogin(browser);
      } else if (!result.success) {
        final page = currentPage;
        setState(() {
          error = result.message;
          _loginChallenge =
              result.verification &&
                  page != null &&
                  widget.site.permits(page) &&
                  isLoginUrl(widget.site, page)
              ? (page: page, message: result.message)
              : null;
        });
      }
    } finally {
      if (mounted) setState(() => signingIn = false);
    }
  }

  Future<void> _resumeAfterLogin(InAppWebViewController browser) async {
    final current = (await browser.getUrl())?.uriValue;
    if (!mounted ||
        _isUnipusExercise(current) ||
        current?.removeFragment() == _entry.removeFragment()) {
      return;
    }
    selectedCard = false;
    selectedUnipusUnit = false;
    _selectedUnipusTask = false;
    requestedAnswers = false;
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$_entry')));
  }

  Future<void> _showInAppLogin() async {
    final authenticated = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PlatformLoginPage(
          site: widget.site,
          store: widget.store,
          login: _login,
          session: widget.session,
          verification: _loginChallenge,
        ),
      ),
    );
    final browser = controller;
    if (authenticated == true && mounted && browser != null) {
      await _resumeAfterLogin(browser);
    }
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
      } catch (error) {
        debugPrint('U校园任务选择失败: $error');
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (mounted && generation == pageGeneration) {
      feedback('已打开教材目录，请在原站选择对应单元。');
    }
  }

  Future<void> _openUnipusTask(
    InAppWebViewController browser,
    WebUri? url,
  ) async {
    final task = _unipusTask;
    if (task == null ||
        _openingUnipusTask ||
        _selectedUnipusTask ||
        !_isUnipusTaskDirectory(url?.uriValue)) {
      return;
    }
    final unit = unipusTaskUnit(widget.entry);
    final elapsed = Stopwatch()..start();
    _openingUnipusTask = true;
    try {
      while (mounted && elapsed.elapsed < const Duration(seconds: 20)) {
        if (!_isUnipusTaskDirectory(currentPage) || _selectedUnipusTask) return;
        try {
          if (!selectedUnipusUnit && unit != null) {
            selectedUnipusUnit =
                await unipusTab(browser, unit, select: true) != null;
          }
          if (await unipusOpenTask(browser, task, select: true) != null) {
            for (var wait = 0; wait < 16 && mounted; wait++) {
              await Future<void>.delayed(const Duration(milliseconds: 250));
              if (!_isUnipusTaskDirectory(currentPage)) {
                _selectedUnipusTask = true;
                return;
              }
              if (await _unipusWorksheetReady(browser)) {
                _selectedUnipusTask = true;
                unawaited(_openDefaultWorksheet(browser));
                return;
              }
            }
          }
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (mounted && _isUnipusTaskDirectory(currentPage)) {
        _worksheetMessage('未找到该必修任务，请刷新目录后重试。', fromCatalog: true);
      }
    } finally {
      _openingUnipusTask = false;
    }
  }

  bool _isUnipusTaskDirectory(Uri? page) =>
      page != null &&
      Site.unipus.permits(page) &&
      page.host == _entry.host &&
      page.path == _entry.path;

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
    final elapsed = Stopwatch()..start();
    while (mounted &&
        generation == pageGeneration &&
        !requestedAnswers &&
        elapsed.elapsed < _questionReadTimeout) {
      try {
        final located = await _operate(browser, {
          'operation': 'locateQuiz',
        }).timeout(_questionReadTimeout - elapsed.elapsed);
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
      _worksheetMessage('暂时无法定位此章节测验。', fromCatalog: true);
    }
  }

  Future<bool> _unipusWorksheetReady(InAppWebViewController browser) async {
    try {
      final rendered = await browser
          .evaluateJavascript(
            source: r'''
              !!document.querySelector(
                '.question-abs-question, .uls-sc, .uls-bc, .uls-ds, ' +
                '.question-common-abs-scoop, ' +
                '.summary .summary-title, ' +
                '.sequence-view .sortable-list-wrapper, ' +
                '.oral-study-sentence, .oral-study-sentence-scoop, .oral-study-retell, ' +
                '.oral-paragraph-container, .p-oral-aloud, .p-oral-personal-state, .question-state-record-pc, ' +
                '.oral-state-record-margin, .dialog-follow-question-wrapper, ' +
                '.pure-record-fill-icon, .practice-recorder, .question-vocabulary'
              )
            ''',
          )
          .timeout(const Duration(seconds: 2));
      if (parseWebValue(rendered) == true) return true;
      final status = await _operate(browser, {
        'operation': 'status',
      }, currentPage: true).timeout(const Duration(seconds: 3));
      if (status case {'editable': final int editable} when editable > 0) {
        return true;
      }
      if (status case {'oral': true}) return true;
      if (status case {'mediaOnly': true}) return true;
      if (status case {'optional': true}) return true;
      return WorksheetFlowPage.fromWeb(await _worksheetFlow(browser)) != null;
    } catch (_) {
      return false;
    }
  }

  Future<void> _openUnipusWorksheet(InAppWebViewController browser) async {
    bool waiting() => mounted && _showCatalogStatus && _catalogMessage == null;
    if (_openingUnipusWorksheet || !waiting()) return;
    _openingUnipusWorksheet = true;
    final elapsed = Stopwatch()..start();
    Duration remaining() => _unipusWorksheetTimeout - elapsed.elapsed;
    try {
      while (waiting() && remaining() > Duration.zero) {
        if (!loading && !busy) {
          final generation = pageGeneration;
          if (await _unipusWorksheetReady(browser) &&
              waiting() &&
              generation == pageGeneration &&
              remaining() > Duration.zero) {
            await _openWorksheet(fromCatalog: true, readTimeout: remaining());
          }
        }
        if (waiting()) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      if (waiting()) {
        _worksheetMessage(
          _isUnipusExercise(currentPage)
              ? '读取题目超时，请重试。'
              : '等待 U校园题页超时，请重新载入网页。',
          fromCatalog: true,
        );
      }
    } finally {
      _openingUnipusWorksheet = false;
    }
  }

  Future<void> _openDefaultWorksheet(InAppWebViewController browser) async {
    if (widget.onHistoricalBankRead != null) {
      unawaited(_scanHistoricalBank(browser));
      return;
    }
    if (widget.site == Site.unipus) {
      unawaited(_openUnipusWorksheet(browser));
      return;
    }
    if (!mounted ||
        !_showCatalogStatus ||
        _offeredWorksheet ||
        !_canOpenWorksheet ||
        widget.site == Site.chaoxing &&
            widget.targetQuizKey != null &&
            !requestedAnswers) {
      return;
    }
    _offeredWorksheet = true;
    await _openWorksheet(fromCatalog: true);
  }

  Future<void> _openMaterials(String courseId) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => MaterialsPage(
        library: widget.store.materials,
        courseId: courseId,
        readAiSettings: widget.store.aiSettings,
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

  Future<Uint8List?> _readDocumentPage(
    InAppWebViewController browser,
    String source,
    AnswerCancellation request,
  ) async {
    final referrer = currentPage;
    if (Platform.isWindows) {
      try {
        final cached = await _readQuestionResource(
          browser,
          source,
        ).timeout(const Duration(seconds: 2));
        if (cached != null) return cached;
      } catch (_) {}
    }
    final url = Uri.tryParse(source);
    if (url == null || request.isCancelled) return null;
    final resource = await _downloadQuestionMedia(
      url,
      referrer,
      12 * 1024 * 1024,
      cancelled: request.whenCancelled,
    );
    return resource == null ? null : Uint8List.fromList(resource.bytes);
  }

  Future<Object?> _operate(
    InAppWebViewController browser,
    Map<String, Object?> arguments, {
    bool currentPage = false,
    bool userGesture = false,
  }) async {
    final generation = pageGeneration;
    final script = await _answerScript;
    final flow = arguments['operation'] == 'worksheetFlow'
        ? ', undefined, ${await _worksheetFlowScript}'
        : '';
    final payload = jsonEncode({
      ...arguments,
      'site': widget.site.name,
      if (!currentPage && widget.targetQuizKey != null)
        'targetQuizKey': widget.targetQuizKey,
    });
    if (widget.site == Site.unipus &&
        const {
          'collect',
          'fill',
          'worksheet',
          'writeWorksheet',
        }.contains(arguments['operation'])) {
      if (!mounted || loading || generation != pageGeneration) return null;
      final cancelled = Completer<Object?>();
      _unipusPageOperation = cancelled;
      try {
        return await Future.any([
          browser
              .callAsyncJavaScript(
                functionBody: 'return await ($script)($payload);',
              )
              .then((result) {
                if (result?.error != null) {
                  throw const SiteProblem('U校园题页读取或写入失败，请重新载入原站后重试。');
                }
                return parseWebValue(result?.value);
              }),
          cancelled.future,
        ]);
      } finally {
        if (_unipusPageOperation == cancelled) _unipusPageOperation = null;
      }
    }
    if (arguments['operation'] == 'image' ||
        arguments['operation'] == 'unipusBankRead' ||
        arguments['operation'] == 'inspectAssignmentImage' ||
        arguments['operation'] == 'mediaBlob' ||
        arguments['operation'] == 'quizAttempts') {
      return parseWebValue(
        (await browser.callAsyncJavaScript(
          functionBody: 'return await ($script)($payload);',
        ))?.value,
      );
    }
    if (widget.site == Site.chaoxing &&
        _chaoxingBridgedOperations.contains(arguments['operation'])) {
      if (!mounted || generation != pageGeneration) return null;
      final random = Random.secure();
      final frameRequest = jsonEncode({
        'nonce': base64UrlEncode(List.generate(16, (_) => random.nextInt(256))),
        'expiresAt': DateTime.now().millisecondsSinceEpoch + 5000,
        'payload': payload,
      });
      final signature = base64Encode(
        Hmac(
          sha256,
          _chaoxingFrameKey,
        ).convert(utf8.encode(frameRequest)).bytes,
      );
      final response = await browser.callAsyncJavaScript(
        functionBody:
            'return await ($chaoxingFrameBridgeScript)'
            '(request => ($script)(request$flow), $payload, '
            '${jsonEncode(frameRequest)}, ${jsonEncode(signature)});',
      );
      if (response?.error != null) {
        throw const SiteProblem('超星题页读取或写入失败，请重新载入后重试。');
      }
      return parseWebValue(response?.value);
    }
    if (userGesture && Platform.isWindows) {
      if (!mounted || generation != pageGeneration || loading) return null;
      final response = await browser.callDevToolsProtocolMethod(
        methodName: 'Runtime.evaluate',
        parameters: {
          'expression': '($script)($payload$flow)',
          'returnByValue': true,
          'userGesture': true,
          'allowUnsafeEvalBlockedByCSP': false,
        },
      );
      return response is Map && response['result'] is Map
          ? parseWebValue(response['result']['value'])
          : null;
    }
    return parseWebValue(
      await browser.evaluateJavascript(source: '($script)($payload$flow)'),
    );
  }

  bool _currentWorksheet(_Worksheet sheet) =>
      mounted &&
      identical(_worksheet, sheet) &&
      sheet.generation == pageGeneration &&
      sheet.page == currentPage;

  _Worksheet? get _visibleWorksheet =>
      _unipusVideoTitle == null &&
          !_chapterVideoOverview &&
          !_viewingChapterVideo &&
          _worksheetSubmission == null &&
          _worksheet?.viewingSource == false
      ? _worksheet
      : null;

  Future<Object?> _worksheetFlow(
    InAppWebViewController browser, {
    String? source,
    String? quizKey,
    WorksheetFlowPage? page,
    WorksheetAction? action,
    String? recordingAction,
    WorksheetPhase? transition,
    List<WorksheetDraft>? drafts,
    bool poll = false,
    bool currentPage = true,
  }) => _operate(
    browser,
    {
      'operation': 'worksheetFlow',
      'targetQuizKey': ?quizKey,
      'flow': {
        ...?page?.toRequest(action: action, recordingAction: recordingAction),
        'source': ?source,
        'transition': ?transition?.name,
        if (poll) 'poll': true,
        if (action != null || recordingAction != null)
          'expiresAt': DateTime.now().millisecondsSinceEpoch + 5000,
      },
      if (drafts != null)
        'answers': drafts.map((draft) => draft.toSubmissionCheck()).toList(),
    },
    currentPage: currentPage,
    userGesture: recordingAction != null,
  ).timeout(const Duration(seconds: 5));

  List<WorksheetDraft> _readWorksheetDrafts(Object? data) => [
    if (data is List)
      for (final row in data.whereType<Map>())
        if (row['worksheetInstance'] is String)
          WorksheetDraft(
            Blank.fromJson(
              Map<String, dynamic>.from(row),
              chapter: _chapterTitle(row),
            ),
            row,
          ),
  ];

  void _worksheetMessage(String message, {required bool fromCatalog}) {
    if (fromCatalog && widget.preferWorksheet && !_showOriginalPage) {
      setState(() => _catalogMessage = message);
    } else {
      feedback(message);
    }
  }

  int? _statusCount(Object? value) {
    if (value is num && value.isFinite) return value.round().clamp(0, 1000000);
    if (value is String) return int.tryParse(value.trim());
    if (value is Iterable) return value.length;
    if (value is Map) return value.length;
    return null;
  }

  String? _statusSkippedReasons(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value.trim();
    if (value is Map) {
      final entries = value.entries
          .where((entry) => '${entry.value}'.trim().isNotEmpty)
          .take(3)
          .map((entry) => '${entry.key}：${entry.value}')
          .join('；');
      return entries.isEmpty ? null : entries;
    }
    if (value is Iterable) {
      final reasons = value
          .map((reason) => '$reason'.trim())
          .where((reason) => reason.isNotEmpty)
          .take(3)
          .join('；');
      return reasons.isEmpty ? null : reasons;
    }
    return null;
  }

  String? _statusTruncation(Object? status) {
    if (status is! Map) return null;
    final value =
        status['truncated'] ?? status['truncation'] ?? status['truncatedInfo'];
    final reasons = status['skippedReasons'];
    final hasReason =
        reasons is Map &&
        reasons.keys.any((key) => '$key'.toLowerCase().contains('truncat'));
    final skipped = status['skipped'];
    final hasSkippedRecord =
        skipped is Iterable &&
        skipped.any((row) => '$row'.toLowerCase().contains('truncat'));
    if (value is Iterable && value.isEmpty && !hasReason && !hasSkippedRecord) {
      return null;
    }
    if ((value == null || value == false) && !hasReason && !hasSkippedRecord) {
      return null;
    }
    if (value == null || value == false) return '识别结果已截断';
    if (value is String && value.trim().isNotEmpty) {
      return '识别结果已截断：${value.trim()}';
    }
    if (value is num && value > 0) {
      return '识别结果已截断（还有 ${value.round()} 项未返回）';
    }
    if (value is Map && value['count'] is num && (value['count'] as num) > 0) {
      return '识别结果已截断（还有 ${(value['count'] as num).round()} 项未返回）';
    }
    return '识别结果已截断';
  }

  String? _statusRecognitionSummary(Object? status) {
    if (status is! Map) return null;
    final parsed = _statusCount(status['parsed']);
    final expected = _statusCount(status['expected']);
    final skipped = _statusCount(status['skipped']);
    if (parsed == null && expected == null && skipped == null) return null;
    final total = expected ?? ((parsed ?? 0) + (skipped ?? 0));
    final recognized = parsed ?? (total - (skipped ?? 0)).clamp(0, total);
    final unrecognized = (skipped ?? (total - recognized)).clamp(0, total);
    final details = <String>['识别 $recognized/$total 题，$unrecognized 题未识别'];
    if (widget.site == Site.classviva && status['skipped'] is List) {
      for (final item in (status['skipped'] as List).whereType<Map>()) {
        final number = item['number'];
        final reason = item['reason'] == 'no-writable-control'
            ? '没有可识别的作答控件'
            : item['reason'];
        if (number != null) details.add('第 $number 题：$reason');
      }
    } else {
      final reasons = _statusSkippedReasons(status['skippedReasons']);
      if (reasons != null) details.add('未识别原因：$reasons');
    }
    final truncation = _statusTruncation(status);
    if (truncation != null) details.add(truncation);
    return details.join('；');
  }

  String _worksheetStatusMessage(Object? status) {
    final message = switch (status) {
      {'review': true} => '当前是批阅页。原站允许重做时，可点「重做」再打开统一作答。',
      {'optional': true} => '此任务为非必修，请从统一目录打开一个必修任务。',
      {'oral': true} => '未读到此录音练习的操作控件。请重新读取，或查看原站题目。',
      {'mediaOnly': true} => '当前任务是视频或听力材料，没有可填写的题目。可在原站观看完成。',
      {'waitingForEditor': true} => '已读到原站题目，但答题编辑器还没就绪。请重新读取或查看原站。',
      {'pageReady': false} => '原站题页仍在加载。请稍后重试。',
      {'hasQuestions': true} => '已读到原站题目，但没有识别到可写入的控件。可查看原站核对题型或作答状态。',
      _ => '当前未读到原站题目。请确认打开了对应的作业或章节任务。',
    };
    final summary = _statusRecognitionSummary(status);
    return summary == null ? message : '$message $summary';
  }

  bool _isStructuralWorksheetFailure(Object? status) {
    if (status is! Map ||
        status['review'] == true ||
        status['optional'] == true ||
        status['oral'] == true ||
        status['mediaOnly'] == true ||
        status['videoOnly'] == true ||
        status['waitingForEditor'] == true ||
        status['pageReady'] == false) {
      return false;
    }
    final parsed = _statusCount(status['parsed']);
    final expected = _statusCount(status['expected']);
    final editable = _statusCount(status['editable']);
    if (expected != null && expected > 0 && parsed != null) {
      return parsed == 0;
    }
    return status['hasQuestions'] == true &&
        (editable == null || editable == 0);
  }

  bool _recordWorksheetStatus(Object? status) {
    if (_isStructuralWorksheetFailure(status)) {
      _structuralFailureCount++;
      if (_structuralFailureCount >= 2) {
        _structuralFailurePaused = true;
        return true;
      }
      return false;
    }
    if (status is Map) {
      _structuralFailureCount = 0;
      _structuralFailurePaused = false;
    }
    return false;
  }

  Future<void> _openWorksheet({
    bool fromCatalog = false,
    Duration? readTimeout,
    WorksheetFlowPage? editor,
  }) async {
    final browser = controller;
    if (browser == null ||
        loading ||
        busy ||
        _worksheetSubmission != null ||
        !_canOpenWorksheet) {
      return;
    }
    if (_structuralFailurePaused && fromCatalog) {
      _worksheetMessage(
        '连续两次未能识别原站题目，已暂停自动识别，平台页面可能改版。请查看原站或稍后重试。',
        fromCatalog: fromCatalog,
      );
      return;
    }
    final generation = pageGeneration;
    final page = currentPage;
    final request = _beginAnswer(stage: _AnswerStage.worksheet);
    final elapsed = Stopwatch()..start();
    final targetQuizKey = editor?.quiz?.key;
    final waitForChapterEditor =
        editor != null ||
        fromCatalog &&
            widget.site == Site.chaoxing &&
            widget.targetQuizKey != null;
    final deadline =
        readTimeout ?? (waitForChapterEditor ? _questionReadTimeout : null);
    final editorWait = deadline ?? _questionReadTimeout;
    Duration remaining(Duration fallback) =>
        deadline == null ? fallback : deadline - elapsed.elapsed;
    bool active() =>
        mounted &&
        _answerRequest == request &&
        pageGeneration == generation &&
        currentPage == page &&
        (!fromCatalog || !_showOriginalPage);
    try {
      await _prepareQuestionMedia(browser)
          .timeout(remaining(_questionReadTimeout));
      if (!active()) return;
      if (widget.site == Site.chaoxing) {
        final (videos, tasks) = await (
          _readChapterVideos(browser),
          _readChapterTasks(browser),
        ).wait;
        if (!active()) return;
        setState(() {
          _chapterVideos = videos;
          _chapterTasks = tasks;
        });
      }
      final worksheetTimeout = widget.site == Site.unipus
          ? const Duration(minutes: 2)
          : _questionReadTimeout;
      var drafts = <WorksheetDraft>[];
      Object? status;
      do {
        final timeout = remaining(worksheetTimeout);
        if (timeout <= Duration.zero) break;
        final data = await _operate(browser, {
          'operation': 'worksheet',
          'targetQuizKey': ?targetQuizKey,
        }, currentPage: !fromCatalog).timeout(timeout);
        if (!active()) return;
        drafts = _readWorksheetDrafts(data);
        if (editor != null) {
          drafts = drafts
              .where((draft) => draft.instance == editor.source)
              .toList();
        }
        if (drafts.isNotEmpty) break;
        final flow = WorksheetFlowPage.fromWeb(
          await _worksheetFlow(
            browser,
            page: editor,
            currentPage: !fromCatalog,
          ),
        );
        if (!active()) return;
        if (flow != null &&
            flow.phase == WorksheetPhase.editor &&
            flow.recordings.isNotEmpty) {
          final sheet = _Worksheet([], generation, page)..flow = flow;
          _worksheet?.images.cancel();
          setState(() => _worksheet = sheet);
          _watchRecordings(sheet, browser);
          return;
        }
        if (editor == null &&
            flow != null &&
            const {
              WorksheetPhase.summary,
              WorksheetPhase.confirm,
              WorksheetPhase.review,
              WorksheetPhase.redoConfirm,
            }.contains(flow.phase)) {
          await _showWorksheetResult(
            _WorksheetSubmission(flow, _worksheetTitle(flow), page: flow),
          );
          return;
        }
        final result = await _operate(browser, {
          'operation': 'status',
          'targetQuizKey': ?targetQuizKey,
        }, currentPage: !fromCatalog).timeout(remaining(_questionReadTimeout));
        if (!active()) return;
        status = result is List ? result.firstOrNull : result;
        if (status case {'review': true} || {'optional': true}) break;
        final pendingEditor =
            status is Map && status['waitingForEditor'] == true;
        if ((!waitForChapterEditor && !pendingEditor) ||
            elapsed.elapsed >= editorWait) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      } while (active());
      if (!active()) return;
      if (drafts.isNotEmpty) {
        _recordWorksheetStatus(status);
        final previous = _worksheet;
        final quizKey = widget.site == Site.chaoxing
            ? drafts.first.blank.quizKey
            : '';
        final sheet = _Worksheet(
          drafts,
          generation,
          page,
          quizKey: quizKey.isEmpty ? null : quizKey,
        );
        if (drafts.every((draft) => draft.instance == drafts.first.instance)) {
          try {
            sheet.flow = WorksheetFlowPage.fromWeb(
              await _worksheetFlow(
                browser,
                source: drafts.first.instance,
                quizKey: sheet.quizKey,
                page: editor,
              ),
            );
          } catch (_) {}
        }
        if (!active()) return;
        if (previous != null &&
            _currentWorksheet(previous) &&
            sheet.quizKey == previous.quizKey) {
          sheet.drafts = [...previous.drafts];
          _reconcileWorksheet(sheet, drafts);
        } else if (_hasWorksheetEdits) {
          sheet.status = '原站已切换到新题页，请在这里继续当前作答。';
        }
        previous?.images.cancel();
        setState(() {
          _chapterVideoOverview = false;
          _worksheet = sheet;
        });
        _watchRecordings(sheet, browser);
        return;
      }
      if (_chapterVideos.isNotEmpty) {
        _recordWorksheetStatus(status);
        setState(() => _chapterVideoOverview = true);
        return;
      }
      if (status case {'editable': final int editable}
          when fromCatalog && widget.site == Site.unipus && editable > 0) {
        _recordWorksheetStatus(status);
        return;
      }
      if (status case {'nativeActivity': true}
          when fromCatalog && widget.site == Site.unipus) {
        setState(() => _showOriginalPage = true);
        return;
      }
      if (status case {'videoOnly': true} when widget.site == Site.unipus) {
        final result = await _operate(browser, {
          'operation': 'unipusVideo',
          'videoView': 'open',
        }, currentPage: true).timeout(_questionReadTimeout);
        if (!active()) {
          if (mounted && generation == pageGeneration && result is Map) {
            unawaited(_restoreUnipusVideo(browser));
          }
          return;
        }
        if (result case {'title': final String title}) {
          setState(() {
            _unipusVideoTitle = title.trim().isEmpty ? '观看视频' : title;
          });
          return;
        }
      }
      if (_recordWorksheetStatus(status)) {
        _worksheetMessage(
          '连续两次未能识别原站题目，已暂停自动识别，平台页面可能改版。请查看原站或稍后重试。',
          fromCatalog: fromCatalog,
        );
        return;
      }
      _worksheetMessage(
        _worksheetStatusMessage(status),
        fromCatalog: fromCatalog,
      );
    } on TimeoutException {
      if (active()) {
        _worksheetMessage('读取题目超时，请重试。', fromCatalog: fromCatalog);
      }
    } on SiteProblem catch (error) {
      if (active()) _worksheetMessage(error.message, fromCatalog: fromCatalog);
    } catch (_) {
      if (active()) {
        _worksheetMessage('暂时无法打开统一作答。', fromCatalog: fromCatalog);
      }
    } finally {
      _finishAnswer(request);
    }
  }

  void _watchRecordings(_Worksheet sheet, InAppWebViewController browser) {
    _recordingRefresh?.cancel();
    if (!sheet.hasRecording) return;
    _recordingRefresh = Timer.periodic(
      const Duration(milliseconds: 650),
      (_) => unawaited(_refreshRecordings(sheet, browser)),
    );
  }

  Future<void> _refreshRecordings(
    _Worksheet sheet,
    InAppWebViewController browser,
  ) async {
    final before = sheet.flow;
    bool active() =>
        !busy &&
        !loading &&
        identical(_visibleWorksheet, sheet) &&
        _currentWorksheet(sheet) &&
        sheet.recordingAction == null;
    if (before == null || !active() || _readingRecording) return;
    _readingRecording = true;
    try {
      final next = WorksheetFlowPage.fromWeb(
        await _worksheetFlow(browser, page: before),
      );
      if (!active() || next == null || !identical(sheet.flow, before)) return;
      if (next.phase == WorksheetPhase.editor &&
          next.recordings.isNotEmpty &&
          (next.version != before.version ||
              next.recordingNotice != before.recordingNotice ||
              next.instructions != before.instructions ||
              !mapEquals(next.recordingTickets, before.recordingTickets) ||
              !mapEquals(next.tickets, before.tickets))) {
        setState(() => sheet.flow = next);
      }
    } catch (_) {
    } finally {
      _readingRecording = false;
    }
  }

  Future<bool> _restoreUnipusVideo(InAppWebViewController browser) async {
    try {
      return await _operate(browser, {
            'operation': 'unipusVideo',
            'videoView': 'restore',
          }, currentPage: true).timeout(const Duration(seconds: 2)) ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _showUnipusVideoSource() async {
    final browser = controller;
    if (browser == null || _restoringUnipusVideo) return;
    final generation = pageGeneration;
    setState(() => _restoringUnipusVideo = true);
    final restored = await _restoreUnipusVideo(browser);
    if (!mounted || generation != pageGeneration) return;
    setState(() {
      _restoringUnipusVideo = false;
      if (restored) {
        _unipusVideoTitle = null;
        _showOriginalPage = true;
        _worksheet?.viewingSource = true;
      }
    });
    if (!restored) feedback('暂时无法恢复原站布局，请重试。');
  }

  Future<void> _runRecordingAction(_Worksheet sheet, String action) async {
    final browser = controller;
    final before = sheet.flow;
    bool active() =>
        _currentWorksheet(sheet) &&
        identical(_visibleWorksheet, sheet) &&
        !loading;
    if (browser == null ||
        before == null ||
        busy ||
        !active() ||
        sheet.recordingAction != null ||
        !before.recordingTickets.containsKey(action)) {
      return;
    }
    setState(() {
      sheet.recordingAction = action;
      sheet.status = null;
    });
    try {
      final clicked = await _worksheetFlow(
        browser,
        page: before,
        recordingAction: action,
      );
      if (!active()) return;
      if (clicked != true) {
        setState(() => sheet.status = '录音控件已变化，请核对当前题目后重试。');
        return;
      }
      final waitsForChange =
          action.startsWith('record:') ||
          action.startsWith('stop:') ||
          action.startsWith('prepare:') ||
          action.startsWith('previousWord:') ||
          action.startsWith('nextWord:');
      if (!waitsForChange) return;
      final elapsed = Stopwatch()..start();
      do {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (!active()) return;
        if (_microphoneRequest != null) {
          elapsed.reset();
          continue;
        }
        final next = WorksheetFlowPage.fromWeb(
          await _worksheetFlow(browser, page: before),
        );
        if (!active()) return;
        if (next != null &&
            next.phase == WorksheetPhase.editor &&
            next.recordings.isNotEmpty &&
            (next.version != before.version ||
                next.recordingNotice.isNotEmpty ||
                !next.recordingTickets.containsKey(action))) {
          setState(() => sheet.flow = next);
          return;
        }
      } while (elapsed.elapsed < const Duration(seconds: 6));
      if (active()) {
        setState(
          () => sheet.status = action.contains('Word:')
              ? '平台尚未切换词卡，请重试。'
              : '平台尚未更新录音状态。请核对麦克风权限后重试。',
        );
      }
    } catch (_) {
      if (active()) {
        setState(() => sheet.status = '暂时无法操作当前录音，请重试。');
      }
    } finally {
      if (_currentWorksheet(sheet)) {
        setState(() => sheet.recordingAction = null);
      }
    }
  }

  Future<void> _readClassvivaLanding(InAppWebViewController browser) async {
    if (!widget.preferWorksheet ||
        !_isClassvivaPage(currentPage) ||
        currentPage?.path != '/mod/quiz/view.php') {
      return;
    }
    final generation = pageGeneration;
    try {
      final result = await _operate(browser, {'operation': 'quizLanding'});
      if (result
          case {
            'title': final String title,
            'information': final String information,
            'action': final String action,
          }
          when mounted && generation == pageGeneration) {
        final link = result['review'];
        final review = link is String ? Uri.tryParse(link) : null;
        setState(
          () => _classvivaLanding = (
            title: title,
            information: information,
            action: action,
            review:
                _isClassvivaPage(review) &&
                    review?.path == '/mod/quiz/review.php'
                ? review
                : null,
          ),
        );
        return;
      }
    } catch (_) {}
    if (mounted && generation == pageGeneration) {
      _worksheetMessage('暂时无法读取这份测验。', fromCatalog: true);
    }
  }

  bool _showsClassvivaAttempts(Uri? page) =>
      _isClassvivaPage(page) && _classvivaQuotaPages.contains(page?.path);

  Future<void> _readClassvivaAttempts(
    InAppWebViewController browser,
    Uri? page,
  ) async {
    if (page != currentPage || !_showsClassvivaAttempts(page)) return;
    final generation = pageGeneration;
    try {
      final markup = await _operate(browser, {
        'operation': 'quizAttempts',
      }).timeout(_questionReadTimeout);
      if (!mounted || generation != pageGeneration || page != currentPage) {
        return;
      }
      if (markup is! String) return;
      if (html.parseFragment(markup).querySelector('[role=main]')
          case final main?) {
        setState(() => _classvivaAttempts = parseClassvivaAttempts(main));
      }
    } catch (_) {}
  }

  Future<void> _startClassvivaQuiz() async {
    final browser = controller;
    if (browser == null || busy || _classvivaLanding == null) return;
    setState(() => _classvivaLanding = null);
    try {
      if (await _operate(browser, {'operation': 'beginQuiz'}) == true) return;
    } catch (_) {}
    if (mounted) {
      _worksheetMessage('暂时无法开始这份测验。', fromCatalog: true);
    }
  }

  Future<void> _openClassvivaReview(Uri review) async {
    final browser = controller;
    if (browser == null || busy) return;
    setState(() => _classvivaLanding = null);
    await browser.loadUrl(urlRequest: URLRequest(url: WebUri('$review')));
  }

  Future<PreparedQuestionMedia?> _prepareWorksheetMedia(
    _Worksheet sheet,
    QuestionMedia clip,
  ) async {
    final browser = controller;
    bool active() => _currentWorksheet(sheet) && !sheet.viewingSource;
    if (browser == null || !active()) return null;
    return prepareQuestionMedia(
      clip,
      read: (uri, limit, range) => _downloadQuestionMedia(
        uri,
        Uri.tryParse(clip.referrer),
        limit,
        range: range,
      ),
      readBlob: (source) => _readMediaBlob(browser, source, active),
      audio: true,
      frames: clip.isVideo,
      isCurrent: active,
      forPlayback: true,
    );
  }

  void _returnToSource() {
    final sheet = _visibleWorksheet;
    if (sheet == null || busy || _recordingInProgress(sheet)) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _unipusBankRecords.clear();
    _unipusBankTask = null;
    setState(() => sheet.viewingSource = true);
  }

  void _returnFromSource() {
    final sheet = _worksheet;
    if (sheet == null || !sheet.viewingSource) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => sheet.viewingSource = false);
  }

  Future<List<_ChapterVideoTask>> _readChapterVideos(
    InAppWebViewController browser,
  ) async {
    try {
      final result = await _operate(browser, {
        'operation': 'chapterVideoTasks',
      }, currentPage: true).timeout(const Duration(seconds: 2));
      if (result is List) {
        return [
          for (final row in result)
            if (row case {'id': final String id, 'completed': final bool done})
              (id: id, completed: done),
        ];
      }
    } catch (_) {}
    return const [];
  }

  Future<ChaoxingChapterTasks?> _readChapterTasks(
    InAppWebViewController browser,
  ) async {
    if (widget.site != Site.chaoxing ||
        currentPage?.path != '/mycourse/studentstudy') {
      return null;
    }
    try {
      final result = parseWebValue(
        await browser
            .evaluateJavascript(
              source: r'''
          (() => {
            const row = document.querySelector('#coursetree .posCatalog_select.posCatalog_active');
            if (!row || !/^cur\d+$/.test(row.id)) return null;
            const count = row.querySelector('input.jobUnfinishCount')?.value ??
              row.querySelector('.catalog_points_yi .orangeNew')?.textContent ?? '';
            return {
              remaining: /^\d+$/.test(count.trim()) ? Number(count.trim()) : null,
              completed: !!row.querySelector('.icon_Completed'),
              preview: !!row.querySelector('.catalog_points_review')
            };
          })()
        ''',
            )
            .timeout(const Duration(seconds: 2)),
      );
      if (result is Map) return ChaoxingChapterTasks.fromJson(result);
    } catch (_) {}
    return null;
  }

  Future<void> _openChapterVideo() async {
    if (_chapterVideos.isEmpty || busy || loading || _viewingChapterVideo) {
      return;
    }
    final browser = controller;
    if (browser == null) return;
    final generation = pageGeneration;
    final videos = _chapterVideos;
    final selected = videos.length == 1
        ? videos.single
        : await showDialog<_ChapterVideoTask>(
            context: context,
            builder: (context) => SimpleDialog(
              title: const Text('选择原站视频'),
              children: [
                for (final (index, video) in videos.indexed)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, video),
                    child: Text(
                      '视频 ${index + 1} · ${video.completed ? '已完成' : '未完成'}',
                    ),
                  ),
              ],
            ),
          );
    if (!mounted || generation != pageGeneration || selected == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _viewingChapterVideo = true;
      _chapterVideoSelection = selected.id;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || generation != pageGeneration || !_viewingChapterVideo) {
      return;
    }
    try {
      final located = await _operate(browser, {
        'operation': 'chapterVideoTasks',
        'videoTask': selected.id,
        'videoView': 'unified',
      }, currentPage: true).timeout(const Duration(seconds: 2));
      if (located == true) return;
    } catch (_) {}
    if (mounted && generation == pageGeneration && _viewingChapterVideo) {
      setState(() {
        _viewingChapterVideo = false;
        _chapterVideoSelection = null;
      });
      feedback('当前视频任务点已变化，请重新读取章节。');
    }
  }

  Future<void> _returnFromChapterVideo() async {
    if (!_viewingChapterVideo || _refreshingChapterVideos) return;
    final browser = controller;
    if (browser == null) return;
    final generation = pageGeneration;
    setState(() => _refreshingChapterVideos = true);
    if (_chapterVideoSelection case final id?) {
      try {
        await _operate(browser, {
          'operation': 'chapterVideoTasks',
          'videoTask': id,
          'videoView': 'restore',
        }, currentPage: true).timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    final (videos, tasks) = await (
      _readChapterVideos(browser),
      _readChapterTasks(browser),
    ).wait;
    if (!mounted || generation != pageGeneration) return;
    setState(() {
      _refreshingChapterVideos = false;
      _viewingChapterVideo = false;
      _chapterVideos = videos;
      _chapterTasks = tasks;
      _chapterVideoSelection = null;
      if (_chapterVideoOverview && videos.isEmpty) {
        _chapterVideoOverview = false;
        _showOriginalPage = true;
      }
    });
    if (videos.isEmpty) feedback('当前标签未读到视频任务点，无法核对完成状态。');
  }

  bool get _hasWorksheetEdits =>
      _worksheet?.drafts.any((draft) => draft.changed) == true;

  bool _recordingInProgress(_Worksheet? sheet) =>
      sheet != null &&
      _currentWorksheet(sheet) &&
      (sheet.recordingAction != null || sheet.flow?.recording == true);

  Future<void> _leaveBrowser() async {
    final sheet = _worksheet;
    if (_closingWorksheet || _worksheetSubmission?.waiting == true) return;
    if (_recordingInProgress(sheet)) {
      feedback('请先结束录音。');
      return;
    }
    _closingWorksheet = true;
    try {
      if (_hasWorksheetEdits) {
        final discard = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('返回学习台？'),
            content: const Text('有修改尚未写入原站。返回后会清除这些修改。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('继续作答'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('返回学习台'),
              ),
            ],
          ),
        );
        if (discard != true) return;
      }
      if (!mounted || !identical(_worksheet, sheet)) return;
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.pop(context);
    } finally {
      _closingWorksheet = false;
    }
  }

  Future<void> _writeWorksheet(_Worksheet sheet) async {
    final browser = controller;
    if (browser == null || busy || !_currentWorksheet(sheet)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final request = _beginAnswer(stage: _AnswerStage.writeWorksheet);
    try {
      final confirmed = await _applyWorksheetEdits(sheet, browser);
      if (!_currentWorksheet(sheet)) return;
      final pending = sheet.drafts.where((draft) => draft.changed).length;
      setState(() {
        sheet.status = pending == 0
            ? '已写入 $confirmed 项。'
            : '已确认写入 $confirmed 项，$pending 项待核对。';
      });
    } catch (_) {
      if (_currentWorksheet(sheet)) {
        setState(() => sheet.status = '写入状态待确认，请返回原站核对。');
      }
    } finally {
      _finishAnswer(request);
    }
  }

  Future<int> _applyWorksheetEdits(
    _Worksheet sheet,
    InAppWebViewController browser,
  ) async {
    final changes = {
      for (final draft in sheet.drafts)
        if (draft.changed && draft.editable) draft.blank.id: draft,
    };
    if (changes.isEmpty) return 0;
    if (changes.values.any((draft) => !draft.valid)) {
      throw const SiteProblem('部分答案超出平台允许的长度，请检查后重试。');
    }
    final result = await _operate(browser, {
      'operation': 'writeWorksheet',
      'answers': changes.values.map((draft) => draft.toEdit()).toList(),
      'targetQuizKey': ?sheet.quizKey,
    }, currentPage: true).timeout(const Duration(minutes: 2));
    if (!_currentWorksheet(sheet) || result is! List) return 0;
    final sequenceDrafts = {
      for (final draft in sheet.drafts)
        if (draft.sequence) draft.blank.id: draft,
    };
    var confirmed = 0;
    setState(() {
      for (final row in result.whereType<Map>()) {
        final draft = changes.remove(row['id']);
        if (draft == null) {
          sequenceDrafts[row['id']]?.confirm(row);
          continue;
        }
        if (!draft.confirm(row)) continue;
        confirmed++;
        if (widget.site == Site.classviva) {
          if (!_keepsClassvivaDrafts(sheet.page)) classvivaDrafts.clear();
          classvivaDraftPage = sheet.page?.removeFragment();
          if (!draft.answered) {
            classvivaDrafts.remove(draft.blank.id);
          } else {
            classvivaDrafts[draft.blank.id] = DraftAnswer(
              draft.blank,
              draft.text,
              chosenOptions: draft.blank.options
                  .where((option) => draft.selection.contains(option.key))
                  .toList(),
            );
          }
        }
      }
    });
    return confirmed;
  }

  String _worksheetTitle(WorksheetFlowPage page, [_Worksheet? sheet]) {
    return [
      sheet?.drafts.firstOrNull?.blank.workTitle,
      page.title,
      widget.chapterTitle,
      widget.courseTitle,
    ].nonNulls.firstWhere(
      (title) => title.trim().isNotEmpty,
      orElse: () => widget.site.title,
    );
  }

  Future<void> _showWorksheetResult(_WorksheetSubmission flow) async {
    if (!mounted) return;
    setState(() => _worksheetSubmission = flow);
    final page = flow.page;
    if (page == null) return;
    if (widget.site == Site.unipus && page.phase == WorksheetPhase.review) {
      _unipusBankRecords.clear();
      _unipusBankTask = null;
    }
    if (!_queueAnswerBankResult(flow, page) &&
        page.phase == WorksheetPhase.review &&
        page.answerBankGrade == WorksheetBankGrade.unknown &&
        flow.bankSubmitted.isNotEmpty &&
        controller != null) {
      unawaited(_waitForAnswerBankGrade(controller!, flow, page));
    }
    if (page.published case final published?) {
      try {
        await _rememberPublishedReview(published);
        if (controller case final browser?
            when page.phase == WorksheetPhase.review &&
                published.questions.isEmpty) {
          unawaited(_waitForPublishedWorksheetReview(browser, flow, page));
        }
      } catch (_) {
        feedback('已读取批阅结果。公布答案暂未缓存。');
      }
    }
  }

  List<AnswerBankRecord> _publishedAnswerBankRecords(
    _WorksheetSubmission flow,
    WorksheetFlowPage page,
  ) {
    final published = page.published;
    if (published == null ||
        published.questions.isEmpty ||
        flow.bankQuestions.isEmpty ||
        published.quizKey != page.answerBankScope) {
      return const [];
    }
    final blanks = [
      for (final question in flow.bankQuestions)
        for (final draft in question.drafts) draft.blank,
    ];
    final preview = publishedAnswers(
      blanks,
      {published.quizKey: published},
      allowLetterMatch: true,
      previewFilled: true,
    );
    return [
      for (final question in flow.bankQuestions)
        ?question.published(preview.answers),
    ];
  }

  bool _queueAnswerBankResult(
    _WorksheetSubmission flow,
    WorksheetFlowPage page,
  ) {
    final publishedRecords = _publishedAnswerBankRecords(flow, page);
    final records = publishedRecords.isNotEmpty
        ? publishedRecords
        : flow.bankSubmitted;
    if (!flow.sentForGrading ||
        !isBankableSubmission(
          widget.site,
          flow.origin,
          page,
          records,
          hasPublishedAnswers: publishedRecords.isNotEmpty,
        )) {
      return false;
    }
    flow.bankPending = records;
    flow.bankSubmitted = const [];
    unawaited(_syncWorksheetAnswerBank(flow));
    return true;
  }

  late final _answerBank = widget.answerBank ?? AnswerBank();

  bool get _canReadHistoricalBank =>
      supportsAnswerBank(widget.site) &&
      _canExportAssignment &&
      widget.onHistoricalBankRead == null;

  Future<HistoricalBankResult> _readHistoricalBank(
    InAppWebViewController browser, {
    required bool fromCatalog,
  }) async {
    final history = _isChaoxingHistory(currentPage);
    final key = history
        ? await _historyQuizKey()
        : fromCatalog
        ? widget.targetQuizKey
        : _worksheetSubmission?.page?.quiz?.key;
    if (history && key == null) {
      return const HistoricalBankResult('历史记录无法唯一关联到课程目录中的测验');
    }
    if (widget.site == Site.chaoxing) {
      final data = await _operate(browser, {
        'operation': 'historicalBank',
        'targetQuizKey': ?key,
        if (history) 'historyQuizKey': key,
      }, currentPage: true).timeout(_questionReadTimeout);
      return HistoricalBankResult.fromWeb(
        widget.site,
        data is List ? data.singleOrNull : null,
      );
    }
    final data = await _operate(browser, {
      'operation': 'unipusBankRead',
      'deadline': DateTime.now().millisecondsSinceEpoch + 22000,
      if (fromCatalog) 'expectedTask': _unipusTask,
    }, currentPage: true).timeout(const Duration(seconds: 24));
    return HistoricalBankResult.fromWeb(widget.site, data);
  }

  Future<void> _scanHistoricalBank(InAppWebViewController browser) async {
    if (!mounted || _scanningHistoricalBank || _historicalBankDone) return;
    _scanningHistoricalBank = true;
    try {
      final clock = Stopwatch()..start();
      while (mounted && clock.elapsed < const Duration(seconds: 30)) {
        final page = currentPage;
        if (!loading &&
            _canExportAssignment &&
            (widget.site == Site.chaoxing || _isUnipusExercise(page))) {
          if (widget.site == Site.chaoxing && !_isChaoxingHistory(page)) {
            final status = await _operate(browser, {
              'operation': 'status',
            }).timeout(_questionReadTimeout);
            final row = status is List ? status.singleOrNull : null;
            if (row case {'review': false, 'editable': final int count}
                when count > 0) {
              _finishHistoricalBankScan(
                const HistoricalBankResult('原站未打开历史批阅，未进入作答'),
              );
              return;
            }
          }
          final generation = pageGeneration;
          final result = await _readHistoricalBank(browser, fromCatalog: true);
          if (!mounted) return;
          if (widget.site == Site.chaoxing && generation != pageGeneration) {
            continue;
          }
          if (result != HistoricalBankResult.noReview) {
            _finishHistoricalBankScan(result);
            return;
          }
        }
        if (!loading && !signingIn && error != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
      _finishHistoricalBankScan(
        HistoricalBankResult(
          isLoginUrl(widget.site, currentPage ?? _entry)
              ? '请先登录平台，再重新扫描'
              : '未找到可核验的历史批阅',
        ),
      );
    } catch (_) {
      _finishHistoricalBankScan(const HistoricalBankResult('读取批阅失败，可稍后重试'));
    } finally {
      _scanningHistoricalBank = false;
    }
  }

  void _finishHistoricalBankScan(HistoricalBankResult result) {
    if (!mounted || _historicalBankDone) return;
    _historicalBankDone = true;
    widget.onHistoricalBankRead?.call(result);
  }

  Future<void> _previewHistoricalBank() async {
    final browser = controller;
    if (browser == null || busy || loading || !_canReadHistoricalBank) return;
    final request = _beginAnswer(stage: _AnswerStage.historicalBank);
    final generation = pageGeneration;
    HistoricalBankResult result;
    try {
      result = await _readHistoricalBank(browser, fromCatalog: false);
    } catch (_) {
      result = const HistoricalBankResult('读取批阅失败，可稍后重试');
    } finally {
      _finishAnswer(request);
    }
    if (!mounted ||
        request.isCancelled ||
        widget.site == Site.chaoxing && generation != pageGeneration) {
      return;
    }
    if (result.records.isEmpty) {
      feedback(result.message);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('补录到共享题库？'),
        content: Text(
          '已核验满分，可补录 ${result.records.length} 题。'
          '只上传客观题答案和题目指纹，不上传账号、成绩或截图，也不会重新交卷。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认上传'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || busy) return;
    final upload = _beginAnswer(stage: _AnswerStage.bankUpload);
    try {
      final existing = await _answerBank.existing(result.records);
      if (!mounted) return;
      final pending = result.records
          .where((record) => !existing.contains(record.key))
          .toList();
      await _answerBank.sync(pending);
      final existingCount = existing.length;
      feedback(
        '已补录 ${result.records.length - existingCount} 题，跳过已收录 $existingCount 题。',
      );
    } on AnswerBankProblem catch (problem) {
      feedback(problem.message);
    } finally {
      _finishAnswer(upload);
    }
  }

  void _rememberUnipusBankPage(
    WorksheetFlowPage page,
    Map<String, AnswerBankRecord?> records,
  ) {
    final task = (page.key, page.answerBankScope);
    if (_unipusBankTask != task) {
      _unipusBankRecords.clear();
      _unipusBankTask = task;
    }
    for (final entry in records.entries) {
      if (entry.value case final record?) {
        _unipusBankRecords[entry.key] = record;
      } else {
        _unipusBankRecords.remove(entry.key);
      }
    }
  }

  Future<void> _waitForAnswerBankGrade(
    InAppWebViewController browser,
    _WorksheetSubmission flow,
    WorksheetFlowPage page,
  ) async {
    for (final delay in [400, 800, 1600, 3200]) {
      await Future<void>.delayed(Duration(milliseconds: delay));
      if (!mounted ||
          _worksheetSubmission != flow ||
          flow.page != page ||
          loading) {
        return;
      }
      WorksheetFlowPage? live;
      try {
        live = WorksheetFlowPage.fromWeb(
          await _worksheetFlow(browser, page: page, quizKey: page.quiz?.key),
        );
      } catch (_) {
        continue;
      }
      if (!mounted ||
          _worksheetSubmission != flow ||
          flow.page != page ||
          live == null ||
          live.source != page.source ||
          live.phase != WorksheetPhase.review) {
        return;
      }
      if (live.answerBankGrade != WorksheetBankGrade.unknown) {
        setState(() => flow.page = live);
        _queueAnswerBankResult(flow, live);
        return;
      }
    }
  }

  Future<void> _syncWorksheetAnswerBank(_WorksheetSubmission flow) async {
    if (!mounted || flow.bankSyncing || flow.bankPending.isEmpty) return;
    final records = flow.bankPending;
    setState(() {
      flow.bankSyncing = true;
      flow.bankStatus = '正在同步已核验答案…';
    });
    String status;
    try {
      await _answerBank.sync(records);
      flow.bankPending = const [];
      status = '已同步 ${records.length} 组已核验答案到题库。';
    } on AnswerBankProblem catch (problem) {
      status = problem.message;
    } catch (_) {
      status = '已核验答案暂未同步，请稍后重试。';
    }
    if (mounted) {
      setState(() {
        flow.bankSyncing = false;
        flow.bankStatus = status;
      });
    }
  }

  Future<void> _retrieveAnswerBank(_Worksheet sheet) async {
    final browser = controller;
    final scope = sheet.flow?.answerBankScope ?? sheet.quizKey ?? '';
    if (browser == null || busy || !_currentWorksheet(sheet)) {
      return;
    }
    final request = _beginAnswer(stage: _AnswerStage.answerBank);
    bool active() => !request.isCancelled && _currentWorksheet(sheet);
    Future<List<WorksheetDraft>> read() async => _readWorksheetDrafts(
      await _operate(browser, {
        'operation': 'worksheet',
        'targetQuizKey': ?sheet.quizKey,
      }, currentPage: true).timeout(_questionReadTimeout),
    );
    try {
      final current = await read();
      if (!active()) return;
      if (current.isEmpty) {
        feedback('原站题目已变化，请重新打开统一作答。');
        return;
      }
      setState(() => _reconcileWorksheet(sheet, current));
      final questions = AnswerBankQuestion.read(
        widget.site,
        scope,
        sheet.drafts,
      );
      if (questions.isEmpty) {
        feedback('当前没有可从题库填答的题目。');
        return;
      }
      final result = await _answerBank.lookup(questions, previewFilled: true);
      if (!active()) return;
      if (result.answers.isEmpty) {
        feedback(
          result.failed == 0
              ? '题库暂无当前题目的匹配答案。'
              : '未找到匹配答案，另有 ${result.failed} 组题目暂未查到。',
        );
        return;
      }
      final suggested = result.answers.map((answer) => answer.blank.id).toSet();
      final available = _suggestibleWorksheetIds(sheet.drafts);
      final skipped = {
        for (final question in questions)
          for (final draft in question.drafts)
            if (draft.canUseSuggestion && !suggested.contains(draft.blank.id))
              draft.blank: '题库暂无匹配答案或该题暂未查到',
      };
      setState(() => _answerStage = null);
      await _applyPreview(
        browser,
        AnswerPreview(result.answers, skipped),
        sheet.generation,
        previewOnly: !result.answers.any(
          (answer) => available.contains(answer.blank.id),
        ),
        keepDrafts: (accepted) async {
          final live = {
            for (final draft in await read()) draft.blank.id: draft,
          };
          if (!active()) return;
          if (live.isEmpty) {
            feedback('原站题目已变化，请重新打开统一作答。');
            return;
          }
          final verified = {
            for (final question in questions)
              if (question.drafts.every(
                (draft) => live[draft.blank.id]?.sameSource(draft) == true,
              ))
                for (final draft in question.drafts) draft.blank.id,
          };
          var added = 0;
          setState(() {
            _reconcileWorksheet(sheet, live.values.toList());
            final targets = {
              for (final draft in sheet.drafts) draft.blank.id: draft,
            };
            final writable = _suggestibleWorksheetIds(sheet.drafts);
            for (final suggestion in accepted.answers) {
              final id = suggestion.blank.id;
              if (verified.contains(id) &&
                  writable.contains(id) &&
                  targets[id]?.useSuggestion(suggestion) == true) {
                added++;
              }
            }
            sheet.status = added > 0
                ? '已添加 $added 项题库答案，可以核对后提交。'
                : '题目或答题状态已变化，请重新查询题库。';
          });
        },
      );
    } on AnswerBankProblem catch (problem) {
      if (active()) feedback(problem.message);
    } catch (_) {
      if (active()) feedback('暂时无法查询题库，请稍后重试。');
    } finally {
      _finishAnswer(request);
    }
  }

  Future<void> _waitForPublishedWorksheetReview(
    InAppWebViewController browser,
    _WorksheetSubmission flow,
    WorksheetFlowPage page,
  ) async {
    for (final delay in [350, 700, 1400, 2800]) {
      await Future<void>.delayed(Duration(milliseconds: delay));
      if (!mounted ||
          _worksheetSubmission != flow ||
          !identical(flow.page, page) ||
          flow.waiting ||
          loading) {
        return;
      }
      try {
        final published = await _saveLiveWorksheetReview(browser, page);
        if (published == null || published.questions.isNotEmpty) return;
      } catch (_) {
        return;
      }
    }
  }

  Future<PublishedReview?> _saveLiveWorksheetReview(
    InAppWebViewController browser,
    WorksheetFlowPage page,
  ) async {
    final quiz = page.quiz;
    if (quiz == null ||
        (page.phase != WorksheetPhase.review &&
            page.phase != WorksheetPhase.redoConfirm)) {
      return null;
    }
    final generation = pageGeneration;
    final live = WorksheetFlowPage.fromWeb(
      await _worksheetFlow(browser, page: page, quizKey: quiz.key),
    );
    if (!mounted ||
        generation != pageGeneration ||
        live?.quiz != quiz ||
        live?.phase != page.phase) {
      return null;
    }
    final published = live?.published;
    await _rememberPublishedReview(published);
    return published;
  }

  Future<void> _saveDisplayedReview(_WorksheetSubmission flow) async {
    final browser = controller;
    final page = flow.page;
    if (browser == null || page == null || flow.waiting) return;
    setState(() => flow.waitingMessage = '正在读取原站公布答案…');
    try {
      final published = await _saveLiveWorksheetReview(browser, page);
      if (!mounted || _worksheetSubmission != flow) return;
      final count =
          (published?.blankCount ?? 0) + (published?.choiceCount ?? 0);
      feedback(
        count > 0
            ? '已在本机保存 $count 项原站公布答案。'
            : '当前批阅页暂未读取到可匹配的公布答案。可打开原站的作答记录核对。',
      );
    } catch (_) {
      if (mounted) feedback('暂时无法读取或保存批阅答案，请重试。');
    } finally {
      if (mounted && _worksheetSubmission == flow) {
        setState(() => flow.waitingMessage = null);
      }
    }
  }

  Future<bool> _confirmWorksheetSubmit(
    WorksheetAction action,
    int empty,
  ) async {
    final detail = switch (widget.site) {
      Site.chaoxing => '正式提交会计入超星的作答次数。',
      Site.classviva => '接下来会显示测验的作答情况，核对后可确认交卷。',
      Site.unipus when action == WorksheetAction.step => '将确认本题，平台可能记录成绩。',
      _ => '将提交当前必修练习。',
    };
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(switch (action) {
              WorksheetAction.step => '确认本题？',
              _ when widget.site == Site.classviva => '核对整份测验？',
              _ => '提交作答？',
            }),
            content: Text('$detail${empty == 0 ? '' : '\n当前页有 $empty 项未作答。'}'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('继续作答'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(switch (action) {
                  WorksheetAction.step => '确认本题',
                  _ when widget.site == Site.classviva => '核对测验',
                  _ => '确认提交',
                }),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _startWorksheetAction(
    _Worksheet sheet,
    WorksheetAction action,
  ) async {
    final browser = controller;
    final page = sheet.flow;
    if (browser == null ||
        page == null ||
        !page.supports(action) ||
        page.recording ||
        sheet.recordingAction != null ||
        busy ||
        loading ||
        _worksheetSubmission != null ||
        !_currentWorksheet(sheet)) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final request = _beginAnswer();
    try {
      if (action == WorksheetAction.submit || action == WorksheetAction.step) {
        if (!await _confirmWorksheetSubmit(
          action,
          sheet.drafts.where((draft) => !draft.answered).length +
              page.recordings.where((row) => row.score.isEmpty).length,
        )) {
          return;
        }
      }
      if (!_currentWorksheet(sheet)) return;
      setState(() => _answerStage = _AnswerStage.writeWorksheet);
      await _applyWorksheetEdits(sheet, browser);
      if (!_currentWorksheet(sheet)) return;
      if (sheet.drafts.any((draft) => draft.changed)) {
        setState(() => sheet.status = '部分答案未写入。请核对草稿后再继续。');
        return;
      }
      final live = WorksheetFlowPage.fromWeb(
        await _worksheetFlow(
          browser,
          source: page.source,
          quizKey: sheet.quizKey,
          page: page,
        ),
      );
      if (!_currentWorksheet(sheet)) return;
      if (live == null || !live.supports(action)) {
        setState(() {
          sheet.status = '平台的作答状态已变化。请重新读取当前题目。';
        });
        return;
      }
      final flow = _WorksheetSubmission(live, _worksheetTitle(live, sheet));
      setState(() => _worksheetSubmission = flow);
      _finishAnswer(request);
      await _advanceWorksheetFlow(flow, action, sheet: sheet);
    } catch (_) {
      if (_currentWorksheet(sheet)) {
        setState(() => sheet.status = '无法确认已写入的答案。请重新读取题目。');
      }
    } finally {
      _finishAnswer(request);
    }
  }

  Future<void> _reopenWorksheet(_Worksheet sheet) async {
    if (!mounted || busy || !identical(_worksheet, sheet)) return;
    await _openWorksheet();
  }

  Future<void> _advanceWorksheetFlow(
    _WorksheetSubmission flow,
    WorksheetAction? action, {
    _Worksheet? sheet,
    Uri? reviewPage,
  }) async {
    final browser = controller;
    final before = flow.page ?? flow.origin;
    if (!mounted ||
        _worksheetSubmission != flow ||
        flow.waiting ||
        browser == null ||
        action != null && !before.supports(action)) {
      return;
    }
    final chaoxing = widget.site == Site.chaoxing;
    final redoConfirmation = before.phase == WorksheetPhase.redoConfirm;
    final verifyingRedo =
        action == WorksheetAction.redo || redoConfirmation || flow.redo != null;
    setState(() {
      flow.waitingMessage = switch (action) {
        WorksheetAction.submit when chaoxing => '正在校验答案…',
        WorksheetAction.redo => '正在打开重做确认…',
        WorksheetAction.confirm when redoConfirmation => '正在打开重做题目…',
        _ when verifyingRedo => '正在核对重做状态…',
        _ => '正在等待平台反馈…',
      };
      flow.problem = null;
      flow.httpStatus = null;
    });
    bool active() => mounted && _worksheetSubmission == flow;
    Map<String, AnswerBankRecord?>? verifiedBankPage;
    final wasSent = flow.sentForGrading;
    final pendingRedo = flow.redo;
    WorksheetPhase? transition() => switch (flow.redo) {
      _ChaoxingRedo() => WorksheetPhase.editor,
      _ when chaoxing && flow.sentForGrading => WorksheetPhase.review,
      _ => null,
    };
    try {
      if (reviewPage != null) {
        try {
          await browser.loadUrl(
            urlRequest: URLRequest(url: WebUri('$reviewPage')),
          );
        } catch (_) {
          if (active()) {
            setState(() {
              flow.sentForGrading = wasSent;
              flow.problem = '暂时无法打开这次作答的批阅页，请回到测验页核对。';
            });
          }
          return;
        }
      }
      if (action != null) {
        final captureBank =
            action == WorksheetAction.submit ||
            widget.site == Site.unipus &&
                const {
                  WorksheetAction.next,
                  WorksheetAction.previous,
                  WorksheetAction.step,
                }.contains(action);
        final bankQuestions = captureBank && sheet?.drafts.isNotEmpty == true
            ? AnswerBankQuestion.read(
                widget.site,
                before.answerBankScope,
                sheet!.drafts,
              )
            : const <AnswerBankQuestion>[];
        final bankPage = bankQuestions.isNotEmpty
            ? {
                for (final question in bankQuestions)
                  question.key: question.submitted(),
              }
            : null;
        if (chaoxing &&
            (action == WorksheetAction.redo ||
                action == WorksheetAction.confirm && redoConfirmation)) {
          try {
            await _saveLiveWorksheetReview(browser, before);
          } catch (_) {
            if (active()) feedback('暂未保存公布答案，可返回批阅后再点「获取答案」。');
          }
          if (!active()) return;
        }
        if (before.quiz case final quiz?
            when action == WorksheetAction.confirm && redoConfirmation) {
          flow.redo = _ChaoxingRedo(quiz.key, quiz.slot, quiz.instance);
        }
        flow.sentForGrading =
            !verifyingRedo &&
            (wasSent ||
                action == WorksheetAction.finish ||
                action == WorksheetAction.confirm ||
                action == WorksheetAction.step ||
                action == WorksheetAction.submit &&
                    supportsAnswerBank(widget.site));
        Object? clicked;
        try {
          clicked = await _worksheetFlow(
            browser,
            quizKey: sheet?.quizKey,
            page: before,
            action: action,
            transition: transition(),
            drafts: sheet?.drafts.isNotEmpty == true ? sheet?.drafts : null,
          );
        } catch (_) {
          // WebView may end evaluation as the native button navigates.
        }
        if (!active()) return;
        if (clicked == false) {
          flow.sentForGrading = wasSent;
          flow.redo = pendingRedo;
          setState(() {
            if (sheet != null && _currentWorksheet(sheet)) {
              _worksheetSubmission = null;
              sheet.status = '答案或题页发生变化，操作已取消。请重新读取题目。';
            } else {
              flow.problem = '平台页面已变化，请核对当前状态。';
            }
          });
          return;
        }
        if (bankPage != null) {
          if (widget.site == Site.chaoxing) {
            flow.bankQuestions = bankQuestions;
          }
          if (widget.site == Site.unipus) {
            if (action == WorksheetAction.submit) {
              _rememberUnipusBankPage(before, bankPage);
              flow.bankSubmitted = _unipusBankRecords.values.toList();
            } else if (clicked == true || action == WorksheetAction.step) {
              verifiedBankPage = bankPage;
            }
          } else {
            flow.bankSubmitted = bankPage.values.nonNulls.toList();
          }
        }
        if ({
          WorksheetAction.cancel,
          WorksheetAction.resume,
          WorksheetAction.redo,
        }.contains(action)) {
          flow.bankSubmitted = const [];
          flow.bankQuestions = const [];
        }
      }
      final elapsed = Stopwatch()..start();
      while (active() && elapsed.elapsed < const Duration(seconds: 24)) {
        if (flow.problem != null) return;
        if (flow.httpStatus case final status?) {
          setState(() {
            flow.sentForGrading = wasSent;
            final forbidden = widget.site == Site.classviva && status == 403;
            if (forbidden) {
              classvivaSaveForbidden = true;
              classvivaFailureStage ??=
                  classvivaReturnPage?.path == _classvivaSummary
                  ? '最终提交'
                  : '保存答题';
            }
            flow.problem = forbidden
                ? null
                : '${widget.site.title} 返回 HTTP $status。'
                      '${verifyingRedo ? '请核对重做状态。' : '请核对本次作答的结果。'}';
          });
          return;
        }
        if (currentPage case final page? when isLoginUrl(widget.site, page)) {
          setState(() {
            flow.sentForGrading = wasSent;
            flow.problem = '平台登录已失效。请在应用内重新登录后核对作答结果。';
          });
          return;
        }
        if (!loading) {
          WorksheetFlowPage? result;
          try {
            final data = await _worksheetFlow(
              browser,
              quizKey: sheet?.quizKey ?? _worksheet?.quizKey,
              page: before,
              transition: transition(),
              poll: true,
            );
            result = WorksheetFlowPage.fromWeb(data);
            if (result == null && widget.site == Site.unipus) {
              result = WorksheetFlowPage.fromWeb(
                await _worksheetFlow(
                  browser,
                  quizKey: sheet?.quizKey ?? _worksheet?.quizKey,
                  transition: transition(),
                  poll: true,
                ),
              );
            }
          } catch (_) {}
          if (!active()) return;
          final changed =
              result != null &&
              (result.version != before.version || action == null);
          if (result != null && changed) {
            if (result.phase == WorksheetPhase.editor) {
              if (flow.redo case final redo?
                  when result.quiz != null &&
                      result.quiz!.instance != redo.reviewInstance) {
                final quiz = result.quiz!;
                try {
                  await _fillChaoxingRedo(
                    browser,
                    [
                      {
                        'quizKey': quiz.key,
                        'slot': quiz.slot,
                        'instance': quiz.instance,
                      },
                    ],
                    pageGeneration,
                    requested: redo,
                  ).timeout(_questionReadTimeout);
                } catch (_) {
                  if (active()) feedback('公布答案暂未填入，请用「获取答案」核对。');
                }
                if (!active()) return;
                _worksheet?.images.cancel();
                setState(() {
                  _worksheet = null;
                  _worksheetSubmission = null;
                });
                await _openWorksheet(editor: result);
                return;
              }
              if (const {
                WorksheetAction.next,
                WorksheetAction.previous,
                WorksheetAction.resume,
                WorksheetAction.cancel,
                WorksheetAction.step,
              }.contains(action)) {
                if (verifiedBankPage case final verified?
                    when result.key == before.key &&
                        result.answerBankScope == before.answerBankScope) {
                  _rememberUnipusBankPage(before, verified);
                }
                setState(() => _worksheetSubmission = null);
                await _openWorksheet(editor: chaoxing ? result : null);
                return;
              }
              if (action == null &&
                  (widget.site == Site.classviva && !classvivaSaveForbidden ||
                      chaoxing &&
                          !flow.sentForGrading &&
                          flow.origin.phase == WorksheetPhase.editor)) {
                setState(() {
                  _worksheetSubmission = null;
                });
                await _openWorksheet(editor: chaoxing ? result : null);
                if (_worksheet case final reopened?
                    when mounted && _currentWorksheet(reopened)) {
                  setState(() {
                    reopened.status = '平台仍显示作答中。请核对答案后再提交。';
                  });
                }
                return;
              }
            } else if (switch (result.phase) {
              WorksheetPhase.review ||
              WorksheetPhase.redoConfirm when flow.redo != null => false,
              WorksheetPhase.confirm
                  when chaoxing &&
                      flow.sentForGrading &&
                      action != WorksheetAction.submit =>
                false,
              WorksheetPhase.review ||
              WorksheetPhase.receipt ||
              WorksheetPhase.blocked => true,
              WorksheetPhase.confirm when widget.site == Site.unipus => true,
              WorksheetPhase.summary when action == WorksheetAction.confirm =>
                false,
              _ =>
                !flow.sentForGrading ||
                    action != null && result.version != before.version,
            }) {
              if (result.phase == WorksheetPhase.confirm) {
                flow.sentForGrading = false;
              }
              if (verifiedBankPage case final verified?
                  when action == WorksheetAction.step &&
                      result.phase == WorksheetPhase.review &&
                      result.key == before.key &&
                      result.answerBankScope == before.answerBankScope) {
                _rememberUnipusBankPage(before, verified);
                flow.bankSubmitted = _unipusBankRecords.values.toList();
              }
              if (result.rejected) {
                flow.sentForGrading = false;
                flow.redo = null;
                flow.bankSubmitted = const [];
                flow.bankQuestions = const [];
              }
              flow.page = result;
              await _showWorksheetResult(flow);
              return;
            }
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      if (active()) {
        setState(
          () => flow.problem = verifyingRedo
              ? '暂未收到重做结果。可以继续核对当前状态。'
              : '暂未收到平台反馈。可核对结果后再决定下一步。',
        );
      }
    } finally {
      if (active()) setState(() => flow.waitingMessage = null);
    }
  }

  Future<void> _checkWorksheetResult(_WorksheetSubmission flow) async {
    final review =
        widget.site == Site.classviva &&
            flow.sentForGrading &&
            (currentPage == null || !isLoginUrl(widget.site, currentPage!))
        ? Uri.https(classvivaHost, '/mod/quiz/review.php', {
            'attempt': flow.origin.attempt,
          })
        : null;
    await _advanceWorksheetFlow(flow, null, reviewPage: review);
  }

  Future<void> _copyWorksheetAnswers() async {
    final drafts = _worksheet?.drafts ?? const <WorksheetDraft>[];
    final text = drafts
        .where((draft) => draft.answered)
        .map((draft) {
          final answer = draft.blank.isChoice
              ? draft.blank.options
                    .where((option) => draft.selection.contains(option.key))
                    .map((option) => option.display)
                    .join('，')
              : draft.text;
          return '${draft.blank.label}\n$answer';
        })
        .join('\n\n');
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    feedback('答案已复制。');
  }

  JsAlertResponse? _worksheetAlert(JsAlertRequest alert) {
    final flow = _worksheetSubmission;
    final message = alert.message?.trim() ?? '';
    if (flow?.waiting != true || message.isEmpty || !mounted) return null;
    setState(() {
      flow!.problem = message.length <= 800
          ? message
          : message.substring(0, 800);
    });
    return JsAlertResponse(handledByClient: true);
  }

  Widget? _recordingFigures(_Worksheet sheet) {
    final images = sheet.flow!.oralImages;
    if (images.isEmpty) return null;
    final key = images.map((i) => '${i.key}:${i.ready}').join('|');
    if (sheet.recordingImageKey != key) {
      sheet.recordingImageKey = key;
      sheet.recordingImages = _worksheetImages(sheet, images);
    }
    return WorksheetFigures(images, sheet.recordingImages!);
  }

  Future<Map<String, Uint8List>> _worksheetImages(
    _Worksheet sheet,
    List<QuestionImage> images,
  ) async {
    final browser = controller;
    if (browser == null || !_currentWorksheet(sheet)) return {};
    final data = await _readFigures(
      browser,
      images,
      sheet.images,
      (args) => _operate(browser, {
        ...args,
        'targetQuizKey': ?sheet.quizKey,
      }, currentPage: true).timeout(_questionReadTimeout),
      () => _currentWorksheet(sheet),
      allowScreenshot: false,
    );
    return {
      for (final entry in data.entries)
        entry.key: base64Decode(entry.value.split(',').last),
    };
  }

  Future<Map<String, String>> _readFigures(
    InAppWebViewController browser,
    Iterable<QuestionImage> images,
    AnswerCancellation request,
    Future<Object?> Function(Map<String, Object?>) operate,
    bool Function() active, {
    bool allowScreenshot = true,
  }) => readQuestionImages(
    images,
    operate: operate,
    screenshot: () => _captureQuestion(browser),
    readResource: allowScreenshot
        ? Platform.isWindows
              ? (source) => _readQuestionResource(browser, source)
              : null
        : (source) => _readDocumentPage(browser, source, request),
    readDocumentPage: (source) => _readDocumentPage(browser, source, request),
    isCurrent: active,
    allowScreenshot: allowScreenshot,
  );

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
    Future<void> Function(AnswerPreview)? keepDrafts,
    String thinking = '',
    bool previewOnly = false,
    String note = '',
  }) async {
    if (!mounted) return;
    if (generation != pageGeneration) {
      feedback('页面已切换，请在当前题页重新生成答案。');
      return;
    }
    final dialog = DialogRoute<Object>(
      context: context,
      builder: (_) => _AnswerReview(
        preview,
        worksheet: keepDrafts != null,
        thinking: thinking,
        previewOnly: previewOnly,
        note: note,
      ),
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
                thinking: thinking,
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
    if (keepDrafts != null) {
      await keepDrafts(preview);
      return;
    }
    if (generation != pageGeneration) {
      feedback('页面已切换，请在当前题页重新生成答案。');
      return;
    }
    if (preview.answers.any(
      (draft) =>
          draft.blank.clips.isNotEmpty ||
          draft.blank.images.any((image) => image.documentPage),
    )) {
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
    final choiceChanges = <String, int>{
      if (result is List)
        for (final row in result.whereType<Map>())
          if (row['id'] case final String id)
            if (row['previousIndex'] case final int index) id: index,
    };
    final changes = <String, String>{
      if (result is List)
        for (final row in result.whereType<Map>())
          if (row['id'] case final String id)
            if (row['previous'] case final String previous) id: previous,
    };
    if (classviva &&
        (changes.isNotEmpty || choiceChanges.isNotEmpty) &&
        _isClassvivaPage(page) &&
        page?.path == _classvivaAttempt) {
      if (!_keepsClassvivaDrafts(page)) classvivaDrafts.clear();
      classvivaDraftPage = page;
      setState(() {
        classvivaEdits = [
          for (final draft in preview.answers)
            if (changes.containsKey(draft.blank.id) ||
                choiceChanges.containsKey(draft.blank.id))
              (
                draft: draft,
                previous: changes[draft.blank.id] ?? '',
                previousIndex: choiceChanges[draft.blank.id],
                previousDraft: classvivaDrafts[draft.blank.id],
              ),
        ];
        for (final edit in classvivaEdits) {
          classvivaDrafts[edit.draft.blank.id] = edit.draft;
        }
      });
    }
    final filled = classviva
        ? changes.length + choiceChanges.length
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
          ? '已填入 $filled ${hasChoices ? '项答案' : '个空'}。请核对后使用原站「保存答题」。'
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
              'previousIndex': ?edit.previousIndex,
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

  Future<void> _copyAllClassvivaDrafts() async {
    final rows = <String, String>{};
    for (final draft in classvivaDrafts.values) {
      final answer = draft.chosenOptions.isEmpty
          ? draft.value
          : draft.chosenOptions.map((option) => option.display).join('，');
      if (answer.trim().isNotEmpty) {
        rows[draft.blank.id] = '${draft.blank.label}  $answer';
      }
    }
    for (final draft in _worksheet?.drafts ?? const <WorksheetDraft>[]) {
      if (!draft.answered) continue;
      final answer = draft.blank.isChoice
          ? draft.blank.options
                .where((option) => draft.selection.contains(option.key))
                .map((option) => option.display)
                .join('，')
          : draft.text;
      rows[draft.blank.id] = '${draft.blank.label}  $answer';
    }
    if (rows.isEmpty) {
      feedback('当前没有可复制的作答草稿。');
      return;
    }
    await Clipboard.setData(ClipboardData(text: rows.values.join('\n')));
    feedback('已复制 ${rows.length} 项作答草稿。');
  }

  bool get _watchesChaoxingReviews {
    final page = currentPage;
    return widget.site == Site.chaoxing &&
        (_canExportAssignment ||
            (page != null &&
                Site.chaoxing.permits(page) &&
                page.path == '/ananas/modules/work/index.html'));
  }

  bool _isChaoxingHistory(Uri? page) =>
      widget.site == Site.chaoxing &&
      page != null &&
      Site.chaoxing.permits(page) &&
      page.path == '/mooc-ans/work/record-list';

  Future<String?> _historyQuizKey() async {
    final page = currentPage;
    if (page == null || !_isChaoxingHistory(page)) return null;
    final known = await _publishedReviews.load();
    if (!mounted || currentPage != page) return null;
    return chaoxingHistoryQuizKey(page, [
      ?widget.targetQuizKey,
      ...known.keys,
      ...widget.knownChaoxingQuizKeys,
    ]);
  }

  Future<void> _watchChaoxingReviews(InAppWebViewController browser) async {
    if (!mounted || !_watchesChaoxingReviews) return;
    try {
      final generation = pageGeneration;
      final historyKey = await _historyQuizKey();
      if (!mounted || generation != pageGeneration) return;
      await _operate(browser, {
        'operation': 'watchReview',
        'reviewToken': _reviewToken,
        'targetQuizKey': ?widget.targetQuizKey,
        'historyQuizKey': ?historyKey,
      }, currentPage: true);
    } catch (_) {}
  }

  void _onChaoxingReview(
    InAppWebViewController browser,
    List<dynamic> arguments,
  ) {
    if (!mounted ||
        !_watchesChaoxingReviews ||
        arguments.length < 3 ||
        arguments.first != _reviewToken) {
      return;
    }
    final generation = pageGeneration;
    _reviewEvents = _reviewEvents.then((_) async {
      if (!mounted) return;
      try {
        switch (arguments) {
          case [_, 'review', final Map row]:
            await _rememberPublishedReview(PublishedReview.fromJson(row));
            if (_redo?.editInstance != null) {
              await _fillChaoxingRedoAnswers(
                browser,
                generation,
                _redo!,
                _redo!.editInstance!,
              );
            }
          case [
            _,
            'redo',
            {
              'quizKey': final String quizKey,
              'slot': final String slot,
              'instance': final String instance,
            },
            final Map row,
          ]:
            final review = PublishedReview.fromJson(row);
            if (review == null || review.quizKey != quizKey) return;
            if (_worksheetSubmission?.redo case final pending?
                when pending.quizKey == quizKey &&
                    pending.slot == slot &&
                    pending.reviewInstance == instance) {
              return;
            }
            _redo = _ChaoxingRedo(quizKey, slot, instance);
            if (review.questions.isNotEmpty) {
              await _rememberPublishedReview(review);
            }
          case [_, 'edit', final List pages] when generation == pageGeneration:
            await _fillChaoxingRedo(browser, pages, generation);
        }
      } catch (_) {
        if (mounted && generation == pageGeneration) {
          feedback(
            arguments[1] == 'edit' ? '重做答案暂未填入，请用「获取答案」核对。' : '无法在本机保存超星公布答案。',
          );
        }
      }
    });
  }

  Future<void> _rememberPublishedReview(PublishedReview? review) async {
    if (review != null && review.questions.isNotEmpty) {
      await _publishedReviews.remember([review]);
    }
  }

  Future<void> _fillChaoxingRedo(
    InAppWebViewController browser,
    List<Object?> pages,
    int generation, {
    _ChaoxingRedo? requested,
  }) async {
    final redo = requested ?? _redo;
    if (redo == null) return;
    if (!DateTime.now().isBefore(redo.expires)) {
      if (identical(redo, _redo)) _redo = null;
      return;
    }
    final instances = [
      for (final page in pages.whereType<Map>())
        if (page
            case {
              'quizKey': final String key,
              'slot': final String slot,
              'instance': final String instance,
            }
            when key == redo.quizKey &&
                slot == redo.slot &&
                instance != redo.reviewInstance &&
                (redo.editInstance == null || instance == redo.editInstance))
          instance,
    ];
    if (instances.length != 1 || loading) return;
    final instance = instances.single;
    redo.editInstance ??= instance;
    await _fillChaoxingRedoAnswers(browser, generation, redo, instance);
  }

  Future<void> _fillChaoxingRedoAnswers(
    InAppWebViewController browser,
    int generation,
    _ChaoxingRedo redo,
    String instance,
  ) async {
    final saved = await _publishedReviews.load();
    bool active() =>
        mounted &&
        !loading &&
        generation == pageGeneration &&
        (identical(_redo, redo) ||
            identical(_worksheetSubmission?.redo, redo)) &&
        redo.editInstance == instance &&
        DateTime.now().isBefore(redo.expires);
    if (!active() || saved[redo.quizKey]?.questions.isNotEmpty != true) return;
    final target = {'targetQuizKey': redo.quizKey, 'quizInstance': instance};
    final collected = await _operate(browser, {
      'operation': 'collect',
      'includeFilled': true,
      ...target,
    }, currentPage: true);
    if (!active() || collected is! List) return;
    final blanks = [
      for (final row in collected.whereType<Map>())
        if (row['quizKey'] == redo.quizKey)
          Blank.fromJson(Map<String, dynamic>.from(row)),
    ];
    final answers = publishedAnswers(blanks, saved).answers;
    if (answers.isEmpty) return;
    final result = await _operate(browser, {
      'operation': 'fill',
      'answers': answers.map((draft) => draft.toJson()).toList(),
      ...target,
    }, currentPage: true);
    if (active() && result is int && result > 0) {
      feedback('重做已填入 $result 项原站公布答案，请核对后提交。');
    }
  }

  Future<void> _publishedWorksheetAnswers(
    InAppWebViewController browser,
    _Worksheet sheet,
  ) async {
    if (!_currentWorksheet(sheet)) return;
    final candidates = {
      for (final draft in sheet.drafts) draft.blank.id: draft,
    };
    final saved = await _publishedReviews.load();
    if (!_currentWorksheet(sheet)) return;
    final available = _suggestibleWorksheetIds(sheet.drafts);
    final preview = publishedAnswers(
      candidates.values.map((draft) => draft.blank).toList(),
      saved,
      allowLetterMatch: true,
      previewFilled: true,
    );
    if (preview.answers.isEmpty) {
      feedback(
        saved[sheet.quizKey]?.questions.isNotEmpty == true
            ? '本机已保存这份测验的公布答案，当前空白题没有匹配项。'
            : '本机尚未保存这份测验的公布答案。请从超星「查看作答记录」打开已出正确答案的那次批阅，再点「获取答案」。',
      );
      return;
    }
    await _applyPreview(
      browser,
      preview,
      sheet.generation,
      previewOnly: !preview.answers.any(
        (suggestion) => available.contains(suggestion.blank.id),
      ),
      keepDrafts: (accepted) async {
        final live = _readWorksheetDrafts(
          await _operate(browser, {
            'operation': 'worksheet',
            'targetQuizKey': ?sheet.quizKey,
          }, currentPage: true).timeout(_questionReadTimeout),
        );
        if (!_currentWorksheet(sheet)) return;
        if (live.isEmpty) {
          feedback('原站题目已变化，请重新打开统一作答。');
          return;
        }
        final verified = {
          for (final draft in live)
            if (candidates[draft.blank.id] case final original?
                when draft.sameSource(original))
              draft.blank.id,
        };
        var added = 0;
        setState(() {
          _reconcileWorksheet(sheet, live);
          final targets = {
            for (final draft in sheet.drafts) draft.blank.id: draft,
          };
          final writable = _suggestibleWorksheetIds(sheet.drafts);
          for (final suggestion in accepted.answers) {
            final id = suggestion.blank.id;
            if (verified.contains(id) &&
                writable.contains(id) &&
                targets[id]?.useSuggestion(suggestion) == true) {
              added++;
            }
          }
          sheet.status = added > 0
              ? '已添加 $added 项公布答案，请核对草稿。'
              : '题目或答题状态已变化，请重新获取公布答案。';
        });
      },
    );
  }

  Future<void> _publishedAnswers({
    bool currentPage = true,
    _Worksheet? sheet,
  }) async {
    final browser = controller;
    if (browser == null || busy) return;
    final generation = pageGeneration;
    setState(() => busy = true);
    try {
      if (sheet != null) {
        await _publishedWorksheetAnswers(browser, sheet);
        return;
      }
      final historyKey = await _historyQuizKey();
      if (!mounted || generation != pageGeneration) return;
      final historical = _isChaoxingHistory(this.currentPage);
      if (historical && historyKey == null) {
        feedback('暂无法确认这份历史批阅对应的测验。请同步超星课程目录后重试。');
        return;
      }
      final result = await _operate(browser, {
        'operation': 'review',
        'historyQuizKey': ?historyKey,
      }, currentPage: currentPage);
      final reviews = [
        if (result is List)
          for (final row in result.whereType<Map>())
            if (PublishedReview.fromJson(row) case final PublishedReview review)
              review,
      ];
      if (reviews.isEmpty) {
        feedback(
          historical
              ? '这次作答暂未读到公布答案。请等批阅结果加载后再试。'
              : '尚未读到对应的章节测验。请打开该测验所在的章节标签，等待题目或批阅结果加载后重试。',
        );
        return;
      }
      final graded = reviews.where(
        (review) =>
            review.questions.isNotEmpty || review.progress.lastAttempt != null,
      );
      if (graded.isNotEmpty) await _publishedReviews.remember(graded);
      final saved = await _publishedReviews.load();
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
        final preview = publishedAnswers(blanks, saved, allowLetterMatch: true);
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
                        '提交后是否公开答案由课程设置决定；能否继续作答以原站显示为准。',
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
                    if (!blanks.any((blank) => blank.quizKey == review.quizKey))
                      Text(
                        review.progress.exhausted
                            ? '已达到已知作答上限。'
                            : review.progress.retryAvailable
                            ? '在原站确认「重做」后，学习台会填入可匹配的公布答案。'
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
        if (draft.blank.quizKey.isNotEmpty)
          'targetQuizKey': draft.blank.quizKey,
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
    try {
      final script = await _answerScript;
      await browser
          .callAsyncJavaScript(
            functionBody:
                'return await ($script)({operation: "prepareMedia", site: "${widget.site.name}"});',
          )
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // Inline media can still be collected if probing other frames fails.
    }
  }

  Future<MediaResource?> _downloadQuestionMedia(
    Uri uri,
    Uri? referrer,
    int limit, {
    Future<void>? cancelled,
    MediaByteRange? range,
  }) async {
    if (!schoolMediaUri(uri, referrer)) return null;
    if (widget.interceptRequest case final intercept?) {
      final header = questionMediaRangeHeader(uri, range);
      final response = await intercept(
        WebResourceRequest(
          url: WebUri('$uri'),
          method: 'GET',
          isForMainFrame: false,
          headers: header == null ? null : {'Range': header},
        ),
      );
      final bytes = response?.data;
      final expected = questionMediaResponseLength(
        response?.statusCode,
        response?.headers?.entries
            .where((entry) => entry.key.toLowerCase() == 'content-range')
            .firstOrNull
            ?.value,
        range,
      );
      if (expected == null || bytes == null) return null;
      if (expected > limit || bytes.length > limit) {
        throw MediaSizeProblem(limit);
      }
      if (expected >= 0 && bytes.length != expected) return null;
      return (bytes: bytes, mimeType: response?.contentType);
    }
    return readSchoolMedia(
      uri,
      referrer,
      limit,
      userAgent: schoolUserAgent,
      cookies: widget.session?.cookies,
      cancelled: cancelled,
      range: range,
    );
  }

  Future<MediaResource?> _readMediaBlob(
    InAppWebViewController browser,
    String source,
    bool Function() active,
  ) async {
    final bytes = BytesBuilder(copy: false);
    int? total;
    String? mime;
    while (active() && (total == null || bytes.length < total)) {
      final data = await _operate(browser, {
        'operation': 'mediaBlob',
        'blobRead': {'source': source, 'offset': bytes.length},
      }, currentPage: true).timeout(const Duration(seconds: 15));
      if (data is! Map || data['data'] is! String || data['size'] is! int) {
        return null;
      }
      final actual = data['size'] as int;
      final encoded = data['data'] as String;
      if (actual <= 0 ||
          actual > 48 * 1024 * 1024 ||
          total != null && actual != total ||
          encoded.isEmpty ||
          encoded.length > 524288) {
        return null;
      }
      final chunk = base64Decode(encoded);
      if (chunk.isEmpty || bytes.length + chunk.length > actual) return null;
      total = actual;
      bytes.add(chunk);
      mime = data['mime'] as String?;
    }
    return total == bytes.length
        ? (bytes: bytes.takeBytes(), mimeType: mime)
        : null;
  }

  Future<({Map<String, MaterialContent> documents, Map<String, String> errors})>
  _readAnswerDocuments(
    List<Blank> blanks,
    AiSettings settings,
    AnswerCancellation request,
    bool Function() active,
  ) async {
    final loaded = <String, MaterialContent>{};
    final errors = <String, String>{};
    final pending = {
      for (final blank in blanks)
        for (final document in blank.documents) document.key: document,
    };
    for (final file in pending.values.take(12)) {
      if (!active()) break;
      try {
        loaded[file.key] = await _readQuestionDocument(
          file,
          imageLimit: settings.vision ? 8 : 0,
          active: active,
          cancelled: request.whenCancelled,
        );
      } on MaterialProblem catch (problem) {
        errors[file.key] = '${file.title}：${problem.message}';
      } on TranscriptionProblem catch (problem) {
        errors[file.key] = '${file.title}：${problem.message}';
      } catch (_) {
        errors[file.key] = '「${file.title}」内容无法读取。';
      }
    }
    return (documents: loaded, errors: errors);
  }

  Future<MaterialContent> _readQuestionDocument(
    QuestionDocument file, {
    required int imageLimit,
    required bool Function() active,
    Future<void>? cancelled,
  }) async {
    final uri = Uri.tryParse(file.source);
    final data = uri == null
        ? null
        : await _downloadQuestionMedia(
            uri,
            Uri.tryParse(file.referrer),
            materialFileLimit,
            cancelled: cancelled,
          );
    if (!active()) throw const MaterialProblem('已取消读取材料。');
    if (data == null) throw const MaterialProblem('暂时无法从原站读取。');
    final extension = switch (data.mimeType?.split(';').first) {
      'application/pdf' => 'pdf',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document' =>
        'docx',
      'application/vnd.openxmlformats-officedocument.presentationml.presentation' =>
        'pptx',
      _ =>
        [
              uri?.path.split('.').last,
              uri?.queryParameters['filename']?.split('.').last,
              file.title.split('.').last,
            ]
            .whereType<String>()
            .map((ext) => ext.toLowerCase())
            .where(const {'pdf', 'docx', 'pptx', 'txt', 'md'}.contains)
            .firstOrNull,
    };
    if (extension == null) throw const MaterialProblem('此格式需要原站文档查看器。');
    final bytes = data.bytes;
    return readMaterialFile(
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      extension,
      imageLimit: imageLimit,
      pageBounded: true,
      isCurrent: active,
    );
  }

  Future<Map<String, String>> _collectTranscripts(
    InAppWebViewController browser,
    Iterable<QuestionMedia> clips,
    AiSettings? settings,
    int generation, {
    required AnswerCancellation cancellation,
    Map<String, List<QuestionVideoFrame>>? videoFrames,
    Map<String, String>? visualErrors,
  }) async {
    bool isCurrent() =>
        mounted && generation == pageGeneration && !cancellation.isCancelled;
    final errors = <String, String>{};
    if (!isCurrent()) return errors;
    final cacheKey = transcriptionCacheKey(settings);
    if (_transcriptionCacheKey != cacheKey) {
      questionTranscripts.clear();
      _transcriptionCacheKey = cacheKey;
    }
    final needed = <String, QuestionMedia>{
      for (final clip in clips)
        if (!questionTranscripts.containsKey(clip.key) ||
            clip.isVideo && videoFrames != null)
          clip.key: clip,
    };
    for (final entry in needed.entries) {
      if (!isCurrent()) break;
      final clip = entry.value;
      final frames = clip.isVideo && videoFrames != null;
      Future<PreparedQuestionMedia>? processing;
      Future<PreparedQuestionMedia> prepare({required bool audio}) {
        return processing ??= prepareQuestionMedia(
          clip,
          read: (uri, limit, range) => _downloadQuestionMedia(
            uri,
            Uri.tryParse(clip.referrer),
            limit,
            cancelled: cancellation.whenCancelled,
            range: range,
          ),
          readBlob: (source) => _readMediaBlob(browser, source, isCurrent),
          audio: audio,
          frames: frames,
          isCurrent: isCurrent,
          cancelled: cancellation.whenCancelled,
        );
      }

      try {
        if (_cachedAudio.read(clip, settings) case final cached?) {
          questionTranscripts.putIfAbsent(entry.key, () => cached);
        }
        if (!questionTranscripts.containsKey(entry.key)) {
          setState(() => _answerStage = _AnswerStage.transcripts);
          try {
            final transcript = await transcribeQuestionMedia(
              clip,
              read: (uri, referrer, limit) => _downloadQuestionMedia(
                uri,
                referrer,
                limit,
                cancelled: cancellation.whenCancelled,
              ),
              baseUrl: settings?.baseUrl ?? '',
              apiKey: settings?.apiKey ?? '',
              settings: settings?.transcription,
              isCurrent: isCurrent,
              cancelled: cancellation.whenCancelled,
              prepareAudio: () async => (await prepare(audio: true)).audio,
              transcribeLocally: (model, audio) async =>
                  (await LocalSpeechModels.open()).transcribe(
                    model,
                    audio,
                    cancelled: cancellation.whenCancelled,
                  ),
            );
            if (isCurrent()) {
              questionTranscripts[entry.key] = transcript;
              _cachedAudio.remember(clip, settings, transcript);
            }
          } on TranscriptionProblem catch (problem) {
            errors[entry.key] = problem.message;
          } catch (_) {
            errors[entry.key] = '无法读取此片段或连接转写服务。';
          }
        }
        if (frames && isCurrent()) {
          setState(() => _answerStage = _AnswerStage.frames);
          try {
            final prepared = await prepare(audio: false);
            if (prepared.frames.isNotEmpty) {
              videoFrames[entry.key] = prepared.frames;
            } else {
              visualErrors?[entry.key] = '原站视频的画面未能解码。';
            }
          } on TranscriptionProblem catch (problem) {
            visualErrors?[entry.key] = problem.message;
          } catch (_) {
            visualErrors?[entry.key] = '原站视频的画面未能读取。';
          }
        }
      } finally {
        if (processing case final pending?) {
          try {
            await (await pending).dispose();
          } catch (_) {}
        }
      }
    }
    return errors;
  }

  Future<void> _showQuestionTranscripts({_Worksheet? sheet}) async {
    final browser = controller;
    if (browser == null || busy || loading) return;
    final generation = pageGeneration;
    final cancellation = _beginAnswer(stage: _AnswerStage.transcripts);
    bool active() =>
        mounted &&
        generation == pageGeneration &&
        _answerRequest == cancellation &&
        !cancellation.isCancelled;
    try {
      final settings = await widget.store.aiSettings();
      if (sheet == null) await _prepareQuestionMedia(browser);
      if (!active()) return;
      final data = sheet == null
          ? await _operate(browser, {'operation': 'media'}, currentPage: true)
          : null;
      if (!active()) return;
      final entries = [
        if (sheet != null)
          for (final (index, clip) in {
            for (final draft in sheet.drafts)
              for (final clip in draft.blank.clips) clip.key: clip,
          }.values.indexed)
            (label: '${clip.kind} ${index + 1}', clip: clip),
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
        browser,
        entries.map((entry) => entry.clip),
        settings,
        generation,
        cancellation: cancellation,
      );
      if (!mounted || !active()) return;
      setState(() => _answerStage = null);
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
      if (active()) feedback('无法读取当前题目的音视频。');
    } finally {
      _finishAnswer(cancellation);
    }
  }

  Future<void> _exportAssignment() async {
    final browser = controller;
    if (browser == null || busy || loading || !_canExportAssignment) return;
    final generation = pageGeneration;
    final request = _beginAnswer(stage: _AnswerStage.export);
    bool active() =>
        mounted && generation == pageGeneration && !request.isCancelled;
    Directory? temporary;
    try {
      await _prepareQuestionMedia(browser);
      if (!active()) return;
      final data = await _operate(browser, {
        'operation': 'inspectAssignment',
      }, currentPage: true).timeout(_questionReadTimeout);
      if (!active()) return;
      final pages = [
        if (data is List)
          for (final row in data.whereType<Map>()) AssignmentPage.fromJson(row),
      ];
      if (pages.isEmpty) {
        feedback('尚未读到作业内容，请打开题页并等待原站加载。');
        return;
      }
      final images = await readQuestionImages(
        pages.expand((page) => page.images),
        operate: (arguments) async {
          if (!mounted || generation != pageGeneration) return null;
          final action = arguments['operation'] == 'image'
              ? 'inspectAssignmentImage'
              : 'closeImage';
          return _operate(browser, {
            ...arguments,
            'operation': action,
          }, currentPage: true).timeout(_questionReadTimeout);
        },
        screenshot: () => _captureQuestion(browser),
        readResource: Platform.isWindows
            ? (source) => _readQuestionResource(browser, source)
            : null,
        readDocumentPage: (source) =>
            _readDocumentPage(browser, source, request),
        isCurrent: active,
      );
      if (!active()) return;
      final Directory directory;
      if (Platform.isAndroid) {
        directory = temporary = await (await getTemporaryDirectory())
            .createTemp('study-assignment-');
      } else {
        final root =
            widget.store.supportDirectory ??
            await getDownloadsDirectory() ??
            await getApplicationSupportDirectory();
        directory = Directory('${root.path}${Platform.pathSeparator}学习台作业');
      }
      try {
        final archive = await writeAssignmentArchive(
          directory,
          site: widget.site,
          pages: pages,
          images: images,
          isCurrent: active,
          read: (uri, referrer, limit) => _downloadQuestionMedia(
            uri,
            referrer,
            limit,
            cancelled: request.whenCancelled,
          ),
          readBlob: (source) => _readMediaBlob(browser, source, active),
          prepare: (clip) => prepareQuestionMedia(
            clip,
            read: (uri, limit, range) => _downloadQuestionMedia(
              uri,
              Uri.tryParse(clip.referrer),
              limit,
              cancelled: request.whenCancelled,
              range: range,
            ),
            readBlob: (source) => _readMediaBlob(browser, source, active),
            audio: true,
            frames: clip.isVideo,
            isCurrent: active,
            cancelled: request.whenCancelled,
          ),
        );
        if (archive == null) return;
        if (Platform.isAndroid) {
          try {
            if (!active()) return;
            final saved = await const MethodChannel(
              'study_alarm/assignment_export',
            ).invokeMethod<bool>('save', {'path': archive.path});
            if (saved == true && active()) feedback('作业导出已保存。');
          } finally {
            await archive.delete();
          }
        } else if (mounted && active()) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('作业已导出到 ${directory.path}'),
              action: SnackBarAction(
                label: '复制路径',
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: archive.path)),
              ),
            ),
          );
        }
      } finally {
        await temporary?.delete();
      }
    } catch (_) {
      if (active()) feedback('无法导出当前作业，请检查题页或保存位置后重试。');
    } finally {
      _finishAnswer(request);
    }
  }

  void _reconcileWorksheet(_Worksheet sheet, List<WorksheetDraft> live) {
    final previous = [...sheet.drafts];
    final reconciled = <WorksheetDraft>[];
    int uniqueIndex(bool Function(WorksheetDraft) test) {
      var found = -1;
      for (var index = 0; index < previous.length; index++) {
        if (!test(previous[index])) continue;
        if (found >= 0) return -1;
        found = index;
      }
      return found;
    }

    var removed = 0;
    for (final current in live) {
      var index = uniqueIndex((draft) => draft.sameSource(current));
      if (index < 0) {
        index = uniqueIndex((draft) => draft.sameStableSource(current));
      }
      if (index < 0) {
        reconciled.add(current);
        continue;
      }
      final draft = previous.removeAt(index);
      if (draft.sameSource(current)) {
        reconciled.add(draft);
        continue;
      }
      if (draft.changed && draft.sameOriginalAnswer(current)) {
        current.resume(draft);
      } else if (draft.changed) {
        removed++;
      }
      reconciled.add(current);
    }
    removed += previous.where((draft) => draft.changed).length;
    if (!listEquals(sheet.drafts, reconciled)) sheet.drafts = reconciled;
    if (removed > 0) {
      sheet.status = '$removed 项草稿已不在当前题页，请重新核对。';
    }
  }

  Future<void> _smartAnswer() async {
    if (busy || loading) return;
    if (_visibleWorksheet == null && supportsAnswerBank(widget.site)) {
      if (_worksheet case final sheet?
          when _currentWorksheet(sheet) && sheet.viewingSource) {
        _returnFromSource();
      } else {
        await _openWorksheet();
      }
      if (!mounted || _visibleWorksheet == null) return;
    }
    await _answer(smart: true);
  }

  Future<void> _answer({
    Map<String, _MathCheck> repairs = const {},
    bool smart = false,
  }) async {
    final browser = controller;
    if (browser == null || busy || loading) return;
    final sheet = _visibleWorksheet;
    if (sheet != null && !_currentWorksheet(sheet)) return;
    _thinking.value = '';
    final candidates = <String, WorksheetDraft>{};
    final sequences = <String, List<WorksheetDraft>>{};
    final generation = pageGeneration;
    final request = _beginAnswer(stage: _AnswerStage.questions);
    bool active() =>
        mounted &&
        generation == pageGeneration &&
        _answerRequest == request &&
        !request.isCancelled &&
        (sheet == null || _currentWorksheet(sheet));
    final matched = <DraftAnswer>[];
    final bankIds = <String>{};
    final origins = <String, WorksheetDraft>{};
    var matchNote = '';
    Future<void> offer(AnswerPreview ai, {String note = ''}) async {
      if (!active()) return;
      final preview = AnswerPreview([...matched, ...ai.answers], ai.skipped);
      if (preview.answers.isEmpty && preview.skipped.isEmpty) {
        feedback(note.isEmpty ? 'AI 没有返回可核对的答案，请重试。' : note);
        return;
      }
      final liveSheet = sheet;
      final message = [
        if (bankIds.isNotEmpty) '共享题库 ${bankIds.length} 项',
        if (matched.length > bankIds.length)
          '本机公布答案 ${matched.length - bankIds.length} 项',
        matchNote,
        note,
      ].where((value) => value.isNotEmpty).join('\n');
      final available = liveSheet == null
          ? null
          : _suggestibleWorksheetIds(liveSheet.drafts);
      setState(() => _answerStage = null);
      await _applyPreview(
        browser,
        preview,
        generation,
        currentPage: true,
        thinking: _thinking.value,
        note: message,
        previewOnly:
            available != null &&
            preview.answers.isNotEmpty &&
            !preview.answers.any(
              (answer) => available.contains(answer.blank.id),
            ),
        keepDrafts: liveSheet == null
            ? null
            : (accepted) async {
                final currentDrafts = _readWorksheetDrafts(
                  await _operate(browser, {
                    'operation': 'worksheet',
                    'targetQuizKey': ?liveSheet.quizKey,
                  }, currentPage: true).timeout(_questionReadTimeout),
                );
                if (!active()) return;
                if (currentDrafts.isEmpty) {
                  feedback('原站题目或答题状态已变化，请返回原站核对。');
                  return;
                }
                final live = {
                  for (final draft in currentDrafts) draft.blank.id: draft,
                };
                final changedGroups = {
                  for (final original in origins.values)
                    if (live[original.blank.id]?.sameSource(original) != true)
                      original.blank.questionKey,
                };
                final staleSequence = accepted.answers.any(
                  (item) =>
                      item.blank.sequence &&
                      changedGroups.contains(item.blank.questionKey),
                );
                var added = 0;
                var stale = false;
                setState(() {
                  _reconcileWorksheet(liveSheet, currentDrafts);
                  final targets = {
                    for (final draft in liveSheet.drafts) draft.blank.id: draft,
                  };
                  final writable = _suggestibleWorksheetIds(liveSheet.drafts);
                  for (final suggestion in accepted.answers) {
                    final blank = suggestion.blank;
                    if (changedGroups.contains(blank.questionKey)) {
                      stale = true;
                      continue;
                    }
                    final draft = targets[blank.id];
                    if (draft != null &&
                        writable.contains(blank.id) &&
                        draft.useSuggestion(suggestion) &&
                        draft.changed) {
                      added++;
                    }
                  }
                  liveSheet.status = added > 0
                      ? '已添加 $added 项${matched.isEmpty ? ' AI ' : ''}草稿，可以修改后写入原站。'
                      : staleSequence
                      ? '原站配对已变化，已保留现有答案。请重新生成草稿。'
                      : accepted.answers.any((item) => item.blank.sequence) &&
                            !stale
                      ? '建议配对与当前排列一致。'
                      : null;
                });
                if (stale) feedback('部分题目的原站内容已变化，已保留现有答案。');
              },
      );
    }

    try {
      if (sheet == null && widget.site == Site.unipus) {
        final status = await _operate(browser, {
          'operation': 'status',
        }, currentPage: true).timeout(_questionReadTimeout);
        if (!active()) return;
        if (status case {'oral': true, 'editable': 0} || {'videoOnly': true}) {
          _finishAnswer(request);
          await _openWorksheet();
          return;
        }
        if (status case {'reorderableSequence': true}) {
          _finishAnswer(request);
          await _openWorksheet();
          if (mounted &&
              generation == pageGeneration &&
              _visibleWorksheet != null) {
            await _answer(smart: smart);
          }
          return;
        }
      }
      Future<Object?> operate(Map<String, Object?> arguments) async {
        final action = arguments['operation'];
        if (!mounted || generation != pageGeneration) return null;
        if (!active() && action != 'closeImage') return null;
        return _operate(browser, {
          ...arguments,
          'targetQuizKey': ?sheet?.quizKey,
        }, currentPage: true).timeout(
          widget.site == Site.unipus && action == 'collect'
              ? const Duration(minutes: 2)
              : _questionReadTimeout,
        );
      }

      await _prepareQuestionMedia(browser).timeout(_questionReadTimeout);
      if (!active()) return;
      if (sheet != null) {
        final live = _readWorksheetDrafts(
          await operate({'operation': 'worksheet'}),
        );
        if (!active()) return;
        if (live.isEmpty) {
          feedback('原站题目或答题状态已变化，请返回原站核对。');
          return;
        }
        setState(() => _reconcileWorksheet(sheet, live));
        origins.addAll({for (final draft in live) draft.blank.id: draft});
        if (smart && supportsAnswerBank(widget.site)) {
          setState(() => _answerStage = _AnswerStage.answerBank);
          final questions = AnswerBankQuestion.read(
            widget.site,
            sheet.flow?.answerBankScope ?? sheet.quizKey ?? '',
            sheet.drafts,
          );
          try {
            final bank = await _answerBank.lookup(
              questions,
              previewFilled: true,
            );
            if (!active()) return;
            matched.addAll(bank.answers);
            bankIds.addAll(bank.answers.map((answer) => answer.blank.id));
            if (bank.failed > 0) matchNote = '部分题库记录暂未查到，其余可由 AI 补答。';
          } on AnswerBankProblem {
            if (!active()) return;
            matchNote = '题库暂时无法连接，未命中的空白题可由 AI 补答。';
          }
          if (widget.site == Site.chaoxing) {
            if (sheet.drafts.any(
              (draft) => !draft.sequence && !bankIds.contains(draft.blank.id),
            )) {
              try {
                final saved = await _publishedReviews.load();
                if (!active()) return;
                matched.addAll(
                  publishedAnswers(
                    sheet.drafts
                        .where((draft) => !draft.sequence)
                        .map((draft) => draft.blank)
                        .toList(),
                    saved,
                    previewFilled: true,
                  ).answers.where(
                    (answer) => !bankIds.contains(answer.blank.id),
                  ),
                );
              } catch (_) {}
            }
          }
        }
      }
      final matchedIds = matched.map((answer) => answer.blank.id).toSet();
      for (final draft in sheet?.drafts ?? const <WorksheetDraft>[]) {
        if (matchedIds.contains(draft.blank.id)) continue;
        if (draft.sequence) {
          (sequences[draft.blank.questionKey] ??= []).add(draft);
        } else if (draft.canUseSuggestion) {
          candidates[draft.blank.id] = draft;
        }
      }
      final hasSequence = sequences.isNotEmpty;
      sequences.removeWhere(
        (_, group) => group.any((draft) => !draft.canUseSuggestion),
      );
      if (sheet != null && candidates.isEmpty && sequences.isEmpty) {
        if (matched.isNotEmpty) {
          await offer(const AnswerPreview([], {}));
          return;
        }
        feedback(
          hasSequence ? '当前没有可生成 AI 草稿的配对题，已保留现有草稿。' : '当前统一作答页没有空白答题项。',
        );
        return;
      }
      final savedSettings = await widget.store.aiSettings().timeout(
        _questionReadTimeout,
      );
      if (!active()) return;
      const noSettings = '未配置 AI，尚未命中的题目保留为空。请在 AI 配置页保存服务地址和模型。';
      if (savedSettings == null) {
        await offer(const AnswerPreview([], {}), note: noSettings);
        return;
      }
      final accounting = await AiAccounting.open(
        widget.store,
        widget.site,
      ).timeout(_questionReadTimeout);
      if (!active()) return;
      if (!accounting.canRequest) {
        await offer(
          const AnswerPreview([], {}),
          note: '已到达本机 AI 用量上限，未命中的题目未作答。',
        );
        return;
      }
      final settings = accounting.policy.route(savedSettings, widget.site);
      if (aiEndpoint(settings.baseUrl) == null ||
          settings.model.trim().isEmpty) {
        await offer(const AnswerPreview([], {}), note: noSettings);
        return;
      }
      setState(() => _answerStage = _AnswerStage.questions);
      final values = sheet != null && candidates.isEmpty
          ? null
          : await operate({
              'operation': 'collect',
              if (repairs.isNotEmpty) ...{
                'includeFilled': true,
                'fieldIds': repairs.keys.toList(),
              } else if (sheet != null) ...{
                'fieldIds': candidates.keys.toList(),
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
      final blanks = [
        for (final blank in collected)
          if ((repairs.isEmpty || repairs[blank.id]?.matches(blank) == true) &&
              (sheet == null || candidates[blank.id]?.matches(blank) == true))
            blank,
        for (final group in sequences.values)
          for (final draft in group) draft.blank,
      ];
      if (blanks.isEmpty) {
        if (matched.isNotEmpty) {
          await offer(const AnswerPreview([], {}), note: '剩余题目未识别到可作答的内容。');
          return;
        }
        if (sheet != null) {
          feedback('原站题目或答题状态已变化，请返回原站核对。');
          return;
        }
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
          feedback('当前是录音练习，请打开「统一作答」录制。');
        } else if (status is Map && status['mediaOnly'] == true) {
          feedback('当前任务是视频或听力材料，没有可填写的题目。可在原站观看完成。');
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
          courseId: await widget.store.materials
              .load(courseId)
              .timeout(_questionReadTimeout),
      };
      if (!active()) return;
      final hasFiles = blanks.any((blank) => blank.documents.isNotEmpty);
      var images = const <String, String>{};
      if (settings.vision && blanks.any((blank) => blank.images.isNotEmpty)) {
        final hasDocument = blanks.any(
          (blank) => blank.images.any((image) => image.documentPage),
        );
        setState(
          () => _answerStage = hasDocument
              ? _AnswerStage.document
              : _AnswerStage.images,
        );
        images = await _readFigures(
          browser,
          blanks.expand((blank) => blank.images),
          request,
          operate,
          active,
          allowScreenshot: sheet == null,
        );
      }
      if (!active()) return;
      if (hasFiles) setState(() => _answerStage = _AnswerStage.document);
      final documents = hasFiles
          ? await _readAnswerDocuments(blanks, settings, request, active)
          : (
              documents: const <String, MaterialContent>{},
              errors: const <String, String>{},
            );
      if (!active()) return;
      final videoFrames = <String, List<QuestionVideoFrame>>{};
      final visualErrors = <String, String>{};
      final mediaErrors = await _collectTranscripts(
        browser,
        blanks.expand((blank) => blank.clips),
        settings,
        generation,
        cancellation: request,
        videoFrames: settings.vision ? videoFrames : null,
        visualErrors: visualErrors,
      );
      if (!active()) return;
      setState(() => _answerStage = _AnswerStage.model);
      final preview = await draftAnswers(
        settings,
        widget.site,
        blanks,
        images: images,
        materials: materials,
        transcripts: questionTranscripts,
        mediaErrors: mediaErrors,
        videoFrames: videoFrames,
        visualErrors: visualErrors,
        pageDocuments: documents.documents,
        documentErrors: documents.errors,
        cancellation: request,
        canRequest: () => accounting.canRequest,
        onRequest: (stats) => unawaited(accounting.record(stats)),
        onThinking: (delta) {
          if (!active()) return;
          const limit = 24000;
          final available = limit - _thinking.value.length;
          if (available <= 0) return;
          _thinking.value += delta.length <= available
              ? delta
              : '${delta.characters.take(available).toString()}\n…（后续省略）';
        },
        onBatch: (current, total) {
          if (!active()) return;
          setState(() {
            _answerModelProgress = total < 2
                ? null
                : '正在等待 AI 回复 · 第 $current/$total 批';
          });
        },
        onAnswerChunk: () {
          if (active()) setState(() => _answerModelProgress = '正在接收答案并核对格式…');
        },
        expressionErrors: {
          for (final blank in blanks)
            if (repairs[blank.id] case final repair?) blank.id: repair.detail,
        },
      );
      if (!active()) return;
      await offer(preview);
    } on AiProblem catch (problem) {
      if (active()) {
        await offer(const AnswerPreview([], {}), note: problem.message);
      }
    } on TimeoutException {
      if (active()) {
        await offer(const AnswerPreview([], {}), note: '读取题目或 AI 配置超时，请重试。');
      }
    } catch (_) {
      if (active()) {
        await offer(
          const AnswerPreview([], {}),
          note: '无法生成 AI 答案，请检查当前题目或服务连接。',
        );
      }
    } finally {
      _finishAnswer(request);
    }
  }

  Set<String> _suggestibleWorksheetIds(List<WorksheetDraft> drafts) {
    final protectedGroups = {
      for (final draft in drafts)
        if (draft.sequence && !draft.canUseSuggestion) draft.blank.questionKey,
    };
    return {
      for (final draft in drafts)
        if (draft.canUseSuggestion &&
            !protectedGroups.contains(draft.blank.questionKey))
          draft.blank.id,
    };
  }

  AppBar? _worksheetAppBar(_Worksheet? sheet, bool compact) {
    if (sheet == null) return null;
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    final oral = sheet.recordingView;
    final workTitle =
        sheet.drafts.firstOrNull?.blank.workTitle ?? sheet.flow?.title ?? '';
    final title = workTitle.isNotEmpty
        ? workTitle
        : widget.chapterTitle ?? widget.site.title;
    final showSite =
        title != widget.site.title &&
        MediaQuery.textScalerOf(context).scale(16) <= 22;
    final canAnswer = !loading && !busy && _currentWorksheet(sheet);
    return AppBar(
      backgroundColor: color.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      titleSpacing: compact ? 0 : 12,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Divider(height: 1, color: color.outlineVariant),
      ),
      leading: IconButton(
        tooltip: widget.preferWorksheet ? '返回学习台' : '返回原站',
        onPressed: busy || _recordingInProgress(sheet)
            ? null
            : widget.preferWorksheet
            ? _leaveBrowser
            : _returnToSource,
        icon: const Icon(Icons.arrow_back_rounded),
      ),
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (showSite)
            Text(
              widget.site.title,
              style: theme.textTheme.bodySmall?.copyWith(
                color: color.onSurfaceVariant,
              ),
            ),
        ],
      ),
      actions: [
        if (sheet.hasRecording && sheet.drafts.isNotEmpty)
          TextButton.icon(
            onPressed: canAnswer && !_recordingInProgress(sheet)
                ? () => setState(() => sheet.showRecording = !oral)
                : null,
            icon: Icon(oral ? Icons.edit_outlined : Icons.mic_none),
            label: Text(oral ? '答题' : '口语'),
          ),
        if (widget.preferWorksheet)
          IconButton(
            tooltip: '查看原站',
            onPressed: busy || _recordingInProgress(sheet)
                ? null
                : _returnToSource,
            icon: const Icon(Icons.open_in_browser_outlined),
          ),
        if (sheet.drafts.any((draft) => draft.blank.clips.isNotEmpty))
          IconButton(
            tooltip: '题目转写',
            onPressed: canAnswer
                ? () => _showQuestionTranscripts(sheet: sheet)
                : null,
            icon: const Icon(Icons.subtitles_outlined),
          ),
        if (!oral && compact)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton.filledTonal(
              tooltip: '智能作答',
              onPressed: canAnswer ? _smartAnswer : null,
              icon: const Icon(Icons.auto_awesome_rounded, size: 20),
            ),
          )
        else if (!oral)
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.tonalIcon(
              onPressed: canAnswer ? _smartAnswer : null,
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: const Text('智能作答'),
            ),
          ),
        if (!oral) _answerTools(enabled: canAnswer, sheet: sheet),
      ],
    );
  }

  Widget _answerTools({
    required bool enabled,
    _Worksheet? sheet,
    _WorksheetSubmission? result,
  }) => PopupMenuButton<VoidCallback>(
    enabled: enabled,
    tooltip: '更多作答选项',
    onSelected: (run) => run(),
    itemBuilder: (_) => [
      if (result == null)
        PopupMenuItem(value: () => _answer(), child: const Text('仅 AI 填答')),
      if (sheet != null && supportsAnswerBank(widget.site))
        PopupMenuItem(
          value: () => _retrieveAnswerBank(sheet),
          child: const Text('从题库获取答案'),
        ),
      if (widget.site == Site.chaoxing &&
          (result == null || result.page?.quiz != null))
        PopupMenuItem(
          value: result == null
              ? () => _publishedAnswers(sheet: sheet)
              : () => _saveDisplayedReview(result),
          child: const Text('获取答案'),
        ),
      if (sheet == null && _canReadHistoricalBank)
        PopupMenuItem(
          value: _previewHistoricalBank,
          child: const Text('补录到题库'),
        ),
    ],
  );

  bool get _showCatalogStatus =>
      widget.preferWorksheet &&
      !_showOriginalPage &&
      _unipusVideoTitle == null &&
      !_chapterVideoOverview &&
      !_viewingChapterVideo &&
      _worksheet == null &&
      _worksheetSubmission == null;

  Widget _chapterVideoPanel({required bool overview}) {
    final count = _chapterVideos.where((video) => video.completed).length;
    final total = _chapterVideos.length;
    final status = InlineStatus(
      '视频任务点 · $count/$total 已完成',
      icon: Icons.ondemand_video_outlined,
    );
    final play = TextButton.icon(
      onPressed: busy || loading ? null : _openChapterVideo,
      icon: const Icon(Icons.play_circle_outline_rounded),
      label: const Text('在统一页播放'),
    );
    if (!overview) {
      return Row(
        children: [
          Expanded(child: status),
          const SizedBox(width: 8),
          play,
        ],
      );
    }
    return Panel(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          status,
          if (_chapterTasks case final tasks?) ...[
            const SizedBox(height: 8),
            StudyTag(tasks.label),
          ],
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('视频会在统一页内播放，返回后自动刷新任务点进度。'),
          ),
          play,
        ],
      ),
    );
  }

  VoidCallback? _worksheetAction(_Worksheet sheet, WorksheetAction action) =>
      sheet.flow?.supports(action) == true
      ? () => _startWorksheetAction(sheet, action)
      : null;

  Widget _submissionView(_WorksheetSubmission flow) {
    final page = flow.page;
    final classvivaForbidden =
        widget.site == Site.classviva && classvivaSaveForbidden;
    final ready = !flow.waiting && flow.problem == null && !classvivaForbidden;
    final displayProblem =
        flow.problem ??
        (classvivaForbidden
            ? 'Classviva 在${classvivaFailureStage ?? '处理作答'}时返回 HTTP 403。'
                  '请回到测验页核对原站状态，已写入的草稿仍可复制。'
            : null);
    final needsCheck =
        !flow.waiting &&
        (displayProblem != null ||
            widget.site == Site.chaoxing &&
                page?.phase == WorksheetPhase.blocked);
    VoidCallback? run(WorksheetAction action) =>
        ready && page?.supports(action) == true
        ? () => _advanceWorksheetFlow(flow, action)
        : null;
    final primary = switch (page?.phase) {
      WorksheetPhase.summary => (WorksheetAction.finish, '确认交卷'),
      WorksheetPhase.confirm => (WorksheetAction.confirm, '确认平台提示并提交'),
      WorksheetPhase.receipt => (WorksheetAction.review, '查看本次成绩'),
      WorksheetPhase.review when page?.supports(WorksheetAction.redo) == true =>
        (WorksheetAction.redo, '重做'),
      WorksheetPhase.review when page?.quiz != null => (
        WorksheetAction.redo,
        '重做',
      ),
      WorksheetPhase.review => (WorksheetAction.allResults, '查看全部题目'),
      WorksheetPhase.redoConfirm => (WorksheetAction.confirm, '确认重做'),
      _ => null,
    };
    final secondary = switch (page?.phase) {
      WorksheetPhase.summary => (WorksheetAction.resume, '继续作答'),
      WorksheetPhase.confirm => (WorksheetAction.cancel, '取消提交'),
      WorksheetPhase.redoConfirm => (WorksheetAction.cancel, '返回批阅'),
      WorksheetPhase.blocked => (WorksheetAction.cancel, '返回作答'),
      WorksheetPhase.review
          when page?.supports(WorksheetAction.redo) == true &&
              page?.supports(WorksheetAction.allResults) == true =>
        (WorksheetAction.allResults, '查看全部题目'),
      _ => null,
    };
    return WorksheetOutcomeView(
      title: flow.title,
      page: page,
      waitingMessage: flow.waitingMessage,
      problem: displayProblem,
      bankStatus: flow.bankStatus,
      actions: [
        if (flow.bankPending.isNotEmpty && !flow.bankSyncing)
          OutlinedButton(
            onPressed: () => _syncWorksheetAnswerBank(flow),
            child: const Text('重试同步题库'),
          ),
        if (!classvivaForbidden &&
            primary != null &&
            page?.supports(primary.$1) == true)
          FilledButton(onPressed: run(primary.$1), child: Text(primary.$2)),
        if (!classvivaForbidden &&
            secondary != null &&
            page?.supports(secondary.$1) == true)
          OutlinedButton(
            onPressed: run(secondary.$1),
            child: Text(secondary.$2),
          ),
        if (classvivaForbidden) ...[
          TextButton(
            onPressed: classvivaReturnPage == null
                ? () => Navigator.pop(context)
                : _returnToClassvivaQuiz,
            child: Text(classvivaReturnPage == null ? '返回学习台' : '回到测验页'),
          ),
          if (classvivaDrafts.isNotEmpty ||
              _worksheet?.drafts.any((draft) => draft.answered) == true)
            TextButton(
              onPressed: _copyAllClassvivaDrafts,
              child: const Text('复制填入的答案'),
            ),
        ] else if (needsCheck) ...[
          if (currentPage case final url? when isLoginUrl(widget.site, url))
            FilledButton(
              onPressed: signingIn ? null : _showInAppLogin,
              child: const Text('应用内登录'),
            ),
          OutlinedButton(
            onPressed: () => _checkWorksheetResult(flow),
            child: Text(
              flow.redo != null || page?.phase == WorksheetPhase.redoConfirm
                  ? '核对重做状态'
                  : '核对提交结果',
            ),
          ),
          if (_worksheet case final sheet?
              when !flow.sentForGrading &&
                  flow.redo == null &&
                  (page == null ||
                      page.quiz?.instance == flow.origin.quiz?.instance) &&
                  _currentWorksheet(sheet))
            OutlinedButton(
              onPressed: () => setState(() => _worksheetSubmission = null),
              child: const Text('继续作答'),
            ),
        ],
        if (!classvivaForbidden &&
            _worksheet != null &&
            !flow.waiting &&
            (flow.problem != null || page?.phase == WorksheetPhase.blocked))
          TextButton(
            onPressed: widget.site == Site.classviva
                ? _copyAllClassvivaDrafts
                : _copyWorksheetAnswers,
            child: Text(widget.site == Site.classviva ? '复制填入的答案' : '复制当前答案'),
          ),
        if (!flow.waiting)
          TextButton(onPressed: _leaveBrowser, child: const Text('返回学习台')),
      ],
    );
  }

  Widget _worksheetBody(_Worksheet? sheet, Widget browser) => IndexedStack(
    index:
        _unipusVideoTitle == null &&
            !_viewingChapterVideo &&
            (sheet != null ||
                _worksheetSubmission != null ||
                _classvivaLanding != null ||
                _chapterVideoOverview ||
                _showCatalogStatus)
        ? 1
        : 0,
    sizing: StackFit.expand,
    children: [
      browser,
      if (_worksheetSubmission case final flow?)
        _submissionView(flow)
      else if (_classvivaLanding case final landing?)
        SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeading(
                      landing.title,
                      icon: Icons.functions_rounded,
                    ),
                    if (landing.information.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      SelectableText(landing.information),
                    ],
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (landing.action.isNotEmpty)
                          FilledButton(
                            onPressed: _startClassvivaQuiz,
                            child: Text(landing.action),
                          ),
                        if (landing.review case final review?)
                          OutlinedButton(
                            onPressed: () => _openClassvivaReview(review),
                            child: const Text('查看上次成绩'),
                          ),
                        TextButton(
                          onPressed: () => setState(() {
                            _classvivaLanding = null;
                            _showOriginalPage = true;
                          }),
                          child: const Text('查看原站测验'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        )
      else if (_chapterVideoOverview)
        Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: _chapterVideoPanel(overview: true),
            ),
          ),
        )
      else if (_worksheet case final saved? when saved.recordingView)
        WorksheetRecordingView(
          key: ObjectKey(saved),
          page: saved.flow!,
          busy: busy || saved.recordingAction != null,
          stale: !_currentWorksheet(saved),
          status: saved.status,
          onReload: () => _reopenWorksheet(saved),
          figures: _recordingFigures(saved),
          onRecordingAction: (action) => _runRecordingAction(saved, action),
          onWorksheetAction: (action) => _startWorksheetAction(saved, action),
        )
      else if (_worksheet case final saved?)
        WorksheetView(
          key: ObjectKey(saved),
          drafts: saved.drafts,
          busy: busy,
          stale: !_currentWorksheet(saved),
          status: saved.status,
          onWrite: () => _writeWorksheet(saved),
          onSubmit:
              _worksheetAction(saved, WorksheetAction.submit) ??
              _worksheetAction(saved, WorksheetAction.step) ??
              _worksheetAction(saved, WorksheetAction.next),
          submitLabel: saved.flow?.supports(WorksheetAction.submit) == true
              ? (widget.site == Site.classviva ? '核对测验' : '提交作答')
              : saved.flow?.supports(WorksheetAction.step) == true
              ? '确认本题'
              : '下一页',
          onPreviousPage: _worksheetAction(saved, WorksheetAction.previous),
          onNextPage: _worksheetAction(saved, WorksheetAction.next),
          onSource: () => _reopenWorksheet(saved),
          readImages: (images) => _worksheetImages(saved, images),
          readMedia: (clip) => _prepareWorksheetMedia(saved, clip),
          readDocument: (document) => _readQuestionDocument(
            document,
            imageLimit: 8,
            active: () => _currentWorksheet(saved) && !saved.viewingSource,
          ),
          environment: widget.session?.environment ?? widget.environment,
          showMaterials: sheet != null && _currentWorksheet(saved),
        )
      else if (_showCatalogStatus)
        Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Panel(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    InlineStatus(
                      error == null
                          ? _catalogMessage ?? '正在打开统一作答…'
                          : '等待平台连接或验证。',
                      icon: Icons.view_agenda_outlined,
                    ),
                    if (error == null && _catalogMessage == null) ...[
                      const SizedBox(height: 12),
                      const LinearProgressIndicator(minHeight: 3),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (widget.site == Site.unipus &&
                            _catalogMessage != null &&
                            _canOpenWorksheet)
                          FilledButton.tonal(
                            onPressed: loading || busy
                                ? null
                                : () {
                                    final browser = controller;
                                    if (browser == null) return;
                                    setState(() => _catalogMessage = null);
                                    unawaited(_openUnipusWorksheet(browser));
                                  },
                            child: const Text('重试读取'),
                          ),
                        OutlinedButton(
                          onPressed: () {
                            setState(() => _showOriginalPage = true);
                            if (_answerStage == _AnswerStage.worksheet) {
                              _cancelAnswer();
                            }
                          },
                          child: const Text('查看原站'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final sheet = _visibleWorksheet;
    final submission = _worksheetSubmission;
    final videoTitle = _unipusVideoTitle;
    final compact = MediaQuery.sizeOf(context).width < 540;
    final unipusExercise = _isUnipusExercise(currentPage);
    final courseId = widget.site == Site.chaoxing
        ? materialCourseOnPage(currentPage)
        : null;
    final canCheckMath =
        _isClassvivaPage(currentPage) && currentPage?.path == _classvivaAttempt;
    final supportsAi =
        !_viewingChapterVideo &&
        !_chapterVideoOverview &&
        (canCheckMath || widget.site == Site.chaoxing || unipusExercise);
    final answerStageLabel = _answerStage == _AnswerStage.model
        ? _answerModelProgress ?? _answerStage?.label
        : _answerStage?.label;
    final questionTools = [
      if (courseId != null)
        IconButton(
          tooltip: '课程资料',
          icon: const Icon(Icons.menu_book_outlined),
          onPressed: loading || busy ? null : () => _openMaterials(courseId),
        ),
      if (widget.site == Site.chaoxing || unipusExercise || canCheckMath)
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
    ];
    final scaffold = Scaffold(
      appBar:
          (videoTitle == null
              ? null
              : AppBar(
                  leading: IconButton(
                    tooltip: '返回学习台',
                    onPressed: _leaveBrowser,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  title: Text(
                    videoTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  actions: [
                    IconButton(
                      tooltip: '查看原站',
                      onPressed: _restoringUnipusVideo
                          ? null
                          : _showUnipusVideoSource,
                      icon: const Icon(Icons.open_in_browser_outlined),
                    ),
                  ],
                )) ??
          (_viewingChapterVideo || submission == null
              ? _worksheetAppBar(sheet, compact)
              : AppBar(
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .surfaceContainerLowest,
                  surfaceTintColor: Colors.transparent,
                  leading: IconButton(
                    tooltip: '返回学习台',
                    onPressed: submission.waiting ? null : _leaveBrowser,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  title: Text(switch (submission.page?.phase) {
                    WorksheetPhase.review => '提交结果',
                    WorksheetPhase.summary => '核对测验',
                    WorksheetPhase.confirm => '确认提交',
                    _ => '统一作答',
                  }),
                  actions: [
                    if (submission.page?.phase == WorksheetPhase.review &&
                        (_canReadHistoricalBank ||
                            widget.site == Site.chaoxing &&
                                submission.page?.quiz != null))
                      _answerTools(
                        enabled:
                            !submission.waiting &&
                            !busy &&
                            !loading &&
                            !submission.bankSyncing,
                        result: submission,
                      ),
                  ],
                )) ??
          AppBar(
            leading: IconButton(
              tooltip: _viewingChapterVideo
                  ? '返回并刷新视频进度'
                  : _worksheet?.viewingSource == true
                  ? '返回统一作答'
                  : '返回学习台',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: _viewingChapterVideo
                  ? (_refreshingChapterVideos ? null : _returnFromChapterVideo)
                  : _worksheet?.viewingSource == true
                  ? _returnFromSource
                  : _leaveBrowser,
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.site.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                if (currentPage != null)
                  Text(
                    chapterStatus ?? currentPage!.host,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            bottom: compact && questionTools.isNotEmpty
                ? PreferredSize(
                    preferredSize: const Size.fromHeight(49),
                    child: Column(
                      children: [
                        const Divider(height: 1),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: questionTools,
                        ),
                      ],
                    ),
                  )
                : null,
            actions: [
              if (!compact && _canExportAssignment)
                IconButton(
                  tooltip: '导出当前作业',
                  icon: const Icon(Icons.file_download_outlined),
                  onPressed: loading || busy ? null : _exportAssignment,
                ),
              IconButton(
                tooltip: '填入已保存的登录信息',
                icon: const Icon(Icons.key_outlined),
                onPressed: loading ? null : _fillLogin,
              ),
              if (!compact) ...questionTools,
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
                    onPressed: loading || busy ? null : _smartAnswer,
                    icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                    label: const Text('智能作答'),
                  ),
                ),
              if (supportsAi && compact)
                IconButton(
                  tooltip: '智能作答',
                  icon: const Icon(Icons.auto_awesome_rounded),
                  onPressed: loading || busy ? null : _smartAnswer,
                ),
              if (supportsAi) _answerTools(enabled: !loading && !busy),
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
            if (videoTitle != null)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text('U校园视频 · 使用平台播放器，观看进度由平台记录'),
              ),
            if (loading ||
                signingIn ||
                _answerStage != null ||
                _refreshingChapterVideos)
              LinearProgressIndicator(
                minHeight: 2,
                semanticsLabel: answerStageLabel,
              ),
            if (_answerStage case final stage?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(answerStageLabel ?? stage.label),
                      ),
                    ),
                    if (stage != _AnswerStage.writeWorksheet &&
                        stage != _AnswerStage.bankUpload)
                      TextButton(
                        onPressed: _cancelAnswer,
                        child: Text(switch (stage) {
                          _AnswerStage.export => '取消导出',
                          _AnswerStage.worksheet => '取消读取',
                          _AnswerStage.historicalBank => '取消读取',
                          _ => '取消填答',
                        }),
                      ),
                  ],
                ),
              ),
            ValueListenableBuilder<String>(
              valueListenable: _thinking,
              builder: (context, thinking, _) => thinking.isEmpty
                  ? const SizedBox.shrink()
                  : _ThinkingPanel(
                      key: ValueKey(_answerStage == _AnswerStage.model),
                      text: thinking,
                      working: _answerStage == _AnswerStage.model,
                    ),
            ),
            if (classvivaSaveForbidden && submission == null)
              MaterialBanner(
                content: Text(
                  'Classviva 在${classvivaFailureStage ?? '处理作答'}时返回 HTTP 403。请回到测验页核对原站的作答状态。',
                ),
                actions: [
                  if (classvivaDrafts.isNotEmpty)
                    TextButton(
                      onPressed: _copyAllClassvivaDrafts,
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
            else if (error != null && submission == null)
              MaterialBanner(
                content: Text(error!),
                actions: [
                  TextButton(
                    onPressed: () => setState(() => error = null),
                    child: const Text('关闭'),
                  ),
                  if (currentPage case final page?
                      when isLoginUrl(widget.site, page))
                    TextButton(
                      onPressed: signingIn ? null : _showInAppLogin,
                      child: const Text('应用内登录'),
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
            if (_viewingChapterVideo)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text('请在此播放视频。返回后会自动核对任务点进度。'),
              )
            else if (_chapterVideos.isNotEmpty &&
                (sheet != null || submission != null && !submission.waiting))
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                child: _chapterVideoPanel(overview: false),
              ),
            if (_showsClassvivaAttempts(currentPage) &&
                !loading &&
                !classvivaSaveForbidden)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                  child: StudyTag(_classvivaAttempts?.label ?? '剩余作答次数待确认'),
                ),
              ),
            if (_chapterTasks case final tasks?
                when !_chapterVideoOverview && !_viewingChapterVideo)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                  child: StudyTag(tasks.label),
                ),
              ),
            if (sheet == null &&
                submission == null &&
                videoTitle == null &&
                !_chapterVideoOverview &&
                !_viewingChapterVideo &&
                !_showCatalogStatus &&
                _canOpenWorksheet)
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextButton.icon(
                    onPressed: loading || busy ? null : _openWorksheet,
                    icon: const Icon(Icons.view_agenda_outlined, size: 18),
                    label: const Text('统一作答'),
                  ),
                ),
              ),
            Expanded(
              child: _worksheetBody(
                sheet,
                _framePreparationDone
                    ? InAppWebView(
                        webViewEnvironment:
                            widget.session?.environment ?? widget.environment,
                        initialUrlRequest: URLRequest(url: WebUri('$_entry')),
                        initialUserScripts: UnmodifiableListView([
                          if (widget.site != Site.gdut)
                            UserScript(
                              source: questionMediaFrameScript,
                              injectionTime:
                                  UserScriptInjectionTime.AT_DOCUMENT_START,
                              forMainFrameOnly: false,
                            ),
                          if (_chaoxingFrameScript case final source?)
                            UserScript(
                              source: source,
                              injectionTime:
                                  UserScriptInjectionTime.AT_DOCUMENT_START,
                              forMainFrameOnly: false,
                            ),
                          if (widget.site == Site.unipus)
                            UserScript(
                              source: unipusLessonScript,
                              injectionTime:
                                  UserScriptInjectionTime.AT_DOCUMENT_START,
                              forMainFrameOnly: false,
                            ),
                        ]),
                        initialSettings: InAppWebViewSettings(
                          userAgent: schoolUserAgent,
                          useShouldOverrideUrlLoading: true,
                          useShouldInterceptRequest:
                              widget.interceptRequest != null,
                          useWideViewPort: true,
                          loadWithOverviewMode: true,
                          builtInZoomControls: true,
                          displayZoomControls: false,
                          allowFileAccess: false,
                          allowContentAccess: false,
                          saveFormData: false,
                          supportMultipleWindows: true,
                          mediaPlaybackRequiresUserGesture:
                              widget.site != Site.unipus,
                          mixedContentMode:
                              MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                        ),
                        shouldInterceptRequest: widget.interceptRequest == null
                            ? null
                            : (_, request) => widget.interceptRequest!(request),
                        onWebViewCreated: (created) {
                          controller = created;
                          if (widget.site == Site.chaoxing) {
                            created.addJavaScriptHandler(
                              handlerName: 'studyAlarmChaoxingReview',
                              callback: (arguments) =>
                                  _onChaoxingReview(created, arguments),
                            );
                          }
                          if (widget.site == Site.unipus) {
                            created.addJavaScriptHandler(
                              handlerName: 'studyAlarmUnipusTaskChanged',
                              callback: (_) {
                                if (mounted &&
                                    !loading &&
                                    _isUnipusExercise(currentPage)) {
                                  final wasWatching = _unipusVideoTitle != null;
                                  _invalidateAnswerPage();
                                  if (wasWatching) {
                                    unawaited(_openDefaultWorksheet(created));
                                  }
                                }
                              },
                            );
                            unawaited(_openUnipusWorksheet(created));
                          }
                          widget.onBrowserCreated?.call(created);
                        },
                        onPermissionRequest: _requestPermission,
                        onJsAlert: (_, alert) async => _worksheetAlert(alert),
                        onPermissionRequestCanceled: (_, request) {
                          if (_isUnipusMicrophone(request)) {
                            _cancelMicrophoneRequest();
                          }
                        },
                        onUpdateVisitedHistory: (browser, url, _) {
                          final page = url?.uriValue;
                          if (!mounted) return;
                          if (widget.site == Site.unipus &&
                              page != currentPage) {
                            if (!loading) _invalidateAnswerPage();
                            setState(() => currentPage = page);
                            if (!loading && _worksheetSubmission == null) {
                              if (_isUnipusExercise(page)) {
                                unawaited(_openDefaultWorksheet(browser));
                              } else {
                                unawaited(_openUnipusTask(browser, url));
                              }
                            }
                            return;
                          }
                          if (!_isClassvivaPage(page)) return;
                          setState(() {
                            currentPage = page;
                            _forgetClassvivaDraftsOutside(page);
                          });
                        },
                        onLoadStart: (browser, url) {
                          if (mounted) {
                            _invalidateAnswerPage();
                            if (_worksheetSubmission == null) {
                              _unipusBankRecords.clear();
                              _unipusBankTask = null;
                            }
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
                              _loginChallenge = null;
                              _catalogMessage = null;
                              if (_worksheet == null && !_showOriginalPage) {
                                _offeredWorksheet = false;
                              }
                              chapterStatus = null;
                              _classvivaLanding = null;
                              _classvivaAttempts = null;
                            });
                            if (_worksheetSubmission == null) {
                              unawaited(_openUnipusTask(browser, url));
                            }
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
                                if (page != null &&
                                    page == pendingAndroidHttpError) {
                                  classvivaSaveForbidden = true;
                                }
                                pendingAndroidHttpError = null;
                                if (classvivaSaveForbidden) return;
                                switch (_isClassvivaPage(page)
                                    ? page!.path
                                    : null) {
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
                          unawaited(
                            _readClassvivaAttempts(browser, url?.uriValue),
                          );
                          await _watchChaoxingReviews(browser);
                          if (url != null && widget.site.permits(url)) {
                            unawaited(
                              widget.session
                                  ?.checkpoint(
                                    current: url.uriValue,
                                    site: widget.site,
                                  )
                                  .catchError((Object _) {}),
                            );
                          }
                          if (_worksheetSubmission != null) return;
                          await _automaticLogin(browser, url?.uriValue);
                          await _openChapterCard(browser, url);
                          if (_unipusTask != null) {
                            await _openUnipusTask(browser, url);
                          } else if (_unipusUnit != null) {
                            await _openUnipusUnit(browser, url);
                          }
                          await _openChapterQuiz(browser);
                          await _readClassvivaLanding(browser);
                          await _openDefaultWorksheet(browser);
                          if (mounted &&
                              widget.site == Site.chaoxing &&
                              _chapterTasks == null) {
                            final generation = pageGeneration;
                            final tasks = await _readChapterTasks(browser);
                            if (mounted &&
                                generation == pageGeneration &&
                                _chapterTasks == null &&
                                tasks != null) {
                              setState(() => _chapterTasks = tasks);
                            }
                          }
                        },
                        onReceivedHttpError: (_, request, response) {
                          final url = request.url.uriValue;
                          final status = response.statusCode;
                          if (_worksheetSubmission case final flow?
                              when mounted && flow.waiting) {
                            if (status != null &&
                                status >= 400 &&
                                widget.site.permits(url) &&
                                (request.isForMainFrame == true ||
                                    widget.site == Site.chaoxing &&
                                        const {
                                          '/mooc-ans/work/validate',
                                          '/mooc-ans/work/addStudentWorkNewWeb',
                                          '/mooc-ans/work/addStudentWorkNewWebV2',
                                          '/mooc-ans/work/retest',
                                        }.contains(url.path) ||
                                    url.path ==
                                        '/course/api/v3/newExploration/submit')) {
                              flow.httpStatus = status;
                            }
                          }
                          if (mounted &&
                              _isClassvivaPage(url) &&
                              request.isForMainFrame == true &&
                              response.statusCode == 403 &&
                              (url.path == _classvivaProcess ||
                                  url.path == _classvivaSummary)) {
                            setState(() {
                              classvivaSaveForbidden = true;
                              classvivaFailureStage =
                                  url.path == _classvivaSummary
                                  ? '打开提交确认页'
                                  : switch (classvivaReturnPage?.path) {
                                      _classvivaSummary => '最终提交',
                                      _classvivaAttempt => '保存答题',
                                      _ => null,
                                    };
                              if (Platform.isAndroid) {
                                pendingAndroidHttpError = url;
                              }
                              loading = false;
                            });
                          }
                        },
                        onReceivedError: (_, request, failure) {
                          if (mounted &&
                              request.isForMainFrame == true &&
                              failure.type !=
                                  WebResourceErrorType.CONNECTION_ABORTED) {
                            setState(() {
                              loading = false;
                              error = '原站加载失败，请检查连接后重试。';
                            });
                          }
                        },
                        onCreateWindow: (browser, request) async {
                          final link = request.request.url;
                          if (link != null && widget.site.permits(link)) {
                            await browser.loadUrl(
                              urlRequest: URLRequest(url: link),
                            );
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
                      )
                    : const Center(child: CircularProgressIndicator()),
              ),
            ),
          ],
        ),
      ),
    );
    return PopScope(
      canPop:
          submission?.waiting != true &&
          !_viewingChapterVideo &&
          sheet == null &&
          _worksheet?.viewingSource != true &&
          !_hasWorksheetEdits,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_viewingChapterVideo) {
          unawaited(_returnFromChapterVideo());
          return;
        }
        if (_worksheet?.viewingSource == true) {
          _returnFromSource();
          return;
        }
        if (sheet != null && !widget.preferWorksheet) {
          _returnToSource();
        } else {
          unawaited(_leaveBrowser());
        }
      },
      child: scaffold,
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
          transcript.sourceLabel,
          if (!transcript.hasSpeakers) '无说话人标记',
        ].join(' · '),
      ),
      if (transcript.fallbackReason case final reason?) Text(reason),
      SelectableText(transcript.text),
    ],
  );
}

class _SpokenEvidence extends StatelessWidget {
  const _SpokenEvidence({
    required this.citation,
    this.onPlayback,
    this.clipLabel,
  });

  final TranscriptCitation citation;
  final String? clipLabel;
  final ValueChanged<bool>? onPlayback;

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
          if (onPlayback case final play? when segment.start != null)
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => play(false),
                  child: const Text('跳到原播放器'),
                ),
                if (segment.end != null)
                  TextButton.icon(
                    onPressed: () => play(true),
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

class _ThinkingPanel extends StatelessWidget {
  const _ThinkingPanel({super.key, required this.text, this.working = false});

  final String text;
  final bool working;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    initiallyExpanded: working,
    dense: true,
    leading: const Icon(Icons.psychology_outlined),
    title: Text(working ? '正在接收思考过程…' : '查看模型思考过程'),
    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 140),
        child: SingleChildScrollView(
          reverse: working,
          child: SelectableText(text),
        ),
      ),
    ],
  );
}

class _AnswerReview extends StatelessWidget {
  const _AnswerReview(
    this.preview, {
    this.worksheet = false,
    this.thinking = '',
    this.previewOnly = false,
    this.note = '',
  });
  final AnswerPreview preview;
  final bool worksheet;
  final String thinking;
  final bool previewOnly;
  final String note;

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
    bool firstAnswerForQuestion(DraftAnswer draft) => !preview.answers
        .takeWhile((entry) => entry != draft)
        .any((entry) => entry.blank.questionKey == draft.blank.questionKey);
    return AlertDialog(
      title: Text(
        count == 0 && skipped.isNotEmpty
            ? '未生成可用答案'
            : hasChoices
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
            if (previewOnly && count > 0) const Text('这些题已有答案或草稿，当前仅供核对，不会覆盖。'),
            if (note.isNotEmpty) Text(note),
            for (final entry in skipped.entries)
              ExpansionTile(
                leading: Icon(
                  Icons.error_outline,
                  color: Theme.of(context).colorScheme.error,
                ),
                tilePadding: EdgeInsets.zero,
                title: Text(
                  '${entry.key}（${entry.value.length} '
                  '${entry.value.any((blank) => blank.isChoice) ? '项' : '个空'}）',
                ),
                children: [
                  for (final blank in entry.value)
                    ListTile(title: Text(blank.label), dense: true),
                ],
              ),
            if (thinking.isNotEmpty) _ThinkingPanel(text: thinking),
            for (final draft in preview.answers) ...[
              ListTile(
                title: Text(draft.blank.label),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MathText(draft.blank.prompt),
                    const SizedBox(height: 6),
                    SelectableText(draft.value),
                    if (draft.publishedOptions.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      const Text('依据：原站公布答案'),
                      if (draft.usesPublishedChoiceLetters)
                        Text(
                          '本机只保存了选项字母 ${draft.publishedOptions.single}，请核对当前选项内容。',
                        )
                      else if (draft.publishedOptions.length > 1)
                        Text('接受的词形：${draft.publishedOptions.join('；')}'),
                    ],
                    if (draft.previousValue?.trim().isNotEmpty == true)
                      Text('将替换原答案：${draft.previousValue}'),
                    if (firstAnswerForQuestion(draft)) ...[
                      for (final material in draft.materialsUsed)
                        Text(material),
                      for (final issue in draft.materialIssues) Text(issue),
                    ],
                    if (draft.transcriptionIssue case final issue?
                        when firstAnswerForQuestion(draft))
                      Text(issue),
                    for (final citation in draft.transcriptCitations)
                      _SpokenEvidence(
                        citation: citation,
                        clipLabel: draft.blank.clips.length > 1
                            ? '片段 ${citation.clipNumber}'
                            : null,
                        onPlayback: worksheet
                            ? null
                            : (replay) => Navigator.pop(context, (
                                draft: draft,
                                citation: citation,
                                replay: replay,
                              )),
                      ),
                    if (draft.transcripts.isNotEmpty &&
                        firstAnswerForQuestion(draft))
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
          child: Text(count > 0 && !previewOnly ? '取消' : '关闭'),
        ),
        if (count > 0 && !previewOnly)
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(worksheet ? '添加到草稿' : '填入原站'),
          ),
      ],
    );
  }
}
