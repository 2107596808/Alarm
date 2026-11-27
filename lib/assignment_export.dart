import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive_io.dart';

import 'answer.dart';
import 'materials.dart';
import 'question_media.dart';
import 'question_media_processing.dart';
import 'study.dart';

class AssignmentPage {
  AssignmentPage.fromJson(Map row)
    : title = row['title'] as String,
      text = row['pageText'] as String,
      textTruncated = row['textTruncated'] == true,
      questions = (row['questions'] as List).whereType<Map>().toList(),
      images = (row['media'] as List)
          .whereType<Map>()
          .map(QuestionImage.fromJson)
          .toList(),
      clips = (row['clips'] as List)
          .whereType<Map>()
          .map(QuestionMedia.fromJson)
          .toList(),
      documents = (row['files'] as List)
          .whereType<Map>()
          .map(QuestionDocument.fromJson)
          .toList();

  final String title, text;
  final bool textTruncated;
  final List<Map> questions;
  final List<QuestionImage> images;
  final List<QuestionMedia> clips;
  final List<QuestionDocument> documents;
}

Future<File?> writeAssignmentArchive(
  Directory directory, {
  required Site site,
  required List<AssignmentPage> pages,
  required Map<String, String> images,
  required ReadMediaResource read,
  required Future<MediaResource?> Function(String source) readBlob,
  required Future<PreparedQuestionMedia> Function(QuestionMedia clip) prepare,
  required bool Function() isCurrent,
}) async {
  await directory.create(recursive: true);
  final name =
      'StudyAlarm-${site.name}-${DateTime.now().microsecondsSinceEpoch}';
  final output = '${directory.path}${Platform.pathSeparator}$name';
  final pending = File('$output.part');
  final zip = ZipFileEncoder();
  var remaining = questionProcessingLimit;
  String? add(String path, List<int> bytes) {
    if (bytes.isEmpty || bytes.length > remaining || !isCurrent()) return null;
    zip.addArchiveFile(ArchiveFile.bytes(path, bytes));
    remaining -= bytes.length;
    return path;
  }

  Future<MediaResource?> download(Uri uri, Uri? referrer, int maxBytes) async {
    if (remaining <= 0 || !isCurrent()) return null;
    try {
      return await read(uri, referrer, min(maxBytes, remaining));
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object?>> saveClip(QuestionMedia clip, String path) async {
    final referrer = Uri.tryParse(clip.referrer);
    var captions = parseQuestionCaptions(clip.cueText)?.text;
    for (final source in clip.captions) {
      if (captions != null) break;
      final uri = Uri.tryParse(source);
      if (uri == null) continue;
      final resource = await download(uri, referrer, 1024 * 1024);
      if (resource == null) continue;
      captions = parseQuestionCaptions(
        utf8.decode(resource.bytes, allowMalformed: true),
      )?.text;
    }
    final metadata = <String, Object?>{
      'type': clip.kind,
      'captions': ?captions,
    };
    String? save(MediaResource? resource, Uri uri) {
      if (resource == null) return null;
      final extension = questionMediaExtension(uri, resource.mimeType);
      return extension == null ? null : add('$path.$extension', resource.bytes);
    }

    for (final source in clip.sources) {
      final uri = Uri.tryParse(source);
      if (uri == null || isQuestionStream(source)) continue;
      final file = save(await download(uri, referrer, questionMediaLimit), uri);
      if (file != null) return {...metadata, 'file': file};
    }
    if (clip.blob.isNotEmpty && remaining > 0 && isCurrent()) {
      try {
        final file = save(await readBlob(clip.blob), Uri.parse(clip.blob));
        if (file != null) return {...metadata, 'file': file};
      } catch (_) {}
    }
    if (remaining <= 0 || !isCurrent()) {
      return {...metadata, 'issue': '导出大小已达上限或已取消。'};
    }
    PreparedQuestionMedia? prepared;
    try {
      prepared = await prepare(clip);
      final audio = prepared.audio;
      final wav = audio == null || await audio.length() + 44 > remaining
          ? null
          : add('$path.wav', questionAudioWav(await audio.readAsBytes()));
      final frames = [
        for (final (index, frame) in prepared.frames.indexed)
          {
            'timeMs': frame.time.inMilliseconds,
            'file': add(
              '$path-frame-${index + 1}.jpg',
              base64Decode(frame.data.split(',').last),
            ),
          },
      ].where((frame) => frame['file'] != null).toList();
      return {
        ...metadata,
        'audioTrack': ?wav,
        if (frames.isNotEmpty) 'frames': frames,
        if (wav == null && frames.isEmpty) 'issue': '音视频未能写入导出包。',
      };
    } on TranscriptionProblem catch (problem) {
      return {...metadata, 'issue': problem.message};
    } catch (_) {
      return {...metadata, 'issue': '音视频暂时无法读取。'};
    } finally {
      await prepared?.dispose();
    }
  }

  try {
    final exportedPages = <Map<String, Object?>>[];
    zip.create(pending.path, level: ZipFileEncoder.store);
    try {
      for (final (index, page) in pages.indexed) {
        if (!isCurrent()) return null;
        final prefix = 'page-${index + 1}';
        final figures = <Map<String, Object?>>[];
        for (final (number, image) in page.images.indexed) {
          final data = images[image.key];
          final file = data == null
              ? null
              : add(
                  '$prefix/image-${number + 1}.${data.startsWith('data:image/png') ? 'png' : 'jpg'}',
                  base64Decode(data.split(',').last),
                );
          figures.add({
            'file': ?file,
            'documentPage': image.documentPage,
            if (file == null) 'issue': '图片未能读取或超出导出大小上限。',
          });
        }
        final documents = <Map<String, Object?>>[];
        for (final (number, document) in page.documents.indexed) {
          final uri = Uri.tryParse(document.source);
          final resource = uri == null
              ? null
              : await download(
                  uri,
                  Uri.tryParse(document.referrer),
                  materialFileLimit,
                );
          final extension = resource == null || uri == null
              ? null
              : _documentExtension(uri, document.title, resource.mimeType);
          final file = resource == null || extension == null
              ? null
              : add(
                  '$prefix/document-${number + 1}.$extension',
                  resource.bytes,
                );
          documents.add({
            'title': document.title,
            'file': ?file,
            if (file == null) 'issue': '文档暂时无法读取或超出导出大小上限。',
          });
        }
        final clips = <Map<String, Object?>>[];
        for (final (number, clip) in page.clips.indexed) {
          if (!isCurrent()) return null;
          clips.add(await saveClip(clip, '$prefix/clip-${number + 1}'));
        }
        exportedPages.add({
          'title': page.title,
          'text': page.text,
          'textTruncated': page.textTruncated,
          'questions': page.questions,
          'images': figures,
          'documents': documents,
          'media': clips,
        });
      }
      if (!isCurrent()) return null;
      final json = const JsonEncoder.withIndent('  ')
          .convert({'site': site.name, 'pages': exportedPages});
      zip.addArchiveFile(
        ArchiveFile.bytes('assignment.json', utf8.encode(json)),
      );
    } finally {
      await zip.close();
    }
    return isCurrent() ? await pending.rename('$output.zip') : null;
  } finally {
    if (await pending.exists()) await pending.delete();
  }
}

String? _documentExtension(Uri uri, String title, String? mime) {
  return switch (mime?.split(';').first) {
    'application/pdf' => 'pdf',
    'application/msword' => 'doc',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document' =>
      'docx',
    'application/vnd.ms-powerpoint' => 'ppt',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation' =>
      'pptx',
    'text/html' || 'application/xhtml+xml' => null,
    _ =>
      [uri.path, uri.queryParameters['filename'], title]
          .whereType<String>()
          .map((name) => name.split('.').last.toLowerCase())
          .where(
            const {'pdf', 'doc', 'docx', 'ppt', 'pptx', 'txt', 'md'}.contains,
          )
          .firstOrNull,
  };
}
