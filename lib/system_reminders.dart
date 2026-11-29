import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'study.dart';
import 'study_ui.dart';

class ReminderPreferences {
  const ReminderPreferences({
    this.enabled = false,
    this.leadHours = 24,
    this.repeat = false,
    this.quiet = true,
    this.quietStart = 22,
    this.quietEnd = 8,
    this.backgroundSync = false,
  });

  final bool enabled, repeat, quiet, backgroundSync;
  final int leadHours, quietStart, quietEnd;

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

typedef ReminderEvent = ({String id, String title, int when, int expires});

List<ReminderEvent> planReminders(
  StudyData data,
  ReminderPreferences preferences,
  DateTime now,
) {
  if (!preferences.enabled) return [];
  final events = <ReminderEvent>[];
  for (final work in data.work.values) {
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
      ));
    }
  }
  events.sort((left, right) => left.when.compareTo(right.when));
  return events.take(300).toList();
}

String widgetStudySummary(StudyData data, DateTime now) {
  final day = chinaTime(now).toIso8601String().substring(0, 10);
  final lessons =
      (data.timetable?.weeks.values.expand((week) => week.lessons) ??
              const <Lesson>[])
          .where((lesson) => lesson.date == day)
          .toList()
        ..sort(
          (left, right) => (left.periods.firstOrNull ?? 0).compareTo(
            right.periods.firstOrNull ?? 0,
          ),
        );
  final upcoming = data.work.values
      .where((work) => data.isDueSoon(work, now))
      .length;
  final last = data.synced.values.fold<DateTime?>(
    null,
    (current, value) =>
        current == null || value.isAfter(current) ? value : current,
  );
  return [
    '$day · ${lessons.length} 节课 · $upcoming 项临期',
    ...lessons
        .take(2)
        .map(
          (lesson) =>
              '${lesson.periods.join('、')}节 ${lesson.title.characters.take(24)}',
        ),
    last == null ? '尚未同步' : '快照更新：${formatChina(last)}',
  ].join('\n');
}

String androidReminderPayload(
  StudyData data,
  ReminderPreferences preferences,
  DateTime now,
) => jsonEncode({
  'summary': widgetStudySummary(data, now),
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
      },
  ],
});

class SystemReminders {
  SystemReminders(this.store);

  final StudyStore store;
  static const _channel = MethodChannel('study_alarm/reminders');
  Timer? _timer;
  bool _disposed = false;
  final _sent = <String, int>{};
  Future<void> _pending = Future.value();

  Future<ReminderPreferences> load() async =>
      ReminderPreferences.fromJson(await store.readLocalSettings('reminders'));

  Future<bool> requestPermission() async =>
      !Platform.isAndroid ||
      await _channel.invokeMethod<bool>('requestPermission') == true;

  Future<void> tray() => _channel.invokeMethod<void>('tray');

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
        final events = planReminders(data, preferences, now);
        _timer?.cancel();
        final epoch = now.millisecondsSinceEpoch;
        _sent.removeWhere((_, expires) => expires <= epoch);
        final waiting = events
            .where((event) => !_sent.containsKey(event.id))
            .toList();
        final due = waiting.where((event) => event.when <= epoch).toList();
        if (due.isNotEmpty) {
          await _channel.invokeMethod<void>(
            'notify',
            due.length == 1 ? due.single.title : '${due.length} 项作业临期，打开学习台查看。',
          );
          for (final event in due) {
            _sent[event.id] = event.expires;
          }
        }
        final nextEvent = waiting
            .where((event) => event.when > epoch)
            .firstOrNull;
        final midnight = DateTime.fromMillisecondsSinceEpoch(epoch)
            .toUtc()
            .add(const Duration(hours: 8));
        final nextDay = DateTime.utc(
          midnight.year,
          midnight.month,
          midnight.day + 1,
          -8,
        );
        final nextTime = nextEvent == null
            ? nextDay
            : DateTime.fromMillisecondsSinceEpoch(nextEvent.when);
        final duration = (nextTime.isBefore(nextDay) ? nextTime : nextDay)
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
  var lead = previous.leadHours;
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
              SwitchListTile(
                title: const Text('截止时间系统通知'),
                value: enabled,
                onChanged: (value) => setState(() => enabled = value),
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
                    ? '退出后由系统择机用现有会话刷新。原站需要重新验证时，在应用中处理；省电策略可能延后同步和提醒。'
                    : '退出应用会停止通知和同步。可从数据与工具收起到托盘。',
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
  if (selected.enabled && !await reminders.requestPermission()) {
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
