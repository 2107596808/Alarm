import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'lesson_agenda.dart';
import 'study.dart';
import 'study_ui.dart';

const classLeadOptions = [0, 5, 10, 15, 20, 30, 45, 60];

class ReminderPreferences {
  const ReminderPreferences({
    this.enabled = false,
    this.leadHours = 24,
    this.repeat = false,
    this.quiet = true,
    this.quietStart = 22,
    this.quietEnd = 8,
    this.backgroundSync = false,
    this.classLeadMinutes = 0,
    this.classroomActivities = false,
  });

  final bool enabled, repeat, quiet, backgroundSync, classroomActivities;
  final int leadHours, quietStart, quietEnd, classLeadMinutes;
  bool get sendsNotifications =>
      enabled || classLeadMinutes > 0 || classroomActivities;

  factory ReminderPreferences.fromJson(Object? value) {
    if (value is! Map) return const ReminderPreferences();
    int hour(String key, int fallback) => switch (value[key]) {
      final int hour when hour >= 0 && hour < 24 => hour,
      _ => fallback,
    };
    return ReminderPreferences(
      enabled: value['enabled'] == true,
      leadHours: switch (value['leadHours']) {
        final int lead when lead >= 1 && lead <= 168 => lead,
        _ => 24,
      },
      repeat: value['repeat'] == true,
      quiet: value['quiet'] != false,
      quietStart: hour('quietStart', 22),
      quietEnd: hour('quietEnd', 8),
      backgroundSync: value['backgroundSync'] == true,
      classroomActivities: value['classroomActivities'] == true,
      classLeadMinutes: switch (value['classLeadMinutes']) {
        final int lead when classLeadOptions.contains(lead) => lead,
        _ => 0,
      },
    );
  }

  Map<String, Object> toJson() => {
    'enabled': enabled,
    'leadHours': leadHours,
    'repeat': repeat,
    'quiet': quiet,
    'quietStart': quietStart,
    'quietEnd': quietEnd,
    'backgroundSync': backgroundSync,
    'classLeadMinutes': classLeadMinutes,
    'classroomActivities': classroomActivities,
  };

  DateTime afterQuiet(DateTime when) {
    if (!quiet || quietStart == quietEnd) return when;
    final time = chinaTime(when);
    final overnight = quietStart > quietEnd;
    if (overnight
        ? time.hour < quietEnd || time.hour >= quietStart
        : time.hour >= quietStart && time.hour < quietEnd) {
      return DateTime.utc(
        time.year,
        time.month,
        time.day + (overnight && time.hour >= quietStart ? 1 : 0),
        quietEnd - 8,
      );
    }
    return when;
  }
}

typedef ReminderEvent = ({
  String id,
  String title,
  int when,
  int expires,
  bool course,
  bool activity,
});

List<ReminderEvent> planReminders(
  StudyData data,
  ReminderPreferences preferences,
  DateTime now,
) {
  final events = <ReminderEvent>[];
  for (final work in preferences.enabled ? data.work.values : const <Work>[]) {
    if (work.full || !(work.needsAttention || work.needsStatusCheck)) continue;
    final due = data.reminderDeadline(work, now);
    if (due == null || !due.isAfter(now)) continue;
    final dateOnly = work.due == null && work.site == Site.chaoxing;
    final lead = Duration(hours: dateOnly ? 24 : preferences.leadHours);
    final schedules = {
      'first': due.subtract(lead),
      if (preferences.repeat && lead.inHours > 1)
        'repeat': due.subtract(const Duration(hours: 1)),
    };
    final future = schedules.values.where((value) => value.isAfter(now));
    final recentlyDue = schedules.entries
        .where((entry) => !entry.value.isAfter(now))
        .lastOrNull;
    final plannedTimes = <int>{};
    for (final entry in schedules.entries) {
      if (entry.value.isBefore(now) && entry.key != recentlyDue?.key) continue;
      final base = entry.value.isBefore(now) ? now : entry.value;
      final adjusted = preferences.afterQuiet(base);
      if (!adjusted.isBefore(due)) continue;
      if (entry.key == recentlyDue?.key &&
          future.any(
            (value) => !preferences.afterQuiet(value).isAfter(adjusted),
          )) {
        continue;
      }
      if (!plannedTimes.add(adjusted.millisecondsSinceEpoch)) continue;
      final id = sha256
          .convert(
            utf8.encode(
              '${work.key}\n${due.millisecondsSinceEpoch}\n${entry.key}',
            ),
          )
          .toString();
      final title = work.title.characters.take(120).toString();
      events.add((
        id: id,
        title: '$title · ${work.needsStatusCheck ? '状态待确认' : work.status}',
        when: adjusted.millisecondsSinceEpoch,
        expires: due.millisecondsSinceEpoch,
        course: false,
        activity: false,
      ));
    }
  }
  events.sort((left, right) => left.when.compareTo(right.when));
  final courses = <ReminderEvent>[];
  if (preferences.classLeadMinutes > 0) {
    final agenda = LessonAgenda(data.timetable, now);
    final lead = Duration(minutes: preferences.classLeadMinutes);
    for (final item in agenda.occurrences) {
      final trigger = item.start.subtract(lead);
      if (!item.start.isAfter(now)) continue;
      final adjusted = preferences.afterQuiet(
        trigger.isAfter(now) ? trigger : now,
      );
      if (!adjusted.isBefore(item.start)) continue;
      final lesson = item.lesson;
      final id = sha256
          .convert(
            utf8.encode(
              jsonEncode([
                'course',
                data.timetable?.term,
                lesson.courseId,
                lesson.title,
                lesson.room,
                item.start.millisecondsSinceEpoch,
              ]),
            ),
          )
          .toString();
      final title = lesson.title.characters.take(80);
      final room = lesson.room.characters.take(60);
      courses.add((
        id: id,
        title:
            '$title · ${item.timeLabel.split('–').first}${room.isEmpty ? '' : ' · $room'}',
        when: adjusted.millisecondsSinceEpoch,
        expires: item.start.millisecondsSinceEpoch,
        course: true,
        activity: false,
      ));
    }
  }
  final activities = <ReminderEvent>[];
  if (preferences.classroomActivities) {
    for (final notice in data.notices) {
      if (notice.activityPage == null) continue;
      final selected = data.coursesFor(Site.chaoxing);
      if (selected.isNotEmpty &&
          !selected.contains(notice.detail.split(' · ').first.trim())) {
        continue;
      }
      final freshUntil = notice.created.add(const Duration(minutes: 5));
      final end = notice.activityEnd;
      final expires = end != null && end.isBefore(freshUntil)
          ? end
          : freshUntil;
      final when = preferences.afterQuiet(notice.created);
      if (!expires.isAfter(now) || !when.isBefore(expires)) continue;
      activities.add((
        id: sha256
            .convert(
              utf8.encode('${notice.id}\n${notice.created.toIso8601String()}'),
            )
            .toString(),
        title: '${notice.detail} · ${notice.title}'.characters
            .take(140)
            .toString(),
        when: when.millisecondsSinceEpoch,
        expires: expires.millisecondsSinceEpoch,
        course: false,
        activity: true,
      ));
    }
  }
  return [...activities.take(50), ...events.take(300), ...courses.take(800)]
    ..sort((left, right) => left.when.compareTo(right.when));
}

String androidReminderPayload(
  StudyData data,
  ReminderPreferences preferences,
  DateTime now,
) {
  final agenda = LessonAgenda(data.timetable, now);
  final titles =
      data.timetable?.weeks.values
          .expand((week) => week.lessons.map((lesson) => lesson.title))
          .toSet()
          .toList() ??
      const <String>[];
  titles.sort();
  return jsonEncode({
    'days': agenda.days.toList()..sort(),
    'lessons': [
      for (final item in agenda.occurrences.take(800))
        {
          'date': item.lesson.date,
          'start': item.start.millisecondsSinceEpoch,
          'end': item.end.millisecondsSinceEpoch,
          'time': item.timeLabel,
          'title': item.lesson.title.characters.take(80).toString(),
          'room': item.lesson.room.characters.take(60).toString(),
          'color': StudyCourseColors.indexOfTitle(item.lesson.title, titles),
        },
    ],
    'quietStart': preferences.quiet
        ? preferences.quietStart
        : preferences.quietEnd,
    'quietEnd': preferences.quietEnd,
    'events': [
      for (final event in planReminders(data, preferences, now))
        {
          'id': event.id,
          'title': event.title,
          'when': event.when,
          'expires': event.expires,
          if (event.course) 'course': true,
          if (event.activity) 'activity': true,
        },
    ],
  });
}

String _displayLesson(LessonOccurrence item) => [
  item.lesson.title,
  if (item.lesson.room.isNotEmpty) item.lesson.room,
].join(' · ');

Map<String, String> windowsTimetableWidget(LessonAgenda agenda, DateTime now) {
  final today = agenda.today(now).toList();
  final focus = agenda.currentOrNext(now);
  final date = chinaTime(now);
  return {
    'heading': '${date.month}月${date.day}日 · ${today.length} 门次',
    'focus': focus == null
        ? '暂无后续已同步课程'
        : '${focus.start.isAfter(now) ? '下一节' : '上课中'} · '
              '${formatChina(focus.start)}\n${_displayLesson(focus)}',
    'lessons': today.isEmpty
        ? (agenda.days.contains(chinaDateKey(now)) ? '今天没有课程' : '今日课表尚未同步')
        : [
            for (final item in today.take(5))
              '${item.timeLabel}  ${_displayLesson(item)}',
            if (today.length > 5) '还有 ${today.length - 5} 门次，打开课表查看',
          ].join('\n'),
  };
}

class SystemReminders {
  SystemReminders(this.store);

  final StudyStore store;
  static const _channel = MethodChannel('study_alarm/reminders');
  Timer? _timer;
  bool _disposed = false;
  final _sent = <String, int>{};
  Future<void> _pending = Future.value();
  bool _listening = false;

  Future<ReminderPreferences> load() async =>
      ReminderPreferences.fromJson(await store.readLocalSettings('reminders'));

  Future<bool> requestPermission() async =>
      !Platform.isAndroid ||
      await _channel.invokeMethod<bool>('requestPermission') == true;

  Future<void> tray() => _channel.invokeMethod<void>('tray');

  Future<bool> addAndroidWidget(String type) async =>
      await _channel.invokeMethod<bool>('pinWidget', type) == true;

  Future<void> showWindowsWidget() => _channel.invokeMethod<void>('showWidget');

  Future<bool> exactAlarmAllowed() async =>
      await _channel.invokeMethod<bool>('exactAlarmAllowed') == true;

  Future<void> openExactAlarmSettings() =>
      _channel.invokeMethod<void>('openExactAlarmSettings');

  void listenForTimetable(VoidCallback open) {
    _listening = true;
    Future<void> takeLaunch() async {
      if (await _channel.invokeMethod<bool>('takeTimetableLaunch') == true &&
          !_disposed) {
        open();
      }
    }

    _channel.setMethodCallHandler((call) async {
      if (_disposed || call.method != 'openTimetable') return;
      if (Platform.isAndroid) {
        await takeLaunch();
      } else {
        open();
      }
    });
    if (Platform.isAndroid) unawaited(takeLaunch().catchError((Object _) {}));
  }

  Future<void> refresh(StudyData data) {
    final next = _pending.then((_) async {
      if (_disposed) return;
      final preferences = await load();
      if (_disposed) return;
      final now = DateTime.now();
      if (Platform.isAndroid) {
        await _channel.invokeMethod<void>(
          'schedule',
          androidReminderPayload(data, preferences, now),
        );
      } else if (Platform.isWindows) {
        final agenda = LessonAgenda(data.timetable, now);
        await _channel.invokeMethod<void>(
          'widgetData',
          windowsTimetableWidget(agenda, now),
        );
        final events = planReminders(data, preferences, now);
        _timer?.cancel();
        final epoch = now.millisecondsSinceEpoch;
        _sent.removeWhere((_, expires) => expires <= epoch);
        final waiting = events
            .where((event) => !_sent.containsKey(event.id))
            .toList();
        final due = waiting.where((event) => event.when <= epoch).toList();
        if (due.isNotEmpty) {
          final courses = due.where((event) => event.course).length;
          final activities = due.where((event) => event.activity).length;
          final tasks = due.length - courses - activities;
          final text = due.length == 1
              ? '${due.single.activity
                    ? '课堂活动'
                    : due.single.course
                    ? '上课提醒'
                    : '截止提醒'}：${due.single.title}'
              : [
                  if (activities > 0) '$activities 项课堂活动进行中',
                  if (courses > 0) '$courses 门次即将上课',
                  if (tasks > 0) '$tasks 项作业临期',
                ].join(' · ');
          try {
            await _channel.invokeMethod<void>('notify', {
              'text': text,
              'course': courses > 0 && activities == 0,
            });
            for (final event in due) {
              _sent[event.id] = event.expires;
            }
          } on PlatformException {
            if (!_disposed) {
              _timer = Timer(
                const Duration(minutes: 1),
                () => unawaited(refresh(data)),
              );
            }
            return;
          }
        }
        final nextEvent = waiting
            .where((event) => event.when > epoch)
            .firstOrNull;
        final nextChange = agenda.nextChange(now);
        final nextTime = nextEvent == null
            ? nextChange
            : DateTime.fromMillisecondsSinceEpoch(nextEvent.when);
        final duration = (nextTime.isBefore(nextChange) ? nextTime : nextChange)
            .difference(now);
        if (!_disposed) {
          _timer = Timer(duration, () => unawaited(refresh(data)));
        }
      }
    });
    _pending = next.then((_) {}, onError: (Object _) {});
    return _pending;
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    if (_listening) {
      _channel.setMethodCallHandler(null);
    }
  }
}

Future<void> editSystemReminders(
  BuildContext context,
  SystemReminders reminders,
) async {
  final previous = await reminders.load();
  if (!context.mounted) return;
  final form = GlobalKey<FormState>();
  var enabled = previous.enabled;
  var repeat = previous.repeat;
  var quiet = previous.quiet;
  var background = previous.backgroundSync;
  var classroomActivities = previous.classroomActivities;
  var lead = previous.leadHours;
  var classLead = previous.classLeadMinutes;
  var start = previous.quietStart;
  var end = previous.quietEnd;
  final selected = await showDialog<ReminderPreferences>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('系统提醒'),
        scrollable: true,
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                initialValue: classLead,
                decoration: const InputDecoration(labelText: '上课通知'),
                items: [
                  for (final minutes in classLeadOptions)
                    DropdownMenuItem(
                      value: minutes,
                      child: Text(minutes == 0 ? '不提醒' : '提前 $minutes 分钟'),
                    ),
                ],
                onChanged: (value) => setState(() => classLead = value ?? 0),
              ),
              if (Platform.isAndroid && classLead > 0)
                TextButton(
                  onPressed: () async {
                    try {
                      if (!await reminders.exactAlarmAllowed()) {
                        await reminders.openExactAlarmSettings();
                      } else if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('系统已允许准时提醒。')),
                        );
                      }
                    } on PlatformException {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('请在系统设置中检查「闹钟和提醒」权限。')),
                        );
                      }
                    }
                  },
                  child: const Text('检查准时提醒权限'),
                ),
              SwitchListTile(
                title: const Text('截止时间系统通知'),
                value: enabled,
                onChanged: (value) => setState(() => enabled = value),
              ),
              SwitchListTile(
                title: const Text('超星课堂活动系统通知'),
                subtitle: const Text('同步发现进行中的抢答、签到或随堂练习时提醒'),
                value: classroomActivities,
                onChanged: (value) =>
                    setState(() => classroomActivities = value),
              ),
              TextFormField(
                initialValue: '$lead',
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '提前小时（1–168）'),
                validator: (value) {
                  final hours = int.tryParse(value ?? '');
                  return hours == null || hours < 1 || hours > 168
                      ? '请输入 1 至 168'
                      : null;
                },
                onSaved: (value) => lead = int.parse(value!),
              ),
              SwitchListTile(
                title: const Text('截止前 1 小时再提醒'),
                value: repeat,
                onChanged: (value) => setState(() => repeat = value),
              ),
              SwitchListTile(
                title: const Text('免打扰（北京时间）'),
                value: quiet,
                onChanged: (value) => setState(() => quiet = value),
              ),
              if (quiet)
                Row(
                  children: [
                    Expanded(
                      child: _QuietHour(
                        label: '开始',
                        value: start,
                        onChanged: (value) => setState(() => start = value),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _QuietHour(
                        label: '结束',
                        value: end,
                        onChanged: (value) => setState(() => end = value),
                      ),
                    ),
                  ],
                ),
              SwitchListTile(
                title: const Text('应用驻留时定期同步'),
                value: background,
                onChanged: (value) => setState(() => background = value),
              ),
              InlineStatus(
                Platform.isAndroid
                    ? '允许「闹钟和提醒」可提高上课通知的准时性。无权限时仍会尝试提醒，但可能受系统省电影响。'
                    : '退出应用会停止通知和同步。可在「设置 → 数据与备份」中收起到托盘。',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              form.currentState!.save();
              Navigator.pop(
                context,
                ReminderPreferences(
                  enabled: enabled,
                  leadHours: lead,
                  quiet: quiet,
                  repeat: repeat,
                  quietStart: start,
                  quietEnd: end,
                  backgroundSync: background,
                  classLeadMinutes: classLead,
                  classroomActivities: classroomActivities,
                ),
              );
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  if (selected == null || !context.mounted) return;
  if (selected.sendsNotifications && !await reminders.requestPermission()) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('未获得系统通知权限，原设置未改变。')));
    }
    return;
  }
  await reminders.store.saveLocalSettings('reminders', selected.toJson());
}

class _QuietHour extends StatelessWidget {
  const _QuietHour({
    required this.label,
    required this.value,
    required this.onChanged,
  });
  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<int>(
        value: value,
        isExpanded: true,
        items: [
          for (var hour = 0; hour < 24; hour++)
            DropdownMenuItem(
              value: hour,
              child: Text('${hour.toString().padLeft(2, '0')}:00'),
            ),
        ],
        onChanged: (value) {
          if (value != null) onChanged(value);
        },
      ),
    ),
  );
}
