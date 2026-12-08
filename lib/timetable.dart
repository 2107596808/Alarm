import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'study.dart';
import 'study_ui.dart';

const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

class TimetablePage extends StatelessWidget {
  const TimetablePage({
    super.key,
    required this.timetable,
    required this.selectedWeek,
    required this.onWeekChanged,
    required this.now,
    required this.desktop,
    this.onNotifications,
    this.onDesktopWidget,
  });

  final Timetable timetable;
  final int? selectedWeek;
  final ValueChanged<int> onWeekChanged;
  final DateTime now;
  final bool desktop;
  final VoidCallback? onNotifications, onDesktopWidget;

  @override
  Widget build(BuildContext context) {
    final weeks = timetable.weeks.keys.toList()..sort();
    final current = timetable.weekOn(now);
    final defaultWeek =
        current ??
        (timetable.weeks.containsKey(timetable.currentWeek)
            ? timetable.currentWeek
            : weeks.first);
    final week = weeks.contains(selectedWeek) ? selectedWeek! : defaultWeek;
    final index = weeks.indexOf(week);
    final schedule = timetable.weeks[week]!;
    final today = chinaTime(now);
    final anchor =
        schedule.days.map(DateTime.tryParse).nonNulls.firstOrNull ??
        schedule.lessons
            .map((lesson) => DateTime.tryParse(lesson.date))
            .nonNulls
            .firstOrNull ??
        today;
    final monday = DateTime.utc(
      anchor.year,
      anchor.month,
      anchor.day,
    ).subtract(Duration(days: anchor.weekday - DateTime.monday));
    final dates = List.generate(7, (day) => monday.add(Duration(days: day)));
    final titles =
        timetable.weeks.values
            .expand(
              (schedule) => schedule.lessons.map((lesson) => lesson.title),
            )
            .toSet()
            .toList()
          ..sort();
    final colorsByTitle = {
      for (final title in titles)
        title: StudyCourseColors.indexOfTitle(title, titles),
    };
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: desktop ? StudySpace.xl : StudySpace.sm,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: StudyWidth.wide),
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  StudySpace.xs,
                  desktop ? StudySpace.md : StudySpace.xs,
                  StudySpace.xs,
                  StudySpace.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        timetable.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    IconButton(
                      tooltip: '上一周',
                      onPressed: index > 0
                          ? () => onWeekChanged(weeks[index - 1])
                          : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    PopupMenuButton<int>(
                      tooltip: '选择教学周',
                      initialValue: week,
                      onSelected: onWeekChanged,
                      itemBuilder: (context) => [
                        for (final value in weeks)
                          PopupMenuItem(
                            value: value,
                            child: Text(
                              '第 $value 周${value == current ? ' · 本周' : ''}',
                            ),
                          ),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: StudySpace.xs,
                          vertical: StudySpace.sm,
                        ),
                        child: Row(
                          children: [
                            Text(
                              '第 $week 周',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const Icon(Icons.arrow_drop_down, size: 18),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '下一周',
                      onPressed: index < weeks.length - 1
                          ? () => onWeekChanged(weeks[index + 1])
                          : null,
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                    if (onNotifications != null || onDesktopWidget != null)
                      PopupMenuButton<VoidCallback>(
                        tooltip: '课表工具',
                        onSelected: (action) => action(),
                        itemBuilder: (_) => [
                          if (onNotifications case final action?)
                            PopupMenuItem(
                              value: action,
                              child: const Text('上课通知'),
                            ),
                          if (onDesktopWidget case final action?)
                            PopupMenuItem(
                              value: action,
                              child: const Text('桌面小组件'),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Card(
                  margin: const EdgeInsets.only(bottom: StudySpace.sm),
                  elevation: 0,
                  clipBehavior: Clip.antiAlias,
                  color: colors.surfaceContainerLowest,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(StudyRadius.card),
                    side: BorderSide(color: colors.outlineVariant),
                  ),
                  child: _WeekGrid(
                    key: ValueKey((timetable.term, week)),
                    dates: dates,
                    today: _dateKey(today),
                    lessons: schedule.lessons,
                    colorsByTitle: colorsByTitle,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _dateKey(DateTime date) => date.toIso8601String().substring(0, 10);

typedef _Block = ({Lesson lesson, int start, int end});
typedef _Placement = ({_Block block, int lane, int lanes});

Iterable<_Placement> _placeDay(List<_Block> blocks) sync* {
  blocks.sort((left, right) => left.start.compareTo(right.start));
  var offset = 0;
  while (offset < blocks.length) {
    var limit = offset + 1;
    var last = blocks[offset].end;
    while (limit < blocks.length && blocks[limit].start <= last) {
      last = math.max(last, blocks[limit++].end);
    }
    final laneEnds = <int>[];
    final group = <({_Block block, int lane})>[];
    for (final block in blocks.getRange(offset, limit)) {
      final lane = laneEnds.indexWhere((end) => end < block.start);
      if (lane == -1) {
        group.add((block: block, lane: laneEnds.length));
        laneEnds.add(block.end);
      } else {
        group.add((block: block, lane: lane));
        laneEnds[lane] = block.end;
      }
    }
    for (final item in group) {
      yield (block: item.block, lane: item.lane, lanes: laneEnds.length);
    }
    offset = limit;
  }
}

class _WeekGrid extends StatelessWidget {
  const _WeekGrid({
    super.key,
    required this.dates,
    required this.today,
    required this.lessons,
    required this.colorsByTitle,
  });

  final List<DateTime> dates;
  final String today;
  final List<Lesson> lessons;
  final Map<String, int> colorsByTitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(11) / 11;
    final dateKeys = dates.map(_dateKey).toList();
    final todayIndex = dateKeys.indexOf(today);
    final byDay = List.generate(7, (_) => <_Block>[]);
    final unplaced = <Lesson>[];
    for (final lesson in lessons) {
      final day = dateKeys.indexOf(lesson.date);
      if (day < 0 ||
          lesson.periods.isEmpty ||
          lesson.periods.any((period) => !hasLessonPeriodTime(period))) {
        unplaced.add(lesson);
      }
      if (day >= 0) {
        byDay[day].addAll([
          for (final block in lessonPeriodBlocks(lesson.periods))
            (lesson: lesson, start: block.start, end: block.end),
        ]);
      }
    }

    return LayoutBuilder(
      builder: (context, box) {
        final roomy = box.maxWidth >= 660;
        final axis = (roomy ? 64 : 40) * scale;
        // Fit all periods on one screen: size each row from the height that is
        // actually available, never exceeding the comfortable default.
        final headerHeight = 51 * scale;
        final periods = lessonPeriodTimes.length;
        final available = box.maxHeight.isFinite
            ? (box.maxHeight - headerHeight) / periods
            : double.infinity;
        final row = math.min(
          (roomy ? 62 : 53) * scale,
          available.isFinite
              ? math.max(available, 30 * scale)
              : double.infinity,
        );
        final width = math.max(box.maxWidth, axis + 7 * 36 * scale);
        final dayWidth = (width - axis) / 7;
        final line = colors.outlineVariant.withValues(alpha: 0.46);
        final highlight = colors.primary.withValues(alpha: 0.055);
        final header = Container(
          height: headerHeight,
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: colors.outlineVariant)),
          ),
          child: Row(
            children: [
              SizedBox(
                width: axis,
                child: Text(
                  '${dates.first.month}月',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall,
                ),
              ),
              for (final (day, date) in dates.indexed)
                SizedBox(
                  width: dayWidth,
                  child: Semantics(
                    container: true,
                    label:
                        '${date.month}月${date.day}日 星期${_weekdays[day]}'
                        '${day == todayIndex ? ' 今天' : ''}',
                    excludeSemantics: true,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: day == todayIndex
                            ? colors.primaryContainer
                            : null,
                        borderRadius: BorderRadius.circular(StudyRadius.chip),
                      ),
                      child: Center(
                        child: Text(
                          '${roomy ? '周' : ''}${_weekdays[day]}\n'
                          '${date.day == 1 ? '${date.month}/' : ''}${date.day}',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelMedium?.copyWith(
                            height: 1.35,
                            color: day == todayIndex
                                ? colors.onPrimaryContainer
                                : colors.onSurfaceVariant,
                            fontWeight: day == todayIndex
                                ? FontWeight.w800
                                : FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
        final grid = SizedBox(
          height: row * lessonPeriodTimes.length,
          child: Stack(
            children: [
              if (todayIndex >= 0)
                Positioned(
                  left: axis + dayWidth * todayIndex,
                  top: 0,
                  bottom: 0,
                  width: dayWidth,
                  child: ColoredBox(color: highlight),
                ),
              Row(
                children: [
                  SizedBox(width: axis),
                  for (var day = 0; day < 7; day++)
                    SizedBox(
                      width: dayWidth,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(left: BorderSide(color: line)),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                ],
              ),
              Column(
                children: [
                  for (final (index, slot) in lessonPeriodTimes.indexed)
                    Container(
                      width: width,
                      height: row,
                      decoration: BoxDecoration(
                        border: Border(
                          top: index == 4 || index == 9
                              ? BorderSide(color: colors.outlineVariant)
                              : BorderSide.none,
                          bottom: BorderSide(color: line),
                        ),
                      ),
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: axis,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (row >= 34 * scale)
                              Text(
                                '${index + 1}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '${slot.start}\n${slot.end}',
                                  softWrap: false,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: colors.onSurfaceVariant,
                                    fontSize: roomy ? 11 : 9.5,
                                    height: 1.12,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              for (final (day, blocks) in byDay.indexed)
                for (final item in _placeDay(blocks))
                  Positioned(
                    left: axis + dayWidth * (day + item.lane / item.lanes),
                    width: dayWidth / item.lanes,
                    top: row * (item.block.start - 1),
                    height: row * (item.block.end - item.block.start + 1),
                    child: _CourseBlock(
                      lesson: item.block.lesson,
                      colorIndex: colorsByTitle[item.block.lesson.title]!,
                    ),
                  ),
            ],
          ),
        );
        final contents = SizedBox(
          width: width,
          height: box.maxHeight,
          child: Column(
            children: [
              header,
              Expanded(
                child: SingleChildScrollView(
                  primary: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (lessons.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(StudySpace.md),
                          child: Text('本周没有已同步的课程。'),
                        ),
                      grid,
                      if (unplaced.isNotEmpty) ...[
                        const Padding(
                          padding: EdgeInsets.fromLTRB(
                            StudySpace.md,
                            StudySpace.md,
                            StudySpace.md,
                            StudySpace.xs,
                          ),
                          child: Text('日期或节次待确认'),
                        ),
                        for (final lesson in unplaced)
                          ListTile(
                            title: Text(lesson.title),
                            subtitle: Text(lesson.slot),
                            onTap: () => _showLesson(context, lesson),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
        return width > box.maxWidth
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: contents,
              )
            : contents;
      },
    );
  }
}

class _CourseBlock extends StatelessWidget {
  const _CourseBlock({required this.lesson, required this.colorIndex});

  final Lesson lesson;
  final int colorIndex;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final blockColors = StudyCourseColors.resolve(colorIndex, theme.brightness);
    final textColor = blockColors.foreground;
    final background = blockColors.background;
    return Padding(
      padding: const EdgeInsets.all(StudySpace.xs),
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(StudyRadius.chip),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _showLesson(context, lesson),
          child: LayoutBuilder(
            builder: (context, box) {
              final compact = box.maxWidth < 66;
              // Shrink the type when the fitted rows leave little room, so the
              // title and classroom stay readable on a single screen.
              final short = box.maxHeight < 52;
              final font = short
                  ? (compact ? 9.5 : 11.0)
                  : (compact ? 10.5 : 13.0);
              final room = lesson.room.isNotEmpty && box.maxWidth >= 28;
              final scaler = MediaQuery.textScalerOf(context);
              final roomHeight = room ? scaler.scale(font - 1) * 1.2 + 3 : 0;
              final lines =
                  ((box.maxHeight - 8 - roomHeight) /
                          (scaler.scale(font) * 1.16))
                      .floor()
                      .clamp(1, compact ? 5 : 4);
              return Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? StudySpace.xs : StudySpace.sm,
                  vertical: StudySpace.xs,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        lesson.title,
                        maxLines: lines,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: textColor,
                          fontSize: font,
                          height: 1.16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (room)
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.only(top: StudySpace.xs),
                          child: Text(
                            lesson.room,
                            overflow: TextOverflow.clip,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: textColor.withValues(alpha: 0.8),
                              fontSize: font - 1,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

void _showLesson(BuildContext context, Lesson lesson) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(lesson.title),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(lesson.date),
          if (lesson.periods.isNotEmpty)
            Text('第 ${lesson.periods.join('、')} 节'),
          if (lesson.timeLabel.isNotEmpty) Text(lesson.timeLabel),
          if (lesson.room.isNotEmpty) Text(lesson.room),
          if (lesson.teacher.isNotEmpty) Text(lesson.teacher),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
