import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:image/image.dart' as raster;
import 'package:pdfrx_engine/pdfrx_engine.dart';
import 'package:xml/xml.dart';

const materialFileLimit = 32 * 1024 * 1024;
const _textLimit = 1500000;
const _excerptSize = 1050;
const _shortSectionLimit = 6500;
const _shortSectionExcerpts = 24;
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

  factory CourseMaterial.fromJson(String id, Object? json) {
    const invalid = FormatException('课程资料格式无效。');
    if (json
        case {
          'title': final String title,
          'chapter': final String chapter,
          'excerpts': final List rows,
        }
        when title.trim().isNotEmpty && rows.isNotEmpty) {
      final excerpts = <MaterialExcerpt>[];
      for (final row in rows) {
        if (row case [final String location, final String text]) {
          excerpts.add(MaterialExcerpt(location, text));
        } else {
          throw invalid;
        }
      }
      return CourseMaterial(id, title, chapter, excerpts);
    }
    throw invalid;
  }
}

class MaterialReference {
  const MaterialReference(this.title, this.excerpt);
  final String title;
  final MaterialExcerpt excerpt;
}

class MaterialPageImage {
  const MaterialPageImage(this.location, this.data);
  final String location;
  final String data;
}

class MaterialContent {
  const MaterialContent(this.excerpts, this.images, {this.notice});

  final List<MaterialExcerpt> excerpts;
  final List<MaterialPageImage> images;
  final String? notice;
}

class QuestionDocument {
  const QuestionDocument(this.title, this.source, this.referrer);
  final String title;
  final String source;
  final String referrer;

  String get key => '$referrer\n$source';

  factory QuestionDocument.fromJson(Map row) => QuestionDocument(
    row['title'] as String,
    row['source'] as String,
    row['referrer'] as String,
  );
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

  Future<List<CourseMaterial>> load(
    String courseId, {
    void Function()? onSkipped,
  }) async {
    final folder = _folder(courseId);
    if (!await folder.exists()) return [];
    final result = <CourseMaterial>[];
    await for (final item in folder.list(followLinks: false)) {
      final name = item.uri.pathSegments.last;
      if (item is! File || !RegExp(r'^\d+-\d+\.json$').hasMatch(name)) {
        continue;
      }
      try {
        result.add(
          CourseMaterial.fromJson(
            name.substring(0, name.length - 5),
            jsonDecode(await item.readAsString()),
          ),
        );
      } on FormatException {
        onSkipped?.call();
      } on FileSystemException {
        onSkipped?.call();
      }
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
      throw const MaterialProblem('资料里没有识别到可检索的文字。');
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

Future<List<MaterialExcerpt>> pdfExcerpts(Uint8List bytes) async =>
    (await _pdfMaterial(bytes, maxPages: 500)).excerpts;

Future<MaterialContent> readMaterialFile(
  Uint8List bytes,
  String extension, {
  int imageLimit = 0,
  bool pageBounded = false,
  bool Function()? isCurrent,
}) async {
  if (bytes.length > materialFileLimit) {
    throw const MaterialProblem('文件超过 32 MB，请按章节分开导入。');
  }
  return switch (extension) {
    'pdf' => _pdfMaterial(
      bytes,
      maxPages: pageBounded ? 40 : 500,
      imageLimit: imageLimit,
      pageBounded: pageBounded,
      isCurrent: isCurrent,
    ),
    'docx' ||
    'pptx' => Isolate.run(() => _officeMaterial(bytes, extension, imageLimit)),
    'txt' || 'md' => MaterialContent(textExcerpts(utf8.decode(bytes)), []),
    _ => throw const MaterialProblem(
      '支持 PDF、DOCX、PPTX、UTF-8 TXT 和 Markdown 文件。',
    ),
  };
}

Future<MaterialContent> _pdfMaterial(
  Uint8List bytes, {
  required int maxPages,
  int imageLimit = 0,
  bool pageBounded = false,
  bool Function()? isCurrent,
}) async {
  await PdfrxEntryFunctions.instance.init();
  final document = await PdfDocument.openData(bytes);
  try {
    if (!pageBounded && document.pages.length > maxPages) {
      throw const MaterialProblem('PDF 超过 500 页，请按章节分开导入。');
    }
    final excerpts = <MaterialExcerpt>[];
    final images = <MaterialPageImage>[];
    var length = 0;
    var unread = 0;
    for (final page in document.pages.take(maxPages)) {
      if (isCurrent?.call() == false) break;
      final location = 'PDF 第 ${page.pageNumber} 页';
      final text = (await page.loadText())?.fullText ?? '';
      length += text.length;
      if (length > _textLimit) {
        throw const MaterialProblem('资料文字过长，请按章节分开导入。');
      }
      excerpts.addAll(_splitExcerpt(location, text));
      if (text.replaceAll(RegExp(r'\s'), '').length >= 12) continue;
      if (images.length >= imageLimit) {
        if (text.trim().length < 4) unread++;
        continue;
      }
      final longest = max(page.width, page.height);
      if (longest <= 0 || !longest.isFinite) {
        unread++;
        continue;
      }
      final width = max(1, (page.width / longest * 1750).round());
      final height = max(1, (page.height / longest * 1750).round());
      final rendered = await page.render(
        width: width,
        height: height,
        fullWidth: width.toDouble(),
        fullHeight: height.toDouble(),
        annotationRenderingMode: PdfAnnotationRenderingMode.none,
      );
      if (rendered == null) {
        unread++;
        continue;
      }
      final Uint8List pixels;
      try {
        pixels = Uint8List.fromList(rendered.pixels);
      } finally {
        rendered.dispose();
      }
      final image = await Isolate.run(
        () => _dataImage(
          raster.Image.fromBytes(
            width: width,
            height: height,
            bytes: pixels.buffer,
            order: raster.ChannelOrder.bgra,
          ),
        ),
      );
      if (image == null) {
        unread++;
      } else {
        images.add(MaterialPageImage(location, image));
      }
    }
    final notices = [
      if (document.pages.length > maxPages)
        'PDF 读取了前 $maxPages/${document.pages.length} 页',
      if (unread > 0) '$unread 页扫描内容未能读取',
    ];
    return MaterialContent(
      excerpts,
      images,
      notice: notices.isEmpty ? null : notices.join('，'),
    );
  } finally {
    await document.dispose();
  }
}

String? _dataImage(raster.Image original) {
  final scale = 1750 / max(original.width, original.height);
  final picture = scale >= 1
      ? original
      : raster.copyResize(
          original,
          width: max(1, (original.width * scale).round()),
          height: max(1, (original.height * scale).round()),
          interpolation: raster.Interpolation.average,
        );
  final jpeg = raster.encodeJpg(picture, quality: 88);
  return jpeg.length > 1180000
      ? null
      : 'data:image/jpeg;base64,${base64Encode(jpeg)}';
}

MaterialContent _officeMaterial(
  Uint8List bytes,
  String extension,
  int imageLimit,
) {
  final archive = ZipDecoder().decodeBytes(bytes, verify: true);
  final excerpts = <MaterialExcerpt>[];
  final images = <MaterialPageImage>[];
  var missedImages = 0;
  var length = 0;
  XmlElement? read(String path) {
    final entry = archive.findFile(path);
    if (entry == null) return null;
    if (entry.size < 0 || entry.size > 6 * 1024 * 1024) {
      throw const MaterialProblem('文档内容过大，请按章节分开导入。');
    }
    return XmlDocument.parse(utf8.decode(entry.content)).rootElement;
  }

  Map<String, String> relations(String path) {
    final offset = path.lastIndexOf('/');
    final relationships = read(
      '${path.substring(0, offset)}/_rels/${path.substring(offset + 1)}.rels',
    );
    if (relationships == null) return const {};
    return {
      for (final relation in relationships.childElements)
        if (relation.name.local == 'Relationship' &&
            relation.getAttribute('TargetMode') != 'External' &&
            relation.getAttribute('Id') != null)
          if (relation.getAttribute('Target') case final String target
              when !target.contains('\\') &&
                  !target.contains(':') &&
                  !target.startsWith('//'))
            relation.getAttribute('Id')!: Uri(path: '/$path')
                .resolve(target)
                .path
                .substring(1),
    };
  }

  void addPart(String path, String label, {required bool word}) {
    final xml = read(path);
    if (xml == null) return;
    for (final paragraph in xml.descendantElements.where(
      (element) => element.name.local == 'p',
    )) {
      final text = paragraph.descendantElements
          .where((element) => element.name.local == 't')
          .map((element) => element.innerText)
          .join();
      length += text.length;
      if (length > _textLimit) throw const MaterialProblem('资料文字过长，请按章节分开导入。');
      excerpts.addAll(
        _splitExcerpt(
          word ? '$label · 第 ${excerpts.length + 1} 段' : label,
          text,
        ),
      );
    }
    final embeds = <String>{
      for (final node in xml.descendantElements)
        if (node.name.local == 'blip')
          if (node.attributes
                  .where((attr) => attr.name.local == 'embed')
                  .firstOrNull
                  ?.value
              case final String id)
            id,
    };
    if (embeds.isEmpty) return;
    final links = relations(path);
    for (final id in embeds) {
      final target = links[id];
      if (target == null || !RegExp(r'^(word|ppt)/media/').hasMatch(target)) {
        continue;
      }
      final file = archive.findFile(target);
      if (images.length >= imageLimit ||
          file == null ||
          file.size <= 0 ||
          file.size > 8 * 1024 * 1024 ||
          !RegExp(
            r'\.(?:png|jpe?g|gif|webp|bmp)$',
            caseSensitive: false,
          ).hasMatch(target)) {
        missedImages++;
        continue;
      }
      final bitmap = raster.decodeImage(file.content);
      final data = bitmap == null ? null : _dataImage(bitmap);
      if (data == null) {
        missedImages++;
      } else {
        images.add(MaterialPageImage('$label · 插图 ${images.length + 1}', data));
      }
    }
  }

  if (extension == 'docx') {
    addPart('word/document.xml', 'Word 正文', word: true);
    addPart('word/footnotes.xml', 'Word 脚注', word: true);
    addPart('word/endnotes.xml', 'Word 尾注', word: true);
  } else {
    const path = 'ppt/presentation.xml';
    final xml = read(path);
    final links = relations(path);
    final order = [
      if (xml != null)
        for (final node in xml.descendantElements.where(
          (node) => node.name.local == 'sldId',
        ))
          if (links[node.getAttribute('r:id')] case final String slide) slide,
    ];
    final names = order.isNotEmpty
        ? order
        : (archive.files
              .map((file) => file.name)
              .where(
                (name) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(name),
              )
              .toList()
            ..sort(
              (left, right) =>
                  _slideNumber(left).compareTo(_slideNumber(right)),
            ));
    if (names.length > 500) throw const MaterialProblem('PPT 超过 500 页，请分开导入。');
    for (final (index, slide) in names.indexed) {
      if (!slide.startsWith('ppt/slides/')) continue;
      final label = 'PPT 第 ${index + 1} 页';
      addPart(slide, label, word: false);
      for (final notes in relations(
        slide,
      ).values.where((path) => path.startsWith('ppt/notesSlides/'))) {
        addPart(notes, '$label 讲者备注', word: false);
      }
    }
  }
  return MaterialContent(
    excerpts,
    images,
    notice: missedImages == 0 ? null : '$missedImages 张 Office 插图未能读取',
  );
}

int _slideNumber(String name) =>
    int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(name)?[1] ?? '') ?? 0;

List<MaterialExcerpt> recognizedMaterialText(String location, String text) =>
    _splitExcerpt(location, text).toList();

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
  r'\b(?:b\d+)?u(?:nit)?[\s._-]*([0-9]+)(?=\b|t[ab]\b)|第\s*([零一二三四五六七八九十0-9]+)\s*单元',
  caseSensitive: false,
);
final _textSection = RegExp(
  r'\b(?:text\s+|\w*u\d+\s*t)([ab])\b',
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
Set<String> _textSections(String text) => {
  for (final match in _textSection.allMatches(text.toLowerCase())) match[1]!,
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
  final currentSections = _textSections(chapter);
  final scored = <({int score, MaterialReference reference})>[];
  CourseMaterial? bestSection;
  var bestSectionScore = -1;
  for (final material in materials) {
    final materialHeading = '${material.chapter} ${material.title}';
    final taggedUnits = _units(materialHeading);
    final matchedUnit = currentUnits.intersection(taggedUnits).isNotEmpty;
    if (currentUnits.isNotEmpty && taggedUnits.isNotEmpty && !matchedUnit) {
      continue;
    }
    final taggedSections = _textSections(materialHeading);
    if (currentSections.isNotEmpty &&
        taggedSections.isNotEmpty &&
        currentSections.intersection(taggedSections).isEmpty) {
      continue;
    }
    final exactSection =
        matchedUnit &&
        currentUnits.length == 1 &&
        taggedUnits.length == 1 &&
        currentSections.length == 1 &&
        taggedSections.length == 1;
    final titleMatches = _terms(materialHeading)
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
      if (exactSection && score > bestSectionScore) {
        bestSection = material;
        bestSectionScore = score;
      }
      scored.add((
        score: score,
        reference: MaterialReference(material.title, excerpt),
      ));
    }
  }
  final present = <String>{};
  if (bestSection != null &&
      bestSection.excerpts.length <= _shortSectionExcerpts &&
      bestSection.excerpts.fold(
            0,
            (sum, excerpt) => sum + excerpt.text.length,
          ) <=
          _shortSectionLimit) {
    return [
      for (final excerpt in bestSection.excerpts)
        if (present.add(excerpt.text))
          MaterialReference(bestSection.title, excerpt),
    ];
  }
  scored.sort((left, right) => right.score.compareTo(left.score));
  return [
    for (final item in scored)
      if (present.add(item.reference.excerpt.text)) item.reference,
  ].take(5).toList();
}
