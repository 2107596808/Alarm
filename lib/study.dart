import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'materials.dart';
import 'chapter_progress.dart';
import 'windows_credential_store.dart';

enum Site {
  gdut('广工教务', '课表', 'https://jxfw.gdut.edu.cn/'),
  classviva('Classviva', '课程测验', 'https://classviva.hkust-gz.edu.cn/my/'),
  chaoxing('超星学习通', '课程作业', 'https://i.mooc.chaoxing.com/space/index'),
  unipus('U校园 AI 版', '课程任务', 'https://uai.unipus.cn/home');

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
        'idp.ust.hk',
        'login.microsoftonline.com',
      }.contains(url.host),
      chaoxing => url.host.endsWith('.chaoxing.com'),
      unipus => const {
        'uai.unipus.cn',
        'sso.unipus.cn',
        'ucontent.unipus.cn',
        'unicloud.unipus.cn',
        'ucloud.unipus.cn',
        'ipub.unipus.cn',
      }.contains(url.host),
    };
  }
}

enum WorkState {
  pending('待完成'),
  inProgress('进行中'),
  submitted('已提交'),
  closed('已截止 · 无法作答'),
  unknown('状态待确认');

  const WorkState(this.label);
  final String label;
}

enum WorkGradeStatus {
  awaitingReview('已提交 · 待批阅'),
  notShown('已完成 · 原站未显示成绩');

  const WorkGradeStatus(this.label);
  final String label;
}

class QuizAttempts {
  const QuizAttempts(int count) : remaining = count;
  const QuizAttempts.unlimited() : remaining = null;

  final int? remaining;

  String get label => remaining == null ? '作答次数不限' : '剩余作答次数：$remaining 次';

  Object toJson() => remaining ?? 'unlimited';

  static QuizAttempts? fromJson(Object? value) => switch (value) {
    int remaining when remaining >= 0 => QuizAttempts(remaining),
    'unlimited' => const QuizAttempts.unlimited(),
    _ => null,
  };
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
    this.gradeStatus,
    this.url,
    this.stale = false,
    this.progress,
    this.chapterTasks,
    this.quizAttempts,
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
  final WorkGradeStatus? gradeStatus;
  final Uri? url;
  final bool stale;
  final ChapterProgress? progress;
  final ChaoxingChapterTasks? chapterTasks;
  final QuizAttempts? quizAttempts;

  String get key => '${site.name}:$id';
  bool get incomplete =>
      state == WorkState.pending || state == WorkState.inProgress;
  bool get below => score != null && maximum != null && score! < maximum!;
  bool get full => score != null && maximum != null && score! >= maximum!;
  bool get needsAttention => incomplete || below;
  bool get needsStatusCheck => state == WorkState.unknown && !below && !full;

  String get status => full
      ? '已满分'
      : below
      ? '未满分'
      : state == WorkState.submitted
      ? gradeStatus?.label ?? (site == Site.unipus ? '已完成' : '已提交 · 成绩待确认')
      : state.label;

  Work markStale({Work? listing}) => Work(
    id: id,
    site: site,
    title: listing?.title ?? title,
    course: listing?.course ?? course,
    state: state,
    due: listing?.due ?? due,
    dateHint: listing?.dateHint ?? dateHint,
    score: score,
    maximum: maximum,
    gradeStatus: gradeStatus,
    url: listing?.url ?? url,
    stale: true,
    progress: progress,
    chapterTasks: listing?.chapterTasks ?? chapterTasks,
    quizAttempts: quizAttempts,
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
    if (gradeStatus != null) 'gradeStatus': gradeStatus!.name,
    'stale': stale,
    if (progress != null) 'progress': progress!.toJson(),
    if (chapterTasks != null) 'chapterTasks': chapterTasks!.toJson(),
    if (quizAttempts != null) 'quizAttempts': quizAttempts!.toJson(),
    if (site == Site.classviva || site == Site.unipus) 'url': url?.toString(),
  };

  factory Work.fromJson(Map<String, dynamic> data, {Uri? chapterLink}) => Work(
    id: data['id'] as String,
    site: Site.values.byName(data['site'] as String),
    title: data['title'] as String,
    course: data['course'] as String,
    state: WorkState.values.byName(data['state'] as String),
    due: DateTime.tryParse(data['due'] as String? ?? ''),
    dateHint: data['dateHint'] as String?,
    score: (data['score'] as num?)?.toDouble(),
    maximum: (data['maximum'] as num?)?.toDouble(),
    gradeStatus: WorkGradeStatus.values
        .where((status) => status.name == data['gradeStatus'])
        .firstOrNull,
    url:
        chapterLink ??
        (Uri.tryParse(data['url'] as String? ?? '')?.hasAuthority == true
            ? Uri.parse(data['url'] as String)
            : null),
    stale: data['stale'] == true,
    progress: data['progress'] is Map
        ? ChapterProgress.fromJson(data['progress'] as Map)
        : null,
    chapterTasks: data['chapterTasks'] is Map
        ? ChaoxingChapterTasks.fromJson(data['chapterTasks'] as Map)
        : null,
    quizAttempts: QuizAttempts.fromJson(data['quizAttempts']),
  );
}

const lessonPeriodTimes = [
  (start: '08:30', end: '09:15'),
  (start: '09:20', end: '10:05'),
  (start: '10:25', end: '11:10'),
  (start: '11:15', end: '12:00'),
  (start: '13:50', end: '14:35'),
  (start: '14:40', end: '15:25'),
  (start: '15:30', end: '16:15'),
  (start: '16:30', end: '17:15'),
  (start: '17:20', end: '18:05'),
  (start: '18:30', end: '19:15'),
  (start: '19:20', end: '20:05'),
  (start: '20:10', end: '20:55'),
];

bool hasLessonPeriodTime(int period) =>
    period > 0 && period <= lessonPeriodTimes.length;

Iterable<({int start, int end})> lessonPeriodBlocks(
  Iterable<int> periods,
) sync* {
  final ordered = periods.where(hasLessonPeriodTime).toSet().toList()..sort();
  if (ordered.isEmpty) return;
  var start = ordered.first;
  var end = start;
  for (final period in ordered.skip(1)) {
    if (period != end + 1) {
      yield (start: start, end: end);
      start = period;
    }
    end = period;
  }
  yield (start: start, end: end);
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

  String get timeLabel => lessonPeriodBlocks(periods)
      .map(
        (block) =>
            '${lessonPeriodTimes[block.start - 1].start}–'
            '${lessonPeriodTimes[block.end - 1].end}',
      )
      .join('、');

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

  int? weekOn(DateTime now) {
    final date = chinaTime(now).toIso8601String().substring(0, 10);
    for (final entry in weeks.entries) {
      if (entry.value.days.contains(date)) return entry.key;
    }
    return null;
  }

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

Uri? classroomActivityPage(Object? value) {
  final url = value is String ? Uri.tryParse(value) : null;
  if (url == null ||
      !Site.chaoxing.permits(url) ||
      url.host != 'mobilelearn.chaoxing.com' ||
      url.path != '/page/active/stuActiveList' ||
      url.hasFragment) {
    return null;
  }
  final params = url.queryParameters;
  const ids = ['courseid', 'clazzid', 'cpi', 'fid'];
  if (params.length != ids.length + 1 ||
      params.keys.any((key) => key != 'ut' && !ids.contains(key)) ||
      params['ut'] != 's' ||
      ids.any((key) => !RegExp(r'^\d{1,20}$').hasMatch(params[key] ?? ''))) {
    return null;
  }
  return url;
}

/// Builds the original 任务 page for one Chaoxing class.
///
/// The page validates `fid` together with the class ids and reports a missing
/// parameter otherwise, leaving the loading placeholder on screen forever.
Uri chaoxingActivityPage({
  required String courseId,
  required String clazzId,
  required String cpi,
  required String fid,
}) => Uri.https('mobilelearn.chaoxing.com', '/page/active/stuActiveList', {
  'courseid': courseId,
  'clazzid': clazzId,
  'cpi': cpi,
  'ut': 's',
  'fid': fid,
});

class Notice {
  const Notice(
    this.id,
    this.title,
    this.detail,
    this.created, {
    this.workKey,
    this.activityPage,
    this.activityEnd,
  });
  final String id;
  final String title;
  final String detail;
  final DateTime created;
  final String? workKey;
  final Uri? activityPage;
  final DateTime? activityEnd;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'detail': detail,
    'created': created.toIso8601String(),
    'workKey': workKey,
    if (activityPage != null) 'activityPage': activityPage.toString(),
    if (activityEnd != null) 'activityEnd': activityEnd!.toIso8601String(),
  };

  factory Notice.fromJson(Map<String, dynamic> data) => Notice(
    data['id'] as String,
    data['title'] as String,
    data['detail'] as String,
    DateTime.parse(data['created'] as String),
    workKey: data['workKey'] as String?,
    activityPage: classroomActivityPage(data['activityPage']),
    activityEnd: data['activityEnd'] is String
        ? DateTime.tryParse(data['activityEnd'] as String)
        : null,
  );
}

typedef ClassroomActivities = ({
  Uri page,
  String course,
  Map<String, ({String title, DateTime? end})> active,
});

final _chapterDate = RegExp(
  r'^\s*(?:(\d{4})\s*[-/年]\s*)?(\d{1,2})\s*[-/月]\s*(\d{1,2})(?:日)?\s*$',
);

class StudyData {
  Timetable? timetable;
  int nearDays = 1;
  final Map<String, Work> work = {};
  final Map<String, Work> catalog = {};
  final Map<Site, DateTime> synced = {};
  final Map<Site, Set<String>> selectedCourses = {};
  final Map<Site, Set<String>> availableCourses = {};
  final Map<String, DateTime> _localDeadlines = {};
  final List<Notice> notices = [];
  final Set<String> read = {};

  Iterable<Notice> get unread =>
      notices.where((notice) => !read.contains(notice.id));

  List<String> courseOptions(Site site) => {
    for (final course in availableCourses[site] ?? const <String>{})
      if (course.trim().isNotEmpty) course.split(' · ').first.trim(),
    for (final item in [
      ...work.values,
      ...catalog.values,
    ].where((item) => item.site == site))
      if (item.course.trim().isNotEmpty) item.course.split(' · ').first.trim(),
  }.toList()..sort();

  Set<String> coursesFor(Site site) => {...?selectedCourses[site]};

  void setSelectedCourses(Site site, Iterable<String> courses) {
    final values = courses
        .map((course) => course.trim())
        .where((course) => course.isNotEmpty)
        .toSet();
    if (values.isEmpty) {
      selectedCourses.remove(site);
    } else {
      selectedCourses[site] = values;
      if (site == Site.chaoxing) {
        notices.removeWhere((notice) {
          if (notice.activityPage == null ||
              values.contains(notice.detail.split(' · ').first.trim())) {
            return false;
          }
          read.remove(notice.id);
          return true;
        });
      }
    }
  }

  void updateTimetable(Timetable next, DateTime now) {
    final previous = timetable;
    final sameTerm = previous?.term == next.term;
    final olderWeeks = sameTerm ? previous!.weeks : <int, WeekSchedule>{};
    addNotices(_compareWeeks(olderWeeks, next.weeks, now, next.term));
    timetable = Timetable(next.term, next.label, next.currentWeek, {
      ...olderWeeks,
      ...next.weeks,
    });
  }

  void updateWork(
    Site site,
    Iterable<Work> incoming, {
    required bool complete,
    Set<String> excluded = const {},
    bool Function(Work)? scope,
  }) {
    bool matches(Work value) =>
        value.site == site && (scope == null || scope(value));
    final next = {
      for (final item in incoming)
        if (matches(item)) item.key: item,
    };
    final removed = excluded
        .where(
          (key) =>
              key.startsWith('${site.name}:') &&
              !next.containsKey(key) &&
              (scope == null || (work[key] != null && matches(work[key]!))),
        )
        .toSet();
    final discarded = <String>{...removed};
    if (complete) {
      discarded.addAll(
        work.entries
            .where(
              (entry) => matches(entry.value) && !next.containsKey(entry.key),
            )
            .map((entry) => entry.key),
      );
    }
    for (final key in discarded) {
      work.remove(key);
      _localDeadlines.remove(key);
    }
    if (discarded.isNotEmpty) {
      notices.removeWhere((notice) {
        if (!discarded.contains(notice.workKey)) return false;
        read.remove(notice.id);
        return true;
      });
    }
    if (!complete) {
      work.updateAll(
        (key, value) => matches(value) && !next.containsKey(key)
            ? value.markStale()
            : value,
      );
    }
    mergeWork(next.values);
    if (site == Site.unipus) {
      for (final key in _localDeadlines.keys.toList()) {
        if (work.containsKey(key)) continue;
        _removeDeadlineNotice(key, _localDeadlines.remove(key)!);
      }
    }
  }

  void mergeWork(Iterable<Work> incoming) {
    for (final item in incoming) {
      final prior = work[item.key];
      final updated = item.stale && prior != null
          ? prior.markStale(listing: item)
          : item;
      work[item.key] = updated;
      if (_localDeadlines[item.key] case final local?) {
        final previousDue = prior?.due ?? local;
        if (!(updated.due ?? local).isAtSameMomentAs(previousDue) ||
            (!updated.needsAttention && !updated.needsStatusCheck)) {
          _removeDeadlineNotice(item.key, previousDue);
        }
      }
    }
  }

  void updateCatalog(
    Iterable<Work> incoming, {
    required bool complete,
    bool Function(Work)? scope,
  }) {
    if (complete) {
      catalog.removeWhere(
        (key, value) =>
            value.site == Site.unipus && (scope == null || scope(value)),
      );
    }
    mergeCatalog(incoming);
  }

  void mergeCatalog(Iterable<Work> incoming) {
    for (final item in incoming) {
      if (item.site != Site.unipus) continue;
      final previous = catalog[item.key];
      catalog[item.key] = Work(
        id: item.id,
        site: item.site,
        title: item.title,
        course: item.course,
        state: previous?.state ?? item.state,
        due: item.due ?? previous?.due,
        score: item.score ?? previous?.score,
        maximum: item.maximum ?? previous?.maximum,
        url: item.url ?? previous?.url,
      );
    }
  }

  DateTime? localDeadline(Work item) => _localDeadlines[item.key];

  void setLocalDeadline(Work item, DateTime? due, DateTime now) {
    final current = work[item.key];
    if (current == null || current.site != Site.unipus) return;
    final previous = _localDeadlines.remove(current.key);
    if (due != null) _localDeadlines[current.key] = due.toUtc();
    if (previous != null &&
        current.due == null &&
        due?.isAtSameMomentAs(previous) != true) {
      _removeDeadlineNotice(current.key, previous);
    }
    checkDeadlines(now, site: Site.unipus);
  }

  void _removeDeadlineNotice(String workKey, DateTime due) {
    final id = _deadlineNoticeId(workKey, due);
    notices.removeWhere((notice) => notice.id == id);
    read.remove(id);
  }

  String _deadlineNoticeId(String workKey, DateTime due) =>
      'due:$workKey:${due.millisecondsSinceEpoch}';

  DateTime? reminderDeadline(Work item, DateTime now) {
    if (item.due != null) return item.due;
    if (item.site == Site.unipus) return localDeadline(item);
    if (item.site != Site.chaoxing) return null;
    final hint = _chapterDate.firstMatch(item.dateHint ?? '');
    if (hint == null) return null;
    final month = int.parse(hint[2]!);
    final day = int.parse(hint[3]!);
    final explicitYear = int.tryParse(hint[1] ?? '');
    final reference = chinaTime(synced[Site.chaoxing] ?? now);
    final years = explicitYear == null
        ? [reference.year, reference.year - 1, reference.year + 1]
        : [explicitYear];
    DateTime? nearest;
    for (final year in years) {
      final date = DateTime.utc(year, month, day);
      if (date.month != month || date.day != day) continue;
      if (nearest == null ||
          date.difference(reference).abs() <
              nearest.difference(reference).abs()) {
        nearest = date;
      }
    }
    // Date-only hints become eligible on that local day and expire at midnight.
    return nearest?.add(const Duration(hours: 16));
  }

  bool isDueSoon(Work item, DateTime now) {
    if (item.full || !(item.needsAttention || item.needsStatusCheck)) {
      return false;
    }
    final deadline = reminderDeadline(item, now);
    return deadline != null &&
        deadline.isAfter(now) &&
        deadline.difference(now) <= Duration(days: nearDays);
  }

  bool isExpired(Work item, DateTime now) =>
      !(reminderDeadline(item, now)?.isAfter(now) ?? true);

  String deadlineLabel(Work item, DateTime now) {
    if (item.due case final due?) return formatChina(due);
    if (localDeadline(item) case final local?) {
      return '本地截止 ${formatChina(local)}';
    }
    final hint = item.dateHint;
    if (hint == null) return '无明确截止时间';
    final deadline = reminderDeadline(item, now);
    if (deadline == null) return '标题日期 $hint';
    final day = chinaTime(deadline).subtract(const Duration(days: 1));
    return '截止 ${day.month}月${day.day}日';
  }

  void checkDeadlines(DateTime now, {Site? site}) {
    final desired = <String>{};
    for (final item in work.values) {
      if ((site != null && item.site != site) || !isDueSoon(item, now)) {
        continue;
      }
      desired.add(_deadlineNoticeId(item.key, reminderDeadline(item, now)!));
    }
    notices.removeWhere((notice) {
      if (notice.activityPage != null &&
          (site == null || site == Site.chaoxing) &&
          !(notice.activityEnd?.isAfter(now) ?? true)) {
        read.remove(notice.id);
        return true;
      }
      if (!notice.id.startsWith('due:')) return false;
      if (site != null && notice.workKey?.startsWith('${site.name}:') != true) {
        return false;
      }
      if (desired.contains(notice.id)) return false;
      read.remove(notice.id);
      return true;
    });
    final positions = {
      for (final (index, notice) in notices.indexed) notice.id: index,
    };
    final additions = <Notice>[];
    for (final item in work.values) {
      if ((site != null && item.site != site) || !isDueSoon(item, now)) {
        continue;
      }
      final deadline = reminderDeadline(item, now)!;
      final id = _deadlineNoticeId(item.key, deadline);
      final index = positions[id];
      final title = item.needsStatusCheck
          ? '${item.title}即将截止，请确认完成状态'
          : '${item.title}即将截止';
      final detail = [
        item.site.title,
        item.status,
        deadlineLabel(item, now),
        if (item.stale) '待刷新',
      ].join(' · ');
      final notice = Notice(
        id,
        title,
        detail,
        index == null ? now : notices[index].created,
        workKey: item.key,
      );
      if (index == null) {
        additions.add(notice);
      } else {
        notices[index] = notice;
      }
    }
    addNotices(additions);
  }

  void addNotices(Iterable<Notice> additions) {
    final known = notices.map((notice) => notice.id).toSet();
    for (final notice in additions) {
      if (known.add(notice.id)) notices.insert(0, notice);
    }
  }

  void updateClassroomActivities(
    Iterable<ClassroomActivities> snapshots,
    DateTime now,
  ) {
    final selected = coursesFor(Site.chaoxing);
    for (final snapshot in snapshots) {
      final course = snapshot.course.split(' · ').first.trim();
      if (selected.isNotEmpty && !selected.contains(course)) continue;
      final clazz = snapshot.page.queryParameters['clazzid'];
      final prefix = 'classroom:$clazz:';
      final active = <String, Notice>{
        for (final entry in snapshot.active.entries)
          if (entry.value.end?.isAfter(now) ?? true)
            '$prefix${entry.key}': Notice(
              '$prefix${entry.key}',
              entry.value.title,
              snapshot.course,
              now,
              activityPage: snapshot.page,
              activityEnd: entry.value.end,
            ),
      };
      notices.removeWhere((notice) {
        if (!notice.id.startsWith(prefix) || active.containsKey(notice.id)) {
          return false;
        }
        read.remove(notice.id);
        return true;
      });
      for (var index = 0; index < notices.length; index++) {
        final previous = notices[index];
        final latest = active.remove(previous.id);
        if (latest != null) {
          notices[index] = Notice(
            latest.id,
            latest.title,
            latest.detail,
            previous.created,
            activityPage: latest.activityPage,
            activityEnd: latest.activityEnd,
          );
        }
      }
      addNotices(active.values);
    }
  }

  Map<String, dynamic> toJson() => {
    'timetable': timetable?.toJson(),
    'nearDays': nearDays,
    'work': work.values.map((item) => item.toJson()).toList(),
    if (catalog.isNotEmpty)
      'catalog': catalog.values.map((item) => item.toJson()).toList(),
    'synced': synced.map(
      (site, date) => MapEntry(site.name, date.toIso8601String()),
    ),
    if (availableCourses.isNotEmpty)
      'availableCourses': {
        for (final entry in availableCourses.entries)
          entry.key.name: entry.value.toList(),
      },
    if (selectedCourses.isNotEmpty)
      'selectedCourses': {
        for (final entry in selectedCourses.entries)
          entry.key.name: entry.value.toList(),
      },
    if (_localDeadlines.isNotEmpty)
      'localDeadlines': _localDeadlines.map(
        (key, date) => MapEntry(key, date.toIso8601String()),
      ),
    'notices': notices.map((notice) => notice.toJson()).toList(),
    'read': read.toList(),
  };

  factory StudyData.fromJson(
    Map<String, dynamic> data, {
    Map<String, Uri> chapterLinks = const {},
  }) {
    final model = StudyData();
    if (data['nearDays'] case final int days when days >= 1 && days <= 7) {
      model.nearDays = days;
    }
    if (data['timetable'] case final Map<String, dynamic> schedule) {
      model.timetable = Timetable.fromJson(schedule);
    }
    for (final row
        in (data['work'] as List? ?? []).cast<Map<String, dynamic>>()) {
      final item = Work.fromJson(
        row,
        chapterLink: row['site'] == Site.chaoxing.name
            ? chapterLinks[row['id']]
            : null,
      );
      model.work[item.key] = item;
    }
    for (final row
        in (data['catalog'] as List? ?? []).cast<Map<String, dynamic>>()) {
      final item = Work.fromJson(row);
      if (item.site == Site.unipus && Site.unipus.permits(item.url ?? Uri())) {
        model.catalog[item.key] = item;
      }
    }
    if (data['localDeadlines'] case final Map deadlines) {
      for (final MapEntry(:key, :value) in deadlines.entries) {
        if (key is! String ||
            value is! String ||
            model.work[key]?.site != Site.unipus) {
          continue;
        }
        final due = DateTime.tryParse(value);
        if (due != null && due.year >= 1999 && due.year <= 2100) {
          model._localDeadlines[key] = due.toUtc();
        }
      }
    }
    (data['synced'] as Map<String, dynamic>? ?? {}).forEach((name, value) {
      model.synced[Site.values.byName(name)] = DateTime.parse(value as String);
    });
    if (data['availableCourses'] case final Map values) {
      for (final entry in values.entries) {
        final site = Site.values
            .where((item) => item.name == entry.key)
            .firstOrNull;
        if (site != null && entry.value is List) {
          model.availableCourses[site] = entry.value
              .whereType<String>()
              .toSet();
        }
      }
    }
    if (data['selectedCourses'] case final Map values) {
      for (final entry in values.entries) {
        final site = Site.values
            .where((item) => item.name == entry.key)
            .firstOrNull;
        final courses = entry.value;
        if (site != null && courses is List) {
          model.selectedCourses[site] = courses.whereType<String>().toSet();
        }
      }
    }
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
) => _compareWeeks({0: before}, {0: after}, now, scope);

List<Notice> _compareWeeks(
  Map<int, WeekSchedule> before,
  Map<int, WeekSchedule> after,
  DateTime now,
  String scope,
) {
  final firstDay = chinaTime(now).toIso8601String().substring(0, 10);
  final comparable = after.keys.where(before.containsKey).toList();
  List<({int week, Lesson lesson})> upcoming(Map<int, WeekSchedule> weeks) => [
    for (final week in comparable)
      for (final lesson in weeks[week]!.lessons)
        if (lesson.date.compareTo(firstDay) >= 0) (week: week, lesson: lesson),
  ];
  final old = upcoming(before);
  final next = upcoming(after);
  for (final entry in [...old]) {
    final index = next.indexWhere(
      (candidate) => candidate.lesson.fingerprint == entry.lesson.fingerprint,
    );
    if (index < 0) continue;
    old.remove(entry);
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

  void match(bool Function(Lesson, Lesson) same, {bool acrossWeeks = false}) {
    for (final entry in [...old]) {
      final matches = next
          .where(
            (candidate) =>
                (acrossWeeks || candidate.week == entry.week) &&
                same(entry.lesson, candidate.lesson),
          )
          .toList();
      if (matches.length != 1) continue;
      final match = matches.single;
      if (old
              .where(
                (candidate) =>
                    (acrossWeeks || candidate.week == match.week) &&
                    same(candidate.lesson, match.lesson),
              )
              .length !=
          1) {
        continue;
      }
      final lesson = entry.lesson;
      final updated = match.lesson;
      final type = lesson.slot != updated.slot
          ? '调课'
          : lesson.room != updated.room
          ? '换教室'
          : '信息变更';
      changes.add(notice(type, lesson, updated));
      old.remove(entry);
      next.remove(match);
    }
  }

  bool sameSource(Lesson left, Lesson right) =>
      left.sourceId.isNotEmpty && left.sourceId == right.sourceId;
  match(sameSource);
  match(sameSource, acrossWeeks: true);
  match(
    (left, right) => left.courseId == right.courseId && left.slot == right.slot,
  );
  match((left, right) => left.courseId == right.courseId);
  return [
    ...changes,
    ...old.map((entry) => notice('取消', entry.lesson, null)),
    ...next.map((entry) => notice('新增', null, entry.lesson)),
  ];
}

DateTime chinaTime(DateTime value) =>
    value.toUtc().add(const Duration(hours: 8));

String formatChina(DateTime value) {
  final local = chinaTime(value);
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.month}月${local.day}日 ${two(local.hour)}:${two(local.minute)}';
}

enum ClassvivaLoginRoute {
  automatic('自动选择'),
  platform('Classviva 账号密码'),
  campus('学校统一认证');

  const ClassvivaLoginRoute(this.label);
  final String label;

  static ClassvivaLoginRoute fromValue(Object? value) =>
      values.where((route) => route.name == value).firstOrNull ?? automatic;
}

class SiteCredentials {
  const SiteCredentials(
    this.username,
    this.password, {
    this.autoLogin = true,
    this.classvivaRoute = ClassvivaLoginRoute.automatic,
  });
  final String username;
  final String password;
  final bool autoLogin;
  final ClassvivaLoginRoute classvivaRoute;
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

enum TranscriptionFormat {
  json('json'),
  text('text'),
  verboseJson('verbose_json'),
  diarizedJson('diarized_json');

  const TranscriptionFormat(this.value);
  final String value;

  static TranscriptionFormat? fromValue(Object? value) =>
      values.where((format) => format.value == value).firstOrNull;
}

enum TranscriptionProvider {
  compatible('兼容 /audio/transcriptions'),
  mimo('Xiaomi MiMo');

  const TranscriptionProvider(this.label);
  final String label;
}

enum MimoAsrLanguage {
  auto('自动识别'),
  zh('中文'),
  en('英文');

  const MimoAsrLanguage(this.label);
  final String label;
}

enum TranscriptionMode {
  remote('仅远程'),
  fallback('远程优先，失败时用本地'),
  local('仅本地');

  const TranscriptionMode(this.label);
  final String label;

  bool get usesRemote => this != local;
  bool get usesLocal => this != remote;

  static TranscriptionMode? fromValue(Object? value) =>
      values.where((mode) => mode.name == value).firstOrNull;
}

enum LocalSpeechModel {
  tiny('Whisper Tiny · 轻量'),
  base('Whisper Base · 较高精度');

  const LocalSpeechModel(this.label);
  final String label;

  static LocalSpeechModel? fromValue(Object? value) =>
      values.where((model) => model.name == value).firstOrNull;
}

class TranscriptionSettings {
  const TranscriptionSettings(
    this.model, {
    this.baseUrl = '',
    this.apiKey = '',
    this.format = TranscriptionFormat.json,
    this.provider = TranscriptionProvider.compatible,
    this.mimoLanguage = MimoAsrLanguage.auto,
    this.mode = TranscriptionMode.remote,
    this.localModel = LocalSpeechModel.tiny,
    bool? autoChunking,
  }) : autoChunking =
           autoChunking ?? (format == TranscriptionFormat.diarizedJson);

  final String model;
  final String baseUrl;
  final String apiKey;
  final TranscriptionFormat format;
  final bool autoChunking;
  final TranscriptionProvider provider;
  final MimoAsrLanguage mimoLanguage;
  final TranscriptionMode mode;
  final LocalSpeechModel localModel;

  bool get wantsSpeakers =>
      mode.usesRemote &&
      provider == TranscriptionProvider.compatible &&
      format == TranscriptionFormat.diarizedJson;
}

class AiSettings {
  const AiSettings(
    this.baseUrl,
    this.model,
    this.apiKey, {
    this.vision = false,
    this.reasoning,
    this.transcription,
  });
  final String baseUrl;
  final String model;
  final String apiKey;
  final bool vision;
  final ReasoningLevel? reasoning;
  final TranscriptionSettings? transcription;
}

class StudyStore {
  StudyStore({this.supportDirectory, this.storageKeyPrefix = ''});

  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static WindowsCredentialStore? _windowsCredentials;

  static void useWindowsCredentialStore() {
    _windowsCredentials = WindowsCredentialStore(
      getApplicationSupportDirectory,
    );
  }

  static Future<void> _pendingSecureAccess = Future.value();
  final Directory? supportDirectory;
  final String storageKeyPrefix;
  late Directory directory;
  Future<void> _pendingWrite = Future.value();
  Future<void> get writesSettled => _pendingWrite;

  Future<void> _enqueueWrite(Future<void> Function() operation) {
    final previous = _pendingWrite;
    final next = _pendingWrite = () async {
      try {
        await previous;
      } catch (_) {}
      await operation();
    }();
    return next;
  }

  Future<void> _restorePendingReplacement(File file) async {
    final backup = File('${file.path}.bak');
    if (!await backup.exists()) return;
    if (await file.exists()) {
      try {
        await backup.delete();
      } on FileSystemException {
        // Keep the verified current snapshot when cleanup is blocked.
      }
      return;
    }
    try {
      await backup.rename(file.path);
    } on FileSystemException {
      // Another process may still be finishing the replacement. Keep the
      // backup for the next open rather than deleting the last good snapshot.
    }
  }

  Future<void> _replaceFile(File temporary, File file) async {
    try {
      await temporary.rename(file.path);
      return;
    } on FileSystemException {
      // Windows cannot rename over an existing file. Move the old snapshot to
      // a durable backup first, then atomically put the flushed temp file in
      // place. A crash in between is repaired by _restorePendingReplacement.
      if (!await file.exists()) rethrow;
    }
    final backup = File('${file.path}.bak');
    try {
      await backup.delete();
    } on FileSystemException {
      // A stale backup can be absent or locked; the replacement below will
      // report a concrete failure if it cannot be moved aside.
    }
    await file.rename(backup.path);
    try {
      await temporary.rename(file.path);
    } catch (_) {
      if (!await file.exists() && await backup.exists()) {
        try {
          await backup.rename(file.path);
        } on FileSystemException {
          // Keep the backup for the next startup recovery attempt.
        }
      }
      rethrow;
    }
    try {
      await backup.delete();
    } on FileSystemException {
      // The new snapshot is already installed; cleanup can be retried later.
    }
  }

  Future<void> _writeJsonFile(File file, String encoded) async {
    await file.parent.create(recursive: true);
    final temporary = File(
      '${file.path}.tmp-$pid-${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await temporary.writeAsString(encoded, flush: true);
      await _replaceFile(temporary, file);
    } finally {
      try {
        await temporary.delete();
      } on FileSystemException {
        // A failed cleanup is harmless because the filename is unique.
      }
    }
  }

  String? _savedChapterLinks;
  String get _chapterLinksKey =>
      '${storageKeyPrefix}chaoxing.links.$_profileKey';

  static Future<T> _accessSecure<T>(Future<T> Function() access) {
    final next = _pendingSecureAccess.then((_) => access());
    _pendingSecureAccess = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  static Future<String?> _readSecret(String key) => _accessSecure(
    () => _windowsCredentials?.read(key) ?? _secure.read(key: key),
  );

  static Future<void> _writeSecret(String key, String? value) =>
      _accessSecure(() {
        if (_windowsCredentials case final storage?) {
          return storage.write(key, value);
        }
        return value == null
            ? _secure.delete(key: key)
            : _secure.write(key: key, value: value);
      });

  MaterialLibrary get materials => MaterialLibrary(directory);

  File _localSettingsFile(String name) {
    if (!RegExp(r'^[a-z-]{1,36}$').hasMatch(name)) {
      throw ArgumentError.value(name, 'name');
    }
    return File('${directory.path}/settings-$name.json');
  }

  Future<Object?> readLocalSettings(String name) async {
    final file = _localSettingsFile(name);
    await _restorePendingReplacement(file);
    if (!await file.exists()) return null;
    return jsonDecode(await file.readAsString());
  }

  Future<void> saveLocalSettings(String name, Object? settings) {
    final file = _localSettingsFile(name);
    final encoded = jsonEncode(settings);
    return _enqueueWrite(() => _writeJsonFile(file, encoded));
  }

  Future<StudyData> open({bool recoverCorruption = true}) async {
    directory = supportDirectory ?? await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final file = File('${directory.path}/study.json');
    await _restorePendingReplacement(file);
    if (!await file.exists()) return StudyData();
    final links = <String, Uri>{};
    try {
      _savedChapterLinks = await _readSecret(_chapterLinksKey);
      final rows =
          jsonDecode(_savedChapterLinks ?? '{}') as Map<String, dynamic>;
      for (final row in rows.entries) {
        final uri = row.value is String
            ? Uri.tryParse(row.value as String)
            : null;
        if (uri != null &&
            Site.chaoxing.permits(uri) &&
            uri.path == '/mycourse/studentstudy') {
          links[row.key] = uri;
        }
      }
    } catch (_) {}
    final raw = await file.readAsString();
    try {
      return StudyData.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
        chapterLinks: links,
      );
    } on FormatException {
      if (!recoverCorruption) rethrow;
      return _recoverSnapshot(file);
    } on TypeError {
      if (!recoverCorruption) rethrow;
      return _recoverSnapshot(file);
    } on ArgumentError {
      if (!recoverCorruption) rethrow;
      return _recoverSnapshot(file);
    }
  }

  Future<StudyData> _recoverSnapshot(File file) async {
    await file.rename(
      '${directory.path}/study.corrupt-${DateTime.now().microsecondsSinceEpoch}.json',
    );
    return StudyData();
  }

  Future<void> save(StudyData data) {
    final links = {
      for (final item in data.work.values)
        if (item.site == Site.chaoxing && item.url != null)
          item.id: item.url.toString(),
    };
    final chapterLinks = links.isEmpty ? null : jsonEncode(links);
    final encoded = jsonEncode(data.toJson());
    return _enqueueWrite(() async {
      await _writeJsonFile(File('${directory.path}/study.json'), encoded);
      if (chapterLinks != _savedChapterLinks) {
        try {
          await _writeSecret(_chapterLinksKey, chapterLinks);
          _savedChapterLinks = chapterLinks;
        } catch (_) {}
      }
    });
  }

  Future<SiteCredentials?> credentials(Site site) async {
    final stored = await _readSecret('${storageKeyPrefix}account.${site.name}');
    if (stored == null) return null;
    final data = jsonDecode(stored) as List;
    return SiteCredentials(
      data[0] as String,
      data[1] as String,
      autoLogin: data.length < 3 || data[2] != false,
      classvivaRoute: ClassvivaLoginRoute.fromValue(
        data.length > 3 ? data[3] : null,
      ),
    );
  }

  Future<void> saveCredentials(Site site, SiteCredentials? credentials) async {
    final key = '${storageKeyPrefix}account.${site.name}';
    await _writeSecret(
      key,
      credentials == null
          ? null
          : jsonEncode([
              credentials.username,
              credentials.password,
              credentials.autoLogin,
              if (site == Site.classviva) credentials.classvivaRoute.name,
            ]),
    );
  }

  String get _unipusMicrophoneKey =>
      '${storageKeyPrefix}permission.ucontent.unipus.cn.microphone';

  Future<bool> unipusMicrophoneAllowed() async =>
      await _readSecret(_unipusMicrophoneKey) == 'allowed';

  Future<void> saveUnipusMicrophonePermission(bool allowed) =>
      _writeSecret(_unipusMicrophoneKey, allowed ? 'allowed' : null);

  String get _startupUpdateKey => '${storageKeyPrefix}updates.checkOnStartup';

  Future<bool> autoCheckUpdates() async =>
      await _readSecret(_startupUpdateKey) != 'false';

  Future<void> saveAutoCheckUpdates(bool enabled) =>
      _writeSecret(_startupUpdateKey, enabled ? null : 'false');

  Future<List> sessionCookies() async {
    final stored = await _readSecret(_sessionKey);
    if (stored == null) return [];
    try {
      final data = jsonDecode(stored);
      return data is List ? data : [];
    } on FormatException {
      return [];
    }
  }

  Future<void> saveSessionCookies(List<Map<String, Object?>> cookies) =>
      _writeSecret(_sessionKey, jsonEncode(cookies));

  String get _sessionKey => '${storageKeyPrefix}session.cookies.$_profileKey';

  String get _profileKey {
    final path = directory.absolute.path;
    final profile = Platform.isWindows ? path.toLowerCase() : path;
    return base64Url.encode(utf8.encode(profile));
  }

  Future<AiSettings?> aiSettings() async {
    final stored = await _readSecret('${storageKeyPrefix}ai.settings');
    if (stored == null) return null;
    return decodeStoredAiSettings(jsonDecode(stored) as List);
  }

  static AiSettings decodeStoredAiSettings(List data) {
    final audio = data.length > 5 ? data[5] : null;
    return AiSettings(
      data[0] as String,
      data[1] as String,
      data[2] as String,
      vision: data.length > 3 && data[3] == true,
      reasoning: data.length > 4 ? ReasoningLevel.fromValue(data[4]) : null,
      transcription: audio is Map && audio['model'] is String
          ? TranscriptionSettings(
              audio['model'] as String,
              baseUrl: audio['url'] as String? ?? '',
              apiKey: audio['key'] as String? ?? '',
              format:
                  TranscriptionFormat.fromValue(audio['format']) ??
                  TranscriptionFormat.diarizedJson,
              autoChunking: audio['autoChunking'] as bool?,
              mode:
                  TranscriptionMode.fromValue(audio['mode']) ??
                  TranscriptionMode.remote,
              localModel:
                  LocalSpeechModel.fromValue(audio['localModel']) ??
                  LocalSpeechModel.tiny,
              provider:
                  TranscriptionProvider.values
                      .where((provider) => provider.name == audio['provider'])
                      .firstOrNull ??
                  TranscriptionProvider.compatible,
              mimoLanguage:
                  MimoAsrLanguage.values
                      .where((language) => language.name == audio['language'])
                      .firstOrNull ??
                  MimoAsrLanguage.auto,
            )
          : null,
    );
  }

  Future<String?> modelDiscoveryCache() =>
      _readSecret('${storageKeyPrefix}ai.model-discovery');

  Future<void> saveModelDiscoveryCache(String? value) =>
      _writeSecret('${storageKeyPrefix}ai.model-discovery', value);

  Future<void> saveAi(AiSettings? settings) async {
    final key = '${storageKeyPrefix}ai.settings';
    await _writeSecret(
      key,
      settings == null ? null : jsonEncode(encodeStoredAiSettings(settings)),
    );
  }

  static List<Object?> encodeStoredAiSettings(AiSettings settings) => [
    settings.baseUrl,
    settings.model,
    settings.apiKey,
    settings.vision,
    settings.reasoning?.value,
    if (settings.transcription case final audio?)
      {
        'model': audio.model,
        'url': audio.baseUrl,
        'key': audio.apiKey,
        'format': audio.format.value,
        'autoChunking': audio.autoChunking,
        'provider': audio.provider.name,
        'mode': audio.mode.name,
        'localModel': audio.localModel.name,
        if (audio.provider == TranscriptionProvider.mimo)
          'language': audio.mimoLanguage.name,
      },
  ];
}
