import 'package:flutter/material.dart';

import 'backup_file.dart';
import 'backup_protection.dart';
import 'platform_backup.dart';
import 'school_session.dart';
import 'study.dart';
import 'study_ui.dart';
import 'transfer_selection.dart';

class PlatformBackupPage extends StatefulWidget {
  const PlatformBackupPage({
    super.key,
    required this.store,
    required this.session,
    this.beforeImport,
  });
  final StudyStore store;
  final SchoolSession? session;
  final Future<void> Function()? beforeImport;

  @override
  State<PlatformBackupPage> createState() => _PlatformBackupPageState();
}

typedef _PlatformItem = ({Site site, bool session});

class _PlatformBackupPageState extends State<PlatformBackupPage> {
  bool busy = false;
  bool failed = false;
  String? message;

  Future<void> _run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
      message = null;
    });
    try {
      await operation();
    } on FormatException catch (problem) {
      failed = true;
      message = problem.message;
    } catch (_) {
      failed = true;
      message = '无法读取或保存平台备份。请检查系统凭据存储和文件位置。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<List<_PlatformItem>?> _select(
    PlatformBackup backup, {
    required bool importing,
  }) async {
    final items = <TransferItem<_PlatformItem>>[];
    for (final site in Site.values) {
      if (backup.accounts.containsKey(site)) {
        items.add((
          value: (site: site, session: false),
          title: '${site.title} · 账号和密码',
          subtitle: '包含已保存的自动登录设置',
        ));
      }
      final count = backup.sessions
          .where((cookie) => cookie.site == site)
          .length;
      if (count != 0 && (!importing || widget.session != null)) {
        items.add((
          value: (site: site, session: true),
          title: '${site.title} · 登录会话',
          subtitle: '$count 条 Cookie，原站仍可能要求重新登录',
        ));
      }
    }
    if (items.isEmpty) {
      message = '没有可${importing ? '恢复' : '导出'}的平台账号或登录会话。';
      return null;
    }
    final selection = await selectTransferItems(
      context,
      title: importing ? '选择要恢复的平台数据' : '选择要备份的平台数据',
      action: importing ? '恢复所选' : '继续导出',
      description: importing
          ? '已存在的账号和会话不会被覆盖。不确定是否属于同一账号时，将跳过会话。'
          : '账号密码和登录会话可以分开选。所选内容会加密，不包含公共单点登录会话。',
      items: items,
      sensitive: items.map((item) => item.value).toSet(),
    );
    return selection?.items;
  }

  Future<void> _export() => _run(() async {
    final accounts = <Site, SiteCredentials>{};
    for (final site in Site.values) {
      if (await widget.store.credentials(site) case final account?) {
        accounts[site] = account;
      }
    }
    await widget.session?.persist();
    final sessions = portableSessions(await widget.store.sessionCookies());
    if (!mounted) return;
    final selected = await _select(
      PlatformBackup(accounts, sessions),
      importing: false,
    );
    if (!mounted || selected == null) return;
    final password = await askBackupPassword(context, creating: true);
    if (!mounted || password == null) return;
    final backup = PlatformBackup(
      {
        for (final item in selected)
          if (!item.session) item.site: accounts[item.site]!,
      },
      [
        for (final cookie in sessions)
          if (selected.contains((site: cookie.site, session: true))) cookie,
      ],
    );
    final bytes = await protectBackup(backup.encode(), password);
    if (!mounted) return;
    if (bytes.length > platformBackupLimit) {
      throw const FormatException('备份文件过大，请分平台导出。');
    }
    if (await saveBackupFile(bytes, 'StudyAlarm-Platforms-encrypted.json')) {
      message = '已加密导出 ${selected.length} 项平台数据。';
    }
  });

  Future<void> _import() => _run(() async {
    await widget.beforeImport?.call();
    if (!mounted) return;
    final bytes = await openBackupFile(
      platformBackupLimit,
      const FormatException('平台备份文件过大。'),
    );
    if (!mounted || bytes == null) return;
    if (!isProtectedBackup(bytes)) throw const FormatException('平台数据只接受加密备份。');
    final password = await askBackupPassword(context, creating: false);
    if (!mounted || password == null) return;
    final backup = PlatformBackup.decode(await unlockBackup(bytes, password));
    if (!mounted) return;
    final selected = await _select(backup, importing: true);
    if (!mounted || selected == null) return;
    var accounts = 0;
    var sessions = 0;
    var skipped = 0;
    for (final site in Site.values) {
      final includeAccount = selected.contains((site: site, session: false));
      final includeSession = selected.contains((site: site, session: true));
      if (!includeAccount && !includeSession) continue;
      final existing = await widget.store.credentials(site);
      final incoming = backup.accounts[site];
      if (includeAccount) {
        if (existing == null) {
          await widget.store.saveCredentials(site, incoming);
          accounts++;
        } else {
          skipped++;
        }
      }
      if (includeSession) {
        if (existing != null && existing.username != incoming?.username) {
          skipped++;
          continue;
        }
        final entries = backup.sessions
            .where((cookie) => cookie.site == site)
            .toList();
        final restored =
            await widget.session?.restorePortableSession(site, entries) ?? 0;
        sessions += restored;
        if (restored != entries.length) skipped++;
      }
    }
    message =
        '已恢复 $accounts 个账号和 $sessions 条会话 Cookie，$skipped 项未完整恢复。已有账号或会话不会覆盖。';
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('平台账号与会话备份')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: StudyWidth.form),
          child: ListView(
            padding: const EdgeInsets.all(StudySpace.lg),
            children: [
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SectionHeading('在设备间迁移', icon: Icons.lock_outline),
                    const SizedBox(height: StudySpace.md),
                    const Text('按平台和数据类型选择。默认不选任何敏感项，导出时必须设置备份口令。请勿分享备份或口令。'),
                    const SizedBox(height: StudySpace.md),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: busy ? null : _export,
                          icon: const Icon(Icons.download_outlined),
                          label: const Text('导出平台备份'),
                        ),
                        OutlinedButton.icon(
                          onPressed: busy ? null : _import,
                          icon: const Icon(Icons.upload_file_outlined),
                          label: const Text('导入平台备份'),
                        ),
                      ],
                    ),
                    if (busy) ...[
                      const SizedBox(height: StudySpace.md),
                      const LinearProgressIndicator(),
                    ],
                    if (message case final result?) ...[
                      const SizedBox(height: StudySpace.md),
                      InlineStatus(result, error: failed),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
