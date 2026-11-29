import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/ai_config.dart';
import 'package:study_alarm/question_media.dart';
import 'package:study_alarm/study.dart';

const _settings = AiSettings(
  'https://models.example.test/v1',
  '答题模型',
  'answer-test-key',
  vision: true,
  reasoning: ReasoningLevel.xhigh,
  transcription: TranscriptionSettings(
    'speech-model',
    baseUrl: 'https://speech.example.test/asr',
    apiKey: 'speech-test-key',
    format: TranscriptionFormat.diarizedJson,
    autoChunking: false,
  ),
);

void main() {
  test('本地转写模式和模型选择可独立导入，不写入转写密钥', () {
    const settings = AiSettings(
      '',
      '',
      '',
      transcription: TranscriptionSettings(
        'remote',
        apiKey: 'hidden-remote-key',
        mode: TranscriptionMode.local,
        localModel: LocalSpeechModel.base,
      ),
    );
    final bytes = encodeAiConfig(
      settings,
      includeAnswer: false,
      includeApiKeys: true,
    );
    expect(utf8.decode(bytes), isNot(contains('hidden-remote-key')));
    final imported = decodeAiConfig(bytes).transcription!;
    expect(imported.mode, TranscriptionMode.local);
    expect(imported.localModel, LocalSpeechModel.base);
    final stored = StudyStore.decodeStoredAiSettings(
      StudyStore.encodeStoredAiSettings(settings),
    );
    expect(stored.transcription!.mode, TranscriptionMode.local);
    expect(stored.transcription!.apiKey, 'hidden-remote-key');
  });

  test('AI 配置和独立转写设置含密钥完整往返', () {
    final bytes = encodeAiConfig(_settings, includeApiKeys: true);
    final restored = decodeAiConfig(bytes);
    expect(encodeAiConfig(restored, includeApiKeys: true), bytes);
    expect(restored.model, '答题模型');
    expect(restored.vision, isTrue);
    expect(restored.reasoning, ReasoningLevel.xhigh);
    expect(restored.apiKey, 'answer-test-key');
    expect(restored.transcription?.apiKey, 'speech-test-key');
    expect(restored.transcription?.format, TranscriptionFormat.diarizedJson);
    expect(restored.transcription?.autoChunking, isFalse);
  });

  test('无密钥文件只沿用匹配的已保存服务密钥', () {
    final bytes = encodeAiConfig(_settings);
    final json = utf8.decode(bytes);
    expect(json, isNot(contains('apiKey')));
    expect(json, isNot(contains('test-key')));
    final restored = decodeAiConfig(bytes);
    expect(restored.apiKey, isEmpty);
    expect(restored.transcription?.apiKey, isEmpty);

    final matching = decodeAiConfig(
      bytes,
      saved: const AiSettings(
        'https://models.example.test/v1/chat/completions',
        'old-model',
        'local-answer-key',
        transcription: TranscriptionSettings(
          'old-speech-model',
          baseUrl: 'https://speech.example.test/asr/audio/transcriptions',
          apiKey: 'local-speech-key',
        ),
      ),
    );
    expect(matching.apiKey, 'local-answer-key');
    expect(matching.transcription?.apiKey, 'local-speech-key');

    final different = decodeAiConfig(
      bytes,
      saved: const AiSettings(
        'https://elsewhere.example.test/v1',
        'old-model',
        'local-answer-key',
        transcription: TranscriptionSettings(
          'old-speech-model',
          baseUrl: 'https://speech.example.test/other-tenant',
          apiKey: 'local-speech-key',
        ),
      ),
    );
    expect(different.apiKey, isEmpty);
    expect(different.transcription?.apiKey, isEmpty);
  });

  test('复用答题服务的转写配置不携带闲置的独立密钥', () {
    const shared = AiSettings(
      'https://models.example.test/v1',
      'model',
      'shared-test-key',
      transcription: TranscriptionSettings('speech', apiKey: 'unused-key'),
    );
    final bytes = encodeAiConfig(shared, includeApiKeys: true);
    expect(utf8.decode(bytes), isNot(contains('unused-key')));
    final restored = decodeAiConfig(bytes, saved: _settings);
    expect(restored.apiKey, 'shared-test-key');
    expect(restored.transcription?.baseUrl, isEmpty);
    expect(restored.transcription?.apiKey, isEmpty);
  });

  test('MiMo 官方地址、识别语种和显式空密钥可以导入', () {
    const mimo = AiSettings(
      'https://models.example.test/v1',
      'model',
      '',
      reasoning: ReasoningLevel.max,
      transcription: TranscriptionSettings(
        mimoAsrDefaultModel,
        provider: TranscriptionProvider.mimo,
        mimoLanguage: MimoAsrLanguage.en,
      ),
    );
    final bytes = encodeAiConfig(mimo, includeApiKeys: true);
    final restored = decodeAiConfig(bytes, saved: _settings);
    expect(encodeAiConfig(restored, includeApiKeys: true), bytes);
    expect(restored.apiKey, isEmpty);
    expect(restored.transcription?.provider, TranscriptionProvider.mimo);
    expect(restored.transcription?.mimoLanguage, MimoAsrLanguage.en);
    expect(restored.transcription?.apiKey, isEmpty);
  });

  test('拒绝损坏、过大、不兼容或字段无效的配置', () {
    final valid = utf8.decode(encodeAiConfig(_settings));
    for (final bytes in [
      [0xff, 0xfe],
      utf8.encode('{'),
      utf8.encode('{"format":"Other"}'),
      utf8.encode(valid.replaceFirst('"version": 1', '"version": 3')),
      utf8.encode(valid.replaceFirst('"xhigh"', '"unsupported"')),
      utf8.encode(
        valid.replaceFirst('"autoChunking": false', '"autoChunking": "false"'),
      ),
      utf8.encode(valid.replaceFirst('https://speech', 'http://speech')),
      utf8.encode(
        valid.replaceFirst('"vision": true', '"vision": true, "apiKey": 42'),
      ),
      List.filled(65537, 32),
    ]) {
      expect(() => decodeAiConfig(bytes), throwsFormatException);
    }
  });

  test('可单独迁移答题或转写，缺少的部分保持本机值', () {
    final answer = AiConfigDocument.parse(
      encodeAiConfig(_settings, includeTranscription: false),
    );
    expect(answer.hasAnswer, isTrue);
    expect(answer.hasTranscription, isFalse);
    expect(
      answer.read(saved: _settings).transcription,
      same(_settings.transcription),
    );
    final audio = AiConfigDocument.parse(
      encodeAiConfig(
        _settings,
        includeAnswer: false,
        includeTranscriptionKey: true,
      ),
    );
    expect(audio.hasAnswer, isFalse);
    expect(audio.hasTranscription, isTrue);
    expect(audio.hasAnswerKey, isFalse);
    expect(audio.hasTranscriptionKey, isTrue);
    final merged = audio.read(
      saved: const AiSettings('https://local.test/v1', 'local', 'local-key'),
    );
    expect(merged.model, 'local');
    expect(merged.apiKey, 'local-key');
    expect(merged.transcription?.apiKey, 'speech-test-key');
  });

  test('备份中的两种密钥分别选择，未选择时不覆盖同址本机密钥', () {
    final document = AiConfigDocument.parse(
      encodeAiConfig(_settings, includeApiKeys: true),
    );
    const saved = AiSettings(
      'https://models.example.test/v1',
      'local-model',
      'local-answer-key',
      transcription: TranscriptionSettings(
        'local-audio',
        baseUrl: 'https://speech.example.test/asr',
        apiKey: 'local-audio-key',
      ),
    );
    final answerOnly = document.read(
      saved: saved,
      includeAnswerKey: true,
      includeTranscription: false,
    );
    expect(answerOnly.apiKey, 'answer-test-key');
    expect(answerOnly.transcription, same(saved.transcription));
    final withoutKeys = document.read(
      saved: saved,
      includeAnswerKey: false,
      includeTranscriptionKey: false,
    );
    expect(withoutKeys.apiKey, 'local-answer-key');
    expect(withoutKeys.transcription?.apiKey, 'local-audio-key');
  });
}
