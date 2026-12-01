import 'study.dart';

typedef LessonOccurrence = ({
  Lesson lesson,
  DateTime start,
  DateTime end,
  String timeLabel,
});

DateTime nextChinaDay(DateTime now) {
  final date = chinaTime(now);
  return DateTime.utc(date.year, date.month, date.day + 1, -8);
}

String chinaDateKey(DateTime time) =>
    chinaTime(time).toIso8601String().substring(0, 10);

class LessonAgenda {
  LessonAgenda(Timetable? timetable, DateTime now) {
    final today = chinaDateKey(now);
    final seen = <(String, String, String, DateTime, DateTime)>{};
    for (final week in timetable?.weeks.values ?? const <WeekSchedule>[]) {
      days.addAll(week.days.where((day) => day.compareTo(today) >= 0));
      for (final lesson in week.lessons) {
        if (lesson.date.compareTo(today) < 0) continue;
        final day = DateTime.tryParse(lesson.date);
        if (lesson.date.length != 10 ||
            day == null ||
            day.toIso8601String().substring(0, 10) != lesson.date) {
          continue;
        }
        days.add(lesson.date);
        DateTime at(String time) =>
            DateTime.parse('${lesson.date}T$time:00+08:00');
        for (final block in lessonPeriodBlocks(lesson.periods)) {
          final from = lessonPeriodTimes[block.start - 1].start;
          final until = lessonPeriodTimes[block.end - 1].end;
          final start = at(from);
          final end = at(until);
          if (!seen.add((
            lesson.courseId,
            lesson.title,
            lesson.room,
            start,
            end,
          ))) {
            continue;
          }
          occurrences.add((
            lesson: lesson,
            start: start,
            end: end,
            timeLabel: '$from–$until',
          ));
        }
      }
    }
    occurrences.sort((left, right) => left.start.compareTo(right.start));
  }

  final days = <String>{};
  final occurrences = <LessonOccurrence>[];

  Iterable<LessonOccurrence> today(DateTime now) {
    final date = chinaDateKey(now);
    return occurrences.where((item) => item.lesson.date == date);
  }

  LessonOccurrence? currentOrNext(DateTime now) =>
      occurrences.where((item) => item.end.isAfter(now)).firstOrNull;

  DateTime nextChange(DateTime now) {
    var next = nextChinaDay(now);
    for (final item in occurrences) {
      for (final time in [item.start, item.end]) {
        if (time.isAfter(now) && time.isBefore(next)) next = time;
      }
    }
    return next;
  }
}
