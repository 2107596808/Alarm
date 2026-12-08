import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'study.dart';

const gdutHost = 'jxfw.gdut.edu.cn';
const classvivaHost = 'classviva.hkust-gz.edu.cn';
const chaoxingCourseHost = 'mooc1-1.chaoxing.com';
const chaoxingStudyHost = 'mooc1.chaoxing.com';
const schoolUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

String clean(String? text) =>
    (text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
String elementText(Element? element) => clean(element?.text);

class SiteProblem implements Exception {
  const SiteProblem(this.message, {this.login = false});
  final String message;
  final bool login;
}

class SitePage {
  const SitePage(this.url, this.text);
  final Uri url;
  final String text;
  Document get document => html.parse(text);
}

typedef ReadCookies = Future<List<Cookie>> Function(Uri url);
typedef WriteCookies = Future<void> Function(Uri url, List<Cookie> cookies);

class SiteHttp {
  SiteHttp(
    this.site,
    this.readCookies,
    this.writeCookies, {
    this.responseTimeout = const Duration(seconds: 30),
  });
  final Site site;
  final ReadCookies readCookies;
  final WriteCookies writeCookies;
  final Duration responseTimeout;
  final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = schoolUserAgent;
  static const _timeout = Duration(seconds: 14);
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _http.close(force: true);
  }

  void _checkOpen() {
    if (_closed) throw const SiteProblem('原站同步已取消。');
  }

  Future<SitePage> fetch(
    Uri url, {
    Uri? from,
    Map<String, String>? form,
    Object? readQuery,
  }) async {
    for (var redirect = 0; redirect < 7; redirect++) {
      _checkOpen();
      if (!site.permits(url)) {
        throw const SiteProblem('原站跳转到不受支持的地址，请在应用内核对。');
      }
      if (isLoginUrl(site, url)) {
        throw const SiteProblem('请登录原站后同步。', login: true);
      }
      final cookies = await readCookies(url).timeout(_timeout);
      _checkOpen();
      final request = await _http
          .openUrl(form == null && readQuery == null ? 'GET' : 'POST', url)
          .timeout(_timeout);
      request.followRedirects = false;
      request.headers.set(
        HttpHeaders.acceptHeader,
        'text/html,application/json,*/*',
      );
      if (from != null && from.host == url.host) {
        request.headers.set(HttpHeaders.refererHeader, from.toString());
        if (form != null || readQuery != null) {
          request.headers.set('Origin', url.origin);
        }
      }
      // The WebView cookie store applies domain, path, expiry and deletions.
      request.cookies.addAll(cookies);
      if (form != null) {
        request.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
        );
        request.headers.set('X-Requested-With', 'XMLHttpRequest');
        request.write(Uri(queryParameters: form).query);
      } else if (readQuery != null) {
        request.headers.contentType = ContentType.json;
        request.headers.set('X-Requested-With', 'XMLHttpRequest');
        request.write(jsonEncode(readQuery));
      }
      final response = await request.close().timeout(
        _timeout,
        onTimeout: () {
          final error = TimeoutException('原站响应超时。', _timeout);
          request.abort(error);
          throw error;
        },
      );
      final chunks = StreamIterator(response);
      var reading = false;
      try {
        _checkOpen();
        if (response.cookies.isNotEmpty) {
          await writeCookies(url, response.cookies).timeout(_timeout);
        }
        _checkOpen();
        final status = response.statusCode;
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (status >= 300 && status < 400 && location != null) {
          final next = url.resolve(location);
          if (site.permits(next) && isLoginUrl(site, next)) {
            throw const SiteProblem('请登录原站后同步。', login: true);
          }
          if ((form != null || readQuery != null) &&
              [307, 308].contains(status)) {
            throw SiteProblem('原站返回 HTTP $status，同步未重发查询。');
          }
          form = null;
          readQuery = null;
          from = url;
          url = next;
          continue;
        }
        if (status != HttpStatus.ok) {
          throw switch (status) {
            HttpStatus.unauthorized => const SiteProblem(
              '原站需要登录或验证。',
              login: true,
            ),
            HttpStatus.forbidden => const SiteProblem(
              '原站拒绝访问（HTTP 403），请核对权限或稍后重试。',
            ),
            _ => SiteProblem('原站返回 HTTP $status。'),
          };
        }
        reading = true;
        return SitePage(url, await _readBody(chunks).timeout(responseTimeout));
      } finally {
        final cleanup = reading
            ? chunks.cancel()
            : response.listen(null).cancel();
        unawaited(cleanup.catchError((Object _) {}));
      }
    }
    throw const SiteProblem('原站跳转次数过多，请稍后重试。');
  }

  Future<String> _readBody(StreamIterator<List<int>> chunks) async {
    final body = BytesBuilder(copy: false);
    while (await chunks.moveNext().timeout(_timeout)) {
      _checkOpen();
      body.add(chunks.current);
      if (body.length > 10 * 1024 * 1024) {
        throw const SiteProblem('原站响应超过可读取大小。');
      }
    }
    return utf8.decode(body.takeBytes(), allowMalformed: true);
  }
}

bool isLoginUrl(Site site, Uri url) => switch (site) {
  Site.gdut => url.host == 'authserver.gdut.edu.cn' || url.path == '/login.jsp',
  Site.classviva => url.path.startsWith('/login/') || url.host != classvivaHost,
  Site.chaoxing =>
    url.host.startsWith('passport') ||
        url.path == '/login' ||
        url.path.startsWith('/login/'),
  Site.unipus =>
    url.host == 'sso.unipus.cn' ||
        url.path == '/login' ||
        (const {'uai.unipus.cn', 'ucloud.unipus.cn'}.contains(url.host) &&
            url.path == '/sso/index.html') ||
        url.path.startsWith('/lms-backend/login') ||
        url.path.startsWith('/cas-auth/login'),
};

String courseSelectionKey(String course) => course.split(' · ').first.trim();

bool courseSelected(Set<String> selected, String course) =>
    selected.contains(course) || selected.contains(courseSelectionKey(course));

class SiteSync {
  const SiteSync({
    this.timetable,
    this.work = const [],
    this.catalog = const [],
    this.courses = const {},
    this.failures = 0,
    this.workCount = 0,
    this.excludedWork = const {},
    this.classroomActivities = const [],
  });
  final Timetable? timetable;
  final List<Work> work;
  final List<Work> catalog;
  final Set<String> courses;
  final int failures;
  final int workCount;
  final Set<String> excludedWork;
  final List<ClassroomActivities> classroomActivities;
}

Future<List<T?>> readBatches<S, T>(
  Iterable<S> items,
  Future<T> Function(S) action, {
  void Function(Object)? failed,
  void Function(List<T?>)? onBatch,
  int concurrency = 4,
}) async {
  final queue = items.toList();
  if (queue.isEmpty) return [];
  final results = List<T?>.filled(queue.length, null);
  var next = 0;
  Object? fatal;
  StackTrace? fatalStack;

  Future<void> worker() async {
    while (fatal == null) {
      final index = next++;
      if (index >= queue.length) return;
      try {
        final value = await action(queue[index]);
        results[index] = value;
        onBatch?.call([value]);
      } catch (error, stack) {
        if (error is SiteProblem && error.login) {
          fatal ??= error;
          fatalStack ??= stack;
          return;
        }
        failed?.call(error);
        onBatch?.call([null]);
      }
    }
  }

  final workers = concurrency.clamp(1, queue.length);
  await Future.wait([for (var index = 0; index < workers; index++) worker()]);
  if (fatal case final error?) {
    Error.throwWithStackTrace(error, fatalStack ?? StackTrace.current);
  }
  return results;
}

Future<SiteSync> syncGdut(SiteHttp http) async {
  final root = Uri.https(gdutHost, '/xsgrkbcx!getXsgrbkList.action');
  final page = await http.fetch(root);
  final term = page.document.querySelector('#xnxqdm option[selected]');
  final weekCode = RegExp(
    r'''var\s+val\s*=\s*['"](\d*)['"]\s*\|\|\s*['"](\d+)['"]''',
  ).firstMatch(page.text);
  final termCode = term?.attributes['value'];
  final current = int.tryParse(
    weekCode?.group(1)?.isNotEmpty == true
        ? weekCode!.group(1)!
        : weekCode?.group(2) ?? '',
  );
  if (termCode == null ||
      int.tryParse(termCode) == null ||
      current == null ||
      current < 1 ||
      current > 22) {
    if (page.document.querySelector('input[type=password]') != null) {
      throw const SiteProblem('请登录广工教务后同步。', login: true);
    }
    throw const SiteProblem('无法识别教务课表的学期或教学周。');
  }
  final weeks = [
    for (var week = current; week < current + 4 && week <= 22; week++) week,
  ];
  Object? lastError;
  final results = await readBatches(weeks, (week) async {
    final url = Uri.https(gdutHost, '/xsgrkbcx!getKbRq.action', {
      'xnxqdm': termCode,
      'zc': '$week',
    });
    return parseGdutWeek((await http.fetch(url, from: root)).text);
  }, failed: (error) => lastError = error);
  final available = {
    for (var index = 0; index < weeks.length; index++)
      if (results[index] case final WeekSchedule schedule)
        weeks[index]: schedule,
  };
  if (available.isEmpty) throw lastError ?? const SiteProblem('所有教学周均读取失败。');
  return SiteSync(
    timetable: Timetable(termCode, elementText(term), current, available),
    failures: weeks.length - available.length,
    workCount: available.length,
  );
}

WeekSchedule parseGdutWeek(String text) {
  if (text.trimLeft().startsWith('<')) {
    if (html.parse(text).querySelector('input[type=password]') != null) {
      throw const SiteProblem('教务课表会话已失效，请重新登录。', login: true);
    }
    throw const SiteProblem('教务系统未返回可读取的课表。');
  }
  final payload = jsonDecode(
    text.replaceAllMapped(
      RegExp(r'''"(?:\\[\s\S]|[^"\\])*"|([{,]\s*)([A-Za-z_]\w*)(?=\s*:)'''),
      (match) => match[2] == null ? match[0]! : '${match[1]}"${match[2]}"',
    ),
  );
  if (payload is! List ||
      payload.length < 2 ||
      payload[0] is! List ||
      payload[1] is! List) {
    throw const SiteProblem('课表返回的周数据不完整。');
  }
  final days = <String, String>{};
  for (final row in payload[1] as List) {
    final day = '${row['xqmc']}';
    final date = '${row['rq']}';
    if (RegExp(r'^[1-7]$').hasMatch(day) &&
        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) &&
        DateTime.tryParse(date)?.toIso8601String().startsWith(date) == true) {
      days[day] = date;
    }
  }
  if (days.length != 7) throw const SiteProblem('教务课表缺少日期。');
  final lessons = <Lesson>[];
  for (final row in payload[0] as List) {
    if (row is! Map) throw const SiteProblem('课表课程格式发生变化。');
    final title = clean(row['kcmc'] as String?);
    final date = days['${row['xq']}'];
    final code = clean((row['jcdm2'] ?? row['jcdm']) as String?);
    final periods = RegExp(r'\d+')
        .allMatches(code)
        .map((match) => int.parse(match[0]!))
        .toList();
    if (date == null || title.isEmpty || periods.isEmpty) {
      throw const SiteProblem('课表课程缺少日期、名称或节次。');
    }
    lessons.add(
      Lesson(
        sourceId: '${row['dgksdm'] ?? ''}',
        courseId: '${row['jxbdm'] ?? row['kcdm'] ?? title}',
        title: title,
        date: date,
        periods: periods,
        room: clean(row['jxcdmc'] as String?),
        teacher: clean(row['teaxms'] as String?),
      ),
    );
  }
  lessons.sort((left, right) {
    final order = left.date.compareTo(right.date);
    return order == 0
        ? left.periods.first.compareTo(right.periods.first)
        : order;
  });
  return WeekSchedule([
    for (var day = 1; day <= 7; day++) days['$day']!,
  ], lessons);
}

Uri? _classLink(Element anchor, String path) {
  final url = Uri.https(classvivaHost).resolve(anchor.attributes['href'] ?? '');
  final id = url.queryParameters['id'];
  if (url.scheme == 'https' &&
      url.host == classvivaHost &&
      url.path == path &&
      id != null &&
      RegExp(r'^\d+$').hasMatch(id)) {
    return Uri.https(classvivaHost, path, {'id': id});
  }
  return null;
}

DateTime? parseDeadline(String input) {
  final text = clean(input).replaceAll(RegExp(r'[,，]'), ' ');
  final numeric = RegExp(
    r'(\d{4})\s*(?:年|-|/)\s*(\d{1,2})\s*(?:月|-|/)\s*(\d{1,2})',
  ).firstMatch(text);
  final english = RegExp(
    r'(\d{1,2})\s+([a-z]{3,9})\s+(\d{4})|([a-z]{3,9})\s+(\d{1,2})\s+(\d{4})',
    caseSensitive: false,
  ).firstMatch(text);
  int? year, month, day;
  if (numeric != null) {
    year = int.parse(numeric[1]!);
    month = int.parse(numeric[2]!);
    day = int.parse(numeric[3]!);
  } else if (english != null) {
    const months = [
      'jan',
      'feb',
      'mar',
      'apr',
      'may',
      'jun',
      'jul',
      'aug',
      'sep',
      'oct',
      'nov',
      'dec',
    ];
    year = int.parse((english[3] ?? english[6])!);
    day = int.parse((english[1] ?? english[5])!);
    month =
        months.indexOf(
          (english[2] ?? english[4])!.substring(0, 3).toLowerCase(),
        ) +
        1;
  }
  final time = RegExp(
    r'(上午|下午)?\s*(\d{1,2}):(\d{2})\s*(am|pm|a\.m\.|p\.m\.|上午|下午)?',
    caseSensitive: false,
  ).firstMatch(text);
  if (year == null ||
      month == null ||
      day == null ||
      time == null ||
      month < 1 ||
      month > 12) {
    return null;
  }
  final meridiem = (time[1] ?? time[4])?.toLowerCase().replaceAll('.', '');
  var hour = int.parse(time[2]!);
  final minute = int.parse(time[3]!);
  if (meridiem != null) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (meridiem == '下午' || meridiem == 'pm' ? 12 : 0);
  }
  if (hour > 23 || minute > 59 || day < 1) return null;
  final local = DateTime.utc(year, month, day, hour, minute);
  return local.day == day && local.month == month
      ? local.subtract(const Duration(hours: 8))
      : null;
}

DateTime? deadlineFrom(Element? container) {
  if (container == null) return null;
  final labels = container.querySelectorAll(
    '[data-region="activity-dates"] strong, '
    '[data-region="activity-dates"] b, .activity-dates strong, .activity-dates b',
  );
  for (final label in labels) {
    if (!RegExp(
      r'^(closes?|due(?: date)?|关闭(?:时间)?|截止(?:日期|时间)?|结束(?:时间)?)\s*[:：]?$',
      caseSensitive: false,
    ).hasMatch(elementText(label))) {
      continue;
    }
    final parent = label.parent;
    final datetime = parent
        ?.querySelector('time[datetime]')
        ?.attributes['datetime'];
    if (datetime != null &&
        RegExp(
          r'(?:Z|[+-]\d\d:\d\d)$',
          caseSensitive: false,
        ).hasMatch(datetime)) {
      final result = DateTime.tryParse(datetime);
      if (result != null) return result.toUtc();
    }
    final result = parseDeadline(elementText(parent));
    if (result != null) return result;
  }
  return null;
}

typedef Grade = ({double score, double maximum});

Grade? _inlineGrade(String text) {
  final match = RegExp(
    r'(-?\d+(?:[.,]\d+)?)\s*(?:/|out of)\s*(\d+(?:[.,]\d+)?)',
    caseSensitive: false,
  ).firstMatch(text);
  if (match == null) return null;
  final score = double.parse(match[1]!.replaceAll(',', '.'));
  final maximum = double.parse(match[2]!.replaceAll(',', '.'));
  return maximum > 0 && maximum.isFinite && score.isFinite
      ? (score: score, maximum: maximum)
      : null;
}

final _classvivaAttemptNumber = RegExp(
  r'^(?:(?:试答|作答|尝试|attempt)\s*#?\s*|第\s*)?(\d+)(?:\s*次(?:作答|试答|尝试)?)?$',
  caseSensitive: false,
);

QuizAttempts? parseClassvivaAttempts(Element main) {
  final info = main.querySelectorAll('.quizinfo').map(elementText).join(' ');
  final messages = main
      .querySelectorAll('.quizattempt, .quizinfo')
      .map(elementText)
      .join(' ');
  if (RegExp(
    r'no more attempts are allowed\b|不(?:再)?允许(?:更多|再次)(?:试答|作答|尝试)|(?:试答|作答|尝试)次数已用完',
    caseSensitive: false,
  ).hasMatch(messages)) {
    return const QuizAttempts(0);
  }
  final remaining = RegExp(
    r'(?:剩余(?:可)?(?:试答|作答|答题|尝试)?次数\s*[:：]?|remaining attempts\s*[:：]|attempts remaining\s*[:：])\s*(?:(\d+)|(不限(?:制)?|unlimited\b))',
    caseSensitive: false,
  ).firstMatch(messages);
  if (remaining != null) {
    if (remaining[2] != null) return const QuizAttempts.unlimited();
    return QuizAttempts.fromJson(int.tryParse(remaining[1]!));
  }
  final allowed = RegExp(
    r'(?:允许(?:的)?(?:试答|作答|答题|尝试)次数|attempts allowed)\s*[:：]\s*(?:(\d+)|(不限(?:制)?|unlimited\b))',
    caseSensitive: false,
  ).firstMatch(info);
  if (allowed == null) return null;
  if (allowed[2] != null) return const QuizAttempts.unlimited();
  final limit = int.tryParse(allowed[1]!);
  if (limit == null || limit == 0) return null;

  final table = main.querySelector('table.quizattemptsummary');
  final cards = main.querySelectorAll('ul.list-unstyled > li > .card');
  final numbers = <int>{};
  for (final card in cards) {
    final number = _classvivaAttemptNumber.firstMatch(
      elementText(card.querySelector('.card-header .card-title')),
    )?[1];
    if (int.tryParse(number ?? '') case final value? when value > 0) {
      numbers.add(value);
    }
  }
  for (final row in table?.querySelectorAll('tbody > tr') ?? <Element>[]) {
    final cells = row.children.where((cell) => cell.localName == 'td');
    final number = _classvivaAttemptNumber.firstMatch(
      elementText(cells.firstOrNull),
    )?[1];
    if (int.tryParse(number ?? '') case final value? when value > 0) {
      numbers.add(value);
    } else if (limit == 1 &&
        RegExp(
          r'^(?:finished|in progress|never submitted|overdue|完成|已完成|进行中|从未提交|逾期)(?:\b|\s|$)',
          caseSensitive: false,
        ).hasMatch(elementText(cells.firstOrNull))) {
      return const QuizAttempts(0);
    }
  }
  if (numbers.isNotEmpty) {
    return QuizAttempts((limit - numbers.length).clamp(0, limit));
  }
  final start = main.querySelector(
    'form[action*="/mod/quiz/startattempt.php"]',
  );
  final button = start?.querySelector('button, input[type=submit]');
  final label = button?.localName == 'input'
      ? clean(button?.attributes['value'])
      : elementText(button);
  final initial = RegExp(
    r'^(?:attempt quiz(?: now)?|start attempt|开始(?:测验|作答|试答|答题)|试答测验|现在试答测验)$',
    caseSensitive: false,
  ).hasMatch(label);
  return initial &&
          main.querySelector(
                'a[href*="/mod/quiz/review.php"], .quizgradefeedback',
              ) ==
              null
      ? QuizAttempts(limit)
      : null;
}

Work parseClassvivaQuiz(Document document, Work item) {
  if (document.body?.id == 'page-login-index') {
    throw const SiteProblem('请登录 Classviva 后同步。', login: true);
  }
  final main = document.querySelector('[role=main]');
  if (document.body?.id != 'page-mod-quiz-view' || main == null) {
    throw const SiteProblem('无法识别 Classviva 测验详情。');
  }
  Grade? grade;
  for (final heading in main.querySelectorAll(
    'h2, h3, h4, #feedback, .quizgradefeedback',
  )) {
    final value = elementText(heading);
    if (!RegExp(
      r'^(?:(?:最高分|最终成绩|综合成绩|成绩|评分|您的成绩|your (?:final )?grade|highest grade|final grade|overall grade)\s*[:：]|您(?:这次|本次)测验的最终成绩\s*(?:是|为|[:：])|your final grade for this quiz\s+(?:is\b|[:：]))',
      caseSensitive: false,
    ).hasMatch(value)) {
      continue;
    }
    grade = _inlineGrade(value);
    if (grade != null) break;
  }
  final attempts = main.querySelector(
    '.quizattemptsummary, [aria-label^="Attempt "], table.generaltable.quizreviewsummary',
  );
  final review = main.querySelector('a[href*="/mod/quiz/review.php"]');
  final start = main.querySelector(
    'form[action*="/mod/quiz/startattempt.php"]',
  );
  final startLabel = elementText(start);
  final resume =
      main.querySelector('a[href*="/mod/quiz/attempt.php"]') != null ||
      RegExp(r'继续|continue|resume', caseSensitive: false).hasMatch(startLabel);
  final submitted =
      grade != null ||
      review != null ||
      RegExp(
        r'再次|重新|re.?attempt|again',
        caseSensitive: false,
      ).hasMatch(startLabel) ||
      (attempts != null &&
          RegExp(
            r'完成|submitted|finished',
            caseSensitive: false,
          ).hasMatch(elementText(attempts)));
  return Work(
    id: item.id,
    title: item.title,
    site: item.site,
    course: item.course,
    url: item.url,
    due: deadlineFrom(document.body) ?? item.due,
    score: grade?.score,
    maximum: grade?.maximum,
    quizAttempts: parseClassvivaAttempts(main),
    state: submitted
        ? WorkState.submitted
        : resume
        ? WorkState.inProgress
        : start != null
        ? WorkState.pending
        : WorkState.unknown,
  );
}

Future<SiteSync> syncClassvivaQuiz(SiteHttp http, Work item) async {
  final page = item.url;
  if (page == null ||
      page.host != classvivaHost ||
      !Site.classviva.permits(page) ||
      page.path != '/mod/quiz/view.php' ||
      page.queryParameters['id'] != item.id) {
    throw const SiteProblem('请先同步 Classviva 课程目录，再刷新作业。');
  }
  return SiteSync(work: [await _readClassvivaQuiz(http, item)], workCount: 1);
}

Future<Work> _readClassvivaQuiz(SiteHttp http, Work item) async {
  final page = await http.fetch(item.url!);
  return parseClassvivaQuiz(page.document, item);
}

Future<SiteSync> syncClassviva(
  SiteHttp http, {
  Set<String> selectedCourses = const {},
}) async {
  final dashboard = await http.fetch(Uri.https(classvivaHost, '/my/'));
  final document = dashboard.document;
  if (document.body?.id == 'page-login-index' ||
      document.querySelector('input#password') != null) {
    throw const SiteProblem('请登录 Classviva 后同步。', login: true);
  }
  if (document.body?.id != 'page-my-index') {
    throw const SiteProblem('无法识别 Classviva 个人主页。');
  }
  final courses = <Uri, String>{};
  final keyMatch = RegExp(r'''"sesskey"\s*:\s*"([a-zA-Z0-9]+)"''')
      .firstMatch(dashboard.text);
  var failures = 0;
  if (keyMatch == null) {
    failures++;
  } else {
    try {
      await _enrolledClassvivaCourses(
        http,
        dashboard.url,
        keyMatch[1]!,
        courses,
      );
    } catch (error) {
      if (error is SiteProblem && error.login) rethrow;
      failures++;
    }
  }
  if (failures > 0) {
    for (final anchor in document.querySelectorAll(
      '[data-region=myoverview] a[href*="/course/view.php"], '
      '[data-block=myoverview] a[href*="/course/view.php"]',
    )) {
      final url = _classLink(anchor, '/course/view.php');
      final title = elementText(anchor);
      if (url != null && title.isNotEmpty) {
        courses.putIfAbsent(url, () => title);
      }
    }
    if (courses.isEmpty) {
      throw const SiteProblem('无法读取 Classviva 课程列表。');
    }
  }
  final courseResults = await readBatches(
    courses.entries.where(
      (course) =>
          selectedCourses.isEmpty ||
          courseSelected(selectedCourses, course.value),
    ),
    (course) async {
      final page = await http.fetch(course.key, from: dashboard.url);
      final body = page.document.body;
      if (body?.id == 'page-login-index') {
        throw const SiteProblem('请登录 Classviva 后同步。', login: true);
      }
      final main = body?.querySelector('[role=main]');
      if (main == null || body?.id.startsWith('page-course-view') != true) {
        throw const SiteProblem('无法读取 Classviva 课程。');
      }
      final tasks = <String, Work>{};
      for (final anchor in main.querySelectorAll(
        'a[href*="/mod/quiz/view.php"]',
      )) {
        final url = _classLink(anchor, '/mod/quiz/view.php');
        Element? card = anchor.parent;
        while (card != null &&
            !card.classes.contains('activity') &&
            card.attributes['data-region'] != 'activity-card') {
          card = card.parent;
        }
        if (url == null || card == null) continue;
        final id = url.queryParameters['id']!;
        final title = elementText(
          anchor.querySelector('.instancename') ?? anchor,
        ).replaceFirst(RegExp(r'\s*(测验|Quiz)\s*$', caseSensitive: false), '');
        if (title.isEmpty) continue;
        tasks[id] = Work(
          id: id,
          site: Site.classviva,
          title: title,
          course: course.value,
          state: WorkState.unknown,
          url: url,
          due: deadlineFrom(card),
        );
      }
      return tasks.values;
    },
    failed: (_) => failures++,
  );
  final tasks = {
    for (final item in courseResults.whereType<Iterable<Work>>().expand(
      (items) => items,
    ))
      item.id: item,
  }.values.toList();
  final details = await readBatches(
    tasks,
    (item) => _readClassvivaQuiz(http, item),
    failed: (_) => failures++,
  );
  return SiteSync(
    work: [
      for (var index = 0; index < tasks.length; index++)
        details[index] ?? tasks[index].markStale(),
    ],
    courses: courses.values.toSet(),
    failures: failures,
    workCount: details.whereType<Work>().length,
  );
}

Future<void> _enrolledClassvivaCourses(
  SiteHttp http,
  Uri dashboard,
  String sessionKey,
  Map<Uri, String> courses,
) async {
  const method = 'core_course_get_enrolled_courses_by_timeline_classification';
  final url = Uri.https(classvivaHost, '/lib/ajax/service.php', {
    'sesskey': sessionKey,
    'info': method,
  });
  var offset = 0;
  while (offset < 300) {
    final page = await http.fetch(
      url,
      from: dashboard,
      readQuery: [
        {
          'index': 0,
          'methodname': method,
          'args': {
            'classification': 'all',
            'limit': 30,
            'offset': offset,
            'sort': 'fullname',
            'customfieldname': '',
            'customfieldvalue': '',
            'requiredfields': [
              'id',
              'fullname',
              'shortname',
              'showcoursecategory',
              'showshortname',
              'visible',
              'enddate',
            ],
          },
        },
      ],
    );
    final message = (jsonDecode(page.text) as List).first as Map;
    final exception = message['exception'];
    if (exception is Map &&
        const {
          'invalidsesskey',
          'requireloginerror',
          'notloggedin',
        }.contains(exception['errorcode'])) {
      throw const SiteProblem('Classviva 登录状态已失效。', login: true);
    }
    final data = message['data'];
    if (message['error'] == true || data is! Map || data['courses'] is! List) {
      throw const SiteProblem('Classviva 返回了不可用的课程列表。');
    }
    final rows = data['courses'] as List;
    for (final row in rows.whereType<Map>()) {
      final id = '${row['id']}';
      final title = elementText(
        html.parseFragment('${row['fullname'] ?? ''}').children.firstOrNull,
      ).trim();
      final name = title.isEmpty ? clean('${row['fullname'] ?? ''}') : title;
      if (RegExp(r'^\d+$').hasMatch(id) && name.isNotEmpty) {
        courses[Uri.https(classvivaHost, '/course/view.php', {'id': id})] =
            name;
      }
    }
    if (rows.length < 30) return;
    final next = data['nextoffset'];
    offset = next is int && next > offset ? next : offset + rows.length;
  }
  throw const SiteProblem('Classviva 课程列表只同步了前 300 条。');
}
