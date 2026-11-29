import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:study_alarm/local_speech.dart';
import 'package:study_alarm/question_media.dart';
import 'package:study_alarm/question_media_processing.dart';
import 'package:study_alarm/study.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const sampleUrl = String.fromEnvironment('ALARM_STT_SAMPLE_URL');
  const modelDir = String.fromEnvironment('ALARM_STT_MODEL_DIR');
  const modelName = String.fromEnvironment(
    'ALARM_STT_MODEL',
    defaultValue: 'tiny',
  );

  testWidgets(
    '升级站模型可用原生音轨离线识别及降级',
    (tester) async {
      final result = await tester.runAsync(() async {
        final model = LocalSpeechModel.values.byName(modelName);
        final directory = await Directory.systemTemp.createTemp('stt-test-');
        final models = LocalSpeechModels(
          modelDir.isEmpty ? directory : Directory(modelDir),
        );
        final client = HttpClient();
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        var requests = 0;
        server.listen((request) async {
          requests++;
          await request.drain<void>();
          request.response.statusCode = HttpStatus.serviceUnavailable;
          await request.response.close();
        });
        PreparedQuestionMedia? prepared;
        try {
          if (modelDir.isEmpty) {
            final progress = <double>[];
            expect(await models.installed(model), isFalse);
            await models.download(model, onProgress: progress.add);
            expect(progress.last, 1);
          }
          expect(await models.installed(model), isTrue);

          final source = Uri.parse(sampleUrl);
          final video = source.path.endsWith('.mp4');
          final response = await (await client.getUrl(source)).close();
          expect(response.statusCode, HttpStatus.ok);
          final bytes = await response.expand((chunk) => chunk).toList();
          final mime = video ? 'video/mp4' : 'audio/wav';
          final clip = QuestionMedia(
            video ? '视频' : '音频',
            const [],
            const [],
            '',
            blob: 'blob:${source.path}',
          );
          prepared = await prepareQuestionMedia(
            clip,
            read: (_, _, _) async => null,
            readBlob: (_) async => (bytes: bytes, mimeType: mime),
            audio: true,
            frames: false,
            isCurrent: () => true,
          );
          expect(prepared.audio, isNotNull);

          final service = 'http://127.0.0.1:${server.port}';
          Future<MediaTranscript> run(TranscriptionMode mode) =>
              transcribeQuestionMedia(
                clip,
                read: (_, _, _) async => null,
                settings: TranscriptionSettings(
                  'fixture',
                  baseUrl: service,
                  mode: mode,
                  localModel: model,
                ),
                prepareAudio: () async => prepared?.audio,
                transcribeLocally: models.transcribe,
              );

          final offline = await run(TranscriptionMode.local);
          expect(requests, 0);
          expect(offline.localModel, model);
          expect(offline.segments.first.start, 0);
          expect(offline.segments.first.end, greaterThan(0));
          expect(offline.segments.first.text, isNotEmpty);
          final fallback = await run(TranscriptionMode.fallback);
          expect(requests, 1);
          expect(fallback.localModel, model);
          expect(fallback.fallbackReason, contains('503'));
          expect(fallback.text, offline.text);
          return offline.segments.length;
        } finally {
          client.close(force: true);
          await server.close(force: true);
          await prepared?.dispose();
          await directory.delete(recursive: true);
        }
      });
      expect(result, greaterThan(0));
    },
    skip: sampleUrl.isEmpty,
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
