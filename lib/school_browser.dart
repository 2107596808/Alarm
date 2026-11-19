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
import 'sites.dart';
import 'study.dart';

class SchoolBrowser extends StatefulWidget {
  const SchoolBrowser({
    super.key,
    required this.site,
    required this.entry,
    required this.store,
    this.environment,
    this.interceptRequest,
    this.courseTitle,
    this.chapterTitle,
    this.onBrowserCreated,
  });

  final Site site;
  final Uri entry;
  final StudyStore store;
  final WebViewEnvironment? environment;
  final Future<WebResourceResponse?> Function(WebResourceRequest)?
  interceptRequest;
  final String? courseTitle;
  final String? chapterTitle;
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
  String? chapterStatus;
  int pageGeneration = 0;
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
      final account = await widget.store.credentials(widget.site);
      if (!mounted) return;
      if (account == null) {
        feedback('此平台还没有保存账号。');
        return;
      }
      final selectors = switch (widget.site) {
        Site.gdut => const {
          'https://authserver.gdut.edu.cn/authserver/login': [
            'input[name=username]:not([type=hidden])',
            'input#password[type=password]',
          ],
        },
        Site.classviva => const {
          'https://$classvivaHost/login/index.php': [
            'input#username',
            'input#password[type=password]',
          ],
          'https://sso.hkust-gz.edu.cn/Account/Login': [
            'input#Username',
            'input#Password[type=password]',
          ],
        },
        Site.chaoxing => const {
          'https://passport2.chaoxing.com/login': [
            'input#phone, input#uname, input[name=uname], input#username',
            'input#pwd[type=password], input[name=password][type=password]',
          ],
        },
      };
      final result = await browser.evaluateJavascript(
        source:
            '''
        (() => {
          const forms = ${jsonEncode(selectors)};
          const selected = forms[location.origin + location.pathname];
          if (!selected) return 0;
          const [userSelector, passSelector] = selected;
          const editable = input => !!input.getClientRects().length &&
            getComputedStyle(input).visibility !== 'hidden' && !input.disabled && !input.readOnly;
          const pass = [...document.querySelectorAll(passSelector)].find(editable);
          if (!pass) return 0;
          const user = [...document.querySelectorAll(userSelector)].find(
            input => input.form === pass.form && editable(input)
          );
          if (!user) return 0;
          const set = (input, value) => {
            const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
            setter.call(input, value);
            input.dispatchEvent(new Event('input', {bubbles: true}));
            input.dispatchEvent(new Event('change', {bubbles: true}));
          };
          set(user, ${jsonEncode(account.username)});
          set(pass, ${jsonEncode(account.password)});
          return 1;
        })()
      ''',
      );
      feedback(
        parseWebValue(result) == 1 ? '账号已填入，请在原站完成登录。' : '请先打开该平台的密码登录表单。',
      );
    } catch (_) {
      feedback('无法读取保存的账号或填入当前页面。');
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

  Future<Object?> _operate(
    InAppWebViewController browser,
    Map<String, Object?> arguments,
  ) async {
    final script = await _answerScript;
    final payload = jsonEncode({...arguments, 'site': widget.site.name});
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
    int generation,
  ) async {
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
    });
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
        feedback('请先打开章节测验的作答页或批阅页。');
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
        if (preview.answers.isEmpty && preview.skipped.isEmpty) {
          feedback('当前填写内容已符合保存的批阅答案。');
          return;
        }
        await _applyPreview(browser, preview, generation);
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('批阅与作答次数'),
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
                    Text(
                      review.progress.exhausted
                          ? '已达到已知作答上限。'
                          : review.progress.retryAvailable
                          ? '原站当前提供重做入口。点击原站「重做」后，再点「批阅答案」核对并填入。'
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
          _operate(browser, arguments);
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
        feedback('请进入可作答页面。AI 填答只处理当前页面中尚未填写的支持题型。');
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
      await _applyPreview(browser, preview, generation);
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
            IconButton(
              tooltip: '批阅答案',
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
            if (loading) const LinearProgressIndicator(minHeight: 2),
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
                webViewEnvironment: widget.environment,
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
                onLoadStart: (_, url) {
                  if (mounted) {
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
                  await _openChapterCard(browser, url);
                },
                onReceivedError: (_, request, failure) {
                  if (mounted && request.isForMainFrame == true) {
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

Object? parseWebValue(Object? value) {
  if (value is String) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is String && decoded != value) return parseWebValue(decoded);
      return decoded;
    } on FormatException {
      return value;
    }
  }
  return value;
}
