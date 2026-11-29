import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'study.dart';

String _date(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}${_two(value.month)}${_two(value.day)}';

String _two(int value) => value.toString().padLeft(2, '0');

String _utc(DateTime value) {
  final utc = value.toUtc();
  return '${_date(utc)}T${_two(utc.hour)}${_two(utc.minute)}${_two(utc.second)}Z';
}

String _text(String value) => value
    .replaceAll(r'\', r'\\')
    .replaceAll(RegExp(r'\r\n|[\r\n]'), r'\n')
    .replaceAll(RegExp(r'[\x00-\x08\x0a-\x1f\x7f]'), '')
    .replaceAll(',', r'\,')
    .replaceAll(';', r'\;');

String _fold(String line) {
  final output = StringBuffer();
  var bytes = 0;
  for (final point in line.runes) {
    final char = String.fromCharCode(point);
    final size = utf8.encode(char).length;
    if (bytes + size > 75) {
      output.write('\r\n ');
      bytes = 1;
    }
    output.write(char);
    bytes += size;
  }
  return output.toString();
}

String _uid(List<Object?> fields) =>
    '${sha256.convert(utf8.encode(jsonEncode(fields)))}@study-alarm.local';

String exportStudyCalendar(
  StudyData data,
  DateTime now, {
  bool lessons = true,
  bool deadlines = true,
}) {
  final rows = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//StudyAlarm//Study calendar//ZH',
  ];
  final stamp = _utc(now);
  final seen = <String>{};
  void event(
    String key,
    String start,
    String title, {
    String? description,
    String? place,
  }) {
    if (!seen.add(key)) return;
    rows.addAll([
      'BEGIN:VEVENT',
      'UID:$key',
      'DTSTAMP:$stamp',
      start,
      'SUMMARY:${_text(title)}',
      if (description != null) 'DESCRIPTION:${_text(description)}',
      if (place != null && place.isNotEmpty) 'LOCATION:${_text(place)}',
      'END:VEVENT',
    ]);
  }

  if ((lessons, data.timetable) case (true, final table?)) {
    for (final week in table.weeks.values) {
      for (final lesson in week.lessons) {
        if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(lesson.date)) continue;
        final date = DateTime.tryParse(lesson.date);
        if (date == null || _date(date) != lesson.date.replaceAll('-', '')) {
          continue;
        }
        final period = '第 ${lesson.periods.join('、')} 节';
        event(
          _uid([
            'lesson',
            table.term,
            lesson.sourceId,
            lesson.courseId,
            lesson.date,
            lesson.periods,
          ]),
          'DTSTART;VALUE=DATE:${_date(date)}',
          '${lesson.title}（$period）',
          place: lesson.room,
          description: [
            period,
            if (lesson.teacher.isNotEmpty) lesson.teacher,
          ].join(' · '),
        );
      }
    }
  }
  if (deadlines) {
    for (final item in data.work.values) {
      final due = data.reminderDeadline(item, now);
      if (due == null) continue;
      final dateOnly = item.due == null && item.site == Site.chaoxing;
      event(
        _uid(['deadline', item.key]),
        dateOnly
            ? 'DTSTART;VALUE=DATE:${_date(chinaTime(due).subtract(const Duration(days: 1)))}'
            : 'DTSTART:${_utc(due)}',
        '${item.title} · 截止',
        description: '${item.site.title} · ${item.course}',
      );
    }
  }
  return '${[...rows, 'END:VCALENDAR'].map(_fold).join('\r\n')}\r\n';
}

Map<String, Object?> extensionSnapshot(StudyData data, DateTime now) => {
  'format': 'StudyAlarm.extension-snapshot',
  'version': 1,
  'generated': now.millisecondsSinceEpoch,
  'tasks': [
    for (final work in data.work.values)
      if (!work.full && (work.needsAttention || work.needsStatusCheck))
        if (data.reminderDeadline(work, now) case final due?
            when due.isAfter(now))
          {
            'site': work.site.name,
            'title': work.title,
            'state': work.below
                ? 'below'
                : work.state == WorkState.inProgress
                ? 'in_progress'
                : work.state.name,
            'due': due.millisecondsSinceEpoch,
          },
  ],
};
