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
import 'school_login.dart';
import 'school_session.dart';
import 'sites.dart';
import 'study.dart';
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

class _SchoolBrowserState extends State<SchoolBrowser> {
  static const _webViewChannel = MethodChannel('study_alarm/web_view');
  InAppWebViewController? controller;
  Uri? currentPage;
  String? error;
  bool loading = true;
  bool busy = false;
  bool selectedCard = false;
  bool requestedAnswers = false;
  String? chapterStatus;
  int pageGeneration = 0;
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

  void feedback(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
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
      if (current?.removeFragment() != widget.entry.removeFragment()) {
        selectedCard = false;
        requestedAnswers = false;
        await browser.loadUrl(
          urlRequest: URLRequest(url: WebUri('${widget.entry}')),
        );
      }
    }
    if (!mounted) return;
    setState(() {
      signingIn = false;
      if (!result.success && !result.disabled) error = result.message;
    });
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

  Future<void> _initialAnswers(InAppWebViewController browser) async {
    if (widget.site != Site.chaoxing ||
        !widget.readPublishedAnswers ||
        requestedAnswers) {
      return;
    }
    final generation = pageGeneration;
    for (var retry = 0; retry < 40 && mounted && !requestedAnswers; retry++) {
      if (generation != pageGeneration) return;
      try {
        final result = await _operate(browser, {'operation': 'review'});
        if (result is List && result.isNotEmpty) {
          if (!mounted || generation != pageGeneration) return;
          requestedAnswers = true;
          await _publishedAnswers();
          return;
        }
      } catch (_) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (mounted && generation == pageGeneration && !requestedAnswers) {
      feedback('对应测验尚未加载完成。请确认已登录，并打开该测验所在的章节标签，再点顶部「获取答案」。');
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
    final script = await _answerScript;
    final payload = jsonEncode({
      ...arguments,
      'site': widget.site.name,
      if (!currentPage && widget.targetQuizKey != null)
        'targetQuizKey': widget.targetQuizKey,
    });
    return parseWebValue(
      await browser.evaluateJavascript(source: '($script)($payload)'),
    );
  }

  Future<void> _checkMath() async {
    final browser = controller;
    if (browser == null || busy) return;
    try {
      final result = await _operate(browser, {'operation': 'nativePreview'});
      feedback(
        result is int && result > 0
            ? '已请求检查 $result 组表达式，请查看原站预览结果。'
            : '当前没有可检查的表达式。请先填写答案，或使用题目旁的原站预览。',
      );
    } catch (_) {
      feedback('无法启动原站预览。');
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
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => _AnswerReview(preview),
    );
    if (accepted != true || !mounted) return;
    if (generation != pageGeneration) {
      feedback('页面已切换，请在当前题页重新生成答案。');
      return;
    }
    final result = await _operate(browser, {
      'operation': 'fill',
      'answers': preview.answers.map((draft) => draft.toJson()).toList(),
    }, currentPage: currentPage);
    final filled = result is int ? result : 0;
    feedback(
      filled > 0 ? '已填入 $filled 个空。请在原站检查并提交。' : '没有可写入的空，题目、作答次数或已有答案可能已变化。',
    );
  }

  Future<void> _publishedAnswers() async {
    final browser = controller;
    if (browser == null || busy) return;
    final generation = pageGeneration;
    setState(() => busy = true);
    try {
      final result = await _operate(browser, {'operation': 'review'});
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
      });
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
          await _applyPreview(browser, preview, generation);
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
                    Text(
                      '已在本机保存 ${saved[review.quizKey]?.blankCount ?? 0} 个空的公布答案。',
                    ),
                    const SizedBox(height: 8),
                    if ((saved[review.quizKey]?.blankCount ?? 0) == 0)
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

  Future<void> _answer() async {
    final browser = controller;
    if (browser == null || busy) return;
    final generation = pageGeneration;
    setState(() => busy = true);
    try {
      final settings = await widget.store.aiSettings();
      if (settings == null) {
        feedback('请先在应用的 AI 配置页保存服务地址和模型。');
        return;
      }
      Future<Object?> operate(Map<String, Object?> arguments) =>
          _operate(browser, arguments, currentPage: true);
      final values = await operate({'operation': 'collect'});
      final blanks = values is List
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
      if (blanks.isEmpty) {
        final pageStatus = await operate({'operation': 'status'});
        final status = switch (pageStatus) {
          final List rows when rows.isNotEmpty => rows.first,
          final Map row => row,
          _ => null,
        };
        if (status is Map && status['review'] == true) {
          feedback('当前是已提交的批阅/回看页，原站没有可编辑输入框。若教师允许重做，请先在原站点「重做」再生成答案。');
        } else if (status is Map && status['filled'] == true) {
          feedback('当前支持的答题框已全部填写，已保留你的答案。');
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
      if (!mounted) return;
      if (generation != pageGeneration) {
        feedback('页面已切换，请在当前题页重新生成答案。');
        return;
      }
      final preview = await draftAnswers(
        settings,
        widget.site,
        blanks,
        images: images,
        materials: materials,
      );
      if (!mounted) return;
      if (generation != pageGeneration) {
        feedback('页面已切换，请在当前题页重新生成答案。');
        return;
      }
      await _applyPreview(browser, preview, generation, currentPage: true);
    } on AiProblem catch (problem) {
      feedback(problem.message);
    } catch (_) {
      feedback('无法生成答案，请检查当前题目或 AI 服务连接。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 540;
    final courseId = widget.site == Site.chaoxing
        ? materialCourseOnPage(currentPage)
        : null;
    final canCheckMath =
        widget.site == Site.classviva &&
        currentPage?.host == classvivaHost &&
        currentPage?.path == '/mod/quiz/attempt.php';
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '返回学习台并同步',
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
            IconButton(
              tooltip: '上一网页',
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: () => controller?.goBack(),
            ),
            IconButton(
              tooltip: '重新载入网页',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => controller?.reload(),
            ),
          ],
          if (widget.site != Site.gdut && !compact)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.tonalIcon(
                onPressed: loading || busy ? null : _answer,
                icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                label: Text(busy ? '生成中' : 'AI 填答'),
              ),
            ),
          if (widget.site != Site.gdut && compact)
            IconButton(
              tooltip: busy ? '正在生成答案' : 'AI 填答',
              icon: const Icon(Icons.auto_awesome_rounded),
              onPressed: loading || busy ? null : _answer,
            ),
          if (compact)
            PopupMenuButton<bool>(
              tooltip: '网页操作',
              onSelected: (reload) async {
                if (reload) {
                  await controller?.reload();
                } else {
                  await controller?.goBack();
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: false, child: Text('上一网页')),
                PopupMenuItem(value: true, child: Text('重新载入网页')),
              ],
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (loading || signingIn)
              const LinearProgressIndicator(minHeight: 2),
            if (error != null)
              MaterialBanner(
                content: Text(error!),
                actions: [
                  TextButton(
                    onPressed: () => setState(() => error = null),
                    child: const Text('关闭'),
                  ),
                ],
              ),
            Expanded(
              child: InAppWebView(
                webViewEnvironment:
                    widget.session?.environment ?? widget.environment,
                initialUrlRequest: URLRequest(
                  url: WebUri(widget.entry.toString()),
                ),
                initialSettings: InAppWebViewSettings(
                  userAgent: schoolUserAgent,
                  useShouldOverrideUrlLoading: true,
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
                  widget.onBrowserCreated?.call(created);
                },
                onPermissionRequest: (_, request) async => PermissionResponse(
                  resources: request.resources,
                  action: PermissionResponseAction.DENY,
                ),
                onLoadStart: (_, url) {
                  if (mounted) {
                    if (RegExp(
                      r'logout|signout',
                      caseSensitive: false,
                    ).hasMatch(url?.path ?? '')) {
                      automaticLoginStopped = true;
                    }
                    setState(() {
                      pageGeneration++;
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
                    });
                  }
                  if (url != null && widget.site.permits(url)) {
                    await widget.session?.checkpoint(
                      current: url.uriValue,
                      site: widget.site,
                    );
                  }
                  await _automaticLogin(browser, url?.uriValue);
                  await _openChapterCard(browser, url);
                  await _initialAnswers(browser);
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

class _AnswerReview extends StatelessWidget {
  const _AnswerReview(this.preview);
  final AnswerPreview preview;

  @override
  Widget build(BuildContext context) {
    final count = preview.answers.length;
    final skipped = <String, List<Blank>>{};
    for (final entry in preview.skipped.entries) {
      skipped.putIfAbsent(entry.value, () => []).add(entry.key);
    }
    return AlertDialog(
      title: Text(
        count > 0 ? '核对 $count 个空的答案' : '${preview.skipped.length} 个空保留未填',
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
                      if (draft.previousValue?.trim().isNotEmpty == true)
                        Text('将替换原答案：${draft.previousValue}'),
                    ],
                    if (draft.sources.isNotEmpty)
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(bottom: 8),
                        title: Text('资料出处（${draft.sources.length}）'),
                        children: [
                          for (final source in draft.sources)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${source.title} · ${source.excerpt.location}',
                              ),
                              subtitle: SelectableText(source.excerpt.text),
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
