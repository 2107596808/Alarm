import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'answer.dart';
import 'chapter_progress.dart';
import 'study.dart';

bool _validQuizKey(String value) =>
    RegExp(r'^\d{1,20}(?::\d{1,20}){2}:(?:\d{1,20}|[0-9a-f]{32})$')
        .hasMatch(value);

String? chaoxingWorkQuizKey(Work work) {
  final course = work.url?.queryParameters['courseId'];
  final ids = work.id.split(':');
  if (work.site != Site.chaoxing || course == null || ids.length < 3) {
    return null;
  }
  final key = '$course:${ids.take(3).join(':')}';
  return _validQuizKey(key) ? key : null;
}

String? chaoxingHistoryQuizKey(Uri page, Iterable<String> knownKeys) {
  if (!Site.chaoxing.permits(page) ||
      page.path != '/mooc-ans/work/record-list') {
    return null;
  }
  final params = page.queryParametersAll;
  final course = params['courseId']?.singleOrNull;
  final clazz = params['classId']?.singleOrNull;
  final work = params['workId']?.singleOrNull;
  final matching = knownKeys.toSet().where((key) {
    if (!_validQuizKey(key)) return false;
    final ids = key.split(':');
    return ids[0] == course && ids[1] == clazz && ids[3] == work;
  });
  return matching.singleOrNull;
}

class PublishedQuestion {
  const PublishedQuestion(
    this.id,
    this.signature,
    this.answers, {
    this.choice,
    this.stemSignature = '',
  });

  final String id;
  final String signature;
  final String stemSignature;
  final Map<int, List<String>> answers;
  final PublishedChoice? choice;

  Map<String, Object?> toJson() => {
    'questionId': id,
    'questionSignature': signature,
    if (stemSignature.isNotEmpty) 'questionStemSignature': stemSignature,
    'answers': [
      for (final entry in answers.entries)
        {'number': entry.key, 'values': entry.value},
    ],
    if (choice != null) 'choice': choice!.toJson(),
  };

  static PublishedQuestion? fromJson(Map data) {
    final id = data['questionId'];
    final signature = data['questionSignature'];
    final stemSignature = data['questionStemSignature'];
    final rows = data['answers'];
    if (id is! String ||
        !RegExp(
          r'^(?:\d{1,20}|[0-9a-f]{8,40}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})$',
          caseSensitive: false,
        ).hasMatch(id) ||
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
        : PublishedQuestion(
            id,
            signature,
            answers,
            choice: choice,
            stemSignature:
                stemSignature is String &&
                    RegExp(r'^[0-9a-f]{8}$').hasMatch(stemSignature)
                ? stemSignature
                : '',
          );
  }

  bool matchesStem(String raw, String normalized) =>
      stemSignature.isNotEmpty && normalized.isNotEmpty
      ? stemSignature == normalized
      : signature == raw;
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
              older != null &&
                  older.matchesStem(question.signature, question.stemSignature)
              ? PublishedQuestion(
                  question.id,
                  question.signature,
                  {...older.answers, ...question.answers},
                  choice: question.choice ?? older.choice,
                  stemSignature: question.stemSignature.isEmpty
                      ? older.stemSignature
                      : question.stemSignature,
                )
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
  bool previewFilled = false,
}) {
  final drafts = <DraftAnswer>[];
  final skipped = <Blank, String>{};
  for (final blank in blanks) {
    final questions = reviews[blank.quizKey]?.questions ?? const [];
    var question = questions
        .where(
          (question) =>
              question.id == blank.questionId &&
              question.matchesStem(
                blank.questionSignature,
                blank.questionStemSignature,
              ),
        )
        .firstOrNull;
    if (question == null &&
        blank.questionStemSignature.isNotEmpty &&
        !blanks.any(
          (other) =>
              other.quizKey == blank.quizKey &&
              other.questionStemSignature == blank.questionStemSignature &&
              other.questionKey != blank.questionKey,
        )) {
      final matches = questions
          .where(
            (question) => question.stemSignature == blank.questionStemSignature,
          )
          .take(2)
          .toList();
      if (matches.length == 1) question = matches.single;
    }
    if (blank.isChoice) {
      final choice = question?.choice;
      if (choice == null) continue;
      final useLetters = allowLetterMatch && choice.selected.isEmpty;
      final selected = useLetters
          ? _matchChoiceLetters(blank.options, choice.text)
          : _matchChoiceContents(blank.options, choice);
      if (!previewFilled && blank.choiceFilled ||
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
    if (!previewFilled && options.contains(blank.existing.trim())) continue;
    drafts.add(
      DraftAnswer(
        blank,
        options.first,
        publishedOptions: options,
        previousValue: previewFilled ? null : blank.existing,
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
