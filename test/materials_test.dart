import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/materials.dart';
import 'package:study_alarm/study.dart';

Uint8List _package(Map<String, String> xml) {
  final archive = Archive();
  for (final part in xml.entries) {
    archive.add(ArchiveFile.bytes(part.key, utf8.encode(part.value)));
  }
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  test('扫描件识别使用已配置的图片模型并保留原页码', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      expect(request.uri.path, '/ocr/chat/completions');
      expect(request.headers.value('authorization'), 'Bearer mock-key');
      final data = jsonDecode(await utf8.decoder.bind(request).join());
      expect(data['model'], 'custom-vision');
      expect(
        data['messages'].last['content'].last['image_url']['url'],
        'data:image/jpeg;base64,AA==',
      );
      request.response.write(
        '{"choices":[{"message":{"content":"Read the title."}}]}',
      );
      await request.response.close();
    });
    final result = await recognizeMaterialImage(
      AiSettings(
        'http://127.0.0.1:${server.port}/ocr',
        'custom-vision',
        'mock-key',
        vision: true,
      ),
      const MaterialPageImage('PDF 第 9 页', 'data:image/jpeg;base64,AA=='),
    );
    expect(result.single.location, 'PDF 第 9 页（图片识别）');
    expect(result.single.text, 'Read the title.');
  });

  test('Word 保留正文、单元格和脚注的出处', () async {
    final result = await readMaterialFile(
      _package({
        'word/document.xml': '''
        <w:document xmlns:w="urn:word"><w:body>
          <w:p><w:r><w:t>River </w:t></w:r><w:r><w:t>legend.</w:t></w:r></w:p>
          <w:tbl><w:tr><w:tc><w:p><w:r><w:t>Cell</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
        </w:body></w:document>''',
        'word/footnotes.xml': '<w:footnotes xmlns:w="urn:word"><w:p><w:r><w:t>A note.</w:t></w:r></w:p></w:footnotes>',
      }),
      'docx',
    );
    expect(result.excerpts.map((excerpt) => excerpt.text), [
      'River legend.',
      'Cell',
      'A note.',
    ]);
    expect(result.excerpts.first.location, 'Word 正文 · 第 1 段');
    expect(result.excerpts.last.location, contains('Word 脚注'));
  });

  test('PowerPoint 按放映顺序提取文字和讲者备注', () async {
    String slide(String text) =>
        '<p:sld xmlns:p="urn:slides" xmlns:a="urn:draw"><a:p><a:r><a:t>$text</a:t></a:r></a:p></p:sld>';
    final result = await readMaterialFile(
      _package({
        'ppt/presentation.xml': '''
        <p:presentation xmlns:p="urn:slides" xmlns:r="urn:refs">
          <p:sldIdLst><p:sldId r:id="r2"/><p:sldId r:id="r1"/></p:sldIdLst>
        </p:presentation>''',
        'ppt/_rels/presentation.xml.rels': '''
        <Relationships><Relationship Id="r1" Target="slides/slide1.xml"/>
          <Relationship Id="r2" Target="slides/slide2.xml"/></Relationships>''',
        'ppt/slides/slide1.xml': slide('Second'),
        'ppt/slides/slide2.xml': slide('First'),
        'ppt/slides/_rels/slide2.xml.rels': '<Relationships><Relationship Id="note" Target="../notesSlides/notesSlide2.xml"/></Relationships>',
        'ppt/notesSlides/notesSlide2.xml': slide('Presenter notes'),
      }),
      'pptx',
    );
    expect(result.excerpts.map((excerpt) => excerpt.text), [
      'First',
      'Presenter notes',
      'Second',
    ]);
    expect(result.excerpts[1].location, 'PPT 第 1 页 讲者备注');
    expect(result.excerpts.last.location, 'PPT 第 2 页');
  });
}
