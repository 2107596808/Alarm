import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:html/parser.dart' as html;

import 'gdut_crypto.dart';
import 'sites.dart';
import 'study.dart';

const gdutBase = 'https://jxfw.gdut.edu.cn';
const _gdutSelectionPage = '/xsxklist!xsmhxsxk.action';

/// 广工教务接口的失败原因。
class GdutProblem implements Exception {
  const GdutProblem(this.message, {this.needsLogin = false, this.retryAfter});
  final String message;
  final bool needsLogin;
  final Duration? retryAfter;
  @override
  String toString() => message;
}

/// 选课接口返回的状态。
///
/// 服务端成功返回纯文本 `1`，失败返回中文原因，所以只能按文本判定。
enum GdutSelectStatus {
  success('选课成功'),
  notTime('当前不是选课时间'),
  full('选课人数超出'),
  conflict('上课时间有冲突'),
  already('已经选了该门课程'),
  exceed('超出选课要求门数'),
  rateLimited('请求受限'),
  unknown('未知返回');

  const GdutSelectStatus(this.label);
  final String label;

  /// 是否值得继续轮询。
  bool get retryable =>
      this == notTime || this == full || this == rateLimited || this == unknown;

  /// 是否重试也没用（含成功）。
  bool get terminal =>
      this == success || this == conflict || this == already || this == exceed;

  static GdutSelectStatus parse(String text) {
    final value = text.trim();
    if (value == '1') return success;
    for (final status in values) {
      if (status != unknown &&
          status != rateLimited &&
          value.contains(status.label)) {
        return status;
      }
    }
    return unknown;
  }
}

/// 一门可选课程（对应一个教学班）。
class GdutCourse {
  const GdutCourse({
    required this.kcrwdm,
    required this.kcmc,
    required this.jxbdm,
    required this.capacity,
    required this.enrolled,
    required this.schedule,
    required this.teacher,
    required this.credit,
    required this.hours,
    required this.category,
    required this.term,
  });

  /// 课程任务码，选课主键。
  final String kcrwdm;

  /// 课程名称。
  final String kcmc;

  /// 教学班代码，退选需要。
  final String jxbdm;
  final int capacity;
  final int enrolled;

  /// 上课时间与地点。
  final String schedule;
  final String teacher;
  final String credit;
  final String hours;
  final String category;
  final String term;

  int get remaining => capacity - enrolled;
  bool get isFull => remaining <= 0;

  factory GdutCourse.fromRow(Map<String, Object?> row) {
    String text(String key) {
      final value = row[key];
      if (value == null) return '';
      return value is String ? value : '$value';
    }

    int number(String key) {
      final value = row[key];
      if (value is num) return value.toInt();
      return int.tryParse(text(key).trim()) ?? 0;
    }

    return GdutCourse(
      kcrwdm: text('kcrwdm'),
      kcmc: text('kcmc'),
      jxbdm: text('jxbdm'),
      capacity: number('pkrs'),
      enrolled: number('jxbrs'),
      schedule: text('xmmc'),
      teacher: text('teaxm'),
      credit: text('xf'),
      hours: text('zxs'),
      category: text('kcdlmc'),
      term: text('kkxqdm'),
    );
  }
}

/// 选课页的一次探测结果。
class GdutPageProbe {
  const GdutPageProbe({
    required this.selectionOpen,
    required this.serverOffset,
    required this.rtt,
  });

  /// 服务端是否已渲染选课按钮，即窗口是否开放。
  final bool selectionOpen;

  /// 服务器时间减去本机时间（秒）。响应缺少 `Date` 头时为 null。
  final double? serverOffset;
  final double rtt;
}

class GdutClient {
  GdutClient({
    required this.readCookies,
    required this.writeCookies,
    this.timeout = const Duration(seconds: 20),
  }) {
    _http.connectionTimeout = const Duration(seconds: 10);
    _http.userAgent = schoolUserAgent;
  }

  final _http = HttpClient();
  final ReadCookies readCookies;
  final WriteCookies writeCookies;
  final Duration timeout;
  final _clock = Stopwatch()..start();
  Duration _limitedUntil = Duration.zero;
  int _limitResponses = 0;
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _http.close(force: true);
  }

  void _checkOpen() {
    if (_closed) throw const GdutProblem('广工教务连接已关闭。');
  }

  void _checkRateLimit() {
    final remaining = _limitedUntil - _clock.elapsed;
    if (remaining > Duration.zero) throw _rateLimitProblem(remaining);
  }

  GdutProblem _rateLimitProblem(Duration remaining) {
    final seconds = (remaining.inMilliseconds / 1000).ceil();
    return GdutProblem('广工教务请求受限，请等待 $seconds 秒。', retryAfter: remaining);
  }

  /// 发出一次请求，返回响应体字节。
  ///
  /// [refererKey] 按接口逐个校验，写错会被服务端拒绝。
  Future<_GdutResponse> _send(
    String method,
    Uri url, {
    Map<String, String>? form,
    String? referer,
    bool ajax = false,
  }) async {
    final clock = Stopwatch()..start();
    Duration remainingTime() {
      final remaining = timeout - clock.elapsed;
      if (remaining <= Duration.zero) throw TimeoutException('广工教务请求超时');
      return remaining;
    }

    for (var redirect = 0; redirect < 8; redirect++) {
      _checkOpen();
      _checkRateLimit();
      if (!Site.gdut.permits(url)) {
        throw const GdutProblem('广工教务跳转到了不受支持的地址。');
      }
      if (isLoginUrl(Site.gdut, url)) {
        throw const GdutProblem('广工教务会话已失效。', needsLogin: true);
      }
      final cookies = await readCookies(url).timeout(remainingTime());
      _checkOpen();
      _checkRateLimit();
      final connectBudget = remainingTime();
      final request = await _http
          .openUrl(method, url)
          .then((request) {
            if (_closed || clock.elapsed >= timeout) request.abort();
            return request;
          })
          .timeout(connectBudget);
      request.followRedirects = false;
      request.headers.set(
        HttpHeaders.acceptHeader,
        'text/html,application/json,*/*',
      );
      request.headers.set(HttpHeaders.acceptLanguageHeader, 'zh-CN,zh;q=0.9');
      if (referer != null) {
        request.headers.set(HttpHeaders.refererHeader, referer);
      }
      if (ajax) {
        request.headers.set('X-Requested-With', 'XMLHttpRequest');
        request.headers.set('Origin', gdutBase);
      }
      request.cookies.addAll(cookies);
      if (form != null) {
        request.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
        );
        request.write(Uri(queryParameters: form).query);
      }
      final HttpClientResponse response;
      try {
        final responseBudget = remainingTime();
        response = await request.close().timeout(responseBudget);
      } on TimeoutException {
        request.abort();
        rethrow;
      }
      if (response.statusCode == HttpStatus.tooManyRequests) {
        final serverDate = response.headers.value(HttpHeaders.dateHeader);
        final serverEpoch = serverDate == null
            ? null
            : parseHttpDate(serverDate);
        final delay = parseGdutRetryAfter(
          response.headers.value(HttpHeaders.retryAfterHeader),
          now: serverEpoch == null
              ? DateTime.now()
              : DateTime.fromMillisecondsSinceEpoch(
                  (serverEpoch * 1000).round(),
                ),
        );
        final fallback = Duration(seconds: 15 << min(_limitResponses, 3));
        _limitResponses++;
        final cooldown = delay ?? fallback;
        final until =
            _clock.elapsed +
            (cooldown < const Duration(seconds: 1)
                ? const Duration(seconds: 1)
                : cooldown);
        if (until > _limitedUntil) _limitedUntil = until;
        response.listen(null).cancel().ignore();
        final remaining = _limitedUntil - _clock.elapsed;
        throw _rateLimitProblem(
          remaining.isNegative ? Duration.zero : remaining,
        );
      }
      if (response.statusCode < 400) _limitResponses = 0;
      final location = response.headers.value(HttpHeaders.locationHeader);
      final moved =
          response.statusCode >= 300 &&
          response.statusCode < 400 &&
          location != null;
      final bytes = moved
          ? const <int>[]
          : await _readBytes(response, remainingTime);
      if (moved) await response.listen(null).cancel();
      if (response.cookies.isNotEmpty) {
        _checkOpen();
        await writeCookies(url, response.cookies).timeout(remainingTime());
      }
      if (moved) {
        final target = url.resolve(location);
        if (Site.gdut.permits(target) && isLoginUrl(Site.gdut, target)) {
          throw const GdutProblem('广工教务会话已失效。', needsLogin: true);
        }
        if (method != 'GET' && [307, 308].contains(response.statusCode)) {
          throw const GdutProblem('广工教务重定向了表单请求，请重试。');
        }
        method = 'GET';
        form = null;
        referer = null;
        ajax = false;
        url = target;
        continue;
      }
      return _GdutResponse(
        bytes,
        response.statusCode,
        response.headers.value(HttpHeaders.dateHeader),
      );
    }
    throw const GdutProblem('广工教务重定向次数过多。');
  }

  Future<List<int>> _readBytes(
    HttpClientResponse response,
    Duration Function() remainingTime,
  ) async {
    final builder = BytesBuilder(copy: false);
    final iterator = StreamIterator(response);
    try {
      while (await iterator.moveNext().timeout(remainingTime())) {
        builder.add(iterator.current);
      }
      return builder.takeBytes();
    } finally {
      await iterator.cancel();
    }
  }

  /// 校验响应并识别会话失效。
  ///
  /// 会话失效时服务端返回登录页，HTTP 状态码**仍是 200**，只能看内容。
  void _validate(_GdutResponse response, {bool expectsHtml = false}) {
    if (response.status == HttpStatus.unauthorized) {
      throw const GdutProblem('广工教务会话已失效。', needsLogin: true);
    }
    if (response.status >= 400) {
      throw GdutProblem('广工教务返回 HTTP ${response.status}。');
    }
    if (!expectsHtml && looksLikeGdutLoginPage(response.bytes)) {
      throw const GdutProblem('广工教务会话已失效，请重新登录。', needsLogin: true);
    }
  }

  String _referer(String key) => switch (key) {
    'getAdd' => '$gdutBase/xskjcjxx!kjcjList.action',
    'getJxrlDataList' => '$gdutBase/xsxklist!viewJxrl.action',
    _ => '$gdutBase$_gdutSelectionPage',
  };

  // --- 查询 ---

  /// 可选课程列表。
  Future<(List<GdutCourse>, int)> listCourses({
    int page = 1,
    int rows = 50,
  }) async {
    final response = await _send(
      'POST',
      Uri.parse('$gdutBase/xsxklist!getDataList.action'),
      form: {
        'page': '$page',
        'rows': '$rows',
        'sort': 'kcrwdm',
        'order': 'asc',
      },
      referer: _referer('getDataList'),
      ajax: true,
    );
    _validate(response);
    final payload = jsonDecode(utf8.decode(response.bytes));
    if (payload is! Map || payload['rows'] is! List) {
      throw const GdutProblem('无法识别可选课程列表。');
    }
    final list = payload['rows'] as List;
    final courses = [
      for (final row in list.whereType<Map>())
        GdutCourse.fromRow(row.cast<String, Object?>()),
    ];
    return (courses, int.tryParse('${payload['total']}') ?? courses.length);
  }

  /// 已选课程列表。
  Future<List<GdutCourse>> listSelected() async {
    final response = await _send(
      'POST',
      Uri.parse('$gdutBase/xsxklist!getXzkcList.action'),
      form: {'sort': 'kcrwdm', 'order': 'asc'},
      referer: _referer('getXzkcList'),
      ajax: true,
    );
    _validate(response);
    final decoded = jsonDecode(utf8.decode(response.bytes));
    final list = decoded is Map ? decoded['rows'] : decoded;
    if (list is! List) throw const GdutProblem('无法识别已选课程列表。');
    final total = decoded is Map ? int.tryParse('${decoded['total']}') : null;
    if (total != null && total > list.length) {
      throw const GdutProblem('已选课程列表返回不完整。');
    }
    final courses = <GdutCourse>[];
    for (final row in list) {
      if (row is! Map) throw const GdutProblem('已选课程列表含有无法识别的记录。');
      final course = GdutCourse.fromRow(row.cast<String, Object?>());
      if (course.kcrwdm.isEmpty && course.jxbdm.isEmpty) {
        throw const GdutProblem('已选课程列表缺少教学班标识。');
      }
      courses.add(course);
    }
    return courses;
  }

  /// 某课程的节次详情。
  Future<List<Map<String, Object?>>> lessons(String kcrwdm) async {
    final response = await _send(
      'GET',
      Uri.parse('$gdutBase/xsxklist!getJxrlDataList.action')
          .replace(queryParameters: {'kcrwdm': kcrwdm}),
      referer: _referer('getJxrlDataList'),
      ajax: true,
    );
    _validate(response);
    final decoded = jsonDecode(utf8.decode(response.bytes));
    final list = decoded is List
        ? decoded
        : (decoded as Map<String, Object?>)['rows'] as List? ?? const [];
    return [
      for (final row in list.whereType<Map>()) row.cast<String, Object?>(),
    ];
  }

  /// 请求一次选课页，同时拿到窗口状态和服务器时间差。
  Future<GdutPageProbe> probePage() async {
    final started = DateTime.now().millisecondsSinceEpoch / 1000;
    final clock = Stopwatch()..start();
    final response = await _send(
      'GET',
      Uri.parse('$gdutBase$_gdutSelectionPage'),
      referer: '$gdutBase/',
    );
    _validate(response, expectsHtml: true);
    final rtt = clock.elapsedMicroseconds / Duration.microsecondsPerSecond;
    final serverEpoch = response.date == null
        ? null
        : parseHttpDate(response.date!);
    return GdutPageProbe(
      selectionOpen: utf8
          .decode(response.bytes, allowMalformed: true)
          .contains('xsxklist!getAdd.action'),
      // 用往返中点对齐，假定网络往返对称。Date 头只有秒级精度。
      serverOffset: serverEpoch == null
          ? null
          : serverEpoch - (started + rtt / 2),
      rtt: rtt,
    );
  }

  // --- 写操作 ---

  /// 选课。
  Future<GdutSelectStatus> select(String kcrwdm, String kcmc) async {
    final response = await _send(
      'POST',
      Uri.parse('$gdutBase/xsxklist!getAdd.action'),
      form: {'kcrwdm': kcrwdm, 'kcmc': kcmc},
      referer: _referer('getAdd'),
      ajax: true,
    );
    _validate(response);
    return GdutSelectStatus.parse(
      utf8.decode(response.bytes, allowMalformed: true),
    );
  }

  /// 退选，参数比选课多一个教学班代码。
  Future<GdutSelectStatus> cancel(
    String jxbdm,
    String kcrwdm,
    String kcmc,
  ) async {
    final response = await _send(
      'POST',
      Uri.parse('$gdutBase/xsxklist!getCancel.action'),
      form: {'jxbdm': jxbdm, 'kcrwdm': kcrwdm, 'kcmc': kcmc},
      referer: _referer('getCancel'),
      ajax: true,
    );
    _validate(response);
    return GdutSelectStatus.parse(
      utf8.decode(response.bytes, allowMalformed: true),
    );
  }
}

class _GdutResponse {
  const _GdutResponse(this.bytes, this.status, this.date);
  final List<int> bytes;
  final int status;
  final String? date;
}

Duration? parseGdutRetryAfter(String? raw, {required DateTime now}) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;
  if (RegExp(r'^\d+$').hasMatch(value)) {
    final seconds = BigInt.parse(value);
    const maximumSeconds = 0x7fffffff;
    return Duration(
      seconds: seconds > BigInt.from(maximumSeconds)
          ? maximumSeconds
          : seconds.toInt(),
    );
  }
  try {
    final delay = HttpDate.parse(value).difference(now);
    return delay.isNegative ? Duration.zero : delay;
  } on HttpException {
    return null;
  }
}

/// 会话失效时服务端返回登录页，HTTP 状态码仍是 200，只能看内容开头。
bool looksLikeGdutLoginPage(List<int> data) {
  var index = 0;
  while (index < data.length &&
      index < 200 &&
      (data[index] == 0x20 ||
          data[index] == 0x09 ||
          data[index] == 0x0a ||
          data[index] == 0x0d)) {
    index++;
  }
  final head = String.fromCharCodes(data.skip(index).take(20)).toLowerCase();
  return head.startsWith('<!doctype') || head.startsWith('<html');
}

/// 从登录页提取 `pwdEncryptSalt`。
String? extractGdutSalt(String pageHtml) {
  final document = html.parse(pageHtml);
  for (final selector in ['#pwdEncryptSalt', 'input[name="pwdEncryptSalt"]']) {
    final element = document.querySelector(selector);
    final value = element?.attributes['value'];
    if (value != null && value.isNotEmpty) return value;
  }
  return null;
}

/// 组装统一认证的提交表单。
///
/// `cllt` 必须显式设成 `userNameLogin`：登录页默认渲染的是二维码登录
/// （`qrLogin`），用 `setdefault` 会把页面带来的值留下来，导致登录方式不匹配。
Map<String, String> buildGdutSsoForm(
  String pageHtml,
  String username,
  String password,
  String salt,
) {
  final document = html.parse(pageHtml);
  final form = <String, String>{};
  // CAS 表单里有一个 name 为空的 hidden 字段用来装 salt，所以允许空 key。
  for (final input in document.querySelectorAll('input')) {
    if (input.attributes['type'] != 'hidden') continue;
    form[input.attributes['name'] ?? ''] = input.attributes['value'] ?? '';
  }
  form['username'] = username;
  form['password'] = gdutEncryptSso(password, salt);
  form['_eventId'] = 'submit';
  form['cllt'] = 'userNameLogin';
  form['dllt'] = 'generalLogin';
  form.putIfAbsent('lt', () => '');
  form['captcha'] = '';
  return form;
}

/// 从响应 HTML 判断登录失败原因。
String? detectGdutLoginError(String body) {
  const patterns = [
    ('用户名或密码不正确', '用户名或密码不正确'),
    ('账号或密码错误', '用户名或密码不正确'),
    ('密码错误', '用户名或密码不正确'),
    ('验证码', '验证码错误'),
    ('锁定', '账号已被锁定'),
    ('用户不存在', '账号不存在'),
    ('账号不存在', '账号不存在'),
  ];
  for (final (needle, message) in patterns) {
    if (!body.contains(needle)) continue;
    if (needle == '验证码') {
      final position = body.indexOf(needle);
      final rest = body.substring(position);
      if (rest.contains('错误') || rest.contains('不正确') || rest.contains('失效')) {
        return message;
      }
      continue;
    }
    return message;
  }
  return null;
}

/// 解析 HTTP `Date` 头（RFC 7231 IMF-fixdate）为 Unix 时间戳。
double? parseHttpDate(String raw) {
  final text = raw.trim();
  final rest = text.contains(',') ? text.split(',').last.trim() : text;
  final parts = rest.split(RegExp(r'\s+'));
  if (parts.length < 4) return null;
  final day = int.tryParse(parts[0]);
  const months = {
    'Jan': 1,
    'Feb': 2,
    'Mar': 3,
    'Apr': 4,
    'May': 5,
    'Jun': 6,
    'Jul': 7,
    'Aug': 8,
    'Sep': 9,
    'Oct': 10,
    'Nov': 11,
    'Dec': 12,
  };
  final month = months[parts[1]];
  final year = int.tryParse(parts[2]);
  final time = parts[3].split(':');
  if (day == null ||
      month == null ||
      year == null ||
      time.length < 3 ||
      int.tryParse(time[0]) == null ||
      int.tryParse(time[1]) == null ||
      int.tryParse(time[2]) == null) {
    return null;
  }
  final value = DateTime.utc(
    year,
    month,
    day,
    int.parse(time[0]),
    int.parse(time[1]),
    int.parse(time[2]),
  );
  return value.millisecondsSinceEpoch / 1000;
}
