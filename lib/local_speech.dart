import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'app_update.dart';
import 'question_media.dart';
import 'study.dart';

typedef _ModelFile = ({String name, int size, String digest});

const _tokensSize = 816730;
const _tokensDigest =
    'b34b360dbb493e781e479794586d661700670d65564001f23024971d1f2fa126';

const _modelFiles = <LocalSpeechModel, List<_ModelFile>>{
  LocalSpeechModel.tiny: [
    (
      name: 'tiny-encoder.int8.onnx',
      size: 12937772,
      digest:
          'd24fb083ae3b1041fc24e97971d60e280c9342201fbb67b0ab428a8b4a51a434',
    ),
    (
      name: 'tiny-decoder.int8.onnx',
      size: 89855401,
      digest:
          'd2fece8dd42771f1df975c6c0445770d0c292bf7547c2cae04a6c0cc57540925',
    ),
    (name: 'tiny-tokens.txt', size: _tokensSize, digest: _tokensDigest),
  ],
  LocalSpeechModel.base: [
    (
      name: 'base-encoder.int8.onnx',
      size: 29120534,
      digest:
          '0b8fb1304b6109976038efff5ace81720e00386f3ff6b54ee8c75291ca0a1e11',
    ),
    (
      name: 'base-decoder.int8.onnx',
      size: 130672026,
      digest:
          '9759d217388a01b3a4c7c15533201067b48ae819c4daafc8624e64b9409dc02d',
    ),
    (name: 'base-tokens.txt', size: _tokensSize, digest: _tokensDigest),
  ],
};

class LocalSpeechModels {
  LocalSpeechModels(this.root, {AppUpdater? updater})
    : _updater = updater ?? AppUpdater();

  final Directory root;
  final AppUpdater _updater;
  static final _installing = <LocalSpeechModel>{};

  static bool get supported => Platform.isWindows || Platform.isAndroid;

  static Future<LocalSpeechModels> open() async => LocalSpeechModels(
    Directory.fromUri(
      (await getApplicationSupportDirectory()).uri.resolve('speech-models/'),
    ),
  );

  static int size(LocalSpeechModel model) =>
      _modelFiles[model]!.fold(0, (total, entry) => total + entry.size);

  String _version(LocalSpeechModel model) => 'whisper-${model.name}-v1';

  Directory _directory(LocalSpeechModel model) =>
      Directory.fromUri(root.uri.resolve('${_version(model)}/'));

  Future<bool> installed(LocalSpeechModel model) async {
    final folder = _directory(model);
    for (final entry in _modelFiles[model]!) {
      final file = File.fromUri(folder.uri.resolve(entry.name));
      if (!await file.exists() || await file.length() != entry.size) {
        return false;
      }
    }
    return true;
  }

  Future<bool> _verified(File file, _ModelFile entry) async =>
      await file.exists() &&
      await file.length() == entry.size &&
      (await sha256.bind(file.openRead()).first).toString() == entry.digest;

  Future<void> download(
    LocalSpeechModel model, {
    required void Function(double) onProgress,
    Future<void>? cancelled,
  }) async {
    if (!_installing.add(model)) {
      throw const UpdateProblem('这个模型已在下载，请稍候。');
    }
    var stopped = false;
    unawaited(cancelled?.then((_) => stopped = true));
    try {
      final folder = await _directory(model).create(recursive: true);
      var completed = 0;
      final total = size(model);
      for (final entry in _modelFiles[model]!) {
        if (stopped) return;
        final file = File.fromUri(folder.uri.resolve(entry.name));
        if (!await _verified(file, entry)) {
          final partial = File('${file.path}.part');
          try {
            await _updater.downloadModelFile(
              '${_version(model)}/${entry.name}',
              partial,
              size: entry.size,
              digest: entry.digest,
              onProgress: (progress) =>
                  onProgress((completed + progress * entry.size) / total),
              cancelled: cancelled,
            );
            if (stopped) return;
            await partial.rename(file.path);
          } finally {
            if (await partial.exists()) await partial.delete();
          }
        }
        completed += entry.size;
        onProgress(completed / total);
      }
    } finally {
      _installing.remove(model);
    }
  }

  static bool _recognizing = false;

  Future<MediaTranscript?> transcribe(
    LocalSpeechModel model,
    Future<File?> Function() prepareAudio, {
    Future<void>? cancelled,
  }) async {
    if (!supported) throw const TranscriptionProblem('当前设备不支持本地转写。');
    if (!await installed(model)) {
      throw TranscriptionProblem('本地模型未下载。请在「AI 配置 → 转写设置」下载 ${model.label}。');
    }
    if (_recognizing) throw const TranscriptionProblem('本地转写正在处理另一段音频，请稍候。');
    _recognizing = true;
    try {
      final folder = _directory(model);
      final entries = _modelFiles[model]!;
      final files = [
        for (final entry in entries)
          File.fromUri(folder.uri.resolve(entry.name)),
      ];
      for (final (index, file) in files.indexed) {
        if (!await _verified(file, entries[index])) {
          throw const TranscriptionProblem('本地模型校验失败，请重下载。');
        }
      }
      final pcm = await prepareAudio();
      if (pcm == null) throw const TranscriptionProblem('无法解码此音轨供本地转写。');
      final segments = await _recognize([
        pcm.path,
        ...files.map((file) => file.path),
      ], cancelled);
      if (segments.isEmpty) return null;
      return MediaTranscript(
        segments.map((segment) => segment.line).join('\n'),
        fromCaptions: false,
        localModel: model,
        segments: segments,
      );
    } finally {
      _recognizing = false;
    }
  }
}

Future<List<TranscriptSegment>> _recognize(
  List<String> paths,
  Future<void>? cancelled,
) async {
  final messages = ReceivePort();
  SendPort? worker;
  var stopped = false;
  unawaited(
    cancelled?.then((_) {
      stopped = true;
      worker?.send(null);
    }),
  );
  try {
    await Isolate.spawn(
      _runWhisper,
      (messages.sendPort, paths),
      onError: messages.sendPort,
      onExit: messages.sendPort,
    );
    await for (final message in messages) {
      if (message is SendPort) {
        worker = message;
        if (stopped) worker.send(null);
      } else if (message is List<TranscriptSegment>) {
        return stopped ? const [] : message;
      } else {
        break;
      }
    }
    throw const TranscriptionProblem('本地 Whisper 无法运行，请检查模型和设备可用内存。');
  } finally {
    messages.close();
  }
}

Future<void> _runWhisper((SendPort, List<String>) task) async {
  final (output, paths) = task;
  final commands = ReceivePort();
  var stopped = false;
  commands.listen((_) => stopped = true);
  output.send(commands.sendPort);
  sherpa.OfflineRecognizer? recognizer;
  RandomAccessFile? audio;
  final segments = <TranscriptSegment>[];
  try {
    sherpa.initBindings();
    recognizer = sherpa.OfflineRecognizer(
      sherpa.OfflineRecognizerConfig(
        model: sherpa.OfflineModelConfig(
          whisper: sherpa.OfflineWhisperModelConfig(
            encoder: paths[1],
            decoder: paths[2],
            task: 'transcribe',
          ),
          tokens: paths[3],
          numThreads: math.min(4, math.max(1, Platform.numberOfProcessors - 1)),
          debug: false,
          modelType: 'whisper',
        ),
      ),
    );
    audio = File(paths[0]).openSync();
    const chunkSeconds = 20;
    const rate = questionAudioSampleRate;
    var offset = 0.0;
    while (offset < 20 * 60) {
      await Future<void>.delayed(Duration.zero);
      if (stopped) break;
      final bytes = audio.readSync(chunkSeconds * rate * 2);
      if (bytes.length < 2) break;
      final pcm = ByteData.sublistView(bytes);
      final samples = Float32List(bytes.length ~/ 2);
      var energy = 0.0;
      for (var index = 0; index < samples.length; index++) {
        final amplitude = pcm.getInt16(index * 2, Endian.little) / 32768;
        samples[index] = amplitude;
        energy += amplitude * amplitude;
      }
      final end = offset + samples.length / rate;
      if (energy / samples.length >= 0.000001) {
        final stream = recognizer.createStream();
        try {
          stream.acceptWaveform(samples: samples, sampleRate: rate);
          recognizer.decode(stream);
          final text = recognizer.getResult(stream).text.trim();
          if (text.isNotEmpty) {
            final seconds = (offset.toInt() % 60).toString().padLeft(2, '0');
            segments.add(
              TranscriptSegment(
                text,
                time: '${offset ~/ 60}:$seconds',
                start: offset,
                end: end,
              ),
            );
          }
        } finally {
          stream.free();
        }
      }
      offset = end;
    }
  } finally {
    audio?.closeSync();
    recognizer?.free();
    commands.close();
  }
  output.send(stopped ? <TranscriptSegment>[] : segments);
}
