import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'answer_bank.dart';
import 'study.dart';

class HistoricalAnswerBankPage extends StatefulWidget {
  const HistoricalAnswerBankPage({
    super.key,
    required this.works,
    required this.reader,
    this.bank,
  });

  final List<Work> works;
  final Widget Function(Work, ValueChanged<HistoricalBankResult>) reader;
  final AnswerBank? bank;

  @override
  State<HistoricalAnswerBankPage> createState() =>
      _HistoricalAnswerBankPageState();
}

class _HistoricalAnswerBankPageState extends State<HistoricalAnswerBankPage> {
  late final _bank = widget.bank ?? AnswerBank();
  final _results = <String, HistoricalBankResult>{};
  final _known = <String>{};
  final _selected = <String>{};
  final _scans = <Work>[];
  int _run = 0;
  Work? _reading;
  bool _checking = false;
  bool _uploading = false;
  bool _checked = false;
  String? _message;

  bool get _locked => _reading != null || _checking || _uploading;

  Map<String, AnswerBankRecord> get _records {
    final unique = <String, AnswerBankRecord>{};
    final conflicts = <String>{};
    for (final result in _results.values) {
      for (final record in result.records) {
        final previous = unique[record.key];
        if (previous != null &&
            jsonEncode(previous.values) != jsonEncode(record.values)) {
          conflicts.add(record.key);
        }
        unique[record.key] = record;
      }
    }
    return unique..removeWhere((key, _) => conflicts.contains(key));
  }

  List<AnswerBankRecord> get _pending => [
    for (final record in _records.values)
      if (!_known.contains(record.key)) record,
  ];

  void _scan() {
    final selected = widget.works.where((work) => _selected.contains(work.key));
    if (_locked || selected.isEmpty) return;
    setState(() {
      _message = null;
      _checked = false;
      _scans.addAll(selected);
      _reading = _scans.removeAt(0);
      _run++;
    });
  }

  void _accept(int run, Work work, HistoricalBankResult result) {
    if (!mounted || run != _run || _reading != work) return;
    setState(() {
      _results[work.key] = result;
      _selected.remove(work.key);
      _reading = _scans.isEmpty ? null : _scans.removeAt(0);
    });
    if (_reading == null) unawaited(_check());
  }

  void _stop() => setState(() {
    _scans.clear();
    _reading = null;
    _run++;
    _message = '已停止扫描，保留已核验结果。';
  });

  Future<void> _check() async {
    if (_locked || _records.isEmpty) return;
    setState(() => _checking = true);
    try {
      final records = _records.values.toList();
      for (var start = 0; start < records.length; start += 24) {
        final existing = await _bank.existing(
          records.skip(start).take(24).toList(),
        );
        if (!mounted) return;
        setState(() => _known.addAll(existing));
      }
      _checked = true;
      _message = null;
    } on AnswerBankProblem catch (problem) {
      _message = problem.message;
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _upload() async {
    final records = _pending;
    if (records.isEmpty || _locked) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('上传到共享题库？'),
        content: Text('将上传 ${records.length} 题的答案和题目指纹。不会上传账号、成绩或截图，也不会重新交卷。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认上传'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _locked) return;
    setState(() {
      _uploading = true;
      _message = null;
    });
    try {
      for (var start = 0; start < records.length; start += 24) {
        final batch = records.skip(start).take(24).toList();
        await _bank.sync(batch);
        if (!mounted) return;
        setState(() => _known.addAll(batch.map((record) => record.key)));
      }
      _message = '补录完成，${records.length} 题已在共享题库中。';
    } on AnswerBankProblem catch (problem) {
      _message = '${problem.message} 可重试，已上传的记录不会覆盖。';
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final work = _reading;
    final run = _run;
    final pending = _pending.length;
    final known = _records.keys.where(_known.contains).length;
    final candidates = widget.works.where(
      (work) => !_results.containsKey(work.key),
    );
    final showCheck = !_checked && pending > 0;
    return PopScope(
      canPop: !_uploading,
      child: Scaffold(
        appBar: AppBar(title: const Text('批量补录历史作业')),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('从已完成的超星、U校园作业读取可核验的满分答案。扫描不修改原站作答，确认后才上传。'),
                    const SizedBox(height: 8),
                    Text(
                      '已扫描 ${_results.length}/${widget.works.length} 份 · 可补录 $pending 题 · 已收录 $known 题',
                    ),
                    if (_message case final message?) Text(message),
                    if (work != null)
                      Text('正在扫描：${work.title}（另有 ${_scans.length} 份）'),
                    if (_checking) const Text('正在核对题库中的已有记录…'),
                    if (_uploading) const Text('正在上传已确认的答案…'),
                    if (_locked) const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if (work != null)
                          OutlinedButton(
                            onPressed: _stop,
                            child: const Text('停止扫描'),
                          )
                        else ...[
                          TextButton(
                            onPressed: _locked || candidates.isEmpty
                                ? null
                                : () => setState(() {
                                    _selected.addAll(
                                      candidates.map((work) => work.key),
                                    );
                                  }),
                            child: const Text('全选未扫描'),
                          ),
                          TextButton(
                            onPressed: _locked || _selected.isEmpty
                                ? null
                                : () => setState(_selected.clear),
                            child: const Text('清除选择'),
                          ),
                          OutlinedButton(
                            onPressed: _locked || _selected.isEmpty
                                ? null
                                : _scan,
                            child: Text('扫描所选（${_selected.length}）'),
                          ),
                          if (showCheck)
                            OutlinedButton(
                              onPressed: _locked ? null : _check,
                              child: const Text('重查已收录'),
                            ),
                          FilledButton(
                            onPressed: _locked || pending == 0 || !_checked
                                ? null
                                : _upload,
                            child: Text('上传 $pending 题'),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ListView.builder(
                      itemCount: widget.works.length,
                      itemBuilder: (_, index) {
                        final item = widget.works[index];
                        final result = _results[item.key];
                        final count =
                            result?.records
                                .where((record) => _known.contains(record.key))
                                .length ??
                            0;
                        final status = result == null
                            ? item.status
                            : count > 0
                            ? '${result.message} · $count 题已收录'
                            : result.message;
                        return CheckboxListTile(
                          title: Text(item.title),
                          subtitle: Text(
                            '${item.site.title} · ${item.course}\n$status',
                          ),
                          value: _selected.contains(item.key),
                          onChanged: _locked
                              ? null
                              : (value) => setState(() {
                                  if (value == true) {
                                    _selected.add(item.key);
                                  } else {
                                    _selected.remove(item.key);
                                  }
                                }),
                        );
                      },
                    ),
                    if (work != null)
                      Offstage(
                        key: ValueKey((run, work.key)),
                        offstage: true,
                        child: widget.reader(
                          work,
                          (result) => _accept(run, work, result),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
