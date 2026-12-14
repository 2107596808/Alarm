
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:study_alarm/main.dart' as app;
import 'package:study_alarm/worksheet_flow.dart';
import 'package:study_alarm/worksheet.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('U校园只读目录抽样', (t) async {
    await app.main();
    await t.pump();
    final dynamic home = t.state(find.byType(app.StudyHome));
    Future<void> tick() => t.pump(const Duration(milliseconds: 500));
    for (var i = 0; i < 40 && !home.ready; i++) {
      await tick();
    }
    final groups = <String, List<dynamic>>{};
    for (final dynamic w in home.data.catalog.values) {
      final parts = (w.course as String).split(' · ');
      if (parts.length < 4 || !parts.first.contains('视听说教程2')) continue;
      groups
          .putIfAbsent(
            [parts[1], ...parts.skip(parts.length - 2)].join(' · '),
            () => [],
          )
          .add(w);
    }
    final samples = <dynamic>[];
    for (final g in groups.entries) {
      final unit = int.parse(g.key.split(' · ').first.split(' ').last);
      final list = g.value..sort((a, b) => a.title.compareTo(b.title) as int);
      if (g.key.endsWith('Further speaking')) {
        samples.addAll(list);
      } else {
        samples.add(list[(unit - 1) % list.length]);
      }
    }
    expect(samples.length, 59);
    final targets = samples
        .where(
          (w) => w.course.endsWith('Further speaking') && w.title == 'Task 2',
        )
        .toList();
    expect(targets.length, 6);
    for (final task in targets) {
      final nav = Navigator.of(t.element(find.byType(app.StudyHome)));
      final done = home.openCatalogWork(task) as Future<void>;
      final oral = find.byType(WorksheetRecordingView);
      final normal = find.byType(WorksheetView);
      await tick();
      for (
        var i = 0;
        i < 36 && oral.evaluate().isEmpty && normal.evaluate().isEmpty;
        i++
      ) {
        await tick();
      }
      await tick();
      expect(oral, findsOneWidget);
      if (oral.evaluate().isNotEmpty) {
        final view = t.widget<WorksheetRecordingView>(oral);
        final page = view.page;
        expect(page.recordingTickets, contains('questionAudio:0'));
        expect(page.supports(WorksheetAction.next), isTrue);
        expect(view.busy || view.stale, isFalse);
        {
          view.onWorksheetAction(WorksheetAction.next);
          for (var j = 0; j < 16; j++) {
            await tick();
            if (oral.evaluate().isNotEmpty &&
                t.widget<WorksheetRecordingView>(oral).page.version !=
                    page.version) {
              break;
            }
          }
          final second = t.widget<WorksheetRecordingView>(oral).page;
          expect(second.version, isNot(page.version));
          expect(second.supports(WorksheetAction.previous), isTrue);
          expect(second.recordingTickets, contains('questionAudio:0'));
        }
      }
      if (nav.canPop()) nav.pop();
      await tick();
      await tick();
      await done.timeout(const Duration(seconds: 15));
    }
  }, skip: !const bool.fromEnvironment('LIVE_UNIPUS'));
}
