import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'answer.dart';
import 'study.dart';
import 'study_ui.dart';

const aiPolicyKey = 'ai-policy';
const aiUsageKey = 'ai-usage';

String _day(DateTime time) =>
    chinaTime(time).toIso8601String().substring(0, 10);

class AiPolicy {
  const AiPolicy(
    this.dailyLimit,
    this.inputPrice,
    this.outputPrice,
    this.routes,
  );

  final int dailyLimit;
  final double? inputPrice, outputPrice;
  final Map<Site, ({String model, ReasoningLevel? effort})> routes;

  factory AiPolicy.fromJson(Object? value) {
    final json = value is Map ? value : const {};
    final routes = json['routes'];
    double? price(String name) => switch (json[name]) {
      final num value when value.isFinite && value >= 0 => value.toDouble(),
      _ => null,
    };
    return AiPolicy(
      switch (json['dailyLimit']) {
        final int amount when amount >= 0 => amount,
        _ => 0,
      },
      price('inputPrice'),
      price('outputPrice'),
      {
        if (routes is Map)
          for (final site in Site.values)
            if (routes[site.name] case {
              'model': final String model,
              'effort': final Object? effort,
            })
              site: (
                model: model.trim(),
                effort: ReasoningLevel.fromValue(effort),
              ),
      },
    );
  }

  Map<String, Object?> toJson() => {
    'dailyLimit': dailyLimit,
    'inputPrice': inputPrice,
    'outputPrice': outputPrice,
    'routes': {
      for (final entry in routes.entries)
        entry.key.name: {
          'model': entry.value.model,
          'effort': entry.value.effort?.value,
        },
    },
  };

  AiSettings route(AiSettings original, Site site) {
    final override = routes[site];
    if (override == null) return original;
    return AiSettings(
      original.baseUrl,
      override.model.isEmpty ? original.model : override.model,
      original.apiKey,
      vision: original.vision,
      reasoning: override.effort ?? original.reasoning,
      transcription: original.transcription,
    );
  }
}

class AiUsageTotals {
  const AiUsageTotals({
    this.requests = 0,
    this.failures = 0,
    this.unknown = 0,
    this.input = 0,
    this.output = 0,
    this.tokens = 0,
    this.milliseconds = 0,
  });

  final int requests, failures, unknown, input, output, tokens, milliseconds;

  factory AiUsageTotals.fromJson(Object? value) {
    final row = value is Map ? value : const {};
    int number(String key) => switch (row[key]) {
      final int count when count >= 0 => count,
      _ => 0,
    };
    return AiUsageTotals(
      requests: number('requests'),
      failures: number('failures'),
      unknown: number('unknown'),
      input: number('input'),
      output: number('output'),
      tokens: number('tokens'),
      milliseconds: number('ms'),
    );
  }

  Map<String, int> toJson() => {
    'requests': requests,
    'failures': failures,
    'unknown': unknown,
    'input': input,
    'output': output,
    'tokens': tokens,
    'ms': milliseconds,
  };

  AiUsageTotals add(AnswerRequestStats request) => AiUsageTotals(
    requests: requests + 1,
    failures: failures + (request.success ? 0 : 1),
    unknown: unknown + (request.totalTokens == null ? 1 : 0),
    input: input + (request.promptTokens ?? 0),
    output: output + (request.completionTokens ?? 0),
    tokens: tokens + (request.totalTokens ?? 0),
    milliseconds: milliseconds + request.elapsed.inMilliseconds,
  );
}

class AiAccounting {
  AiAccounting._(this.store, this.site, this.policy, this._startingTokens);

  final StudyStore store;
  final Site site;
  final AiPolicy policy;
  final int _startingTokens;
  int _newTokens = 0;
  static Future<void> _writes = Future.value();

  static Future<Map<String, dynamic>> _ledger(StudyStore store) async {
    final value = await store.readLocalSettings(aiUsageKey);
    return value is Map<String, dynamic> ? value : {};
  }

  static Future<Map<Site, AiUsageTotals>> today(StudyStore store) async {
    await _writes;
    final row = (await _ledger(store))[_day(DateTime.now())];
    return {
      for (final site in Site.values)
        site: AiUsageTotals.fromJson(row is Map ? row[site.name] : null),
    };
  }

  static Future<AiAccounting> open(StudyStore store, Site site) async {
    final policy = AiPolicy.fromJson(
      await store.readLocalSettings(aiPolicyKey),
    );
    final used = (await today(store)).values
        .fold(0, (count, stats) => count + stats.tokens);
    return AiAccounting._(store, site, policy, used);
  }

  bool get canRequest =>
      policy.dailyLimit == 0 ||
      _startingTokens + _newTokens < policy.dailyLimit;

  Future<void> record(AnswerRequestStats request) {
    _newTokens += request.totalTokens ?? 0;
    final date = DateTime.now();
    final next = _writes.then((_) async {
      final ledger = await _ledger(store);
      final earliest = _day(date.subtract(const Duration(days: 31)));
      ledger.removeWhere((key, _) => key.compareTo(earliest) < 0);
      final row =
          ledger.putIfAbsent(_day(date), () => <String, dynamic>{}) as Map;
      row[site.name] = AiUsageTotals.fromJson(row[site.name])
          .add(request)
          .toJson();
      await store.saveLocalSettings(aiUsageKey, ledger);
    });
    _writes = next.then((_) {}, onError: (Object _) {});
    return _writes;
  }
}

class AiGovernancePage extends StatefulWidget {
  const AiGovernancePage({super.key, required this.store});
  final StudyStore store;

  @override
  State<AiGovernancePage> createState() => _AiGovernancePageState();
}

class _AiGovernancePageState extends State<AiGovernancePage> {
  final _form = GlobalKey<FormState>();
  final _models = {
    for (final site in Site.values) site: TextEditingController(),
  };
  final _efforts = <Site, ReasoningLevel?>{};
  final _budget = TextEditingController();
  final _input = TextEditingController();
  final _output = TextEditingController();
  Map<Site, AiUsageTotals>? _stats;
  AiPolicy? _policy;
  String? _status;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final stats = await AiAccounting.today(widget.store);
      final policy = AiPolicy.fromJson(
        await widget.store.readLocalSettings(aiPolicyKey),
      );
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _policy = policy;
        _budget.text = '${policy.dailyLimit}';
        _input.text = policy.inputPrice?.toString() ?? '';
        _output.text = policy.outputPrice?.toString() ?? '';
        for (final site in Site.values) {
          _models[site]!.text = policy.routes[site]?.model ?? '';
          _efforts[site] = policy.routes[site]?.effort;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _status = '无法读取 AI 用量或设置。');
    }
  }

  @override
  void dispose() {
    for (final controller in [_budget, _input, _output, ..._models.values]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate() || _saving) return;
    setState(() => _saving = true);
    final policy = AiPolicy(
      int.parse(_budget.text.trim()),
      double.tryParse(_input.text.trim()),
      double.tryParse(_output.text.trim()),
      {
        for (final site in Site.values)
          if (_models[site]!.text.trim().isNotEmpty || _efforts[site] != null)
            site: (model: _models[site]!.text.trim(), effort: _efforts[site]),
      },
    );
    try {
      await widget.store.saveLocalSettings(aiPolicyKey, policy.toJson());
      if (mounted) {
        setState(() {
          _status = '已保存 AI 用量和模型设置。';
          _policy = policy;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _status = 'AI 设置未保存。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _priceField(TextEditingController controller, String label) =>
      TextFormField(
        controller: controller,
        decoration: InputDecoration(labelText: label),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        validator: (value) {
          final text = value?.trim() ?? '';
          final number = double.tryParse(text);
          return text.isEmpty ||
                  (number != null &&
                      number.isFinite &&
                      number >= 0 &&
                      number <= 100000000)
              ? null
              : '请输入非负的单价';
        },
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('AI 用量与模型策略')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: StudyWidth.form),
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(StudySpace.lg),
            children: [
              if (_status case final status?) InlineStatus(status),
              if (_stats case final stats?) ...[
                const SectionHeading('今日答题用量（北京时间）'),
                for (final entry in stats.entries.where(
                  (entry) => entry.value.requests > 0,
                ))
                  ListTile(
                    title: Text(entry.key.title),
                    subtitle: Text(_usage(entry.value)),
                  ),
                if (stats.values.every((row) => row.requests == 0))
                  const Text('今天还没有答题请求。'),
                const SizedBox(height: StudySpace.md),
                const Text(
                  '未返回用量的请求记为未知；上限在发出下一次请求前检查，当前请求可能超过上限。费用仅按填入单价估算，不含转写。',
                ),
                const SizedBox(height: StudySpace.md),
                TextFormField(
                  controller: _budget,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '每日已知 token 上限（0 为不限）',
                  ),
                  validator: (value) {
                    final limit = int.tryParse(value?.trim() ?? '');
                    return limit == null || limit < 0 || limit > 1000000000
                        ? '请输入 0 至 1,000,000,000'
                        : null;
                  },
                ),
                _priceField(_input, '输入单价（每百万 token，选填）'),
                _priceField(_output, '输出单价（每百万 token，选填）'),
                const SizedBox(height: StudySpace.lg),
                const SectionHeading('按平台选择模型'),
                const Text('沿用全局服务地址、密钥和图片选项。模型留空、思考强度选「沿用全局」即可恢复默认。'),
                for (final site in Site.values.where(
                  (site) => site != Site.gdut,
                )) ...[
                  const SizedBox(height: StudySpace.md),
                  TextFormField(
                    controller: _models[site],
                    maxLength: 256,
                    decoration: InputDecoration(labelText: '${site.title} 模型'),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: _efforts[site]?.value ?? '',
                    decoration: const InputDecoration(labelText: '思考强度'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('沿用全局')),
                      for (final effort in ReasoningLevel.values)
                        DropdownMenuItem(
                          value: effort.value,
                          child: Text(effort.value),
                        ),
                    ],
                    onChanged: (value) =>
                        _efforts[site] = ReasoningLevel.fromValue(value),
                  ),
                ],
                const SizedBox(height: StudySpace.lg),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: const Text('保存策略'),
                ),
              ] else if (_status == null)
                const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    ),
  );

  String _usage(AiUsageTotals stats) {
    final input = _policy?.inputPrice;
    final output = _policy?.outputPrice;
    final estimate = input == null || output == null || stats.tokens == 0
        ? null
        : (stats.input * input + stats.output * output) / 1000000;
    return [
      '${stats.requests} 次请求 · ${stats.failures} 次未生成有效响应 · 平均 ${(stats.milliseconds / math.max(1, stats.requests) / 1000).toStringAsFixed(1)} 秒',
      '${stats.tokens} 已知 token（输入 ${stats.input} / 输出 ${stats.output}）${stats.unknown == 0 ? '' : ' · ${stats.unknown} 次用量未知'}',
      if (estimate != null && stats.input + stats.output != 0)
        '已知用量估算：${estimate.toStringAsFixed(4)}',
    ].join('\n');
  }
}
