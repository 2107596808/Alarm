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
      utf8.encode(valid.replaceFirst('"version": 1', '"version": 2')),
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
}
