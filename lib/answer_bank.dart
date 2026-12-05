import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'answer.dart';
import 'app_update.dart';
import 'study.dart';
import 'worksheet.dart';
import 'worksheet_flow.dart';

bool supportsAnswerBank(Site site) =>
    site == Site.chaoxing || site == Site.unipus;

String _digest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

String _normalized(String value) =>
    value.replaceAll(RegExp(r'\s+'), ' ').trim();

const _minimumFuzzyTextLength = 12;

String _fuzzyNormalized(String value) {
  var text = value
      .replaceAll(RegExp(r'[\u200b\u2060\ufeff]'), '')
      .toLowerCase()
      .trim();
  text = text.replaceFirst(
    RegExp(
      r'^(?:(?:question|q|no|item)\.?\s*)?(?:第\s*)?[\(\[]?\d{1,3}\s*(?:题|question)?\s*[\)\]\.、:：\-]?\s*',
      caseSensitive: false,
    ),
    '',
  );
  text = text.replaceAll(RegExp(r'_+'), ' ');
  text = text.replaceAll(RegExp(r'[\p{P}\p{S}]', unicode: true), ' ');
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _fuzzyMediaKey(Blank blank) {
  final prefix = blank.group == null ? '' : '${blank.group}:';
  return blank.mediaKey
      .split('|')
      .map(
        (part) => prefix.isNotEmpty && part.startsWith(prefix)
            ? part.substring(prefix.length)
            : part,
      )
      .map(_fuzzyNormalized)
      .where((part) => part.isNotEmpty)
      .join('|');
}

List<String> _fuzzyQuestionTexts(Iterable<Blank> blanks) => [
  for (final blank in blanks)
    [
      _fuzzyNormalized(blank.prompt),
      ...blank.options.map((option) => _fuzzyNormalized(option.text)).toList()
        ..sort(),
      if (blank.bankIdentity.isNotEmpty) _fuzzyNormalized(blank.bankIdentity),
      if (blank.mediaKey.isNotEmpty) _fuzzyMediaKey(blank),
    ].where((part) => part.isNotEmpty).join(' | '),
];

Set<String> _bigrams(String value) {
  final runes = value.runes.toList();
  return {
    for (var index = 0; index + 1 < runes.length; index++)
      String.fromCharCodes(runes.sublist(index, index + 2)),
  };
}

double _jaccard(String left, String right) {
  final leftBigrams = _bigrams(left);
  final rightBigrams = _bigrams(right);
  if (leftBigrams.isEmpty || rightBigrams.isEmpty) return 0;
  final intersection = leftBigrams.intersection(rightBigrams).length;
  final union = leftBigrams.union(rightBigrams).length;
  return union == 0 ? 0 : intersection / union;
}

double _fuzzySimilarity(List<String> left, List<String> right) {
  if (left.length != right.length || left.isEmpty) return 0;
  final scores = <double>[];
  for (final (index, text) in left.indexed) {
    final other = right[index];
    final stem = text.split(' | ').first;
    final otherStem = other.split(' | ').first;
    if (stem.runes.length < _minimumFuzzyTextLength ||
        otherStem.runes.length < _minimumFuzzyTextLength ||
        text.runes.length < _minimumFuzzyTextLength ||
        other.runes.length < _minimumFuzzyTextLength) {
      return 0;
    }
    scores.add(_jaccard(text, other));
  }
  return scores.reduce((sum, score) => sum + score) / scores.length;
}

class AnswerBankRecord {
  AnswerBankRecord._(this.key, this.values, this.fuzzy);

  final String key;
  final List<Object> values;
  final List<Map<String, Object>> fuzzy;

  Map<String, Object> toJson() => {
    'version': 1,
    'key': key,
    'answers': values,
    if (fuzzy.isNotEmpty) 'fuzzy': fuzzy,
  };
}

class AnswerBankQuestion {
  AnswerBankQuestion._(
    this.key,
    this.drafts,
    this._options,
    this._legacyKey,
    this._legacyOptions,
  );

  final String key;
  final List<WorksheetDraft> drafts;
  final List<Map<String, ChoiceOption>> _options;
  final String _legacyKey;
  final List<Map<String, ChoiceOption>> _legacyOptions;

  static List<AnswerBankQuestion> read(
    Site site,
    String scope,
    List<WorksheetDraft> drafts,
  ) {
    if (!supportsAnswerBank(site)) return [];
    final groups = <String, List<WorksheetDraft>>{};
    for (final draft in drafts) {
      (groups[draft.blank.questionKey] ??= []).add(draft);
    }
    final questions = <String, List<AnswerBankQuestion>>{};
    for (final group in groups.values) {
      group.sort(
        (left, right) => left.blank.number.compareTo(right.blank.number),
      );
      final first = group.first.blank;
      if (group.length != first.total ||
          first.isEssay ||
          first.prompt.trim().isEmpty ||
          first.prompt.contains('[页面文字超长，后续内容未读取]')) {
        continue;
      }
      final options = <Map<String, ChoiceOption>>[];
      final controls = <Object>[];
      final stableOptions = <Map<String, ChoiceOption>>[];
      final stableControls = <Object>[];
      for (final (index, draft) in group.indexed) {
        final blank = draft.blank;
        if (blank.number != index + 1 ||
            blank.total != group.length ||
            blank.missingReferencedTable ||
            blank.clips.any((clip) => clip.sources.isEmpty)) {
          break;
        }
        final byContent = {
          for (final option in blank.options)
            _digest(_normalized(option.text)): option,
        };
        final stable = {
          for (final option in blank.options)
            if (option.bankIdentity.isNotEmpty)
              _digest(option.bankIdentity): option,
        };
        if (stable.length == blank.options.length &&
            blank.bankIdentity.isNotEmpty) {
          stableOptions.add(stable);
          stableControls.add([
            blank.number,
            blank.kind,
            blank.sequence,
            blank.bankIdentity,
            stable.keys.toList()..sort(),
          ]);
        }
        final media = blank.mediaKey.split('|').map((part) {
          final prefix = '${blank.group}:';
          return part.startsWith(prefix) ? part.substring(prefix.length) : part;
        }).toList();
        options.add(byContent);
        controls.add([
          blank.number,
          blank.kind,
          blank.sequence,
          blank.questionId,
          blank.questionStemSignature,
          _normalized(blank.prompt),
          media,
          byContent.keys.toList()..sort(),
        ]);
      }
      if (controls.length != group.length) continue;
      final legacy =
          scope.isNotEmpty &&
              group.indexed.every(
                (entry) =>
                    options[entry.$1].length == entry.$2.blank.options.length &&
                    entry.$2.blank.images.every((image) => image.ready),
              )
          ? '${site.name}-${_digest([scope, controls])}'
          : '';
      final stable = stableControls.length == group.length;
      final key = stable
          ? '${site.name}-content-${_digest(stableControls)}'
          : legacy;
      if (key.isEmpty) continue;
      (questions[key] ??= []).add(
        AnswerBankQuestion._(
          key,
          group,
          stable ? stableOptions : options,
          legacy,
          options,
        ),
      );
    }
    return [
      for (final matching in questions.values)
        if (matching.length == 1) matching.single,
    ];
  }

  AnswerBankRecord? submitted() {
    for (final draft in drafts) {
      if (!draft.answered || draft.changed || !draft.valid) return null;
    }
    return _recordForValues([
      for (final draft in drafts)
        if (draft.blank.isChoice) draft.selection else draft.text,
    ]);
  }

  AnswerBankRecord? published(Iterable<DraftAnswer> suggestions) {
    final byId = <String, DraftAnswer>{
      for (final suggestion in suggestions) suggestion.blank.id: suggestion,
    };
    if (byId.length != drafts.length ||
        drafts.any((draft) => !byId.containsKey(draft.blank.id))) {
      return null;
    }
    return _recordForValues([
      for (final draft in drafts)
        if (draft.blank.isChoice)
          byId[draft.blank.id]!.chosenOptions.map((option) => option.key)
        else
          byId[draft.blank.id]!.value,
    ]);
  }

  AnswerBankRecord? _recordForValues(List<Object> rawValues) {
    final values = <Object>[];
    for (final (index, rawValue) in rawValues.indexed) {
      final draft = drafts[index];
      if (draft.blank.isChoice) {
        if (rawValue is! Iterable<Object?>) return null;
        final selected = [
          for (final option in _options[index].entries)
            if (rawValue.contains(option.value.key)) option.key,
        ]..sort();
        if (selected.length != rawValue.length ||
            selected.isEmpty ||
            (draft.blank.kind != 'multiple' && selected.length != 1)) {
          return null;
        }
        values.add(selected);
      } else {
        if (rawValue is! String ||
            rawValue.trim().isEmpty ||
            rawValue.length > draft.blank.maxLength) {
          return null;
        }
        values.add(rawValue);
      }
    }
    return AnswerBankRecord._(key, values, [
      for (final text in _fuzzyQuestionTexts(
        drafts.map((draft) => draft.blank),
      ))
        {'text': text},
    ]);
  }

  List<DraftAnswer> suggestions(
    Object? record, {
    bool previewFilled = false,
    bool allowKeyMismatch = false,
  }) {
    if (record is! Map ||
        record['version'] != 1 ||
        (!allowKeyMismatch &&
            record['key'] != key &&
            record['key'] != _legacyKey) ||
        record['answers'] is! List) {
      return [];
    }
    final values = record['answers'] as List;
    if (values.length != drafts.length) return [];
    if (!previewFilled &&
        drafts.first.sequence &&
        drafts.any((draft) => !draft.canUseSuggestion)) {
      return [];
    }
    final matches = <DraftAnswer>[];
    for (final (index, draft) in drafts.indexed) {
      final value = values[index];
      final blank = draft.blank;
      if (blank.isChoice) {
        final options = record['key'] == _legacyKey && record['key'] != key
            ? _legacyOptions[index]
            : _options[index];
        if (value is! List ||
            value.isEmpty ||
            value.length != value.toSet().length ||
            (blank.kind != 'multiple' && value.length != 1) ||
            value.any((key) => !options.containsKey(key))) {
          return [];
        }
        final chosen = value.map((key) => options[key]!).toList();
        if (previewFilled || draft.canUseSuggestion) {
          matches.add(
            DraftAnswer(
              blank,
              chosen.map((option) => option.display).join('、'),
              chosenOptions: chosen,
            ),
          );
        }
      } else {
        if (value is! String ||
            value.trim().isEmpty ||
            value.length > blank.maxLength) {
          return [];
        }
        if (previewFilled || draft.canUseSuggestion) {
          matches.add(DraftAnswer(blank, value));
        }
      }
    }
    if (drafts.first.sequence &&
        matches
                .map((answer) => answer.chosenOptions.single.key)
                .toSet()
                .length !=
            drafts.length) {
      return [];
    }
    return matches;
  }

  double fuzzyScore(Object? record) {
    if (record is! Map || record['fuzzy'] is! List) return 0;
    final candidate = [
      for (final item in (record['fuzzy'] as List).whereType<Map>())
        if (item['text'] is String) item['text'] as String,
    ];
    if (candidate.length != drafts.length) return 0;
    return _fuzzySimilarity(
      _fuzzyQuestionTexts(drafts.map((draft) => draft.blank)),
      candidate,
    );
  }

  List<DraftAnswer> fuzzySuggestions(
    Iterable<Object?> records, {
    bool previewFilled = false,
  }) {
    final scored = [
      for (final record in records)
        if (fuzzyScore(record) > 0) (record: record, score: fuzzyScore(record)),
    ]..sort((left, right) => right.score.compareTo(left.score));
    if (scored.isEmpty || scored.first.score < 0.85) return [];
    if (scored.length > 1 && scored.first.score - scored[1].score < 0.08) {
      return [];
    }
    return suggestions(
      scored.first.record,
      previewFilled: previewFilled,
      allowKeyMismatch: true,
    );
  }
}

bool isBankableSubmission(
  Site site,
  WorksheetFlowPage origin,
  WorksheetFlowPage result,
  List<AnswerBankRecord> records, {
  bool hasPublishedAnswers = false,
}) {
  final gradeVerified =
      result.explicitFullMarks || site == Site.chaoxing && hasPublishedAnswers;
  if (!supportsAnswerBank(site) ||
      records.isEmpty ||
      result.phase != WorksheetPhase.review ||
      !gradeVerified ||
      result.rejected ||
      origin.phase != WorksheetPhase.editor ||
      origin.key != result.key ||
      origin.answerBankScope.isEmpty ||
      origin.answerBankScope != result.answerBankScope) {
    return false;
  }
  if (site != Site.chaoxing) return true;
  final previous = origin.quiz;
  final current = result.quiz;
  return previous != null &&
      current != null &&
      previous.key == current.key &&
      previous.slot == current.slot &&
      result.attempt.isNotEmpty &&
      (origin.attempt == result.attempt ||
          previous.instance != current.instance);
}

class AnswerBankProblem implements Exception {
  const AnswerBankProblem(this.message, {this.authorization = false});

  final String message;
  final bool authorization;
}

class HistoricalBankResult {
  const HistoricalBankResult(this.message, [this.records = const []]);

  static const noReview = HistoricalBankResult('未找到可核验的历史批阅');

  final String message;
  final List<AnswerBankRecord> records;

  static HistoricalBankResult fromWeb(Site site, Object? value) {
    if (value is! Map || value['scope'] is! String) {
      return noReview;
    }
    if (value['grade'] != 'full') {
      return HistoricalBankResult(
        value['grade'] == 'incomplete' ? '这次作答未满分' : '无法核验这次作答的满分成绩',
      );
    }
    final fields = value['fields'];
    if (fields is! List || fields.isEmpty || fields.length > 1000) {
      return const HistoricalBankResult('已核验满分，但没有可匹配的逐题答案');
    }
    final drafts = <WorksheetDraft>[];
    for (final field in fields.whereType<Map>()) {
      try {
        final blank = Blank.fromJson(Map<String, dynamic>.from(field));
        if (blank.isEssay ||
            blank.prompt.contains('[页面文字超长，后续内容未读取]') ||
            site == Site.chaoxing &&
                (blank.quizKey != value['scope'] ||
                    blank.bankIdentity.isEmpty &&
                        blank.questionStemSignature.isEmpty)) {
          continue;
        }
        drafts.add(WorksheetDraft(blank, field));
      } on TypeError {
        continue;
      }
    }
    final records = AnswerBankQuestion.read(
      site,
      value['scope'] as String,
      drafts,
    ).map((question) => question.submitted()).nonNulls.toList();
    return HistoricalBankResult(
      records.isEmpty ? '已核验满分，但没有可匹配的逐题答案' : '可补录 ${records.length} 题',
      records,
    );
  }
}

class AnswerBank {
  AnswerBank({Uri? site}) : _site = site ?? studyUpdateSite;

  final Uri _site;
  static const _timeout = Duration(seconds: 8);
  static const _maxBytes = 256 * 1024;
  String _path(String key) => '${studyUpdateDirectory}answer-bank/v1/$key.json';

  Future<({List<DraftAnswer> answers, int failed})> lookup(
    List<AnswerBankQuestion> questions, {
    bool previewFilled = false,
  }) async {
    final matches = <String, List<DraftAnswer>>{};
    Future<List<Object?>>? fuzzyCandidateFuture;
    var failed = 0;
    await _batch(questions, (client, question) async {
      try {
        var suggestions = question.suggestions(
          await _request(client, 'GET', question.key),
          previewFilled: previewFilled,
        );
        if (suggestions.isEmpty &&
            question._legacyKey.isNotEmpty &&
            question._legacyKey != question.key) {
          suggestions = question.suggestions(
            await _request(client, 'GET', question._legacyKey),
            previewFilled: previewFilled,
          );
        }
        if (suggestions.isEmpty) {
          fuzzyCandidateFuture ??= _fuzzyCandidates(client);
          final candidates = await fuzzyCandidateFuture!;
          suggestions = question.fuzzySuggestions(
            candidates,
            previewFilled: previewFilled,
          );
        }
        matches[question.key] = suggestions;
      } on AnswerBankProblem catch (problem) {
        failed++;
        if (problem.authorization || failed == questions.length) rethrow;
      }
    });
    return (
      answers: [for (final question in questions) ...?matches[question.key]],
      failed: failed,
    );
  }

  Future<void> sync(List<AnswerBankRecord> records) async {
    if (records.isEmpty) return;
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final listed = await _tryListCandidateKeys(client);
      if (listed != null) {
        await _batchWithClient(
          client,
          records.where((record) => !listed.contains(record.key)).toList(),
          (record) => _request(client, 'PUT', record.key, body: record.toJson()),
        );
        return;
      }
      await _batchWithClient(client, records, (record) async {
        final existing = await _request(client, 'GET', record.key);
        if (existing is Map &&
            existing['version'] == 1 &&
            existing['key'] == record.key &&
            existing['answers'] is List) {
          return;
        }
        if (existing != null) {
          throw const AnswerBankProblem('题库已有此记录，但格式有误，未覆盖。');
        }
        await _request(client, 'PUT', record.key, body: record.toJson());
      });
    } finally {
      client.close(force: true);
    }
  }

  Future<Set<String>> existing(List<AnswerBankRecord> records) async {
    if (records.isEmpty) return {};
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final listed = await _tryListCandidateKeys(client);
      if (listed != null) {
        return {
          for (final record in records)
            if (listed.contains(record.key)) record.key,
        };
      }
      final keys = <String>{};
      await _batchWithClient(client, records, (record) async {
        final value = await _request(client, 'GET', record.key);
        if (value is Map &&
            value['version'] == 1 &&
            value['key'] == record.key &&
            value['answers'] is List) {
          keys.add(record.key);
        } else if (value != null) {
          throw const AnswerBankProblem('题库已有记录格式有误，未覆盖。');
        }
      });
      return keys;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _batch<T>(
    List<T> items,
    Future<void> Function(HttpClient, T) action,
  ) async {
    if (items.isEmpty) return;
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      await _batchWithClient(client, items, (item) => action(client, item));
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _batchWithClient<T>(
    HttpClient client,
    List<T> items,
    Future<void> Function(T) action,
  ) async {
    if (items.isEmpty) return;
    const concurrency = 8;
    await (() async {
      for (var start = 0; start < items.length; start += concurrency) {
        await Future.wait(
          items.skip(start).take(concurrency).map(action),
        );
      }
    })().timeout(
      const Duration(seconds: 40),
      onTimeout: () => throw const AnswerBankProblem('访问题库超时，请稍后重试。'),
    );
  }

  Future<List<Object?>> _fuzzyCandidates(HttpClient client) async {
    final keys = await _listCandidateKeys(client);
    if (keys.isEmpty) return [];
    final candidates = <Object?>[];
    for (final key in keys.take(200)) {
      try {
        final value = await _request(client, 'GET', key);
        if (value is Map && value['fuzzy'] is List) candidates.add(value);
      } on AnswerBankProblem catch (problem) {
        if (problem.authorization) rethrow;
      }
    }
    return candidates;
  }

  Future<List<String>> _listCandidateKeys(HttpClient client) async =>
      await _tryListCandidateKeys(client) ?? [];

  Future<List<String>?> _tryListCandidateKeys(HttpClient client) async {
    try {
      final keys = <String>[];
      for (var page = 1; page <= 10; page++) {
        final request = await client.postUrl(_site.resolve('/api/fs/list'));
        request.followRedirects = false;
        request.headers
          ..set(HttpHeaders.cacheControlHeader, 'no-cache')
          ..contentType = ContentType.json;
        request.write(
          jsonEncode({
            'path': '${studyUpdateDirectory}answer-bank/v1',
            'password': '',
            'page': page,
            'per_page': 200,
          }),
        );
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          return null;
        }
        final result = await _readJson(response);
        if (result?['code'] != 200) return null;
        final data = result?['data'];
        final content = data is Map ? data['content'] ?? data['files'] : null;
        if (content is! List) return null;
        keys.addAll([
          for (final item in content.whereType<Map>())
            if (item['name'] is String &&
                (item['name'] as String).endsWith('.json'))
              (item['name'] as String).substring(
                0,
                (item['name'] as String).length - '.json'.length,
              ),
        ]);
        if (content.length < 200) break;
        final total = data is Map ? data['total'] : null;
        if (total is int && keys.length >= total) break;
      }
      return keys;
    } on Exception {
      return null;
    }
  }

  Future<Object?> _request(
    HttpClient client,
    String method,
    String key, {
    Map<String, Object>? body,
  }) async {
    try {
      if (_site.scheme != 'https' &&
          !(_site.scheme == 'http' &&
              InternetAddress.tryParse(_site.host)?.isLoopback == true)) {
        throw const AnswerBankProblem('请使用支持 HTTPS 的更新站连接题库。');
      }
      return await (() async {
        final path = _path(key);
        if (method == 'GET') {
          final request = await client.postUrl(_site.resolve('/api/fs/get'));
          request.followRedirects = false;
          request.headers
            ..set(HttpHeaders.cacheControlHeader, 'no-cache')
            ..contentType = ContentType.json;
          request.write(jsonEncode({'path': path, 'password': ''}));
          final response = await request.close();
          _checkPermission(response.statusCode, write: false);
          if (response.statusCode == 404) {
            await response.drain<void>();
            return null;
          }
          final result = await _readJson(response);
          final code = result?['code'];
          _checkPermission(code, write: false);
          if (response.statusCode != 200 || code != 200) {
            final message = '${result?['message'] ?? ''}'.toLowerCase();
            if (code == 404 ||
                code == 500 && message.contains('object not found')) {
              return null;
            }
            throw const AnswerBankProblem('更新站暂时无法读取题库。');
          }
          final data = result?['data'];
          final raw = data is Map ? data['raw_url'] : null;
          if (raw is! String || raw.isEmpty) {
            throw const AnswerBankProblem('更新站未返回题库下载地址。');
          }
          final download = _sameSiteUri(raw, key);
          final read = await client.getUrl(download);
          read.followRedirects = false;
          read.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
          final downloaded = await read.close();
          if (downloaded.statusCode == HttpStatus.notFound) {
            await downloaded.drain<void>();
            return null;
          }
          if (downloaded.statusCode != HttpStatus.ok) {
            await downloaded.drain<void>();
            throw AnswerBankProblem(
              '更新站返回 HTTP ${downloaded.statusCode}，暂时无法读取题库。',
            );
          }
          return jsonDecode(await _readText(downloaded));
        }
        final bytes = utf8.encode(jsonEncode(body));
        if (bytes.length > _maxBytes) {
          throw const AnswerBankProblem('这组答案超过题库单条记录的大小限制。');
        }
        final request = await client.putUrl(_site.resolve('/api/fs/put'));
        request.followRedirects = false;
        request.headers
          ..set('File-Path', Uri.encodeComponent(path))
          ..set('As-Task', 'false')
          ..set('Overwrite', 'false')
          ..contentType = ContentType.json;
        request.contentLength = bytes.length;
        request.add(bytes);
        final response = await request.close();
        _checkPermission(response.statusCode, write: true);
        final result = await _readJson(response);
        final code = result?['code'];
        _checkPermission(code, write: true);
        if (response.statusCode == 200 && code == 200) {
          return null;
        }
        if (code == 500 &&
            '${result?['message']}'.contains('object not found')) {
          throw const AnswerBankProblem('更新站尚未建好题库目录，已核验答案暂未同步。');
        }
        throw AnswerBankProblem('更新站暂时无法写入题库（HTTP ${response.statusCode}）。');
      })().timeout(_timeout);
    } on AnswerBankProblem {
      rethrow;
    } on FormatException {
      throw const AnswerBankProblem('题库记录格式有误。');
    } on Exception {
      throw const AnswerBankProblem('暂时无法连接题库，请稍后重试。');
    }
  }

  void _checkPermission(Object? status, {required bool write}) {
    if (status == 401 || status == 403) {
      throw AnswerBankProblem(
        write ? '更新站未开放题库的游客上传权限，已核验答案暂未同步。' : '更新站未开放题库的游客读取权限。',
        authorization: true,
      );
    }
  }

  Uri _sameSiteUri(String value, String key) {
    final uri = _site.resolve(value);
    if (uri.scheme != _site.scheme ||
        uri.authority != _site.authority ||
        !uri.path.endsWith('/$key.json')) {
      throw const AnswerBankProblem('更新站返回了不受信任的题库地址。');
    }
    return uri;
  }

  Future<Map<String, dynamic>?> _readJson(HttpClientResponse response) async {
    final text = await _readText(response);
    if (text.isEmpty) return null;
    try {
      final value = jsonDecode(text);
      if (value is Map<String, dynamic>) return value;
      throw const FormatException('Expected OpenList object');
    } on FormatException {
      throw const AnswerBankProblem('更新站返回的题库响应格式有误。');
    }
  }

  Future<String> _readText(HttpClientResponse response) async {
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > _maxBytes) {
        throw const AnswerBankProblem('题库返回的记录过大。');
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }
}
