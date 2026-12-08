import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/timetable.dart';

void main() {
  const monday = '2026-11-23';
  const tuesday = '2026-11-24';
  const sunday = '2026-11-29';
  final now = DateTime.utc(2026, 11, 28, 18);
  final table = Timetable('20261', '2026–2027 第一学期', 12, {
    12: const WeekSchedule(['2026-11-16'], []),
    13: WeekSchedule(
      [monday, tuesday, sunday],
      [
        _lesson('高等数学', monday, [1, 2], room: '教4-203', teacher: '张老师'),
        _lesson('连堂冲突', monday, [2, 3]),
        _lesson('大学英语', tuesday, [1, 3]),
        _lesson('节次未同步', sunday, [13]),
      ],
    ),
  });

  test('内置广工的十二节时间，并区分非连续节次', () {
    expect(lessonPeriodTimes.map((period) => '${period.start}–${period.end}'), [
      '08:30–09:15',
      '09:20–10:05',
      '10:25–11:10',
      '11:15–12:00',
      '13:50–14:35',
      '14:40–15:25',
      '15:30–16:15',
      '16:30–17:15',
      '17:20–18:05',
      '18:30–19:15',
      '19:20–20:05',
      '20:10–20:55',
    ]);
    expect(
      _lesson('填空', monday, [4, 1, 2, 2, 13]).timeLabel,
      '08:30–10:05、11:15–12:00',
    );
  });

  testWidgets('可用高度不足时压缩行高，十二节课一屏放下', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimetablePage(
            timetable: table,
            selectedWeek: 13,
            onWeekChanged: (_) {},
            now: now,
            desktop: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Every period's start/end pair renders as one two-line label, so all twelve
    // periods must be laid out without any vertical scrolling.
    for (final (index, period) in lessonPeriodTimes.indexed) {
      expect(
        find.text('${period.start}\n${period.end}'),
        findsOneWidget,
        reason: '第 ${index + 1} 节时间应在一屏内可见',
      );
    }

    // The last period must be fully inside the viewport, not clipped.
    final last = find.text(
      '${lessonPeriodTimes.last.start}\n${lessonPeriodTimes.last.end}',
    );
    final box = tester.getRect(last);
    expect(box.bottom, lessThanOrEqualTo(620));
  });

  for (final width in [320.0, 1080.0]) {
    testWidgets('$width 宽度下显示七天、跨节色块、冲突课和周切换', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      int? week;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => TimetablePage(
                timetable: table,
                selectedWeek: week,
                onWeekChanged: (value) => setState(() => week = value),
                now: now,
                desktop: width >= 800,
              ),
            ),
          ),
        ),
      );
      expect(find.text('第 13 周'), findsOneWidget);
      expect(find.bySemanticsLabel('11月29日 星期日 今天'), findsOneWidget);
      expect(find.text('08:30\n09:15'), findsOneWidget);
      expect(find.text('20:10\n20:55'), findsOneWidget);
      expect(find.text('大学英语'), findsNWidgets(2));
      expect(find.text('节次未同步'), findsOneWidget);

      final first = tester.getRect(find.text('高等数学'));
      final second = tester.getRect(find.text('连堂冲突'));
      expect(first.right, lessThanOrEqualTo(second.left));
      await tester.tap(find.text('高等数学'));
      await tester.pumpAndSettle();
      expect(find.text('08:30–10:05'), findsOneWidget);
      expect(find.text('张老师'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('上一周'));
      await tester.pumpAndSettle();
      expect(find.text('第 12 周'), findsOneWidget);
      expect(find.text('本周没有已同步的课程。'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('窄屏课程块中的长教室名称换行且不显示省略号', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const room = '教学四号楼二层 203 智慧教室';
    final longRoomTable = Timetable('20261', '2026–2027 第一学期', 13, {
      13: WeekSchedule(
        [monday],
        [
          _lesson('高等数学', monday, [1, 2], room: room),
        ],
      ),
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimetablePage(
            timetable: longRoomTable,
            selectedWeek: 13,
            onWeekChanged: (_) {},
            now: now,
            desktop: false,
          ),
        ),
      ),
    );

    final roomText = tester.widget<Text>(find.text(room));
    expect(roomText.maxLines, isNull);
    expect(roomText.overflow, TextOverflow.clip);
    expect(roomText.textDirection, isNull);
    final paragraph = tester.renderObject<RenderParagraph>(find.text(room));
    expect(paragraph.size.height, greaterThan(roomText.style!.fontSize! * 1.2));
    expect(tester.takeException(), isNull);
  });
}

Lesson _lesson(
  String title,
  String date,
  List<int> periods, {
  String room = '',
  String teacher = '',
}) => Lesson(
  sourceId: title,
  courseId: title,
  title: title,
  date: date,
  periods: periods,
  room: room,
  teacher: teacher,
);
