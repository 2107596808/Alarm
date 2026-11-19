import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pdfrx_engine/pdfrx_engine.dart';

const materialFileLimit = 32 * 1024 * 1024;
const _textLimit = 1500000;
const _excerptSize = 1050;
final _courseId = RegExp(r'^\d{1,18}$');

String? validCourseId(String? value) =>
    value != null && _courseId.hasMatch(value) ? value : null;

String? materialCourseOnPage(Uri? page) {
  if (page == null ||
      page.scheme != 'https' ||
      !page.host.endsWith('.chaoxing.com') ||
      !const {
        '/mycourse/studentstudy',
        '/mooc-ans/mycourse/studentcourse',
        '/mooc2-ans/mycourse/studentcourse',
        '/mooc2-ans/mycourse/stu',
        '/mooc-ans/work/doHomeWorkNew',
      }.contains(page.path)) {
    return null;
  }
  return validCourseId(
    page.queryParameters['courseId'] ?? page.queryParameters['courseid'],
  );
}

class MaterialProblem implements Exception {
  const MaterialProblem(this.message);
  final String message;
}

class MaterialExcerpt {
  const MaterialExcerpt(this.location, this.text);
  final String location;
  final String text;
}

class CourseMaterial {
  const CourseMaterial(this.id, this.title, this.chapter, this.excerpts);
  final String id;
  final String title;
  final String chapter;
  final List<MaterialExcerpt> excerpts;

  Map<String, Object> toJson() => {
    'title': title,
    'chapter': chapter,
    'excerpts': [
      for (final excerpt in excerpts) [excerpt.location, excerpt.text],
    ],
  };

  factory CourseMaterial.fromJson(String id, Map<String, dynamic> json) =>
      CourseMaterial(id, json['title'] as String, json['chapter'] as String, [
        for (final row in json['excerpts'] as List)
          MaterialExcerpt(row[0] as String, row[1] as String),
      ]);
}

class MaterialReference {
  const MaterialReference(this.title, this.excerpt);
  final String title;
  final MaterialExcerpt excerpt;
}

class MaterialLibrary {
  const MaterialLibrary(this.directory);
  final Directory directory;

  Directory _folder(String courseId) {
    if (validCourseId(courseId) == null) {
      throw const MaterialProblem('无法识别当前超星课程。');
    }
    return Directory('${directory.path}/materials/$courseId');
  }

  Future<List<CourseMaterial>> load(String courseId) async {
    final folder = _folder(courseId);
    if (!await folder.exists()) return [];
    final result = <CourseMaterial>[];
    await for (final item in folder.list(followLinks: false)) {
      final name = item.uri.pathSegments.last;
      if (item is! File || !RegExp(r'^\d+-\d+\.json$').hasMatch(name)) {
        continue;
      }
      result.add(
        CourseMaterial.fromJson(
          name.substring(0, name.length - 5),
          jsonDecode(await item.readAsString()) as Map<String, dynamic>,
        ),
      );
    }
    return result..sort((left, right) => right.id.compareTo(left.id));
  }

  Future<void> add(
    String courseId, {
    required String title,
    required String chapter,
    required List<MaterialExcerpt> excerpts,
  }) async {
    if (title.trim().isEmpty) {
      throw const MaterialProblem('请填写资料名称。');
    }
    if (excerpts.isEmpty) {
      throw const MaterialProblem('没有可检索的文字。扫描版 PDF 可先转为文字，再粘贴或导入。');
    }
    final id =
        '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 31)}';
    final material = CourseMaterial(id, title.trim(), chapter.trim(), excerpts);
    final folder = await _folder(courseId).create(recursive: true);
    final temporary = File('${folder.path}/$id.tmp');
    try {
      await temporary.writeAsString(jsonEncode(material.toJson()), flush: true);
      await temporary.rename('${folder.path}/$id.json');
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<void> remove(String courseId, String id) async {
    if (!RegExp(r'^\d+-\d+$').hasMatch(id)) {
      throw const MaterialProblem('无法识别这份资料。');
    }
    await File('${_folder(courseId).path}/$id.json').delete();
  }
}

List<MaterialExcerpt> textExcerpts(String text) {
  if (text.length > _textLimit) {
    throw const MaterialProblem('资料文字过长，请按章节分开导入。');
  }
  final paragraphs = text
      .replaceFirst('\ufeff', '')
      .replaceAll('\r\n', '\n')
      .split(RegExp(r'\n[ \t]*\n+|\f'));
  final excerpts = <MaterialExcerpt>[];
  var paragraph = 0;
  for (final part in paragraphs) {
    if (part.trim().isEmpty) continue;
    paragraph++;
    excerpts.addAll(_splitExcerpt('第 $paragraph 段', part));
  }
  return excerpts;
}

Future<List<MaterialExcerpt>> pdfExcerpts(Uint8List bytes) async {
  await PdfrxEntryFunctions.instance.init();
  final document = await PdfDocument.openData(bytes);
  try {
    if (document.pages.length > 500) {
      throw const MaterialProblem('PDF 超过 500 页，请按章节分开导入。');
    }
    final excerpts = <MaterialExcerpt>[];
    var length = 0;
    for (final page in document.pages) {
      final text = (await page.loadText())?.fullText ?? '';
      length += text.length;
      if (length > _textLimit) {
        throw const MaterialProblem('资料文字过长，请按章节分开导入。');
      }
      excerpts.addAll(_splitExcerpt('PDF 第 ${page.pageNumber} 页', text));
    }
    return excerpts;
  } finally {
    await document.dispose();
  }
}

Iterable<MaterialExcerpt> _splitExcerpt(String location, String text) sync* {
  final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  var offset = 0;
  while (offset < normalized.length) {
    var end = min(offset + _excerptSize, normalized.length);
    if (end < normalized.length) {
      final space = normalized.lastIndexOf(' ', end);
      if (space > offset + _excerptSize * 0.7) end = space;
      if ((normalized.codeUnitAt(end) & 0xfc00) == 0xdc00) end--;
    }
    yield MaterialExcerpt(location, normalized.substring(offset, end).trim());
    offset = end;
  }
}

final _unit = RegExp(
  r'(?:\b(?:b\d+)?u(?:nit)?[\s._-]*([0-9]+)\b)|第\s*([零一二三四五六七八九十0-9]+)\s*单元',
  caseSensitive: false,
);
const _chineseUnits = {
  '一': '1',
  '二': '2',
  '三': '3',
  '四': '4',
  '五': '5',
  '六': '6',
  '七': '7',
  '八': '8',
  '九': '9',
  '十': '10',
};
Set<String> _units(String text) => {
  for (final match in _unit.allMatches(text))
    match[1] ?? _chineseUnits[match[2]] ?? match[2]!,
};

final _words = RegExp(r'[a-z]{3,}|[\u3400-\u9fff]+');
const _stop = {
  'and',
  'are',
  'behind',
  'blank',
  'choose',
  'complete',
  'each',
  'fill',
  'for',
  'following',
  'from',
  'have',
  'into',
  'pair',
  'passage',
  'question',
  'read',
  'sentence',
  'text',
  'that',
  'the',
  'their',
  'there',
  'this',
  'use',
  'was',
  'were',
  'what',
  'which',
  'with',
  'word',
  'words',
  'work',
  'you',
  '填空',
  '空题',
  '题图',
  '根据',
  '课文',
  '单元',
  '回答',
  '题目',
  '阅读',
};

Set<String> _terms(String text) {
  final terms = <String>{};
  for (final match in _words.allMatches(text.toLowerCase())) {
    final word = match[0]!;
    if (word.codeUnitAt(0) < 128) {
      terms.add(word);
    } else {
      for (var index = 0; index + 1 < word.length; index++) {
        terms.add(word.substring(index, index + 2));
      }
    }
  }
  return terms.difference(_stop);
}

List<MaterialReference> findMaterialReferences(
  List<CourseMaterial> materials, {
  required String question,
  required String chapter,
}) {
  final questionTerms = _terms(question);
  final chapterTerms = _terms(chapter);
  final currentUnits = _units(chapter);
  final scored = <({int score, MaterialReference reference})>[];
  for (final material in materials) {
    final taggedUnits = _units('${material.chapter} ${material.title}');
    final matchedUnit = currentUnits.intersection(taggedUnits).isNotEmpty;
    if (currentUnits.isNotEmpty && taggedUnits.isNotEmpty && !matchedUnit) {
      continue;
    }
    final titleMatches = _terms('${material.chapter} ${material.title}')
        .intersection(chapterTerms)
        .length;
    for (final excerpt in material.excerpts) {
      final terms = _terms(excerpt.text);
      final topicMatches = terms.intersection(questionTerms).length;
      final chapterMatches = terms.intersection(chapterTerms).length;
      if (topicMatches == 0 && chapterMatches == 0 && !matchedUnit) continue;
      final score =
          topicMatches * 5 +
          chapterMatches * 2 +
          titleMatches +
          (matchedUnit ? 6 : 0);
      scored.add((
        score: score,
        reference: MaterialReference(material.title, excerpt),
      ));
    }
  }
  scored.sort((left, right) => right.score.compareTo(left.score));
  final present = <String>{};
  return [
    for (final item in scored)
      if (present.add(item.reference.excerpt.text)) item.reference,
  ].take(5).toList();
}
