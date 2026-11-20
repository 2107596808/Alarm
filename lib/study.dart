import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'materials.dart';
import 'chapter_progress.dart';

enum Site {
  gdut('广工教务', '课表', 'https://jxfw.gdut.edu.cn/'),
  classviva('Classviva', '高等数学', 'https://classviva.hkust-gz.edu.cn/my/'),
  chaoxing('超星学习通', '章节测验', 'https://i.mooc.chaoxing.com/space/index');

  const Site(this.title, this.subtitle, this.entry);
  final String title;
  final String subtitle;
  final String entry;

  bool permits(Uri url) {
    if (url.scheme != 'https' || url.userInfo.isNotEmpty || url.port != 443) {
      return false;
    }
    return switch (this) {
      gdut => const {
        'jxfw.gdut.edu.cn',
        'authserver.gdut.edu.cn',
      }.contains(url.host),
      classviva => const {
        'classviva.hkust-gz.edu.cn',
        'sso.hkust-gz.edu.cn',
        'login.microsoftonline.com',
      }.contains(url.host),
      chaoxing => url.host.endsWith('.chaoxing.com'),
    };
  }
}

enum WorkState {
  pending('待完成'),
  inProgress('进行中'),
  submitted('已提交'),
  unknown('状态待确认');

  const WorkState(this.label);
  final String label;
}

class Work {
  const Work({
    required this.id,
    required this.site,
    required this.title,
    required this.course,
    required this.state,
    this.due,
    this.dateHint,
    this.score,
    this.maximum,
    this.url,
    this.stale = false,
    this.progress,
  });

  final String id;
  final Site site;
  final String title;
  final String course;
  final WorkState state;
  final DateTime? due;
  final String? dateHint;
  final double? score;
  final double? maximum;
  final Uri? url;
  final bool stale;
  final ChapterProgress? progress;

  String get key => '${site.name}:$id';
  bool get incomplete =>
      state == WorkState.pending || state == WorkState.inProgress;
  bool get below => score != null && maximum != null && score! < maximum!;
  bool get full => score != null && maximum != null && score! >= maximum!;
  bool get needsAttention => incomplete || below;

  String get status => full
      ? '已满分'
      : below
      ? '未满分'
      : state == WorkState.submitted
      ? '已提交 · 成绩待确认'
      : state.label;

  Work markStale() => Work(
    id: id,
    site: site,
    title: title,
    course: course,
    state: state,
    due: due,
    dateHint: dateHint,
    score: score,
    maximum: maximum,
    url: url,
    stale: true,
    progress: progress,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'site': site.name,
    'title': title,
    'course': course,
    'state': state.name,
    'due': due?.toIso8601String(),
    'dateHint': dateHint,
    'score': score,
    'maximum': maximum,
    'stale': stale,
    if (progress != null) 'progress': progress!.toJson(),
    if (site == Site.classviva) 'url': url?.toString(),
  };

  factory Work.fromJson(Map<String, dynamic> data) => Work(
    id: data['id'] as String,
    site: Site.values.byName(data['site'] as String),
    title: data['title'] as String,
    course: data['course'] as String,
    state: WorkState.values.byName(data['state'] as String),
    due: DateTime.tryParse(data['due'] as String? ?? ''),
    dateHint: data['dateHint'] as String?,
    score: (data['score'] as num?)?.toDouble(),
    maximum: (data['maximum'] as num?)?.toDouble(),
    url: Uri.tryParse(data['url'] as String? ?? '')?.hasAuthority == true
        ? Uri.parse(data['url'] as String)
        : null,
    stale: data['stale'] == true,
    progress: data['progress'] is Map
        ? ChapterProgress.fromJson(data['progress'] as Map)
        : null,
  );
}

class Lesson {
  const Lesson({
    required this.sourceId,
    required this.courseId,
    required this.title,
    required this.date,
    required this.periods,
    required this.room,
    required this.teacher,
  });

  final String sourceId;
  final String courseId;
  final String title;
  final String date;
  final List<int> periods;
  final String room;
  final String teacher;

  String get slot => '$date ${periods.join('、')}节';
  String get fingerprint =>
      jsonEncode([courseId, title, date, periods, room, teacher]);

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'courseId': courseId,
    'title': title,
    'date': date,
    'periods': periods,
    'room': room,
    'teacher': teacher,
  };

  factory Lesson.fromJson(Map<String, dynamic> data) => Lesson(
    sourceId: data['sourceId'] as String,
    courseId: data['courseId'] as String,
    title: data['title'] as String,
    date: data['date'] as String,
    periods: (data['periods'] as List).cast<int>(),
    room: data['room'] as String,
    teacher: data['teacher'] as String,
  );
}

class WeekSchedule {
  const WeekSchedule(this.days, this.lessons);
  final List<String> days;
  final List<Lesson> lessons;

  Map<String, dynamic> toJson() => {
    'days': days,
    'lessons': lessons.map((lesson) => lesson.toJson()).toList(),
  };

  factory WeekSchedule.fromJson(Map<String, dynamic> data) => WeekSchedule(
    (data['days'] as List).cast<String>(),
    (data['lessons'] as List)
        .cast<Map<String, dynamic>>()
        .map(Lesson.fromJson)
        .toList(),
  );
}

class Timetable {
  const Timetable(this.term, this.label, this.currentWeek, this.weeks);
  final String term;
  final String label;
  final int currentWeek;
  final Map<int, WeekSchedule> weeks;

  Map<String, dynamic> toJson() => {
    'term': term,
    'label': label,
    'week': currentWeek,
    'weeks': weeks.map((week, plan) => MapEntry('$week', plan.toJson())),
  };

  factory Timetable.fromJson(Map<String, dynamic> data) => Timetable(
    data['term'] as String,
    data['label'] as String,
    data['week'] as int,
    (data['weeks'] as Map<String, dynamic>).map(
      (week, plan) => MapEntry(
        int.parse(week),
        WeekSchedule.fromJson(plan as Map<String, dynamic>),
      ),
    ),
  );
}

class Notice {
  const Notice(this.id, this.title, this.detail, this.created, {this.workKey});
  final String id;
  final String title;
  final String detail;
  final DateTime created;
  final String? workKey;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'detail': detail,
    'created': created.toIso8601String(),
    'workKey': workKey,
  };

  factory Notice.fromJson(Map<String, dynamic> data) => Notice(
    data['id'] as String,
    data['title'] as String,
    data['detail'] as String,
    DateTime.parse(data['created'] as String),
    workKey: data['workKey'] as String?,
  );
}

class StudyData {
  Timetable? timetable;
  final Map<String, Work> work = {};
  final Map<Site, DateTime> synced = {};
  final List<Notice> notices = [];
  final Set<String> read = {};

  Iterable<Notice> get unread =>
      notices.where((notice) => !read.contains(notice.id));

  void updateTimetable(Timetable next, DateTime now) {
    final previous = timetable;
    final sameTerm = previous?.term == next.term;
    final olderWeeks = sameTerm ? previous!.weeks : <int, WeekSchedule>{};
    for (final entry in next.weeks.entries) {
      final oldWeek = olderWeeks[entry.key];
      if (oldWeek == null) continue;
      addNotices(
        compareWeek(oldWeek, entry.value, now, '${next.term}:${entry.key}'),
      );
    }
    timetable = Timetable(next.term, next.label, next.currentWeek, {
      ...olderWeeks,
      ...next.weeks,
    });
  }

  void updateWork(
    Site site,
    Iterable<Work> incoming, {
    required bool complete,
  }) {
    final next = {for (final item in incoming) item.key: item};
    if (complete) {
      work.removeWhere(
        (key, value) => value.site == site && !next.containsKey(key),
      );
    } else {
      work.updateAll(
        (key, value) => value.site == site && !next.containsKey(key)
            ? value.markStale()
            : value,
      );
    }
    for (final item in next.values) {
      final prior = work[item.key];
      work[item.key] = item.stale && prior != null ? prior.markStale() : item;
    }
  }

  void checkDeadlines(DateTime now, {Site? site}) {
    final candidates = work.values.where((item) {
      final due = item.due;
      return (site == null || item.site == site) &&
          due != null &&
          item.needsAttention &&
          !item.stale &&
          due.isAfter(now) &&
          due.difference(now) <= const Duration(hours: 24);
    });
    addNotices(
      candidates.map(
        (item) => Notice(
          'due:${item.key}:${item.due!.millisecondsSinceEpoch}',
          '${item.title}即将截止',
          '${item.site.title} · ${item.status} · ${formatChina(item.due!)}',
          now,
          workKey: item.key,
        ),
      ),
    );
  }

  void addNotices(Iterable<Notice> additions) {
    final known = notices.map((notice) => notice.id).toSet();
    for (final notice in additions) {
      if (known.add(notice.id)) notices.insert(0, notice);
    }
  }

  Map<String, dynamic> toJson() => {
    'timetable': timetable?.toJson(),
    'work': work.values.map((item) => item.toJson()).toList(),
    'synced': synced.map(
      (site, date) => MapEntry(site.name, date.toIso8601String()),
    ),
    'notices': notices.map((notice) => notice.toJson()).toList(),
    'read': read.toList(),
  };

  factory StudyData.fromJson(Map<String, dynamic> data) {
    final model = StudyData();
    if (data['timetable'] case final Map<String, dynamic> schedule) {
      model.timetable = Timetable.fromJson(schedule);
    }
    for (final row
        in (data['work'] as List? ?? []).cast<Map<String, dynamic>>()) {
      final item = Work.fromJson(row);
      model.work[item.key] = item;
    }
    (data['synced'] as Map<String, dynamic>? ?? {}).forEach((name, value) {
      model.synced[Site.values.byName(name)] = DateTime.parse(value as String);
    });
    model.notices.addAll(
      (data['notices'] as List? ?? []).cast<Map<String, dynamic>>().map(
        Notice.fromJson,
      ),
    );
    model.read.addAll((data['read'] as List? ?? []).cast<String>());
    return model;
  }

  StudyData();
}

List<Notice> compareWeek(
  WeekSchedule before,
  WeekSchedule after,
  DateTime now,
  String scope,
) {
  final firstDay = chinaTime(now).toIso8601String().substring(0, 10);
  final old = before.lessons
      .where((lesson) => lesson.date.compareTo(firstDay) >= 0)
      .toList();
  final next = after.lessons
      .where((lesson) => lesson.date.compareTo(firstDay) >= 0)
      .toList();
  for (final lesson in [...old]) {
    final index = next.indexWhere(
      (candidate) => candidate.fingerprint == lesson.fingerprint,
    );
    if (index < 0) continue;
    old.remove(lesson);
    next.removeAt(index);
  }
  final changes = <Notice>[];
  Notice notice(String type, Lesson? oldLesson, Lesson? newLesson) {
    final lesson = newLesson ?? oldLesson!;
    String line(Lesson item) => [
      item.slot,
      item.room,
      item.teacher,
    ].where((value) => value.isNotEmpty).join(' · ');
    final detail = [
      if (oldLesson != null) line(oldLesson),
      if (newLesson != null) line(newLesson),
    ].join(' → ');
    return Notice(
      jsonEncode([
        scope,
        now.millisecondsSinceEpoch,
        oldLesson?.fingerprint,
        newLesson?.fingerprint,
      ]),
      '${lesson.title} $type',
      detail,
      now,
    );
  }

  void match(bool Function(Lesson, Lesson) same) {
    for (final lesson in [...old]) {
      final matches = next
          .where((candidate) => same(lesson, candidate))
          .toList();
      if (matches.length != 1) continue;
      final updated = matches.single;
      if (old.where((candidate) => same(candidate, updated)).length != 1) {
        continue;
      }
      final type = lesson.slot != updated.slot
          ? '调课'
          : lesson.room != updated.room
          ? '换教室'
          : '信息变更';
      changes.add(notice(type, lesson, updated));
      old.remove(lesson);
      next.remove(updated);
    }
  }

  match(
    (left, right) =>
        left.sourceId.isNotEmpty && left.sourceId == right.sourceId,
  );
  match(
    (left, right) => left.courseId == right.courseId && left.slot == right.slot,
  );
  match((left, right) => left.courseId == right.courseId);
  return [
    ...changes,
    ...old.map((lesson) => notice('取消', lesson, null)),
    ...next.map((lesson) => notice('新增', null, lesson)),
  ];
}

DateTime chinaTime(DateTime value) =>
    value.toUtc().add(const Duration(hours: 8));

String formatChina(DateTime value) {
  final local = chinaTime(value);
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.month}月${local.day}日 ${two(local.hour)}:${two(local.minute)}';
}

class SiteCredentials {
  const SiteCredentials(this.username, this.password, {this.autoLogin = true});
  final String username;
  final String password;
  final bool autoLogin;
}

enum ReasoningLevel {
  minimal('minimal'),
  low('low'),
  medium('medium'),
  high('high'),
  xhigh('xhigh'),
  max('max');

  const ReasoningLevel(this.value);
  final String value;

  static ReasoningLevel? fromValue(Object? value) =>
      values.where((level) => level.value == value).firstOrNull;
}

class AiSettings {
  const AiSettings(
    this.baseUrl,
    this.model,
    this.apiKey, {
    this.vision = false,
    this.reasoning,
  });
  final String baseUrl;
  final String model;
  final String apiKey;
  final bool vision;
  final ReasoningLevel? reasoning;
}

class StudyStore {
  StudyStore({this.supportDirectory, this.storageKeyPrefix = ''});

  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  final Directory? supportDirectory;
  final String storageKeyPrefix;
  late final Directory directory;
  Future<void> _pendingWrite = Future.value();
  Future<void> _pendingSessionWrite = Future.value();

  MaterialLibrary get materials => MaterialLibrary(directory);

  Future<StudyData> open() async {
    directory = supportDirectory ?? await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final file = File('${directory.path}/study.json');
    if (!await file.exists()) return StudyData();
    return StudyData.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, dynamic>,
    );
  }

  Future<void> save(StudyData data) {
    final encoded = jsonEncode(data.toJson());
    final previous = _pendingWrite;
    _pendingWrite = () async {
      try {
        await previous;
      } catch (_) {}
      final temporary = File('${directory.path}/study.json.tmp');
      await temporary.writeAsString(encoded, flush: true);
      await temporary.rename('${directory.path}/study.json');
    }();
    return _pendingWrite;
  }

  Future<SiteCredentials?> credentials(Site site) async {
    final stored = await _secure.read(
      key: '${storageKeyPrefix}account.${site.name}',
    );
    if (stored == null) return null;
    final data = jsonDecode(stored) as List;
    return SiteCredentials(
      data[0] as String,
      data[1] as String,
      autoLogin: data.length < 3 || data[2] != false,
    );
  }

  Future<void> saveCredentials(Site site, SiteCredentials? credentials) async {
    final key = '${storageKeyPrefix}account.${site.name}';
    if (credentials == null) {
      await _secure.delete(key: key);
    } else {
      await _secure.write(
        key: key,
        value: jsonEncode([
          credentials.username,
          credentials.password,
          credentials.autoLogin,
        ]),
      );
    }
  }

  Future<List> sessionCookies() async {
    final stored = await _secure.read(key: _sessionKey);
    if (stored == null) return [];
    try {
      final data = jsonDecode(stored);
      return data is List ? data : [];
    } on FormatException {
      return [];
    }
  }

  Future<void> saveSessionCookies(List<Map<String, Object?>> cookies) {
    final encoded = jsonEncode(cookies);
    final previous = _pendingSessionWrite;
    return _pendingSessionWrite = () async {
      try {
        await previous;
      } catch (_) {}
      await _secure.write(key: _sessionKey, value: encoded);
    }();
  }

  String get _sessionKey {
    final path = directory.absolute.path;
    final profile = Platform.isWindows ? path.toLowerCase() : path;
    return '${storageKeyPrefix}session.cookies.${base64Url.encode(utf8.encode(profile))}';
  }

  Future<AiSettings?> aiSettings() async {
    final stored = await _secure.read(key: '${storageKeyPrefix}ai.settings');
    if (stored == null) return null;
    final data = jsonDecode(stored) as List;
    return AiSettings(
      data[0] as String,
      data[1] as String,
      data[2] as String,
      vision: data.length > 3 && data[3] == true,
      reasoning: data.length > 4 ? ReasoningLevel.fromValue(data[4]) : null,
    );
  }

  Future<void> saveAi(AiSettings? settings) async {
    final key = '${storageKeyPrefix}ai.settings';
    if (settings == null) {
      await _secure.delete(key: key);
    } else {
      await _secure.write(
        key: key,
        value: jsonEncode([
          settings.baseUrl,
          settings.model,
          settings.apiKey,
          settings.vision,
          settings.reasoning?.value,
        ]),
      );
    }
  }
}
