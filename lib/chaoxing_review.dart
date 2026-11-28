import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'answer.dart';
import 'chapter_progress.dart';

bool _validQuizKey(String value) =>
    RegExp(r'^\d{1,20}(?::\d{1,20}){2}:(?:\d{1,20}|[0-9a-f]{32})$')
        .hasMatch(value);

class PublishedQuestion {
  const PublishedQuestion(this.id, this.signature, this.answers, {this.choice});

  final String id;
  final String signature;
  final Map<int, List<String>> answers;
  final PublishedChoice? choice;

  Map<String, Object?> toJson() => {
    'questionId': id,
    'questionSignature': signature,
    'answers': [
      for (final entry in answers.entries)
        {'number': entry.key, 'values': entry.value},
    ],
    if (choice != null) 'choice': choice!.toJson(),
  };

  static PublishedQuestion? fromJson(Map data) {
    final id = data['questionId'];
    final signature = data['questionSignature'];
    final rows = data['answers'];
    if (id is! String ||
        !RegExp(r'^\d{1,20}$').hasMatch(id) ||
        signature is! String ||
        !RegExp(r'^[0-9a-f]{8}$').hasMatch(signature) ||
        rows is! List ||
        rows.length > 100) {
      return null;
    }
    final answers = <int, List<String>>{};
    for (final row in rows.whereType<Map>()) {
      final number = row['number'];
      final values = row['values'];
      if (number is! int ||
          number < 1 ||
          number > 100 ||
          values is! List ||
          answers.containsKey(number)) {
        return null;
      }
      final options = values
          .whereType<String>()
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty && value.length <= 1200)
          .take(20)
          .toSet()
          .toList();
      if (options.isNotEmpty) answers[number] = options;
    }
    final choice = data['choice'] is Map
        ? PublishedChoice.fromJson(data['choice'] as Map)
        : null;
    return answers.isEmpty && choice == null
        ? null
        : PublishedQuestion(id, signature, answers, choice: choice);
  }
}

class PublishedChoice {
  const PublishedChoice(this.text, this.options, this.selected);

  final String text;
  final List<String> options;
  final List<String> selected;

  Map<String, Object?> toJson() => {
    'text': text,
    if (selected.isNotEmpty) 'options': options,
    if (selected.isNotEmpty) 'selected': selected,
  };

  static PublishedChoice? fromJson(Map data) {
    final text = data['text'];
    if (text is! String || text.trim().isEmpty || text.length > 1200) {
      return null;
    }
    if (!data.containsKey('options') && !data.containsKey('selected')) {
      return PublishedChoice(text, const [], const []);
    }
    final options = _keys(data['options']);
    final selected = _keys(data['selected']);
    if (options.length < 2 ||
        selected.isEmpty ||
        !selected.every(options.contains)) {
      return null;
    }
    return PublishedChoice(text, options, selected);
  }

  static List<String> _keys(Object? values) {
    if (values is! List || values.length > 26) return const [];
    final pattern = RegExp(r'^[0-9a-z]{1,7}$');
    final keys = values.whereType<String>().where(pattern.hasMatch).toSet();
    return keys.length == values.length ? keys.toList() : const [];
  }
}

class PublishedReview {
  const PublishedReview({
    required this.quizKey,
    required this.title,
    required this.questions,
    required this.captured,
    this.progress = const ChapterProgress(),
  });

  final String quizKey;
  final String title;
  final List<PublishedQuestion> questions;
  final DateTime captured;
  final ChapterProgress progress;

  int get blankCount =>
      questions.fold(0, (count, question) => count + question.answers.length);
  int get choiceCount =>
      questions.where((question) => question.choice != null).length;

  Map<String, Object?> toJson() => {
    'quizKey': quizKey,
    'title': title,
    ...progress.toJson(),
    'captured': captured.toIso8601String(),
    'questions': questions.map((question) => question.toJson()).toList(),
  };

  static PublishedReview? fromJson(Map data, {DateTime? now}) {
    final key = data['quizKey'];
    final rows = data['questions'];
    if (key is! String ||
        !_validQuizKey(key) ||
        rows is! List ||
        rows.length > 200) {
      return null;
    }
    final title = data['title'];
    return PublishedReview(
      quizKey: key,
      title: title is String ? title.substring(0, min(title.length, 180)) : '',
      captured:
          DateTime.tryParse('${data['captured'] ?? ''}') ??
          now ??
          DateTime.now(),
      progress: ChapterProgress.fromJson(data),
      questions: rows
          .whereType<Map>()
          .map(PublishedQuestion.fromJson)
          .whereType<PublishedQuestion>()
          .toList(),
    );
  }
}

class PublishedReviewLibrary {
  PublishedReviewLibrary(this.directory);

  final Directory directory;
  static Future<void> _pendingWrite = Future.value();

  File get _file => File('${directory.path}/chaoxing_answers.json');

  Future<Map<String, PublishedReview>> load() async {
    await _pendingWrite;
    return _read();
  }

  Future<Map<String, PublishedReview>> _read() async {
    if (!await _file.exists()) return {};
    final data = jsonDecode(await _file.readAsString());
    if (data is! Map || data['version'] != 1 || data['reviews'] is! List) {
      throw const FormatException('无法读取本地批阅答案。');
    }
    return {
      for (final row in (data['reviews'] as List).whereType<Map>())
        if (PublishedReview.fromJson(row) case final PublishedReview review)
          review.quizKey: review,
    };
  }

  Future<void> remember(Iterable<PublishedReview> incoming) {
    final snapshot = incoming.toList();
    final write = _pendingWrite.then((_) async {
      final saved = await _read();
      for (final review in snapshot) {
        final previous = saved[review.quizKey];
        final questions = {
          for (final question in previous?.questions ?? <PublishedQuestion>[])
            question.id: question,
        };
        for (final question in review.questions) {
          final older = questions[question.id];
          questions[question.id] =
              older != null && older.signature == question.signature
              ? PublishedQuestion(question.id, question.signature, {
                  ...older.answers,
                  ...question.answers,
                }, choice: question.choice ?? older.choice)
              : question;
        }
        final attempts = [
          ?previous?.progress.lastAttempt,
          ?review.progress.lastAttempt,
        ];
        final remaining =
            review.progress.remaining ?? previous?.progress.remaining;
        final retryAvailable = remaining == 0
            ? false
            : review.progress.retryAvailable ||
                  review.progress.remaining == null &&
                      previous?.progress.retryAvailable == true;
        saved[review.quizKey] = PublishedReview(
          quizKey: review.quizKey,
          title: review.title,
          questions: questions.values.toList(),
          captured: review.questions.isEmpty && previous != null
              ? previous.captured
              : review.captured,
          progress: ChapterProgress(
            lastAttempt: attempts.isEmpty ? null : attempts.reduce(max),
            remaining: remaining,
            retryAvailable: retryAvailable,
          ),
        );
      }
      final ordered = saved.values.toList()
        ..sort((left, right) => right.captured.compareTo(left.captured));
      await directory.create(recursive: true);
      final temporary = File('${_file.path}.tmp');
      await temporary.writeAsString(
        jsonEncode({
          'version': 1,
          'reviews': ordered
              .take(400)
              .map((review) => review.toJson())
              .toList(),
        }),
        flush: true,
      );
      await temporary.rename(_file.path);
    });
    _pendingWrite = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }
}

AnswerPreview publishedAnswers(
  List<Blank> blanks,
  Map<String, PublishedReview> reviews, {
  bool allowLetterMatch = false,
}) {
  final drafts = <DraftAnswer>[];
  final skipped = <Blank, String>{};
  for (final blank in blanks) {
    final question = reviews[blank.quizKey]?.questions
        .where(
          (question) =>
              question.id == blank.questionId &&
              question.signature == blank.questionSignature,
        )
        .firstOrNull;
    if (blank.isChoice) {
      final choice = question?.choice;
      if (choice == null) continue;
      final useLetters = allowLetterMatch && choice.selected.isEmpty;
      final selected = useLetters
          ? _matchChoiceLetters(blank.options, choice.text)
          : _matchChoiceContents(blank.options, choice);
      if (blank.choiceFilled ||
          selected.isEmpty ||
          (blank.kind != 'multiple' && selected.length != 1)) {
        skipped[blank] = '原站公布答案：${choice.text}。请核对当前选项。';
        continue;
      }
      drafts.add(
        DraftAnswer(
          blank,
          selected.map((option) => option.display).join('\n'),
          chosenOptions: selected,
          publishedOptions: [choice.text],
          usesPublishedChoiceLetters: useLetters,
        ),
      );
      continue;
    }
    final options = question?.answers[blank.number];
    if (options == null || options.isEmpty) {
      skipped[blank] = '这道题尚无匹配的已公布答案。';
      continue;
    }
    if (options.contains(blank.existing.trim())) continue;
    drafts.add(
      DraftAnswer(
        blank,
        options.first,
        publishedOptions: options,
        previousValue: blank.existing,
      ),
    );
  }
  return AnswerPreview(drafts, skipped);
}

List<ChoiceOption> _matchChoiceContents(
  List<ChoiceOption> options,
  PublishedChoice choice,
) {
  final current = options.map((option) => option.reviewKey).toSet();
  if (options.length != choice.options.length ||
      current.length != choice.options.length ||
      !current.containsAll(choice.options)) {
    return const [];
  }
  return options
      .where((option) => choice.selected.contains(option.reviewKey))
      .toList();
}

List<ChoiceOption> _matchChoiceLetters(
  List<ChoiceOption> options,
  String text,
) {
  final code = text.toUpperCase().replaceAll(RegExp(r'[\s,，、;；]+'), '');
  if (!RegExp(r'^[A-Z]{1,26}$').hasMatch(code)) return const [];
  final letters = code.split('').toSet();
  final current = options.map((option) => option.label).toSet();
  if (letters.length != code.length ||
      current.length != options.length ||
      !current.every(RegExp(r'^[A-Z]$').hasMatch) ||
      !current.containsAll(letters)) {
    return const [];
  }
  return options.where((option) => letters.contains(option.label)).toList();
}
