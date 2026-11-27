import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/materials.dart';
import 'package:study_alarm/question_media_processing.dart';
import 'package:study_alarm/question_media.dart';
import 'package:study_alarm/worksheet.dart';

void main() {
  testWidgets('统一作答随窗宽切换导航，切题和缩放保留草稿', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 720);
    addTearDown(tester.view.reset);
    final drafts = [
      for (var number = 1; number <= 2; number++)
        WorksheetDraft(Blank('$number', '第 $number 题', '题干 $number', 1, 1), {
          'worksheetInstance': 'test-attempt',
        }),
    ];
    var writes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorksheetView(
            drafts: drafts,
            busy: false,
            stale: false,
            onWrite: () => writes++,
            onSource: () {},
            readImages: (_) async => {},
          ),
        ),
      ),
    );
    final editor = find.byType(TextFormField);
    expect(find.text('已答 0 / 2 题'), findsOneWidget);
    await tester.enterText(editor, 'draft');
    await tester.pump();
    expect(find.text('已答 1 / 2 题'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, '2'));
    await tester.pump();
    expect(find.text('题干 2'), findsOneWidget);

    tester.view.physicalSize = const Size(320, 620);
    await tester.pumpAndSettle();
    expect(find.text('题干 2'), findsOneWidget);
    expect(find.text('已答 1 / 2 题'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, '2 / 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, '1'));
    await tester.pumpAndSettle();
    expect(find.text('draft'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '写入原站'));
    expect(writes, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets('统一作答显示题干音视频和文档，保留题目输入', (tester) async {
    final directory = Directory.systemTemp.createTempSync('worksheet-media-');
    addTearDown(() {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    final prepared = PreparedQuestionMedia(directory, null, []);
    final clip = QuestionMedia(
      '音频',
      ['https://example.test/clip.mp3'],
      [],
      'https://example.test/',
    );
    final blank = Blank(
      '1',
      '第 1 题',
      'Listen and answer.',
      1,
      1,
      clips: [clip],
      documents: [
        QuestionDocument(
          '讲稿.pdf',
          'https://example.test/script.pdf',
          'https://example.test/',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorksheetView(
            drafts: [
              WorksheetDraft(blank, {'worksheetInstance': 'media-test'}),
            ],
            busy: false,
            stale: false,
            onWrite: () {},
            onSource: () {},
            readImages: (_) async => {},
            readMedia: (_) async => prepared,
          ),
        ),
      ),
    );
    expect(find.text('题干音视频'), findsOneWidget);
    expect(find.textContaining('讲稿.pdf'), findsOneWidget);
    await tester.ensureVisible(find.text('播放 / 读取'));
    await tester.tap(find.text('播放 / 读取'));
    await tester.pump();
    expect(find.text('Listen and answer.'), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'draft');
    expect(find.text('draft'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
