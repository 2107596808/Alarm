import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'backup_file.dart';
import 'backup_protection.dart';
import 'full_backup.dart';
import 'materials.dart';
import 'school_session.dart';
import 'study.dart';
import 'study_exports.dart';
import 'study_profiles.dart';
import 'study_ui.dart';
import 'system_reminders.dart';

enum StudyToolsAction { backup, calendar, extension, tray }

class StudyToolsPage extends StatefulWidget {
  const StudyToolsPage({
    super.key,
    required this.store,
    required this.data,
    required this.session,
    required this.onRestored,
    required this.reminders,
    required this.refreshReminders,
    this.beforeRestore,
    this.profiles,
    this.initialAction,
  });

  final StudyStore store;
  final StudyData Function() data;
  final SchoolSession? session;
  final void Function(StudyData) onRestored;
  final SystemReminders reminders;
  final Future<void> Function() refreshReminders;
  final Future<void> Function()? beforeRestore;
  final StudyProfiles? profiles;
  final StudyToolsAction? initialAction;

  @override
  State<StudyToolsPage> createState() => _StudyToolsPageState();
}

class _StudyToolsPageState extends State<StudyToolsPage> {
  bool _busy = false;
  bool _sessions = false;
  bool _error = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    final action = widget.initialAction;
    if (action == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      switch (action) {
        case StudyToolsAction.backup:
          _run(_backup);
        case StudyToolsAction.calendar:
          _run(_calendar);
        case StudyToolsAction.extension:
          _run(_extension);
        case StudyToolsAction.tray:
          _run(() async {
            await widget.reminders.tray();
            if (mounted) Navigator.of(context).pop();
          });
      }
    });
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = false;
      _status = null;
    });
    try {
      await operation();
    } catch (error) {
      _error = true;
      _status = switch (error) {
        FormatException(:final message) => message,
        MaterialProblem(:final message) => message,
        _ => '操作未完成，请检查存储权限、文件位置或剩余空间后重试。',
      };
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backup() async {
    final password = await askBackupPassword(context, creating: true);
    if (password == null || !mounted) return;
    final backup = await FullBackup.capture(
      widget.store,
      widget.data(),
      session: widget.session,
      includeSessions: _sessions,
      profiles: widget.profiles,
    );
    final bytes = await backup.encrypt(password);
    if (!mounted) return;
    final date = chinaTime(DateTime.now()).toIso8601String().substring(0, 10);
    if (await saveBackupFile(bytes, 'StudyAlarm-Full-$date.json')) {
      _status =
          '已保存 ${backup.otherProfiles.length + 1} 个档案的全量加密备份，含 ${backup.accountCount} 个已保存账号。';
    }
  }

  Future<void> _restore() async {
    await widget.beforeRestore?.call();
    if (!mounted) return;
    final file = await openBackupFile(fullBackupLimit, fullBackupTooLarge);
    if (file == null || !mounted) return;
    final password = await askBackupPassword(context, creating: false);
    if (password == null || !mounted) return;
    final backup = await FullBackup.decrypt(file, password);
    await backup.checkAccountConflicts(widget.store);
    final plan = await backup.planOtherProfiles(widget.profiles);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('恢复全量备份？'),
        content: Text(
          '当前档案包含 ${backup.snapshot.work.length} 项作业、'
          '${backup.snapshot.timetable?.weeks.length ?? 0} 周课表、'
          '${backup.materials.values.fold(0, (count, rows) => count + rows.length)} 份资料和 '
          '${backup.platforms.accounts.length} 个已保存账号。另含 ${backup.otherProfiles.length} 个独立档案。\n\n'
          '恢复会替换课表、作业、提醒、AI 配置和同账号保存的密码，资料按内容合并。'
          '不会覆盖设备上已有的登录会话；原站仍可能要求重新登录。建议先备份本机数据。',
        ),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('恢复全量备份'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await backup.restore(widget.store);
    widget.onRestored(backup.snapshot);
    if (plan.isNotEmpty) {
      await backup.restoreOtherProfiles(widget.profiles!, plan);
    }
    try {
      final restored = await backup.restoreSessions(widget.session);
      _status = '已恢复课表、作业、资料及账号配置。已恢复 $restored 条可迁移会话。';
    } catch (_) {
      _status = '已恢复学习数据和账号密码，登录会话未完全恢复。可重新登录原站。';
    }
  }

  Future<void> _calendar() async {
    var lessons = true;
    var deadlines = true;
    final selected = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('导出到系统日历'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CheckboxListTile(
                title: const Text('课表'),
                value: lessons,
                onChanged: (value) => setState(() => lessons = value == true),
              ),
              CheckboxListTile(
                title: const Text('作业截止时间'),
                value: deadlines,
                onChanged: (value) => setState(() => deadlines = value == true),
              ),
              const Text('导入 .ics 文件后，后续调课和截止变动不会自动写入日历。'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: lessons || deadlines
                  ? () => Navigator.pop(context, true)
                  : null,
              child: const Text('导出'),
            ),
          ],
        ),
      ),
    );
    if (selected != true || !mounted) return;
    final content = exportStudyCalendar(
      widget.data(),
      DateTime.now(),
      lessons: lessons,
      deadlines: deadlines,
    );
    if (await saveCalendarFile(content)) _status = '已导出日历，可在手机或电脑日历中导入。';
  }

  Future<void> _extension() async {
    final json = extensionSnapshot(widget.data(), DateTime.now());
    if (await saveBackupFile(
      Uint8List.fromList(utf8.encode(jsonEncode(json))),
      'StudyAlarm-Extension.json',
    )) {
      _status = '已导出扩展快照。在浏览器扩展的学习提醒页导入。';
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('全量备份与恢复')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (_status case final status?) ...[
                  InlineStatus(status, error: _error),
                  const SizedBox(height: 12),
                ],
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeading('全量加密备份', icon: Icons.lock_outline),
                      const SizedBox(height: 8),
                      const Text(
                        '包含所有档案的课表、作业、提醒、已读状态、本地截止、资料、批阅答案、AI 配置及密钥、已保存的平台账号和密码。未保存的密码无法导出。',
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('同时备份可迁移的登录会话'),
                        subtitle: const Text('不含公共单点登录会话。账号密码不受此开关影响。'),
                        value: _sessions,
                        onChanged: _busy
                            ? null
                            : (value) => setState(() => _sessions = value),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: _busy ? null : () => _run(_backup),
                            icon: const Icon(Icons.download_outlined),
                            label: const Text('导出全量备份'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : () => _run(_restore),
                            icon: const Icon(Icons.restore),
                            label: const Text('导入并恢复'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
