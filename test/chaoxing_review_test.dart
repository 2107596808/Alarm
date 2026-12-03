import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart';
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/chaoxing_review.dart';
import 'package:study_alarm/chapter_progress.dart';
import 'package:study_alarm/study.dart';

PublishedReview recordedReview({
  int attempt = 2,
  String signature = '1234abcd',
}) => PublishedReview(
  quizKey: '11:22:33:44',
  title: '课前预习',
  captured: DateTime.utc(2026, 11, 19),
  progress: ChapterProgress(lastAttempt: attempt, remaining: 3),
  questions: [
    PublishedQuestion('99', signature, {
      1: ['historic', 'historical'],
      2: ['oriental'],
    }),
  ],
);

Blank field({
  String quiz = '11:22:33:44',
  String question = '99',
  String signature = '1234abcd',
  String existing = '',
  int number = 1,
}) => Blank(
  'current-blank-$number',
  '第 $number 空',
  '原题题干',
  number,
  2,
  quizKey: quiz,
  questionId: question,
  questionSignature: signature,
  existing: existing,
);

void main() {
  test('超星整章完成只认目录的勾，不把零计数、复习或测验状态当作完成', () {
    ChaoxingChapterTasks? read(String html) =>
        ChaoxingChapterTasks.fromDirectoryRow(
          parse('<div id="row">$html</div>').getElementById('row'),
        );
    final completed = read('<span class="icon_Completed prevTips"></span>');
    expect(completed?.completed, isTrue);
    expect(
      read('<div class="catalog_state icon_yiwanc"></div>')?.completed,
      isTrue,
    );
    expect(read('<input class="jobUnfinishCount" value="0">'), isNull);
    expect(read('<span class="testTit_status">已完成</span>'), isNull);
    expect(
      read('<span class="catalog_points_review prevTips"></span>')?.preview,
      isTrue,
    );
    final pending = read('''
      <input class="knowledgeJobCount" value="3">
      <div class="catalog_state icon_yiwanc"></div>
    ''');
    expect(pending?.remaining, 3);
    expect(pending?.completed, isFalse);
    final quiz = Work(
      id: '22:33:44:1',
      site: Site.chaoxing,
      title: '章节测验',
      course: '英语',
      state: WorkState.submitted,
      chapterTasks: pending,
    );
    final restored = Work.fromJson(quiz.toJson());
    expect(restored.state, WorkState.submitted);
    expect(restored.chapterTasks?.label, '章节还有 3 个待完成任务点');
  });

  test('五次包含首次；历史作答序号不被当作完整的剩余次数', () {
    final progress = ChapterProgress.fromDocument(
      parse('''
        <div id="RightCon">
          <span class="ans_number">第2次作答</span>
          <script>const text = "剩余5次";</script>
          <div hidden>剩余5次 <button>重做</button></div>
          <div style="display:none"><button>重做</button></div>
          <button disabled>重做</button>
        </div>
      '''),
    );
    expect(chaoxingAttemptLimit, 5);
    expect(progress.lastAttempt, 2);
    expect(progress.remaining, isNull);
    expect(progress.retryAvailable, isFalse);
    expect(progress.label, contains('含首次'));
    expect(progress.label, contains('剩余次数待确认'));
    expect(progress.exhausted, isFalse);
  });

  test('只读取明确显示的剩余次数和可用重做入口', () {
    final progress = ChapterProgress.fromDocument(
      parse('''
        <div id="RightCon">
          <span class="ans_number">第4次作答</span>
          <span>剩余重做次数：1 次</span><a href="#">重做</a>
        </div>
      '''),
    );
    expect(progress.remaining, 1);
    expect(progress.retryAvailable, isTrue);
    expect(progress.exhausted, isFalse);
    final exhausted = ChapterProgress.fromDocument(
      parse('''
        <div id="RightCon">
          <span class="ans_number">第5次作答</span><span>还可作答 0 次</span>
        </div>
      '''),
    );
    expect(exhausted.exhausted, isTrue);
    expect(exhausted.remaining, 0);
  });

  test('旧快照可读取，作答次数随新快照和过期标志保存', () {
    final original = Work(
      id: 'quiz',
      site: Site.chaoxing,
      title: '章节练习',
      course: '英语',
      state: WorkState.submitted,
      progress: const ChapterProgress(lastAttempt: 5, remaining: 0),
    );
    final restored = Work.fromJson(
      jsonDecode(jsonEncode(original.markStale().toJson()))
          as Map<String, dynamic>,
    );
    expect(restored.stale, isTrue);
    expect(restored.progress!.exhausted, isTrue);
    final oldJson = original.toJson()..remove('progress');
    expect(Work.fromJson(oldJson).progress, isNull);
  });

  test('批阅答案按课程、班级、章节、测验、原题编号和题干匹配', () {
    final review = recordedReview();
    final preview = publishedAnswers(
      [
        field(),
        field(quiz: '11:23:33:44'),
        field(quiz: '11:22:34:44'),
        field(quiz: '11:22:33:45'),
        field(question: '100'),
        field(signature: '8765dcba'),
      ],
      {review.quizKey: review},
    );
    expect(preview.answers, hasLength(1));
    expect(preview.answers.single.value, 'historic');
    expect(preview.skipped, hasLength(5));
  });

  test('原站批阅和重做使用不同题号时按题干指纹匹配', () {
    const stemSignature = '8765dcba';
    final review = PublishedReview(
      quizKey: '11:22:33:44',
      title: '课前预习',
      captured: DateTime.utc(2026, 11, 19),
      questions: [
        const PublishedQuestion('99', '1234abcd', {
          1: ['historic'],
        }, stemSignature: stemSignature),
      ],
    );
    Blank current(String id) => Blank(
      'current-blank-$id',
      '第 1 空',
      '原题题干',
      1,
      1,
      group: 'current-question-$id',
      quizKey: review.quizKey,
      questionId: id,
      questionSignature: 'abcdef01',
      questionStemSignature: stemSignature,
    );
    final saved = {review.quizKey: review};
    expect(
      publishedAnswers([current('100')], saved).answers.single.value,
      'historic',
    );
    expect(
      publishedAnswers([current('100'), current('101')], saved).answers,
      isEmpty,
    );
  });

  test('保留已经正确的可接受词形，修改旧答案前携带原值供写入时核对', () {
    final review = recordedReview();
    final preview = publishedAnswers(
      [field(existing: 'historical'), field(number: 2, existing: 'incorrect')],
      {review.quizKey: review},
    );
    expect(preview.skipped, isEmpty);
    final correction = preview.answers.single;
    expect(correction.value, 'oriental');
    expect(correction.previousValue, 'incorrect');
    expect(correction.toJson()['previousValue'], 'incorrect');
    expect(correction.publishedOptions, ['oriental']);
    expect(
      DraftAnswer(field(), 'AI建议').toJson(),
      isNot(contains('previousValue')),
    );
  });

  test('公布的选择题按选项内容匹配，保留当前已选及文字不一致的题', () {
    final review = PublishedReview.fromJson({
      'quizKey': '11:22:33:44',
      'questions': [
        {
          'questionId': '99',
          'questionSignature': '1234abcd',
          'answers': [],
          'choice': {
            'text': 'A. 红色',
            'options': ['red', 'blue'],
            'selected': ['red'],
          },
        },
      ],
    })!;
    expect(PublishedReview.fromJson(review.toJson())!.choiceCount, 1);
    const blue = ChoiceOption('blue-key', '蓝色', label: 'A', reviewKey: 'blue');
    const red = ChoiceOption('red-key', '红色', label: 'B', reviewKey: 'red');
    const green = ChoiceOption(
      'green-key',
      '绿色',
      label: 'B',
      reviewKey: 'green',
    );
    Blank question({
      List<ChoiceOption> options = const [blue, red],
      bool filled = false,
    }) => Blank(
      'choice',
      '第 1 题',
      '原题题干',
      1,
      1,
      quizKey: review.quizKey,
      questionId: '99',
      questionSignature: '1234abcd',
      kind: 'single',
      options: options,
      choiceFilled: filled,
    );
    final saved = {review.quizKey: review};
    final draft = publishedAnswers([question()], saved).answers.single;
    expect(draft.value, 'B. 红色');
    expect(draft.chosenOptions.single.key, 'red-key');
    expect(
      publishedAnswers([question(filled: true)], saved).skipped,
      hasLength(1),
    );
    expect(
      publishedAnswers(
        [
          question(options: const [blue, green]),
        ],
        saved,
        allowLetterMatch: true,
      ).answers,
      isEmpty,
    );
  });

  test('旧版只保存字母的多选题需要手动核对后填入', () {
    final review = PublishedReview.fromJson({
      'quizKey': '11:22:33:44',
      'questions': [
        {
          'questionId': '99',
          'questionSignature': '1234abcd',
          'answers': [],
          'choice': {'text': 'BCEH'},
        },
      ],
    })!;
    final saved = {review.quizKey: review};
    final options = [
      for (final letter in 'ABCDEFGH'.split(''))
        ChoiceOption('option-$letter', '选项 $letter', label: letter),
    ];
    Blank question({
      bool filled = false,
      String signature = '1234abcd',
      List<ChoiceOption>? choices,
    }) => Blank(
      'choice',
      '第 1 题',
      '选择全部正确选项。',
      1,
      1,
      quizKey: review.quizKey,
      questionId: '99',
      questionSignature: signature,
      kind: 'multiple',
      options: choices ?? options,
      choiceFilled: filled,
    );
    expect(publishedAnswers([question()], saved).answers, isEmpty);
    final preview = publishedAnswers(
      [
        question(),
        question(filled: true),
        question(signature: '8765dcba'),
        question(choices: options.take(7).toList()),
        question(choices: [...options, options.first]),
      ],
      saved,
      allowLetterMatch: true,
    );
    final draft = preview.answers.single;
    expect(draft.usesPublishedChoiceLetters, isTrue);
    expect(draft.toJson()['optionKeys'], [
      'option-B',
      'option-C',
      'option-E',
      'option-H',
    ]);
    expect(preview.skipped, hasLength(3));
  });

  test('保存后重开仍可匹配；查看较早记录不会减少已知作答次数', () async {
    final directory = await Directory.systemTemp.createTemp('review-library-');
    addTearDown(() => directory.delete(recursive: true));
    final library = PublishedReviewLibrary(directory);
    await library.remember([recordedReview(attempt: 4)]);
    await library.remember([recordedReview(attempt: 1)]);
    final restored = await PublishedReviewLibrary(directory).load();
    final review = restored.values.single;
    expect(review.progress.lastAttempt, 4);
    expect(review.progress.remaining, 3);
    expect(review.progress.retryAvailable, isFalse);
    expect(review.blankCount, 2);
    expect(publishedAnswers([field()], restored).answers, hasLength(1));
    final serialized = await File('${directory.path}/chaoxing_answers.json')
        .readAsString();
    expect(serialized, isNot(contains('https:')));
  });

  test('同一道题换题干后只使用新版本；未公开的空不猜测', () async {
    final directory = await Directory.systemTemp.createTemp('review-versions-');
    addTearDown(() => directory.delete(recursive: true));
    final library = PublishedReviewLibrary(directory);
    await library.remember([recordedReview()]);
    await library.remember([recordedReview(attempt: 3, signature: '8765dcba')]);
    final saved = await library.load();
    expect(publishedAnswers([field()], saved).answers, isEmpty);
    expect(
      publishedAnswers([field(signature: '8765dcba')], saved).answers,
      hasLength(1),
    );
    expect(
      publishedAnswers([
        field(signature: '8765dcba', number: 3),
      ], saved).skipped,
      hasLength(1),
    );
  });

  test('同一题分次公布的答案可并发保存并合并', () async {
    final directory = await Directory.systemTemp.createTemp('review-partial-');
    addTearDown(() => directory.delete(recursive: true));
    final library = PublishedReviewLibrary(directory);
    const key = '11:22:33:aabbccddaabbccddaabbccddaabbccdd';
    final first = recordedReview();
    final question = first.questions.single;
    PublishedReview partial(int number) => PublishedReview(
      quizKey: key,
      title: first.title,
      captured: first.captured,
      questions: [
        PublishedQuestion(question.id, question.signature, {
          number: question.answers[number]!,
        }),
      ],
    );

    final firstWrite = library.remember([partial(1)]);
    final secondWrite = PublishedReviewLibrary(directory)
        .remember([partial(2)]);
    final restored = await library.load();
    await Future.wait([firstWrite, secondWrite]);
    expect(restored[key]!.questions.single.answers, question.answers);
    expect(
      publishedAnswers([field(quiz: key)], restored).answers,
      hasLength(1),
    );
  });

  test('不接受无测验身份、重复空号或异常结构的批阅数据', () {
    final json = recordedReview().toJson();
    expect(
      PublishedReview.fromJson({...json, 'quizKey': 'https://wrong.example'}),
      isNull,
    );
    expect(PublishedReview.fromJson({...json, 'questions': 'invalid'}), isNull);
    expect(
      PublishedQuestion.fromJson({
        'questionId': '99',
        'questionSignature': '1234abcd',
        'answers': [
          {
            'number': 1,
            'values': ['a'],
          },
          {
            'number': 1,
            'values': ['b'],
          },
        ],
      }),
      isNull,
    );
  });

  test('阅读理解自定义长 UUID 子题可以保存批阅答案', () {
    final question = PublishedQuestion.fromJson({
      'questionId': 'a123456789abcdef0-b234-c345-d456-e56789012345',
      'questionSignature': '1234abcd',
      'questionStemSignature': '1234abcd',
      'answers': [
        {
          'number': 1,
          'values': ['a'],
        },
      ],
      'choice': {
        'text': 'question',
        'options': ['a'],
        'selected': ['a'],
      },
    });
    expect(question?.id, 'a123456789abcdef0-b234-c345-d456-e56789012345');
  });
}
