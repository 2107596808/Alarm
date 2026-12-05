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
  String bankIdentity = '',
}) => WorksheetDraft(
  Blank(
    id,
    '第 1 空',
    prompt,
    1,
    1,
    existing: existing,
    bankIdentity: bankIdentity,
  ),
  {'worksheetInstance': id},
);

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

  test('超星批阅页公布正确答案时可收录题库，不要求满分', () {
    final question = AnswerBankQuestion.read(Site.chaoxing, 'test-task', [
      _blank(existing: 'user answer'),
    ]).single;
    final published = question.published([
      DraftAnswer(question.drafts.single.blank, 'published answer'),
    ]);
    expect(published?.values, ['published answer']);
    final origin = _page(phase: 'editor', instance: 'editor-document');
    expect(
      isBankableSubmission(Site.chaoxing, origin, _page(grade: 'incomplete'), [
        published!,
      ], hasPublishedAnswers: true),
      isTrue,
    );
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

  test('跨课程账号与设备匹配题库，重复读取只预览而不覆盖草稿', () async {
    final fixture = await AnswerBankFixture.start();
    addTearDown(fixture.close);
    final uploader = AnswerBank(site: fixture.site);
    final reader = AnswerBank(site: fixture.site);
    final recorded = AnswerBankQuestion.read(Site.chaoxing, 'course-a', [
      _blank(existing: 'recorded', bankIdentity: 'stem and audio'),
    ]).single.submitted()!;
    await uploader.sync([recorded]);
    final draft = _blank(id: 'device-b', bankIdentity: 'stem and audio');
    final query = AnswerBankQuestion.read(Site.chaoxing, 'course-b', [draft]);
    final first = (await reader.lookup(query)).answers.single;
    expect(draft.useSuggestion(first), isTrue);
    draft.text = 'my edit';
    final second = (await reader.lookup(
      query,
      previewFilled: true,
    )).answers.single;
    expect(second.value, 'recorded');
    expect(draft.useSuggestion(second), isFalse);
    expect(draft.text, 'my edit');
    final changed = AnswerBankQuestion.read(Site.chaoxing, 'course-b', [
      _blank(bankIdentity: 'stem and different audio'),
    ]);
    expect((await reader.lookup(changed)).answers, isEmpty);
  });

  test('仍可用旧题库键读取已上传的答案', () async {
    final fixture = await AnswerBankFixture.start();
    addTearDown(fixture.close);
    final bank = AnswerBank(site: fixture.site);
    final record = AnswerBankQuestion.read(Site.chaoxing, 'course', [
      _blank(existing: 'legacy'),
    ]).single.submitted()!;
    await bank.sync([record]);
    final query = AnswerBankQuestion.read(Site.chaoxing, 'course', [
      _blank(bankIdentity: 'stable stem'),
    ]);
    expect(query.single.key, isNot(record.key));
    expect((await bank.lookup(query)).answers.single.value, 'legacy');
  });

  test('规范化题干后可按高置信度模糊命中', () {
    final recorded = AnswerBankQuestion.read(Site.unipus, 'task', [
      _blank(existing: 'fuzzy answer', prompt: '1. Complete__ the   sentence.'),
    ]).single.submitted()!;
    final query = AnswerBankQuestion.read(Site.unipus, 'other-task', [
      _blank(prompt: 'Question 2: Complete the sentence!'),
    ]).single;
    expect(query.key, isNot(recorded.key));
    expect(
      query.fuzzySuggestions([recorded.toJson()]).single.value,
      'fuzzy answer',
    );
  });

  test('严格键未命中时扫描候选并按相似度复用', () async {
    final fixture = await AnswerBankFixture.start();
    addTearDown(fixture.close);
    final bank = AnswerBank(site: fixture.site);
    final recorded = AnswerBankQuestion.read(Site.unipus, 'task-a', [
      _blank(
        existing: 'scanned answer',
        prompt: '1. Complete__ the   sentence.',
      ),
    ]).single.submitted()!;
    await bank.sync([recorded]);
    final query = AnswerBankQuestion.read(Site.unipus, 'task-b', [
      _blank(prompt: 'Question 2: Complete the sentence!'),
    ]);
    expect(query.single.key, isNot(recorded.key));
    expect((await bank.lookup(query)).answers.single.value, 'scanned answer');
  });

  test('近似题并列时拒绝模糊答案，短题干也拒绝', () {
    final query = AnswerBankQuestion.read(Site.unipus, 'task', [
      _blank(prompt: 'Question 3: Complete the sentence!'),
    ]).single;
    final first = AnswerBankQuestion.read(Site.unipus, 'task-a', [
      _blank(existing: 'first', prompt: '1. Complete the sentence.'),
    ]).single.submitted()!;
    final second = AnswerBankQuestion.read(Site.unipus, 'task-b', [
      _blank(existing: 'second', prompt: '第 2 题：Complete the sentence'),
    ]).single.submitted()!;
    expect(query.fuzzySuggestions([first.toJson(), second.toJson()]), isEmpty);

    final shortQuery = AnswerBankQuestion.read(Site.unipus, 'short-query', [
      _blank(prompt: 'Short?'),
    ]).single;
    final shortCandidate = AnswerBankQuestion.read(
      Site.unipus,
      'short-answer',
      [_blank(existing: 'unsafe', prompt: '1. Short!')],
    ).single.submitted()!;
    expect(shortQuery.fuzzySuggestions([shortCandidate.toJson()]), isEmpty);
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
      'fuzzy': [
        {'text': 'complete the sentence'},
      ],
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

  test('批量题库核对优先读取目录，避免逐题重复 GET', () async {
    final fixture = await AnswerBankFixture.start();
    addTearDown(fixture.close);
    final bank = AnswerBank(site: fixture.site);
    final records = [
      for (var index = 0; index < 6; index++)
        AnswerBankQuestion.read(Site.chaoxing, 'bulk', [
          _blank(
            id: 'bulk-$index',
            prompt: 'Bulk question $index',
            existing: 'answer $index',
          ),
        ]).single.submitted()!,
    ];
    await bank.sync([records.first]);
    final listBefore = fixture.listRequests;
    final getBefore = fixture.getRequests;
    expect(await bank.existing(records), contains(records.first.key));
    expect(fixture.listRequests, listBefore + 1);
    expect(fixture.getRequests, getBefore);
    await bank.sync(records);
    expect(fixture.writes, records.length);
  });
}
