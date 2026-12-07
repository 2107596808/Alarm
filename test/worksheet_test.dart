import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/materials.dart';
import 'package:study_alarm/question_media_processing.dart';
import 'package:study_alarm/question_media.dart';
import 'package:study_alarm/worksheet.dart';

void main() {
  test('配对题可在原站绑定变化后刷新来源并继续作为草稿', () {
    const options = [
      ChoiceOption('a', 'The library', label: 'A'),
      ChoiceOption('b', 'The station', label: 'B'),
    ];
    Blank blank(String id) => Blank(
      id,
      '配对 $id',
      '把左右两栏配对',
      1,
      2,
      group: 'sequence',
      options: options,
      sequence: true,
      kind: 'single',
    );
    final draft = WorksheetDraft(blank('1'), {
      'worksheetInstance': 'old-page',
      'selection': ['a'],
      'initialOnly': false,
    });
    final current = WorksheetDraft(blank('1'), {
      'worksheetInstance': 'new-page',
      'selection': ['b'],
      'initialOnly': false,
    });

    expect(draft.sameQuestion(current), isTrue);
    expect(draft.sameSource(current), isFalse);
    draft.refreshSource(current);

    expect(draft.sameSource(current), isTrue);
    expect(draft.selection, {'b'});
    expect(draft.changed, isFalse);
    expect(draft.canUseSuggestion, isTrue);
  });

  test('同题干兄弟题按题组和媒体区分，避免草稿串题', () {
    WorksheetDraft draft({required String group, required String media}) =>
        WorksheetDraft(
          Blank(
            '1',
            '第 1 空',
            'Complete the sentence.',
            1,
            1,
            group: group,
            mediaKey: media,
          ),
          {'worksheetInstance': 'attempt'},
        );
    final source = draft(group: 'first', media: 'audio-a');
    expect(
      source.sameStructure(draft(group: 'first', media: 'audio-a')),
      isTrue,
    );
    expect(
      source.sameStructure(draft(group: 'second', media: 'audio-a')),
      isFalse,
    );
    expect(
      source.sameStructure(draft(group: 'first', media: 'audio-b')),
      isFalse,
    );
  });

  test('材料指纹变化时仍按稳定题目身份保留草稿', () {
    Blank blank({required String prompt, required String media}) => Blank(
      'question:311',
      '第 1 题',
      prompt,
      1,
      1,
      mediaKey: media,
      questionId: '311',
      questionSignature: 'question-signature',
      questionStemSignature: 'stem-signature',
      kind: 'single',
      options: const [
        ChoiceOption('a', 'A person', label: 'A'),
        ChoiceOption('b', 'An object', label: 'B'),
      ],
    );
    final original = WorksheetDraft(
      blank(prompt: 'What does Lara refer to?\n配套文档 1', media: 'before'),
      {
        'worksheetInstance': 'attempt',
        'selection': <String>[],
        'initialOnly': false,
        'worksheetContentKey': 'same-attachment',
      },
    );
    final current = WorksheetDraft(
      blank(prompt: 'What does Lara refer to?\n配套文档 2', media: 'after'),
      {
        'worksheetInstance': 'attempt',
        'selection': <String>[],
        'initialOnly': false,
        'worksheetContentKey': 'same-attachment',
      },
    );

    expect(original.sameSource(current), isFalse);
    expect(original.sameStableSource(current), isTrue);
    expect(original.sameOriginalAnswer(current), isTrue);
    original.selection = {'a'};
    expect(original.changed, isTrue);
  });

  testWidgets('统一作答随窗宽切换导航，切题和缩放保留草稿', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 720);
    addTearDown(tester.view.reset);
    final drafts = [
      for (var number = 1; number <= 2; number++)
        WorksheetDraft(
          Blank(
            '$number',
            '第 $number 题',
            '题干 $number',
            1,
            1,
            kind: number == 1 ? 'blank' : 'essay',
          ),
          {'worksheetInstance': 'test-attempt'},
        ),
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
    final longAnswer = find.descendant(
      of: editor,
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(longAnswer).minLines, 4);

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

  testWidgets('题干数字定位输入框，窄屏大字体和键盘弹出时仍可作答', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 720);
    addTearDown(tester.view.reset);
    const prompt = 'I listened to 【第 1 空】.\n【第 2 空】\n【第 1 空】 【第 2 空】';
    final drafts = [
      for (var number = 1; number <= 2; number++)
        WorksheetDraft(
          Blank(
            'blank-$number',
            '第 $number 空',
            prompt,
            number,
            2,
            group: 'listening',
            appendedBlankMarkers: true,
          ),
          {'worksheetInstance': 'test-attempt'},
        ),
    ];
    var submissions = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: WorksheetView(
            drafts: drafts,
            busy: false,
            stale: false,
            onWrite: () {},
            onSubmit: () => submissions++,
            onSource: () {},
            readImages: (_) async => {},
          ),
        ),
      ),
    );

    final firstMarker = find.byTooltip('定位第 1 空');
    final secondMarker = find.byTooltip('定位第 2 空');
    final fields = find.byType(TextFormField);
    final submit = find.widgetWithText(FilledButton, '提交作答');
    expect(find.textContaining('【第'), findsNothing);
    expect(firstMarker, findsOneWidget);
    expect(secondMarker, findsOneWidget);
    expect(
      tester.getTopLeft(fields.first).dy,
      tester.getTopLeft(fields.last).dy,
    );
    await tester.tap(secondMarker);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).last)
          .focusNode
          .hasFocus,
      isTrue,
    );
    await tester.enterText(fields.last, 'a podcast');
    await tester.pump();
    expect(find.text('已答 1 / 2 项'), findsOneWidget);

    tester.view.physicalSize = const Size(320, 620);
    tester.view.viewInsets = const FakeViewPadding(bottom: 380);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(fields.first).dy,
      lessThan(tester.getTopLeft(fields.last).dy),
    );
    expect(find.text('a podcast'), findsOneWidget);
    expect(submit, findsNothing);
    expect(tester.takeException(), isNull);

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(drafts.last.blank.prompt, prompt);
    expect(drafts.last.text, 'a podcast');
    await tester.tap(submit);
    expect(submissions, 1);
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
