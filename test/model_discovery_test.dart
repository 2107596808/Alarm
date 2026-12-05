import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/model_discovery.dart';

void main() {
  test('解析 OpenAI 兼容模型列表并保留未知能力', () {
    final models = parseDiscoveredModels({
      'data': [
        {'id': 'plain-model'},
        {
          'id': 'vision-reasoning',
          'name': 'Vision Reasoning',
          'input_modalities': ['text', 'image'],
          'supported_parameters': [
            'tools',
            'reasoning',
            'structured_outputs',
          ],
          'context_length': 128000,
          'max_output_tokens': 8192,
        },
        {'id': 'plain-model'},
      ],
    });

    expect(models.map((model) => model.id), ['plain-model', 'vision-reasoning']);
    expect(models.first.capabilities.vision, CapabilitySupport.unknown);
    final rich = models.last.capabilities;
    expect(rich.vision, CapabilitySupport.supported);
    expect(rich.tools, CapabilitySupport.supported);
    expect(rich.reasoning, CapabilitySupport.supported);
    expect(rich.structuredOutput, CapabilitySupport.supported);
    expect(rich.contextLength, 128000);
    expect(rich.maxOutputTokens, 8192);
  });

  test('解析 LM Studio 模型能力字段', () {
    final models = parseDiscoveredModels({
      'models': [
        {
          'key': 'qwen-local',
          'name': 'Qwen Local',
          'capabilities': {
            'vision': true,
            'trained_for_tool_use': true,
          },
        },
      ],
    });

    expect(models.single.id, 'qwen-local');
    expect(models.single.name, 'Qwen Local');
    expect(models.single.capabilities.vision, CapabilitySupport.supported);
    expect(models.single.capabilities.tools, CapabilitySupport.supported);
    expect(models.single.capabilities.reasoning, CapabilitySupport.unknown);
  });

  test('解析 models.dev 模型资料', () {
    final models = parseDiscoveredModels(
      {
        'data': [
          {
            'id': 'provider/model',
            'name': 'Provider Model',
            'reasoning': true,
            'tool_call': true,
            'structured_output': true,
            'modalities': {
              'input': ['text', 'image', 'audio'],
            },
            'limit': {'context': 65536, 'output': 8192},
          },
        ],
      },
      source: CapabilitySource.modelsDevCatalog,
    );
    final model = models.single;
    expect(model.capabilities.vision, CapabilitySupport.supported);
    expect(model.capabilities.audioInput, CapabilitySupport.supported);
    expect(model.capabilities.tools, CapabilitySupport.supported);
    expect(model.capabilities.reasoning, CapabilitySupport.supported);
    expect(model.capabilities.contextLength, 65536);
    expect(model.capabilities.source, CapabilitySource.modelsDevCatalog);
  });

  test('当前服务能力优先于外部资料', () {
    final merged = mergeModelCapabilities(
      const ModelCapabilities(
        vision: CapabilitySupport.unsupported,
        contextLength: 4096,
        source: CapabilitySource.providerCatalog,
      ),
      const ModelCapabilities(
        vision: CapabilitySupport.supported,
        tools: CapabilitySupport.supported,
        contextLength: 128000,
        source: CapabilitySource.modelsDevCatalog,
      ),
    );
    expect(merged.vision, CapabilitySupport.unsupported);
    expect(merged.contextLength, 4096);
    expect(merged.tools, CapabilitySupport.supported);
    expect(merged.source, CapabilitySource.mergedCatalog);
  });

  test('模型能力快照可以保存和恢复', () {
    final snapshot = ModelDiscoverySnapshot(
      baseUrl: 'https://example.com/v1',
      discoveredAt: DateTime.utc(2026, 12, 5),
      models: [
        const DiscoveredModel(
          id: 'vision',
          capabilities: ModelCapabilities(
            vision: CapabilitySupport.supported,
            contextLength: 32768,
            supportedParameters: {'tools'},
            source: CapabilitySource.providerCatalog,
          ),
        ),
      ],
    );
    final restored = ModelDiscoverySnapshot.fromJson(snapshot.toJson());
    expect(restored.baseUrl, snapshot.baseUrl);
    expect(restored.models.single.capabilities.vision, CapabilitySupport.supported);
    expect(restored.models.single.capabilities.contextLength, 32768);
    expect(restored.models.single.capabilities.supportedParameters, {'tools'});
  });

  test('忽略无模型或无效模型行', () {
    expect(parseDiscoveredModels({'data': []}), isEmpty);
    expect(parseDiscoveredModels({'data': [{'name': 'missing-id'}]}), isEmpty);
    expect(parseDiscoveredModels(null), isEmpty);
  });
}
