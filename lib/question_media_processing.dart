import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import 'question_media.dart';
import 'question_stream.dart';

class QuestionVideoFrame {
  const QuestionVideoFrame(this.time, this.data);
  final Duration time;
  final String data;

  String get timestamp {
    final minutes = time.inMinutes;
    final seconds = (time.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}

class PreparedQuestionMedia {
  const PreparedQuestionMedia(
    this.directory,
    this.audio,
    this.frames, {
    this.playback,
  });

  final Directory directory;
  final File? audio;
  final List<QuestionVideoFrame> frames;
  final ({File file, String mime})? playback;

  Future<void> dispose() => _clear(directory);

  Future<File?> playableAudio() async {
    final pcm = audio;
    if (pcm == null) return null;
    final wav = File('${directory.path}/audio.wav');
    if (!await wav.exists()) {
      await wav.writeAsBytes(questionAudioWav(await pcm.readAsBytes()));
    }
    return wav;
  }
}

const questionProcessingLimit = 96 * 1024 * 1024;
const _channel = MethodChannel('study_alarm/question_media');

Future<PreparedQuestionMedia> prepareQuestionMedia(
  QuestionMedia clip, {
  required ReadStreamPart read,
  Future<MediaResource?> Function(String source)? readBlob,
  required bool audio,
  required bool frames,
  required bool Function() isCurrent,
  Future<void>? cancelled,
  bool forPlayback = false,
}) async {
  final referrer = Uri.tryParse(clip.referrer);
  Future<PreparedQuestionMedia?> decode(
    File first,
    Directory directory, {
    File? video,
    required bool sound,
    required bool pictures,
    int? durationMs,
  }) async {
    final separate = video != null;
    final result = await _decode(
      first,
      directory,
      audio: sound,
      frames: pictures && !separate,
      durationMs: durationMs,
      cancelled: cancelled,
    );
    final pictured = separate && pictures && isCurrent()
        ? await _decode(
            video,
            directory,
            audio: false,
            frames: true,
            durationMs: durationMs,
            cancelled: cancelled,
          )
        : result;
    if (!isCurrent()) return null;
    final captured = <QuestionVideoFrame>[];
    for (final (index, time) in pictured.times.indexed) {
      final file = File('${directory.path}/frame-$index.jpg');
      if (time < 0 || !await file.exists() || await file.length() > 900000) {
        continue;
      }
      captured.add(
        QuestionVideoFrame(
          Duration(milliseconds: time),
          'data:image/jpeg;base64,${base64Encode(await file.readAsBytes())}',
        ),
      );
    }
    final pcm =
        result.audio && await File('${directory.path}/audio.pcm').exists()
        ? File('${directory.path}/audio.pcm')
        : null;
    if (pcm == null && captured.isEmpty) return null;
    return PreparedQuestionMedia(directory, pcm, captured);
  }

  TranscriptionProblem? lastProblem;
  for (final source in [
    ...clip.sources,
    if (clip.blob.isNotEmpty && readBlob != null) clip.blob,
  ]) {
    if (!isCurrent()) break;
    final uri = Uri.tryParse(source);
    if (uri == null ||
        (source != clip.blob && !schoolMediaUri(uri, referrer))) {
      continue;
    }
    Directory? outputDirectory;
    var keep = false;
    try {
      final manifest = isQuestionStream(source);
      final result = source == clip.blob
          ? await readBlob!(source)
          : await read(
              uri,
              manifest ? streamManifestLimit : questionProcessingLimit,
              null,
            );
      if (result == null || result.bytes.isEmpty || !isCurrent()) continue;
      final directory = outputDirectory = await Directory.systemTemp.createTemp(
        'study-media-',
      );
      PreparedQuestionMedia? prepared;
      if (manifest || isStreamManifest(result)) {
        final tracks = await readQuestionStream(
          uri,
          result,
          read: read,
          audio: audio,
          frames: frames,
        );
        final primary = tracks.audio ?? tracks.video;
        if (primary == null) continue;
        var remaining = questionProcessingLimit;
        Future<File> save(StreamTrack track, String name) async {
          final file = File('${directory.path}/$name.${track.extension}');
          final output = await file.open(mode: FileMode.write);
          try {
            for (final part in track.parts) {
              if (!isCurrent()) throw const TranscriptionProblem('已取消材料读取。');
              final limit = min(remaining, part.range?.length ?? remaining);
              if (limit <= 0) throw MediaSizeProblem(questionProcessingLimit);
              final data = await read(part.uri, limit, part.range);
              if (data == null ||
                  data.bytes.isEmpty ||
                  data.bytes.length > limit) {
                throw const TranscriptionProblem('原站的部分串流片段未能读取。');
              }
              remaining -= data.bytes.length;
              await output.writeFrom(data.bytes);
            }
          } finally {
            await output.close();
          }
          return file;
        }

        final first = await save(primary, 'primary');
        final second = tracks.video == null || tracks.video == primary
            ? null
            : await save(tracks.video!, 'video');
        prepared = await decode(
          first,
          directory,
          video: second,
          sound: audio && tracks.audio != null,
          pictures: frames && tracks.video != null,
          durationMs: tracks.video?.durationMs ?? primary.durationMs,
        );
      } else {
        final extension = questionMediaExtension(uri, result.mimeType);
        if (extension == null) continue;
        final file = File('${directory.path}/clip.$extension');
        await file.writeAsBytes(result.bytes);
        if (!isCurrent()) break;
        final mime = forPlayback
            ? switch (extension) {
                'mp3' => 'audio/mpeg',
                'wav' => 'audio/wav',
                'm4a' => 'audio/mp4',
                'ogg' => 'audio/ogg',
                'flac' => 'audio/flac',
                'mp4' => clip.isVideo ? 'video/mp4' : 'audio/mp4',
                'webm' => clip.isVideo ? 'video/webm' : 'audio/webm',
                _ => null,
              }
            : null;
        prepared = mime == null
            ? await decode(file, directory, sound: audio, pictures: frames)
            : PreparedQuestionMedia(
                directory,
                null,
                const [],
                playback: (file: file, mime: mime),
              );
      }
      if (prepared != null) {
        keep = true;
        return prepared;
      }
    } on TranscriptionProblem catch (problem) {
      lastProblem = problem;
    } on TimeoutException {
      lastProblem = const TranscriptionProblem('等待原站片段或系统解码超时。');
    } on IOException {
      lastProblem = const TranscriptionProblem('无法读取原站片段或准备本地音视频。');
    } on FormatException {
      lastProblem = const TranscriptionProblem('原站音视频或串流清单格式无法读取。');
    } on PlatformException {
      lastProblem = const TranscriptionProblem('此设备暂时无法解码原站音视频。');
    } finally {
      if (!keep && outputDirectory != null) await _clear(outputDirectory);
    }
  }
  throw lastProblem ?? const TranscriptionProblem('当前播放器未提供可解码的音轨或视频。');
}

Future<({bool audio, List<int> times})> _decode(
  File input,
  Directory directory, {
  required bool audio,
  required bool frames,
  int? durationMs,
  Future<void>? cancelled,
}) async {
  final id =
      '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 30)}';
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel', {'id': id});
    } on PlatformException {
      return;
    }
  }

  var running = true;
  unawaited(cancelled?.then((_) => running ? cancel() : null));
  final request = _channel.invokeMapMethod<String, Object?>('decode', {
    'id': id,
    'path': input.absolute.path,
    'directory': directory.absolute.path,
    'audio': audio,
    'frames': frames,
    'durationMs': ?durationMs,
  });
  try {
    final result = await request.timeout(const Duration(seconds: 90));
    return (
      audio: result?['audio'] == true,
      times: (result?['times'] as List? ?? const [])
          .whereType<int>()
          .take(4)
          .toList(),
    );
  } on TimeoutException {
    unawaited(cancel());
    unawaited(
      request.then<void>(
        (_) => _clear(directory),
        onError: (Object _) => _clear(directory),
      ),
    );
    rethrow;
  } finally {
    running = false;
  }
}

Future<void> _clear(Directory directory) async {
  try {
    await for (final child in directory.list(followLinks: false)) {
      if (child is File) await child.delete();
    }
    await directory.delete();
  } on FileSystemException {
    return;
  }
}
