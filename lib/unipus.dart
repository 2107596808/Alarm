import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'sites.dart';
import 'study.dart';
import 'web_value.dart';

const _home = 'uai.unipus.cn';
const _directory = '/app/cmgt/resource-detail/';
const _destination = 'study-unit-';
const _taskDestination = 'study-task-';
final _unitId = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,39}$');
final _resourceId = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,79}$');
final _courseId = RegExp(r'^course-v[23]:[\w+.-]{1,200}$');

const unipusLessonScript = r'''
(() => {
  if (location.origin !== 'https://ucontent.unipus.cn' ||
      !location.pathname.endsWith('/pc.html') || window.studyAlarmUnipusTaskKey) return;
  const text = node => node?.textContent.trim().replace(/\s+/g, ' ') || '';
  const active = selector => {
    const node = document.querySelector(selector);
    return node ? [node.id, text(node), Array.from(node.parentElement.children).indexOf(node)] : null;
  };
  const key = () => JSON.stringify([
    location.pathname, location.search, location.hash,
    Array.from(document.querySelectorAll('.pc-break-crumb-text'), text),
    active('.pc-header-tab-activity') ?? text(document.querySelector('.pc-header-tabs-container')),
    active('.pc-header-task-activity')
  ]);
  let task = '', optional = false, current = key();
  const update = () => {
    const next = key();
    const marker = [...document.querySelectorAll('.pc-body-tip-disReuired, .pc-body-tip-reuired')]
      .find(node => node.getClientRects().length);
    if (marker) {
      task = next;
      optional = marker.classList.contains('pc-body-tip-disReuired');
    }
    if (next === current) return;
    current = next;
    try {
      for (let frame = window; frame !== top; frame = frame.parent) {
        if (!frame.frameElement?.getClientRects().length) return;
      }
      top.flutter_inappwebview?.callHandler('studyAlarmUnipusTaskChanged')?.catch(() => {});
    } catch {}
  };
  new MutationObserver(update).observe(document, {
    subtree: true, childList: true, characterData: true,
    attributes: true, attributeFilter: ['class', 'id', 'hidden', 'style']
  });
  window.addEventListener('hashchange', update);
  window.addEventListener('popstate', update);
  window.studyAlarmUnipusTaskKey = key;
  window.studyAlarmUnipusIsOptional = () => optional && key() === task;
})();
''';

typedef UnipusBook = ({String id, String courseId, String title});

Uri _bookPage(UnipusBook book) =>
    Uri.https(_home, '$_directory${book.id}', {'from': 'home'});

String? _directoryId(Uri page) {
  if (!Site.unipus.permits(page) ||
      page.host != _home ||
      !page.path.startsWith(_directory)) {
    return null;
  }
  final id = page.path.substring(_directory.length);
  return _resourceId.hasMatch(id) ? id : null;
}

String? unipusTargetUnit(Uri page) {
  if (_directoryId(page) == null || !page.fragment.startsWith(_destination)) {
    return null;
  }
  final unit = page.fragment.substring(_destination.length);
  return _unitId.hasMatch(unit) ? unit : null;
}

String? unipusTargetTask(Uri page) {
  if (_directoryId(page) == null ||
      !page.fragment.startsWith(_taskDestination)) {
    return null;
  }
  final task = page.fragment
      .substring(_taskDestination.length)
      .split('/')
      .first;
  return _unitId.hasMatch(task) ? task : null;
}

String? unipusTaskUnit(Uri page) {
  final task = unipusTargetTask(page);
  if (task == null) return null;
  final parts = page.fragment.split('/');
  if (parts.length == 2 && _unitId.hasMatch(parts.last)) return parts.last;
  return RegExp(r'^(u\d+)g\d+$').firstMatch(task)?.group(1);
}

List<UnipusBook> parseUnipusBooks(Map data) {
  final value = data['value'];
  final courses = value is Map ? value['courseList'] : null;
  if (data['code'] != 1 || courses is! List) {
    throw const SiteProblem('无法读取 U校园的课程列表。');
  }
  final books = <String, UnipusBook>{};
  for (final course in courses) {
    if (course is! Map || course['courseResourceList'] is! List) {
      throw const SiteProblem('U校园的课程列表格式已变化。');
    }
    for (final resource in course['courseResourceList'] as List) {
      if (resource is! Map) {
        throw const SiteProblem('U校园的教材信息格式已变化。');
      }
      final courseId = '${resource['instanceId'] ?? ''}';
      if (!courseId.startsWith('course-')) continue;
      if (!_courseId.hasMatch(courseId)) {
        throw const SiteProblem('U校园的教材类型暂不支持同步。');
      }
      final id =
          [resource['id'], resource['courseResourceId']]
              .where((value) => value is int || value is String)
              .map((value) => '$value')
              .where(_resourceId.hasMatch)
              .firstOrNull ??
          '';
      final title = clean(resource['name'] is String ? resource['name'] : null);
      final courseTitle = clean(
        course['name'] is String ? course['name'] : null,
      );
      books.putIfAbsent(
        '$id/$courseId',
        () => (
          id: id,
          courseId: courseId,
          title: title.isNotEmpty
              ? title
              : courseTitle.isNotEmpty
              ? courseTitle
              : 'U校园课程',
        ),
      );
    }
  }
  return books.values.toList();
}

Map unipusProgress(Map data) {
  final result = data['rt'];
  if (data['code'] != 0 || result is! Map) {
    throw const SiteProblem('无法读取 U校园的学习进度。');
  }
  return result;
}

DateTime? _deadline(Object? value) {
  final number = num.tryParse('$value');
  if (number == null || !number.isFinite) return null;
  final milliseconds = number < 100000000000 ? number * 1000 : number;
  if (milliseconds < 946684800000 || milliseconds > 4102444800000) return null;
  return DateTime.fromMillisecondsSinceEpoch(milliseconds.toInt(), isUtc: true);
}

Map _map(Object? value) => value is Map ? value : const {};

bool _passed(Map row) =>
    const {1, '1', true}.contains(_map(row['state'])['pass']);

Work? parseUnipusUnit({
  required UnipusBook book,
  required String unit,
  required String label,
  required Map overview,
  required Map progress,
  required DateTime now,
}) {
  if (!_unitId.hasMatch(unit) ||
      progress['unit_id'] != unit ||
      progress['leafs'] is! Map) {
    throw const SiteProblem('U校园没有返回对应单元的进度。');
  }
  final leafs = progress['leafs'] as Map;
  if (leafs.values.any((leaf) => leaf is! Map)) {
    throw const SiteProblem('U校园的必修任务格式已变化。');
  }
  final strategy = _map(overview['strategies']);
  final required = leafs.values
      .cast<Map>()
      .where((leaf) => _map(leaf['strategies'])['required'] == true)
      .toList();
  if (required.isEmpty) {
    if (leafs.isEmpty &&
        (strategy['required'] == true ||
            _map(overview['state'])['required'] == true)) {
      throw const SiteProblem('U校园没有返回必修任务明细。');
    }
    return null;
  }
  final remaining = required.where((leaf) => !_passed(leaf)).toList();
  final completed = required.length - remaining.length;
  final unitDeadline = _deadline(strategy['end_time']);
  final dates =
      remaining
          .map(
            (leaf) =>
                _deadline(_map(leaf['strategies'])['end_time']) ?? unitDeadline,
          )
          .nonNulls
          .toList()
        ..sort();
  final due =
      dates.where((date) => date.isAfter(now)).firstOrNull ?? dates.lastOrNull;
  final started =
      completed > 0 ||
      remaining.any((leaf) => (num.tryParse('${leaf['duration']}') ?? 0) > 0);
  final known = remaining.any(
    (leaf) => const {0, '0', false}.contains(_map(leaf['state'])['pass']),
  );
  final title = clean(label);
  final number = RegExp(r'^u(\d+)$').firstMatch(unit)?.group(1);
  final fallbackTitle = number == null ? '单元 $unit' : '第 $number 单元';
  return Work(
    id: '${book.id}:${book.courseId}:$unit',
    site: Site.unipus,
    title:
        '${title.isEmpty ? fallbackTitle : title} · 必修 $completed/${required.length}',
    course: book.title,
    state: remaining.isEmpty
        ? WorkState.submitted
        : started
        ? WorkState.inProgress
        : known
        ? WorkState.pending
        : WorkState.unknown,
    due: due,
    url: _bookPage(book).replace(fragment: '$_destination$unit'),
  );
}

List<Work> parseUnipusTasks({
  required UnipusBook book,
  required String unit,
  required String label,
  required Map overview,
  required Map progress,
  required Map course,
}) {
  final leafs = progress['leafs'];
  if (!_unitId.hasMatch(unit) || leafs is! Map) {
    throw const SiteProblem('U校园必修任务明细格式已变化。');
  }
  final required = leafs.entries.where(
    (entry) =>
        entry.value is Map &&
        _map(entry.value['strategies'])['required'] == true &&
        entry.key is String &&
        _unitId.hasMatch(entry.key as String),
  );
  final paths = <String, List<String>>{};
  void walk(Object? value, List<String> path, {bool includeName = true}) {
    if (value is! Map) return;
    final id = value['url'];
    final name = clean(value['name'] is String ? value['name'] : null);
    final next = [...path, if (includeName && name.isNotEmpty) name];
    if (id is String && _unitId.hasMatch(id)) {
      paths[id] = next;
    }
    final children = value['children'];
    if (children is List) {
      for (final child in children) {
        walk(child, next);
      }
    }
  }

  final units = course['units'];
  final unitTitle = clean(label);
  if (units is List) {
    for (final value in units) {
      if (value is Map && value['url'] == unit) {
        walk(value, [
          if (unitTitle.isNotEmpty) unitTitle,
        ], includeName: unitTitle.isEmpty);
      }
    }
  }
  final tasks = <Work>[];
  final unitDeadline = _deadline(_map(overview['strategies'])['end_time']);
  for (final entry in required) {
    final leaf = entry.value as Map;
    final key = entry.key as String;
    final id = !paths.containsKey(key) && paths.containsKey('$unit$key')
        ? '$unit$key'
        : key;
    final path = paths[id] ?? [if (unitTitle.isNotEmpty) unitTitle, id];
    var titles = [...path];
    while (titles.length > 1 &&
        titles[titles.length - 1] == titles[titles.length - 2]) {
      titles.removeLast();
    }
    if (titles.length > 4) {
      titles = [titles.first, ...titles.sublist(titles.length - 3)];
    }
    final completed = _passed(leaf);
    final started = completed || (num.tryParse('${leaf['duration']}') ?? 0) > 0;
    final due = _deadline(_map(leaf['strategies'])['end_time']) ?? unitDeadline;
    tasks.add(
      Work(
        id: '${book.id}:${book.courseId}:$id',
        site: Site.unipus,
        title: titles.lastWhere((title) => title.isNotEmpty, orElse: () => id),
        course: [book.title, ...titles.take(titles.length - 1)].join(' · '),
        state: completed
            ? WorkState.submitted
            : started
            ? WorkState.inProgress
            : WorkState.pending,
        due: due,
        url: _bookPage(book).replace(fragment: '$_taskDestination$id/$unit'),
      ),
    );
  }
  return tasks;
}

const _findTab = '''
({unit, select}) => {
  if (location.origin !== "https://uai.unipus.cn" ||
      !location.pathname.startsWith("/app/cmgt/resource-detail/")) return null;
  const roots = [document];
  for (let index = 0; index < roots.length && index < 120; index++) {
    const root = roots[index];
    const tab = root.getElementById("id-" + unit + "-tab");
    if (tab?.isConnected && tab.getClientRects().length) {
      const name = tab.querySelector('[class*="_unitName"]') || tab;
      if (select && ![...tab.classList].some(value => value.includes("_tabActive"))) {
        tab.click();
      }
      return name.textContent.trim().slice(0, 160);
    }
    for (const element of root.querySelectorAll("*")) {
      if (element.shadowRoot) roots.push(element.shadowRoot);
      if (element.tagName === "IFRAME" && element.contentDocument) {
        roots.push(element.contentDocument);
      }
    }
  }
  return null;
}
''';

const _findTask = r'''
({task, select}) => {
  if (location.origin !== "https://uai.unipus.cn" ||
      !location.pathname.startsWith("/app/cmgt/resource-detail/")) return null;
  const roots = [document];
  for (let index = 0; index < roots.length && index < 160; index++) {
    const root = roots[index];
    const matches = [...root.querySelectorAll(
      '[class*="_taskItemContainer"], a[href], [data-task-id], [data-id], [data-key]'
    )].filter(node => {
      if (!node.getClientRects().length || node.closest('[aria-hidden=true]')) return false;
      const markers = [node.id, node.getAttribute('data-task-id'),
        node.getAttribute('data-id'), node.getAttribute('data-key'), node.getAttribute('href')];
      if (node.matches('[class*="_taskItemContainer"]')) {
        let fiber = node[Object.keys(node).find(key => key.startsWith('__reactFiber$'))];
        for (let level = 0; fiber && level < 3; level++, fiber = fiber.return) {
          if (typeof fiber.key === 'string') markers.push(fiber.key);
        }
      }
      return markers.some(value => typeof value === 'string' &&
        (value === task || value.endsWith('/' + task)));
    });
    if (matches.length) {
      const containers = new Map();
      for (const node of matches) {
        const container = node.closest('[class*="_taskItemContainer"]') ?? node;
        const markers = [container.id, container.getAttribute('data-task-id'),
          container.getAttribute('data-id'), container.getAttribute('data-key'),
          container.getAttribute('href')];
        let fiber = container[Object.keys(container).find(key => key.startsWith('__reactFiber$'))];
        for (let level = 0; fiber && level < 8; level++, fiber = fiber.return) {
          if (typeof fiber.key === 'string') markers.push(fiber.key);
        }
        const exact = markers.some(value => value === task);
        const nested = markers.some(value => typeof value === 'string' && value.endsWith('/' + task));
        const score = (container.matches('[class*="_taskItemContainer"]') ? 4 : 0) +
          (exact ? 4 : nested ? 2 : 0) +
          (container.getClientRects().length > 0 ? 2 : 0) +
          (container.getAttribute('href') ? 1 : 0);
        const previous = containers.get(container);
        if (!previous || score > previous.score) containers.set(container, {score});
      }
      const [node] = [...containers.entries()].sort((left, right) => right[1].score - left[1].score)[0];
      if (select) {
        let props;
        for (let level = 0, fiber = node[Object.keys(node).find(key => key.startsWith('__reactFiber$'))];
             fiber && level < 8; level++, fiber = fiber.return) {
          if (typeof fiber.memoizedProps?.onClick === 'function') {
            props = fiber.memoizedProps;
            break;
          }
        }
        props ??= node[Object.keys(node).find(key => key.startsWith('__reactProps$'))];
        if (typeof props?.onClick === 'function') {
          props.onClick(new MouseEvent('click', {bubbles: true, cancelable: true, view: window}));
        } else {
          node.click();
        }
      }
      return node.textContent.trim().replace(/\s+/g, ' ').slice(0, 160) || task;
    }
    for (const element of root.querySelectorAll('*')) {
      if (element.shadowRoot && element.getClientRects().length) roots.push(element.shadowRoot);
      if (element.tagName === 'IFRAME' && element.contentDocument &&
          element.getClientRects().length) roots.push(element.contentDocument);
    }
  }
  return null;
}
''';

Future<String?> unipusTab(
  InAppWebViewController browser,
  String unit, {
  required bool select,
}) async {
  final arguments = jsonEncode({'unit': unit, 'select': select});
  final result = parseWebValue(
    await browser.evaluateJavascript(source: '($_findTab)($arguments)'),
  );
  return result is String ? result : null;
}

Future<String?> unipusOpenTask(
  InAppWebViewController browser,
  String task, {
  required bool select,
}) async {
  final arguments = jsonEncode({'task': task, 'select': select});
  final result = parseWebValue(
    await browser.evaluateJavascript(source: '($_findTask)($arguments)'),
  );
  return result is String ? result : null;
}

class UnipusReader {
  const UnipusReader({this.interceptRequest});

  static const _nativeTimeout = Duration(seconds: 10);
  final Future<WebResourceResponse?> Function(WebResourceRequest)?
  interceptRequest;

  Future<SiteSync> read(
    WebViewEnvironment? environment,
    DateTime now, {
    bool Function()? cancelled,
    Work? target,
    Set<String> selectedCourses = const {},
  }) async {
    final created = Completer<InAppWebViewController>();
    final home = Uri.parse(Site.unipus.entry);
    final targetPage = target?.url;
    final targetUnit = targetPage == null
        ? null
        : unipusTargetUnit(targetPage) ?? unipusTaskUnit(targetPage);
    final targetTask = targetPage == null ? null : unipusTargetTask(targetPage);
    UnipusBook? targetBook;
    if (target != null) {
      final id = targetPage == null ? null : _directoryId(targetPage);
      if (id == null ||
          targetUnit == null ||
          !target.id.startsWith('$id:') ||
          !target.id.endsWith(':${targetTask ?? targetUnit}')) {
        throw const SiteProblem('请先同步 U校园的教材目录，再刷新本单元。');
      }
      final courseId = target.id.substring(
        id.length + 1,
        target.id.length - (targetTask ?? targetUnit).length - 1,
      );
      if (!_courseId.hasMatch(courseId)) {
        throw const SiteProblem('U校园的教材类型暂不支持同步。');
      }
      targetBook = (
        id: id,
        courseId: courseId,
        title: target.course.split(' · ').first,
      );
    }
    final entry = targetBook == null ? home : _bookPage(targetBook);
    final script = await rootBundle.loadString('assets/unipus_progress.js');
    if (cancelled?.call() == true) return const SiteSync();
    final view = HeadlessInAppWebView(
      webViewEnvironment: environment,
      initialUrlRequest: URLRequest(url: WebUri('$entry')),
      initialUserScripts: UnmodifiableListView([
        UserScript(
          source: script,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: false,
        ),
      ]),
      initialSettings: InAppWebViewSettings(
        userAgent: schoolUserAgent,
        useWideViewPort: true,
        loadWithOverviewMode: true,
        allowFileAccess: false,
        allowContentAccess: false,
        saveFormData: false,
        useShouldOverrideUrlLoading: true,
        useShouldInterceptRequest: interceptRequest != null,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
      ),
      onWebViewCreated: created.complete,
      shouldInterceptRequest: interceptRequest == null
          ? null
          : (_, request) => interceptRequest!(request),
      shouldOverrideUrlLoading: (_, action) async =>
          action.isForMainFrame != true ||
              action.request.url != null &&
                  Site.unipus.permits(action.request.url!)
          ? NavigationActionPolicy.ALLOW
          : NavigationActionPolicy.CANCEL,
      onPermissionRequest: (_, request) async => PermissionResponse(
        resources: request.resources,
        action: PermissionResponseAction.DENY,
      ),
    );
    try {
      await view.run().timeout(_nativeTimeout);
      final browser = await created.future.timeout(const Duration(seconds: 15));
      final books = targetBook == null
          ? parseUnipusBooks(
              await _waitFor(
                browser,
                entry,
                'catalog',
                cancelled: cancelled,
                timeout: const Duration(seconds: 20),
              ),
            )
          : [targetBook];
      final booksToRead = targetBook != null || selectedCourses.isEmpty
          ? books
          : books
                .where((book) => courseSelected(selectedCourses, book.title))
                .toList();
      final work = <Work>[];
      final catalog = <Work>[];
      final excluded = <String>{};
      var failures = 0;
      for (final listed in booksToRead) {
        if (cancelled?.call() == true) break;
        try {
          final directory = listed.id.isEmpty
              ? await _openCatalogBook(browser, home, listed.title, cancelled)
              : _bookPage(listed);
          final book = (
            id: _directoryId(directory)!,
            courseId: listed.courseId,
            title: listed.title,
          );
          if (targetBook == null && listed.id.isNotEmpty) {
            await browser
                .loadUrl(urlRequest: URLRequest(url: WebUri('$directory')))
                .timeout(_nativeTimeout);
          }
          final root = unipusProgress(
            await _waitFor(
              browser,
              directory,
              'overview',
              course: book.courseId,
              cancelled: cancelled,
              timeout: const Duration(seconds: 18),
            ),
          );
          final units = root['units'];
          if (units is! Map ||
              units.entries.any(
                (row) =>
                    row.key is! String ||
                    !_unitId.hasMatch(row.key as String) ||
                    row.value is! Map,
              )) {
            throw const SiteProblem('U校园的单元目录格式已变化。');
          }
          if (targetUnit != null && !units.containsKey(targetUnit)) {
            throw const SiteProblem('U校园目录暂未返回该单元。');
          }
          Map? course;
          try {
            final tree = await _waitFor(
              browser,
              directory,
              'tree',
              course: book.courseId,
              cancelled: cancelled,
              timeout: const Duration(seconds: 8),
            );
            final value = tree['course'];
            final decoded = value is String ? jsonDecode(value) : value;
            if (tree['code'] == 0 &&
                decoded is Map &&
                decoded['units'] is List) {
              course = decoded;
            } else {
              failures++;
            }
          } on SiteProblem catch (error) {
            if (error.login) rethrow;
            failures++;
          } on FormatException {
            failures++;
          }
          for (final unit
              in targetUnit == null
                  ? units.keys.cast<String>()
                  : [targetUnit]) {
            if (cancelled?.call() == true) break;
            try {
              final progress = unipusProgress(
                await _waitFor(
                  browser,
                  directory,
                  'unit',
                  course: book.courseId,
                  unit: unit,
                  cancelled: cancelled,
                  timeout: const Duration(seconds: 8),
                ),
              );
              final label =
                  await unipusTab(
                    browser,
                    unit,
                    select: false,
                  ).timeout(_nativeTimeout) ??
                  '';
              final overview = units[unit] as Map;
              final item = parseUnipusUnit(
                book: book,
                unit: unit,
                label: label,
                overview: overview,
                progress: progress,
                now: now,
              );
              if (item != null) {
                work.add(item);
              } else {
                excluded.add(
                  '${Site.unipus.name}:${book.id}:${book.courseId}:$unit',
                );
              }
              if (course != null) {
                catalog.addAll(
                  parseUnipusTasks(
                    book: book,
                    unit: unit,
                    label: label,
                    overview: overview,
                    progress: progress,
                    course: course,
                  ),
                );
              }
            } on SiteProblem catch (error) {
              if (error.login) rethrow;
              failures++;
            }
          }
        } on SiteProblem catch (error) {
          if (error.login) rethrow;
          failures++;
        }
      }
      return SiteSync(
        work: work,
        catalog: catalog,
        courses: books.map((book) => book.title).toSet(),
        workCount: work.length,
        failures: failures,
        excludedWork: excluded,
      );
    } finally {
      try {
        await view.dispose().timeout(_nativeTimeout);
      } catch (_) {}
    }
  }

  Future<Uri> _openCatalogBook(
    InAppWebViewController browser,
    Uri home,
    String title,
    bool Function()? cancelled,
  ) async {
    if ((await browser.getUrl().timeout(_nativeTimeout))?.uriValue.path !=
        home.path) {
      if (cancelled?.call() == true) throw const SiteProblem('原站同步已取消。');
      await browser
          .loadUrl(urlRequest: URLRequest(url: WebUri('$home')))
          .timeout(_nativeTimeout);
    }
    final timer = Stopwatch()..start();
    var clicked = false;
    while (timer.elapsed < const Duration(seconds: 10) &&
        cancelled?.call() != true) {
      final page = (await browser.getUrl().timeout(_nativeTimeout))?.uriValue;
      if (cancelled?.call() == true) break;
      if (page != null && clicked && _directoryId(page) != null) return page;
      if (page != null && isLoginUrl(Site.unipus, page)) {
        throw const SiteProblem('请登录 U校园后同步。', login: true);
      }
      if (!clicked && page?.origin == home.origin && page?.path == home.path) {
        clicked =
            parseWebValue(
              await browser
                  .evaluateJavascript(
                    source:
                        '''
          (title => {
            const roots = [document];
            const covers = new Set();
            for (let index = 0; index < roots.length && index < 80; index++) {
              const root = roots[index];
              for (const name of root.querySelectorAll('.course-learning-stu-carousel .course-name')) {
                if (name.textContent.replace(/\\s+/g, ' ').trim() !== title) continue;
                const cover = name.closest('.slick-slide')?.querySelector('.link-to-course');
                if (cover?.getClientRects().length && !cover.closest('[aria-hidden=true]')) covers.add(cover);
              }
              for (const element of root.querySelectorAll('*')) {
                if (element.shadowRoot) roots.push(element.shadowRoot);
              }
            }
            if (covers.size !== 1) return false;
            [...covers][0].click();
            return true;
          })(${jsonEncode(title)})
        ''',
                  )
                  .timeout(_nativeTimeout),
            ) ==
            true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    throw const SiteProblem('U校园的教材缺少可识别的目录入口。');
  }

  Future<Map> _waitFor(
    InAppWebViewController browser,
    Uri page,
    String kind, {
    String? course,
    String? unit,
    bool Function()? cancelled,
    required Duration timeout,
  }) async {
    final timer = Stopwatch()..start();
    var selected = false;
    var unmatched = false;
    final arguments = jsonEncode([kind, course, unit]);
    while (timer.elapsed < timeout && cancelled?.call() != true) {
      final current = (await browser.getUrl().timeout(_nativeTimeout))
          ?.uriValue;
      if (cancelled?.call() == true) break;
      if (current != null && isLoginUrl(Site.unipus, current)) {
        throw const SiteProblem('请登录 U校园后同步。', login: true);
      }
      if (current != null &&
          Site.unipus.permits(current) &&
          current.host == page.host &&
          current.path == page.path) {
        final record = parseWebValue(
          await browser
              .evaluateJavascript(
                source:
                    '''
              JSON.stringify(((args) => {
                const frames = [window];
                for (let index = 0; index < frames.length && index < 40; index++) {
                  const frame = frames[index];
                  try {
                    const data = frame.studyAlarmUnipusProgress?.(...args);
                    if (data) return data;
                  } catch {}
                  for (let child = 0; child < frame.frames.length; child++) frames.push(frame.frames[child]);
                }
                return null;
              })($arguments))
            ''',
              )
              .timeout(_nativeTimeout),
        );
        if (cancelled?.call() == true) break;
        unmatched = record is Map && record['unmatched'] == true;
        if (record is Map && !unmatched) {
          final status = record['status'];
          if (status == 401) {
            throw const SiteProblem('U校园需要重新登录或验证。', login: true);
          }
          if (status == 403) {
            throw const SiteProblem('U校园拒绝访问（HTTP 403），请核对权限或稍后重试。');
          }
          if (record['value'] case final Map value when status == 200) {
            return value;
          }
          throw const SiteProblem('U校园暂时无法读取课程进度。');
        }
        if (unit != null && !selected) {
          selected =
              await unipusTab(
                browser,
                unit,
                select: true,
              ).timeout(_nativeTimeout) !=
              null;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (unmatched) {
      throw const SiteProblem('U校园返回的进度无法与当前教材匹配，已保留上次同步记录。');
    }
    throw const SiteProblem('U校园课程目录未加载完成，请稍后重试。');
  }
}
