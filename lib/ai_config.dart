import 'dart:convert';
import 'dart:typed_data';

import 'answer.dart';
import 'backup_file.dart';
import 'backup_protection.dart';
import 'question_media.dart';
import 'study.dart';

const _format = 'StudyAlarm.ai';
const _fileLimit = 64 * 1024;
const _fileTooLarge = FormatException('AI 配置文件超过 64 KB。');
Future<Uint8List?> openAiConfig() =>
    openBackupFile(_fileLimit * 2, const FormatException('AI 配置文件过大。'));

Future<bool> exportAiConfig(
  AiSettings settings, {
  bool includeAnswer = true,
  bool includeTranscription = true,
  bool includeAnswerKey = false,
  bool includeTranscriptionKey = false,
  String? password,
}) async {
  if ((includeAnswerKey || includeTranscriptionKey) && password == null) {
    throw const FormatException('包含 API Key 的备份需要加密。');
  }
  final bytes = encodeAiConfig(
    settings,
    includeAnswer: includeAnswer,
    includeTranscription: includeTranscription,
    includeAnswerKey: includeAnswerKey,
    includeTranscriptionKey: includeTranscriptionKey,
  );
  if (bytes.length > _fileLimit) throw _fileTooLarge;
  return saveBackupFile(
    password == null ? bytes : await protectBackup(bytes, password),
    'StudyAlarm-AI${password == null ? '' : '-encrypted'}.json',
  );
}

Uint8List encodeAiConfig(
  AiSettings settings, {
  bool includeApiKeys = false,
  bool includeAnswer = true,
  bool includeTranscription = true,
  bool? includeAnswerKey,
  bool? includeTranscriptionKey,
}) {
  if (!includeAnswer && !includeTranscription) {
    throw const FormatException('请至少选择一项 AI 配置。');
  }
  final audio = settings.transcription;
  final json = const JsonEncoder.withIndent('  ').convert({
    'format': _format,
    'version': includeAnswer && includeTranscription ? 1 : 2,
    if (includeAnswer)
      'answer': {
        'baseUrl': settings.baseUrl,
        'model': settings.model,
        'vision': settings.vision,
        'reasoning': settings.reasoning?.value,
        if (includeAnswerKey ?? includeApiKeys) 'apiKey': settings.apiKey,
      },
    if (includeTranscription)
      'transcription': audio == null
          ? null
          : {
              'baseUrl': audio.baseUrl,
              'model': audio.model,
              'provider': audio.provider.name,
              'format': audio.format.value,
              'autoChunking': audio.autoChunking,
              'language': audio.mimoLanguage.name,
              'mode': audio.mode.name,
              'localModel': audio.localModel.name,
              if ((includeTranscriptionKey ?? includeApiKeys) &&
                  audio.mode.usesRemote &&
                  !_usesAnswerService(audio.provider, audio.baseUrl))
                'apiKey': audio.apiKey,
            },
  });
  return Uint8List.fromList(utf8.encode('$json\n'));
}

AiSettings decodeAiConfig(List<int> bytes, {AiSettings? saved}) =>
    AiConfigDocument.parse(bytes).read(saved: saved);

class AiConfigDocument {
  const AiConfigDocument._(this._json);
  final Map<String, dynamic> _json;

  bool get hasAnswer => _json.containsKey('answer');
  bool get hasTranscription =>
      _json['version'] == 1 || _json.containsKey('transcription');
  bool get transcriptionEnabled => _json['transcription'] != null;
  bool get hasAnswerKey => _hasKey(_json['answer']);
  bool get hasTranscriptionKey => _hasKey(_json['transcription']);

  static bool _hasKey(Object? section) =>
      section is Map && section.containsKey('apiKey');

  factory AiConfigDocument.parse(List<int> bytes) {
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
    if (version is! int || (version != 1 && version != 2)) {
      throw const FormatException('此版本的学习台无法读取该配置文件版本。');
    }
    if (version == 1 && !json.containsKey('answer') ||
        version == 2 &&
            !json.containsKey('answer') &&
            !json.containsKey('transcription')) {
      throw const FormatException('文件缺少可导入的 AI 配置。');
    }
    return AiConfigDocument._(json);
  }

  AiSettings read({
    AiSettings? saved,
    bool includeAnswer = true,
    bool includeTranscription = true,
    bool includeAnswerKey = true,
    bool includeTranscriptionKey = true,
    String? currentAnswerAddress,
  }) {
    final answer = includeAnswer && hasAnswer
        ? _readAnswer(_json['answer'], saved, includeAnswerKey)
        : saved ?? const AiSettings('', '', '');
    final address = includeAnswer && hasAnswer
        ? answer.baseUrl
        : currentAnswerAddress ?? answer.baseUrl;
    return AiSettings(
      answer.baseUrl,
      answer.model,
      answer.apiKey,
      vision: answer.vision,
      reasoning: answer.reasoning,
      transcription: includeTranscription && hasTranscription
          ? _readTranscription(
              _json['transcription'],
              address,
              saved?.transcription,
              includeTranscriptionKey,
            )
          : saved?.transcription,
    );
  }
}

AiSettings _readAnswer(Object? answer, AiSettings? saved, bool includeKey) {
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
    includeKey ? _readKey(answer, previousKey) : previousKey,
    vision: vision,
    reasoning: reasoning,
  );
}

TranscriptionSettings? _readTranscription(
  Object? audio,
  String answerAddress,
  TranscriptionSettings? saved,
  bool includeKey,
) {
  if (audio == null) return null;
  if (audio is! Map<String, dynamic>) {
    throw const FormatException('配置文件中的转写设置无效。');
  }
  final address = audio['baseUrl'];
  final model = audio['model'];
  final mode = TranscriptionMode.fromValue(audio['mode']);
  final localModel = LocalSpeechModel.fromValue(audio['localModel']);
  if ((audio['mode'] != null && mode == null) ||
      (audio['localModel'] != null && localModel == null)) {
    throw const FormatException('配置文件中的本地转写设置无效。');
  }
  if (mode == TranscriptionMode.local) {
    return TranscriptionSettings(
      '',
      mode: mode!,
      localModel: localModel ?? LocalSpeechModel.tiny,
    );
  }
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
    if (shared) {
      throw const FormatException('这份转写配置复用答题服务。请先填写或同时导入答题服务地址。');
    }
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
  final key = includeKey ? _readKey(audio, previousKey) : previousKey;
  return TranscriptionSettings(
    model.trim(),
    baseUrl: address.trim(),
    apiKey: shared ? '' : key,
    format: format,
    autoChunking: chunks,
    provider: provider,
    mimoLanguage: language,
    mode: mode ?? TranscriptionMode.remote,
    localModel: localModel ?? LocalSpeechModel.tiny,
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
