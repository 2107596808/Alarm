import 'dart:convert';
import 'dart:io';

import 'answer.dart';

enum CapabilitySupport { supported, unsupported, unknown }

enum CapabilitySource {
  providerCatalog,
  nativeCatalog,
  openRouterCatalog,
  modelsDevCatalog,
  mergedCatalog,
  knownModel,
  unknown,
}

class ModelCapabilities {
  const ModelCapabilities({
    this.vision = CapabilitySupport.unknown,
    this.audioInput = CapabilitySupport.unknown,
    this.tools = CapabilitySupport.unknown,
    this.structuredOutput = CapabilitySupport.unknown,
    this.reasoning = CapabilitySupport.unknown,
    this.contextLength,
    this.maxOutputTokens,
    this.supportedParameters = const {},
    this.source = CapabilitySource.unknown,
  });
  final CapabilitySupport vision;
  final CapabilitySupport audioInput;
  final CapabilitySupport tools;
  final CapabilitySupport structuredOutput;
  final CapabilitySupport reasoning;
  final int? contextLength;
  final int? maxOutputTokens;
  final Set<String> supportedParameters;
  final CapabilitySource source;

  bool get hasKnownMetadata =>
      vision != CapabilitySupport.unknown ||
      audioInput != CapabilitySupport.unknown ||
      tools != CapabilitySupport.unknown ||
      structuredOutput != CapabilitySupport.unknown ||
      reasoning != CapabilitySupport.unknown ||
      contextLength != null ||
      maxOutputTokens != null ||
      supportedParameters.isNotEmpty;

  String get sourceLabel => switch (source) {
    CapabilitySource.providerCatalog => '当前服务目录',
    CapabilitySource.nativeCatalog => '当前服务原生目录',
    CapabilitySource.openRouterCatalog => 'OpenRouter 资料',
    CapabilitySource.modelsDevCatalog => 'models.dev 资料',
    CapabilitySource.mergedCatalog => '当前服务与外部资料',
    CapabilitySource.knownModel => '已知模型资料',
    CapabilitySource.unknown => '待确认',
  };

  String get summary => [
    if (vision == CapabilitySupport.supported) '图片',
    if (tools == CapabilitySupport.supported) '工具调用',
    if (structuredOutput == CapabilitySupport.supported) '结构化输出',
    if (reasoning == CapabilitySupport.supported) '推理',
    if (contextLength != null) '上下文 $contextLength',
  ].join(' · ');

  Map<String, Object?> toJson() => {
    'vision': vision.name,
    'audioInput': audioInput.name,
    'tools': tools.name,
    'structuredOutput': structuredOutput.name,
    'reasoning': reasoning.name,
    if (contextLength != null) 'contextLength': contextLength,
    if (maxOutputTokens != null) 'maxOutputTokens': maxOutputTokens,
    'supportedParameters': supportedParameters.toList()..sort(),
    'source': source.name,
  };

  factory ModelCapabilities.fromJson(Object? value) {
    if (value is! Map) return const ModelCapabilities();
    CapabilitySupport support(Object? raw) =>
        CapabilitySupport.values
            .where((item) => item.name == raw)
            .firstOrNull ??
        CapabilitySupport.unknown;
    final parameters = value['supportedParameters'];
    return ModelCapabilities(
      vision: support(value['vision']),
      audioInput: support(value['audioInput']),
      tools: support(value['tools']),
      structuredOutput: support(value['structuredOutput']),
      reasoning: support(value['reasoning']),
      contextLength: _int(value['contextLength']),
      maxOutputTokens: _int(value['maxOutputTokens']),
      supportedParameters: parameters is List
          ? parameters.whereType<String>().toSet()
          : const {},
      source:
          CapabilitySource.values
              .where((item) => item.name == value['source'])
              .firstOrNull ??
          CapabilitySource.unknown,
    );
  }
}

ModelCapabilities mergeModelCapabilities(
  ModelCapabilities primary,
  ModelCapabilities supplement,
) {
  CapabilitySupport support(
    CapabilitySupport first,
    CapabilitySupport second,
  ) => first == CapabilitySupport.unknown ? second : first;
  final hasPrimary = primary.hasKnownMetadata;
  final hasSupplement = supplement.hasKnownMetadata;
  return ModelCapabilities(
    vision: support(primary.vision, supplement.vision),
    audioInput: support(primary.audioInput, supplement.audioInput),
    tools: support(primary.tools, supplement.tools),
    structuredOutput: support(
      primary.structuredOutput,
      supplement.structuredOutput,
    ),
    reasoning: support(primary.reasoning, supplement.reasoning),
    contextLength: primary.contextLength ?? supplement.contextLength,
    maxOutputTokens: primary.maxOutputTokens ?? supplement.maxOutputTokens,
    supportedParameters: {
      ...primary.supportedParameters,
      ...supplement.supportedParameters,
    },
    source: hasPrimary && hasSupplement
        ? CapabilitySource.mergedCatalog
        : hasPrimary
        ? primary.source
        : supplement.source,
  );
}

class DiscoveredModel {
  const DiscoveredModel({
    required this.id,
    this.name,
    this.capabilities = const ModelCapabilities(),
  });
  final String id;
  final String? name;
  final ModelCapabilities capabilities;

  Map<String, Object?> toJson() => {
    'id': id,
    if (name != null) 'name': name,
    'capabilities': capabilities.toJson(),
  };

  factory DiscoveredModel.fromJson(Object? value) {
    if (value is! Map || value['id'] is! String) {
      throw const FormatException('模型缓存格式无效。');
    }
    return DiscoveredModel(
      id: value['id'] as String,
      name: _string(value['name']),
      capabilities: ModelCapabilities.fromJson(value['capabilities']),
    );
  }

  String get label => name == null || name == id ? id : '$name · $id';
}

class ModelDiscoverySnapshot {
  const ModelDiscoverySnapshot({
    required this.baseUrl,
    required this.models,
    required this.discoveredAt,
  });

  final String baseUrl;
  final List<DiscoveredModel> models;
  final DateTime discoveredAt;

  Map<String, Object?> toJson() => {
    'baseUrl': baseUrl,
    'discoveredAt': discoveredAt.toIso8601String(),
    'models': [for (final model in models) model.toJson()],
  };

  factory ModelDiscoverySnapshot.fromJson(Object? value) {
    if (value is! Map ||
        value['baseUrl'] is! String ||
        value['models'] is! List) {
      throw const FormatException('模型缓存格式无效。');
    }
    final discoveredAt = DateTime.tryParse('${value['discoveredAt']}');
    if (discoveredAt == null) throw const FormatException('模型缓存时间无效。');
    return ModelDiscoverySnapshot(
      baseUrl: value['baseUrl'] as String,
      discoveredAt: discoveredAt,
      models: _readCachedModels(value['models'] as List),
    );
  }
}

List<DiscoveredModel> _readCachedModels(List values) {
  final result = <DiscoveredModel>[];
  for (final value in values) {
    try {
      result.add(DiscoveredModel.fromJson(value));
    } on FormatException {
      continue;
    }
  }
  return result;
}

Future<Object?>? _modelsDevRequest;

Future<Object?> _modelsDevCatalog(HttpClient client) => _modelsDevRequest ??=
    _fetchJson(client, Uri.parse('https://models.dev/models.json'));

class ModelDiscoveryException implements Exception {
  const ModelDiscoveryException(this.message);
  final String message;
  @override
  String toString() => message;
}

Future<List<DiscoveredModel>> discoverModels(
  String baseUrl,
  String apiKey, {
  HttpClient? client,
}) async {
  final endpoint = aiEndpoint(baseUrl);
  if (endpoint == null) {
    throw const ModelDiscoveryException('请先填写有效的 HTTPS 服务地址。');
  }
  final http = client ?? HttpClient();
  final ownsClient = client == null;
  Object? lastError;
  try {
    for (final uri in _modelEndpoints(endpoint)) {
      try {
        final request = await http.getUrl(uri);
        request.followRedirects = false;
        if (apiKey.trim().isNotEmpty) {
          request.headers.set(
            HttpHeaders.authorizationHeader,
            'Bearer ${apiKey.trim()}',
          );
        }
        final response = await request.close().timeout(
          const Duration(seconds: 15),
        );
        final body = await response.transform(utf8.decoder).join();
        if (response.statusCode < 200 || response.statusCode >= 300) {
          lastError = 'HTTP ${response.statusCode}';
          continue;
        }
        final models = parseDiscoveredModels(
          jsonDecode(body),
          source: uri.path.startsWith('/api/v1')
              ? CapabilitySource.nativeCatalog
              : CapabilitySource.providerCatalog,
        );
        if (models.isNotEmpty) return models;
        lastError = '模型列表为空';
      } catch (error) {
        lastError = error;
      }
    }
    throw ModelDiscoveryException(
      '无法读取模型列表${lastError == null ? '' : '：$lastError'}。可继续手动填写模型名称。',
    );
  } finally {
    if (ownsClient) http.close(force: true);
  }
}

Future<DiscoveredModel?> discoverExternalModel(
  String modelId, {
  HttpClient? client,
}) async {
  final id = modelId.trim();
  if (id.isEmpty) return null;
  final http = client ?? HttpClient();
  final ownsClient = client == null;
  try {
    final catalogs = <ModelCapabilities>[];
    final openRouter = await _fetchJson(http, _openRouterModelUri(id));
    if (openRouter != null) {
      final row = openRouter is Map && openRouter['data'] is Map
          ? openRouter['data']
          : openRouter;
      if (row is Map) {
        final parsed = _modelFromRow(
          row,
          source: CapabilitySource.openRouterCatalog,
        );
        if (parsed != null) catalogs.add(parsed.capabilities);
      }
    }
    final modelsDev = await _modelsDevCatalog(http);
    final row = _findModelsDevRow(modelsDev, id);
    if (row != null) {
      final parsed = _modelFromRow(
        row,
        source: CapabilitySource.modelsDevCatalog,
      );
      if (parsed != null) catalogs.add(parsed.capabilities);
    }
    if (catalogs.isEmpty) return null;
    var capabilities = catalogs.first;
    for (final supplement in catalogs.skip(1)) {
      capabilities = mergeModelCapabilities(capabilities, supplement);
    }
    final name = row?['name'] is String ? row!['name'] as String : null;
    return DiscoveredModel(id: id, name: name, capabilities: capabilities);
  } finally {
    if (ownsClient) http.close(force: true);
  }
}

Future<Object?> _fetchJson(HttpClient client, Uri uri) async {
  try {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    return jsonDecode(await response.transform(utf8.decoder).join());
  } catch (_) {
    return null;
  }
}

Uri _openRouterModelUri(String id) {
  final path = id.split('/').map(Uri.encodeComponent).join('/');
  return Uri.parse('https://openrouter.ai/api/v1/models/$path');
}

Map? _findModelsDevRow(Object? payload, String id) {
  if (payload is! Map) return null;
  final direct = payload[id];
  if (direct is Map) return direct;
  for (final provider in payload.values) {
    if (provider is! Map || provider['models'] is! Map) continue;
    final models = provider['models'] as Map;
    final item = models[id];
    if (item is Map) return item;
    for (final candidate in models.values) {
      if (candidate is Map &&
          (candidate['id'] == id || candidate['canonical_model_id'] == id)) {
        return candidate;
      }
    }
  }
  for (final candidate in payload.values) {
    if (candidate is Map &&
        (candidate['id'] == id || candidate['canonical_model_id'] == id)) {
      return candidate;
    }
  }
  return null;
}

DiscoveredModel? _modelFromRow(Map row, {required CapabilitySource source}) {
  final id = _string(row['id'] ?? row['model'] ?? row['key']);
  if (id == null) return null;
  return DiscoveredModel(
    id: id,
    name: _string(row['name'] ?? row['display_name']),
    capabilities: _capabilities(row, source: source),
  );
}

List<Uri> _modelEndpoints(Uri endpoint) {
  const suffix = '/chat/completions';
  final path = endpoint.path.endsWith(suffix)
      ? endpoint.path.substring(0, endpoint.path.length - suffix.length)
      : endpoint.path;
  final base = endpoint.replace(path: path.replaceFirst(RegExp(r'/+$'), ''));
  final paths = <String>{'${base.path}/models', '/v1/models', '/api/v1/models'};
  return [for (final item in paths) base.replace(path: item)];
}

List<DiscoveredModel> parseDiscoveredModels(
  Object? payload, {
  CapabilitySource source = CapabilitySource.providerCatalog,
}) {
  final rows = payload is Map ? payload['data'] ?? payload['models'] : null;
  if (rows is! List) return const [];
  final result = <DiscoveredModel>[];
  final seen = <String>{};
  for (final row in rows.whereType<Map>()) {
    final id = '${row['id'] ?? row['model'] ?? row['key'] ?? ''}'.trim();
    if (id.isEmpty || !seen.add(id)) continue;
    final parsed = _modelFromRow(row, source: source);
    if (parsed != null) result.add(parsed);
  }
  result.sort((a, b) => a.id.compareTo(b.id));
  return result;
}

ModelCapabilities _capabilities(
  Map row, {
  CapabilitySource source = CapabilitySource.providerCatalog,
}) {
  final architecture = row['architecture'] is Map
      ? row['architecture'] as Map
      : const {};
  final capabilities = row['capabilities'] is Map
      ? row['capabilities'] as Map
      : const {};
  final modalities = row['modalities'] is Map
      ? row['modalities'] as Map
      : const {};
  final limit = row['limit'] is Map ? row['limit'] as Map : const {};
  final input = _strings(
    row['input_modalities'] ??
        architecture['input_modalities'] ??
        modalities['input'],
  );
  final parameters = _strings(
    row['supported_parameters'] ?? row['supportedParameters'],
  );
  final vision = capabilities['vision'] == true || input.contains('image');
  final audio = input.contains('audio');
  final tools =
      capabilities['trained_for_tool_use'] == true ||
      row['tool_call'] == true ||
      _hasAny(parameters, {'tools', 'tool_choice', 'function_calling'});
  final structured =
      row['structured_output'] == true ||
      _hasAny(parameters, {
        'structured_outputs',
        'response_format',
        'json_schema',
      });
  final reasoning =
      row['reasoning'] == true ||
      _hasAny(parameters, {
        'reasoning',
        'reasoning_effort',
        'thinking',
        'thinking_budget',
        'enable_thinking',
      });
  final context = _int(
    row['context_length'] ?? row['contextLength'] ?? limit['context'],
  );
  final output = _int(
    row['max_output_tokens'] ??
        row['max_completion_tokens'] ??
        row['maxOutputTokens'] ??
        limit['output'],
  );
  final known =
      vision ||
      audio ||
      tools ||
      structured ||
      reasoning ||
      parameters.isNotEmpty ||
      context != null ||
      output != null;
  return ModelCapabilities(
    vision: vision
        ? CapabilitySupport.supported
        : _unknownOrUnsupported(input, 'image'),
    audioInput: audio
        ? CapabilitySupport.supported
        : _unknownOrUnsupported(input, 'audio'),
    tools: tools
        ? CapabilitySupport.supported
        : _unknownOrUnsupported(parameters, 'tools'),
    structuredOutput: structured
        ? CapabilitySupport.supported
        : _unknownOrUnsupported(parameters, 'structured_outputs'),
    reasoning: reasoning
        ? CapabilitySupport.supported
        : _unknownOrUnsupported(parameters, 'reasoning'),
    contextLength: context,
    maxOutputTokens: output,
    supportedParameters: parameters,
    source: known ? source : CapabilitySource.unknown,
  );
}

CapabilitySupport _unknownOrUnsupported(
  Iterable<String> values,
  String value,
) => values.isEmpty ? CapabilitySupport.unknown : CapabilitySupport.unsupported;
bool _hasAny(Set<String> values, Set<String> expected) =>
    values.any((value) => expected.contains(value.toLowerCase()));
Set<String> _strings(Object? value) => {
  if (value is List)
    ...value.whereType<String>().map((item) => item.toLowerCase()),
};
String? _string(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;
int? _int(Object? value) => value is num && value.isFinite && value > 0
    ? value.toInt()
    : int.tryParse('$value');
