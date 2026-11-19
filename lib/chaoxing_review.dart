import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'answer.dart';
import 'chapter_progress.dart';

bool _validQuizKey(String value) =>
    RegExp(r'^\d{1,20}(?::\d{1,20}){3}$').hasMatch(value);

class PublishedQuestion {
  const PublishedQuestion(this.id, this.signature, this.answers);

  final String id;
  final String signature;
  final Map<int, List<String>> answers;

  Map<String, Object?> toJson() => {
    'questionId': id,
    'questionSignature': signature,
    'answers': [
      for (final entry in answers.entries)
        {'number': entry.key, 'values': entry.value},
    ],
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
    return answers.isEmpty ? null : PublishedQuestion(id, signature, answers);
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

  Map<String, Object?> toJson() => {
    'quizKey': quizKey,
    'title': title,
    'attempt': progress.lastAttempt,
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
  Future<void> _pendingWrite = Future.value();

  File get _file => File('${directory.path}/chaoxing_answers.json');

  Future<Map<String, PublishedReview>> load() async {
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
    final previousWrite = _pendingWrite;
    final snapshot = incoming.toList();
    final write = () async {
      try {
        await previousWrite;
      } catch (_) {}
      final saved = await load();
      for (final review in snapshot) {
        final previous = saved[review.quizKey];
        final questions = {
          for (final question in previous?.questions ?? <PublishedQuestion>[])
            question.id: question,
          for (final question in review.questions) question.id: question,
        };
        final attempts = [
          ?previous?.progress.lastAttempt,
          ?review.progress.lastAttempt,
        ];
        saved[review.quizKey] = PublishedReview(
          quizKey: review.quizKey,
          title: review.title,
          questions: questions.values.toList(),
          captured: review.questions.isEmpty && previous != null
              ? previous.captured
              : review.captured,
          progress: ChapterProgress(
            lastAttempt: attempts.isEmpty ? null : attempts.reduce(max),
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
    }();
    _pendingWrite = write;
    return write;
  }
}

AnswerPreview publishedAnswers(
  List<Blank> blanks,
  Map<String, PublishedReview> reviews,
) {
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
