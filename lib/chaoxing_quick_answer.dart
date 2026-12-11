import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'chaoxing.dart';
import 'school_session.dart';
import 'sites.dart';
import 'web_value.dart';

bool chaoxingQuickAnswerPage(Uri? url, Uri expected) =>
    url != null &&
    url.scheme == 'https' &&
    url.host == 'mobilelearn.chaoxing.com' &&
    url.userInfo.isEmpty &&
    url.port == 443 &&
    const {
      '/page/answer/stuAnswer',
      '/page/answer/stuQuickAnswer',
    }.contains(url.path) &&
    ['courseId', 'classId', 'activeId'].every(
      (key) =>
          expected.queryParameters[key] != null &&
          url.queryParametersAll[key]?.length == 1 &&
          url.queryParameters[key] == expected.queryParameters[key],
    );

class ChaoxingQuickAnswer extends ChangeNotifier {
  ChaoxingQuickAnswer({
    required this.session,
    required this.connect,
    required this.onResult,
    this.interceptRequest,
    this.attemptTimeout = const Duration(seconds: 90),
  });

  final SchoolSession session;
  final SiteHttp Function(bool Function() current) connect;
  final void Function(ChaoxingQuickActivity, String) onResult;
  final Future<WebResourceResponse?> Function(WebResourceRequest)?
  interceptRequest;
  final Duration attemptTimeout;
  static const duration = Duration(minutes: 90);
  // The activity list is fetched once per cycle; keep this below the old 12 s
  // delay without turning the monitor into a high-frequency HTTP poller.
  static const interval = Duration(seconds: 3);
  static const _interval = interval;
  static const _nativeTimeout = Duration(seconds: 5);
  late final _script = rootBundle.loadString('assets/chaoxing_quick_answer.js');
  final _handled = <String>{};
  static const _finished = {
    '原站确认抢答成功',
    '原站显示你已参与',
    '需要先输入答案，请打开原站',
    '原站暂不允许抢答或名额已满',
    '原站已结束活动',
  };
  SiteHttp? _client;
  HeadlessInAppWebView? _view;
  bool _closing = false;
  bool _disposed = false;
  Timer? _timer;
  ChaoxingActivityCourse? course;
  DateTime? until;
  String state = '未开启';
  String? latest;
  bool get canStart => !_disposed && until == null && !_closing;

  void start(ChaoxingActivityCourse selected) {
    if (!canStart) return;
    final expires = DateTime.now().add(duration);
    course = selected;
    until = expires;
    latest = null;
    _handled.clear();
    final client = _client = connect(() => until == expires);
    _timer = Timer(duration, () => _stop('本次监测已结束'));
    unawaited(_watch(selected, expires, client));
  }

  void stop() => _stop('已停止');

  void _stop(String reason, {bool notify = true}) {
    if (until == null) return;
    until = null;
    _timer?.cancel();
    _client?.close();
    _client = null;
    if (_view case final view?) {
      _view = null;
      _closing = true;
      unawaited(_closeView(view, notify: notify));
    }
    state = reason;
    if (notify) notifyListeners();
  }

  Future<void> _closeView(
    HeadlessInAppWebView view, {
    bool notify = false,
  }) async {
    try {
      await view.dispose().timeout(_nativeTimeout);
    } catch (_) {
    } finally {
      _closing = false;
      if (notify && !_disposed) notifyListeners();
    }
  }

  void _status(String message) {
    if (state == message) return;
    state = message;
    notifyListeners();
  }

  Future<void> _watch(
    ChaoxingActivityCourse selected,
    DateTime expires,
    SiteHttp client,
  ) async {
    bool current() => until == expires && DateTime.now().isBefore(expires);
    Duration delay = _interval;
    while (current()) {
      final started = DateTime.now();
      _status('正在检查课堂活动');
      try {
        final result = await readChaoxingActivities(client, selected);
        if (!current()) return;
        if (result == null) throw const SiteProblem('活动列表无法读取');
        delay = _interval;
        for (final activity in result.quick) {
          if (!current()) return;
          if (_handled.contains(activity.key)) continue;
          _status('正在处理 ${activity.title}');
          final outcome = await _attempt(activity.page, expires, current);
          if (!current()) return;
          latest = '${activity.title} · $outcome';
          if (_finished.contains(outcome)) {
            _handled.add(activity.key);
            onResult(activity, outcome);
          }
        }
        _status('监测中 · 每 3 秒检查一次');
      } on SiteProblem catch (problem) {
        if (!current()) return;
        if (problem.login) {
          _stop('超星会话已失效，请重新登录后开启');
          return;
        }
        delay = const Duration(seconds: 30);
        _status('暂时无法读取活动，30 秒后重试');
      } catch (_) {
        if (!current()) return;
        delay = const Duration(seconds: 30);
        _status('暂时无法读取活动，30 秒后重试');
      }
      final remaining = delay - DateTime.now().difference(started);
      if (remaining > Duration.zero) await Future<void>.delayed(remaining);
    }
    if (until == expires) _stop('本次监测已结束');
  }

  Future<String> _attempt(
    Uri page,
    DateTime expires,
    bool Function() current,
  ) async {
    final created = Completer<InAppWebViewController>();
    final loaded = Completer<void>();
    final view = HeadlessInAppWebView(
      webViewEnvironment: session.environment,
      initialSize: const Size(420, 720),
      initialUrlRequest: URLRequest(url: WebUri.uri(page)),
      initialSettings: InAppWebViewSettings(
        userAgent: schoolUserAgent,
        allowFileAccess: false,
        allowContentAccess: false,
        useShouldInterceptRequest: interceptRequest != null,
        useShouldOverrideUrlLoading: true,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
      ),
      onWebViewCreated: created.complete,
      onLoadStop: (_, url) {
        if (!loaded.isCompleted &&
            chaoxingQuickAnswerPage(url?.uriValue, page)) {
          loaded.complete();
        }
      },
      shouldInterceptRequest: interceptRequest == null
          ? null
          : (_, request) => interceptRequest!(request),
      onPermissionRequest: (_, request) async => PermissionResponse(
        resources: request.resources,
        action: PermissionResponseAction.DENY,
      ),
      shouldOverrideUrlLoading: (_, request) async =>
          request.isForMainFrame != true ||
              current() &&
                  chaoxingQuickAnswerPage(request.request.url?.uriValue, page)
          ? NavigationActionPolicy.ALLOW
          : NavigationActionPolicy.CANCEL,
    );
    _view = view;
    var prepared = false;
    var sent = false;
    var deadline = DateTime.now().add(const Duration(seconds: 15));
    DateTime limit() => deadline.isBefore(expires) ? deadline : expires;
    final params = page.queryParameters;
    try {
      final script = await _script;
      if (!current()) return '已停止';
      await view.run().timeout(_nativeTimeout);
      final browser = await created.future.timeout(_nativeTimeout);
      await loaded.future.timeout(const Duration(seconds: 12));
      while (current() && DateTime.now().isBefore(limit())) {
        final args = jsonEncode({
          'courseId': params['courseId'],
          'classId': params['classId'],
          'activeId': params['activeId'],
          'deadline': limit().millisecondsSinceEpoch,
          'prepared': prepared,
          'sent': sent,
        });
        final Object? result;
        try {
          result = parseWebValue(
            await browser
                .evaluateJavascript(source: '($script)($args)')
                .timeout(_nativeTimeout),
          );
        } catch (_) {
          if (!sent) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 300));
          continue;
        }
        if (!current()) return '已停止';
        switch (result) {
          case 'prepared':
            prepared = true;
            deadline = DateTime.now().add(attemptTimeout);
            _status('已准备，等待老师开启抢答');
          case 'sent':
            sent = true;
            deadline = DateTime.now().add(const Duration(seconds: 6));
            _status('已点击抢答，等候原站确认');
          case 'success':
            return '原站确认抢答成功';
          case 'already':
            return '原站显示你已参与';
          case 'needs-input':
            return '需要先输入答案，请打开原站';
          case 'denied':
            return '原站暂不允许抢答或名额已满';
          case 'ended':
            return '原站已结束活动';
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      return sent
          ? '已点击，未收到原站成功回执'
          : prepared
          ? '已准备，未等到老师开启，请打开原站'
          : '未读到可用的抢答按钮，请打开原站';
    } catch (_) {
      return sent ? '已点击，未收到原站成功回执' : '抢答页面读取失败，请打开原站';
    } finally {
      if (identical(_view, view)) {
        _view = null;
        _closing = true;
        await _closeView(view);
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stop('已停止', notify: false);
    super.dispose();
  }
}
