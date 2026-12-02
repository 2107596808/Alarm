import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/answer_bank.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/worksheet.dart';
import 'package:study_alarm/worksheet_flow.dart';

import 'answer_bank_fixture.dart';

WorksheetDraft _blank({
  String id = 'first-attempt',
  String prompt = 'Complete the sentence.',
  String existing = '',
}) => WorksheetDraft(Blank(id, '第 1 空', prompt, 1, 1, existing: existing), {
  'worksheetInstance': id,
});

WorksheetFlowPage _page({
  String key = 'quiz',
  String attempt = '1',
  String phase = 'review',
  String grade = 'full',
  String slot = 'quiz-frame',
  String instance = 'review-document',
  String scope = 'test-task',
  bool rejected = false,
}) => WorksheetFlowPage.fromWeb({
  'key': key,
  'phase': phase,
  'attempt': attempt,
  'source': instance,
  'version': '$instance:$phase',
  'tickets': {},
  'quiz': {'quizKey': key, 'slot': slot, 'instance': instance},
  'answerBankGrade': grade,
  'answerBankScope': scope,
  'rejected': rejected,
})!;

void main() {
  test('题库按题干、媒体和选项内容匹配，不受作答实例与选项顺序影响', () {
    WorksheetDraft choice(
      String group,
      List<ChoiceOption> options, {
      List<String> selected = const [],
      String media = 'sound',
    }) => WorksheetDraft(
      Blank(
        '$group:1',
        '第 1 题',
        'Select all that apply.',
        1,
        1,
        group: group,
        options: options,
        kind: 'multiple',
        mediaKey: '$group:0:figure-100x100|$media',
      ),
      {'worksheetInstance': group, 'selection': selected, 'initialOnly': true},
    );
    const first = [
      ChoiceOption('1', 'A word'),
      ChoiceOption('2', 'Another word'),
    ];
    const shuffled = [
      ChoiceOption('B', 'Another word', label: 'A'),
      ChoiceOption('A', 'A word', label: 'B'),
    ];
    final recorded = AnswerBankQuestion.read(Site.unipus, 'task', [
      choice('first-attempt', first, selected: ['1', '2']),
    ]).single.submitted()!;
    final next = choice('second-attempt', shuffled);
    final matching = AnswerBankQuestion.read(Site.unipus, 'task', [
      next,
    ]).single;
    expect(matching.key, recorded.key);
    expect(
      matching
          .suggestions(recorded.toJson())
          .single
          .chosenOptions
          .map((option) => option.key),
      unorderedEquals(['B', 'A']),
    );
    next.selection = {'A'};
    expect(matching.suggestions(recorded.toJson()), isEmpty);
    final different = AnswerBankQuestion.read(Site.unipus, 'task', [
      choice('first-attempt', first, media: 'different-sound'),
    ]).single;
    expect(different.suggestions(recorded.toJson()), isEmpty);
    expect(
      AnswerBankQuestion.read(Site.chaoxing, 'task', [next]).single.key,
      isNot(recorded.key),
    );
    expect(AnswerBankQuestion.read(Site.classviva, 'task', [next]), isEmpty);
  });

  test('只有与当前提交对应的明确满分结果可以收录题库', () {
    final records = [
      AnswerBankQuestion.read(Site.chaoxing, 'test-task', [
        _blank(existing: 'known answer'),
      ]).single.submitted()!,
    ];
    final origin = _page(phase: 'editor', instance: 'editor-document');
    expect(
      isBankableSubmission(Site.chaoxing, origin, _page(attempt: '2'), records),
      isTrue,
    );
    for (final result in [
      _page(grade: 'unknown'),
      _page(grade: 'incomplete'),
      _page(phase: 'receipt'),
      _page(rejected: true),
      _page(key: 'other'),
      _page(scope: 'other'),
      _page(slot: 'another-frame'),
      _page(attempt: '2', instance: 'editor-document'),
    ]) {
      expect(
        isBankableSubmission(Site.chaoxing, origin, result, records),
        isFalse,
      );
    }
    expect(isBankableSubmission(Site.unipus, origin, _page(), records), isTrue);
    expect(
      isBankableSubmission(Site.classviva, origin, _page(), records),
      isFalse,
    );
    final edited = _blank(existing: 'original answer')..text = 'unsaved edit';
    expect(
      AnswerBankQuestion.read(Site.unipus, 'task', [edited]).single.submitted(),
      isNull,
    );
  });

  test('题库复用更新站游客接口，不覆盖已有答案，保留部分命中', () async {
    final fixture = await AnswerBankFixture.start();
    addTearDown(fixture.close);
    final bank = AnswerBank(site: fixture.site);
    final recorded = AnswerBankQuestion.read(Site.chaoxing, 'task', [
      _blank(existing: 'recorded answer'),
    ]).single.submitted()!;
    await bank.sync([recorded]);
    await bank.sync([recorded]);
    final same = AnswerBankQuestion.read(Site.chaoxing, 'task', [
      _blank(existing: 'another valid answer'),
    ]).single.submitted()!;
    await bank.sync([same]);
    expect(fixture.writes, 1);
    expect(
      fixture.files.keys.single,
      '/releases/StudyAlarm/answer-bank/v1/${recorded.key}.json',
    );
    expect(jsonDecode(fixture.files.values.single), {
      'version': 1,
      'key': recorded.key,
      'answers': ['recorded answer'],
    });
    final questions = AnswerBankQuestion.read(Site.chaoxing, 'task', [
      _blank(id: 'new-instance'),
      _blank(id: 'other', prompt: 'Different content.'),
    ]);
    final result = await bank.lookup(questions);
    expect(result.answers.single.value, 'recorded answer');
    expect(result.answers.single.blank.id, 'new-instance');
    expect(result.failed, 0);
    expect(fixture.sawAuthorization, isFalse);
    fixture.allowWrite = false;
    final newRecord = AnswerBankQuestion.read(Site.chaoxing, 'another-task', [
      _blank(existing: 'recorded answer'),
    ]).single.submitted()!;
    await expectLater(
      bank.sync([newRecord]),
      throwsA(
        isA<AnswerBankProblem>().having(
          (error) => error.authorization,
          'permission error',
          true,
        ),
      ),
    );
    expect(fixture.writes, 1);
  });
}
