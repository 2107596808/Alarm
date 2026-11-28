import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show MethodChannel;

import 'answer.dart';
import 'question_media.dart';
import 'study.dart';

const _format = 'StudyAlarm.ai';
const _version = 1;
const _fileLimit = 64 * 1024;
const _fileTooLarge = FormatException('AI 配置文件超过 64 KB。');
const _channel = MethodChannel('study_alarm/ai_config');
const _fileTypes = [
  XTypeGroup(label: 'JSON 配置文件', extensions: ['json']),
];

Future<AiSettings?> importAiConfig({AiSettings? saved}) async {
  if (Platform.isAndroid) {
    final bytes = await _channel.invokeMethod<Uint8List>('open');
    return bytes == null ? null : decodeAiConfig(bytes, saved: saved);
  }
  final file = await openFile(acceptedTypeGroups: _fileTypes);
  if (file == null) return null;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    if (bytes.length + chunk.length > _fileLimit) throw _fileTooLarge;
    bytes.add(chunk);
  }
  return decodeAiConfig(bytes.takeBytes(), saved: saved);
}

Future<bool> exportAiConfig(
  AiSettings settings, {
  required bool includeApiKeys,
}) async {
  final bytes = encodeAiConfig(settings, includeApiKeys: includeApiKeys);
  if (bytes.length > _fileLimit) throw _fileTooLarge;
  if (Platform.isAndroid) {
    return await _channel.invokeMethod<bool>('save', bytes) ?? false;
  }
  final destination = await getSaveLocation(
    suggestedName: 'StudyAlarm-AI.json',
    acceptedTypeGroups: _fileTypes,
  );
  if (destination == null) return false;
  await File(destination.path).writeAsBytes(bytes, flush: true);
  return true;
}

Uint8List encodeAiConfig(AiSettings settings, {bool includeApiKeys = false}) {
  final audio = settings.transcription;
  final json = const JsonEncoder.withIndent('  ').convert({
    'format': _format,
    'version': _version,
    'answer': {
      'baseUrl': settings.baseUrl,
      'model': settings.model,
      'vision': settings.vision,
      'reasoning': settings.reasoning?.value,
      if (includeApiKeys) 'apiKey': settings.apiKey,
    },
    'transcription': audio == null
        ? null
        : {
            'baseUrl': audio.baseUrl,
            'model': audio.model,
            'provider': audio.provider.name,
            'format': audio.format.value,
            'autoChunking': audio.autoChunking,
            'language': audio.mimoLanguage.name,
            if (includeApiKeys &&
                !_usesAnswerService(audio.provider, audio.baseUrl))
              'apiKey': audio.apiKey,
          },
  });
  return Uint8List.fromList(utf8.encode('$json\n'));
}

AiSettings decodeAiConfig(List<int> bytes, {AiSettings? saved}) {
  if (bytes.length > _fileLimit) throw _fileTooLarge;
  final Object? json;
  try {
    json = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw const FormatException('配置文件不是有效的 UTF-8 JSON。');
  }
  if (json is! Map<String, dynamic> || json['format'] != _format) {
    throw const FormatException('请选择学习台导出的 AI 配置文件。');
  }
  final version = json['version'];
  if (version is! int || version != _version) {
    throw const FormatException('此版本的学习台无法读取该配置文件版本。');
  }
  final answer = json['answer'];
  if (answer is! Map<String, dynamic>) {
    throw const FormatException('配置文件缺少答题模型设置。');
  }
  final address = answer['baseUrl'];
  final model = answer['model'];
  final vision = answer['vision'];
  final effort = answer['reasoning'];
  final reasoning = ReasoningLevel.fromValue(effort);
  if (address is! String ||
      model is! String ||
      model.trim().isEmpty ||
      vision is! bool ||
      effort != null && reasoning == null) {
    throw const FormatException('配置文件中的答题模型设置无效。');
  }
  final endpoint = aiEndpoint(address);
  if (endpoint == null) {
    throw const FormatException('配置文件中的答题服务地址无效。');
  }
  final previousKey = saved != null && aiEndpoint(saved.baseUrl) == endpoint
      ? saved.apiKey
      : '';
  return AiSettings(
    address.trim(),
    model.trim(),
    _readKey(answer, previousKey),
    vision: vision,
    reasoning: reasoning,
    transcription: _readTranscription(
      json['transcription'],
      address,
      saved?.transcription,
    ),
  );
}

TranscriptionSettings? _readTranscription(
  Object? audio,
  String answerAddress,
  TranscriptionSettings? saved,
) {
  if (audio == null) return null;
  if (audio is! Map<String, dynamic>) {
    throw const FormatException('配置文件中的转写设置无效。');
  }
  final address = audio['baseUrl'];
  final model = audio['model'];
  final chunks = audio['autoChunking'];
  final format = TranscriptionFormat.fromValue(audio['format']);
  final provider = TranscriptionProvider.values
      .where((value) => value.name == audio['provider'])
      .firstOrNull;
  final language = MimoAsrLanguage.values
      .where((value) => value.name == audio['language'])
      .firstOrNull;
  if (address is! String ||
      model is! String ||
      model.trim().isEmpty ||
      chunks is! bool ||
      format == null ||
      provider == null ||
      language == null) {
    throw const FormatException('配置文件中的转写设置无效。');
  }
  final shared = _usesAnswerService(provider, address);
  final endpoint = transcriptionEndpoint(
    shared ? answerAddress : address,
    provider: provider,
  );
  if (endpoint == null) {
    throw const FormatException('配置文件中的转写服务地址无效。');
  }
  final previousKey =
      !shared &&
          saved != null &&
          saved.provider == provider &&
          !_usesAnswerService(provider, saved.baseUrl) &&
          transcriptionEndpoint(saved.baseUrl, provider: provider) == endpoint
      ? saved.apiKey
      : '';
  final key = _readKey(audio, previousKey);
  return TranscriptionSettings(
    model.trim(),
    baseUrl: address.trim(),
    apiKey: shared ? '' : key,
    format: format,
    autoChunking: chunks,
    provider: provider,
    mimoLanguage: language,
  );
}

bool _usesAnswerService(TranscriptionProvider provider, String address) =>
    provider == TranscriptionProvider.compatible && address.trim().isEmpty;

String _readKey(Map<String, dynamic> values, String previous) {
  if (!values.containsKey('apiKey')) return previous;
  final key = values['apiKey'];
  if (key is! String) throw const FormatException('配置文件中的 API Key 无效。');
  return key.trim();
}
