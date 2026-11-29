import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'backup_file.dart';
import 'study.dart';
import 'study_ui.dart';

enum SyncOutcome {
  success('成功'),
  partial('部分数据未读取'),
  login('需要登录或验证'),
  network('连接失败'),
  timeout('超时'),
  storage('保存失败'),
  unknown('读取失败');

  const SyncOutcome(this.label);
  final String label;
}

class SyncRecord {
  const SyncRecord(
    this.ended,
    this.elapsed,
    this.stage,
    this.outcome,
    this.targeted,
  );

  final DateTime ended;
  final Duration elapsed;
  final String stage;
  final SyncOutcome outcome;
  final bool targeted;

  Map<String, Object> toJson() => {
    'ended': ended.toUtc().toIso8601String(),
    'elapsed_ms': elapsed.inMilliseconds,
    'stage': stage,
    'result': outcome.name,
    'targeted': targeted,
  };
}

String? workSyncExplanation(StudyData data, Work work, DateTime now) {
  final reasons = [
    if (work.stale) '本轮未确认详情，显示的是之前读到的状态。',
    if (work.needsStatusCheck && !work.stale) '本次未从原站读到足以确认状态的信息。',
    if (work.gradeStatus == WorkGradeStatus.awaitingReview) '原站尚未批阅。',
    if (work.gradeStatus == WorkGradeStatus.notShown) '已完成，但原站未显示成绩。',
    if (work.state == WorkState.submitted &&
        work.gradeStatus == null &&
        work.score == null &&
        work.site != Site.unipus)
      '原站已收卷，未读到可确认的成绩。',
    if (data.reminderDeadline(work, now) == null) '未读到明确截止时间。',
  ];
  return reasons.isEmpty ? null : reasons.join(' ');
}

Map<String, Object?> syncDiagnosticReport(
  Map<Site, SyncRecord> records,
  StudyData data,
  DateTime now,
) => {
  'format': 'StudyAlarm.sync-diagnostics',
  'version': 1,
  'generated': now.toUtc().toIso8601String(),
  'sites': {
    for (final site in Site.values)
      site.name: {
        'last_success': data.synced[site]?.toUtc().toIso8601String(),
        'latest': records[site]?.toJson(),
        'cached': data.work.values.where((work) => work.site == site).length,
        'stale': data.work.values
            .where((work) => work.site == site && work.stale)
            .length,
        'unconfirmed': data.work.values
            .where((work) => work.site == site && work.needsStatusCheck)
            .length,
      },
  },
};

class SyncDiagnosticsPage extends StatelessWidget {
  const SyncDiagnosticsPage({
    super.key,
    required this.data,
    required this.records,
    required this.retry,
  });

  final StudyData data;
  final Map<Site, SyncRecord> records;
  final Future<void> Function(Site) retry;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('同步诊断')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        for (final site in Site.values)
          ListTile(
            title: Text(site.title),
            subtitle: Text(
              [
                if (data.synced[site] case final last?)
                  '上次完整同步：${formatChina(last)}',
                if (records[site] case final record?)
                  '${record.targeted ? '局部同步' : '全量同步'} · ${record.outcome.label} · ${record.stage} · ${record.elapsed.inMilliseconds / 1000} 秒'
                else
                  '本次启动后没有同步记录',
              ].join('\n'),
            ),
            trailing: TextButton(
              onPressed: () {
                Navigator.pop(context);
                retry(site);
              },
              child: const Text('重试'),
            ),
          ),
        const SizedBox(height: 16),
        const InlineStatus('诊断只包含平台、阶段、耗时和计数，不含账号、链接、密钥或题目。'),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () async {
            try {
              await saveBackupFile(
                Uint8List.fromList(
                  utf8.encode(
                    jsonEncode(
                      syncDiagnosticReport(records, data, DateTime.now()),
                    ),
                  ),
                ),
                'StudyAlarm-Sync-Diagnostics.json',
              );
            } catch (_) {
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('无法保存诊断文件。')));
              }
            }
          },
          icon: const Icon(Icons.file_download_outlined),
          label: const Text('导出脱敏诊断'),
        ),
      ],
    ),
  );
}
