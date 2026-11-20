import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_update.dart';

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.beforeRestart});

  final Future<void> Function() beforeRestart;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  final updater = AppUpdater();
  InstalledRelease? installed;
  AppUpdate? available;
  File? downloaded;
  bool handedOff = false;
  bool busy = true;
  double? progress;
  String status = '正在检查更新…';

  @override
  void initState() {
    super.initState();
    unawaited(check());
  }

  @override
  void dispose() {
    if (!handedOff && downloaded != null) {
      unawaited(updater.discard(downloaded!.parent));
    }
    super.dispose();
  }

  Future<void> check() async {
    setState(() {
      busy = true;
      status = '正在检查更新…';
    });
    try {
      final current = installed ??= await updater.installedRelease();
      final update = await updater.check(current);
      if (!mounted) return;
      setState(() {
        available = update;
        status = update == null ? '当前已是最新版本。' : '发现新版本 ${update.version}';
      });
    } catch (error) {
      if (mounted) setState(() => status = message(error, '无法检查更新，请重试。'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> install() async {
    final update = available!;
    final current = installed!;
    setState(() {
      busy = true;
      progress = downloaded == null ? 0 : null;
      status = downloaded == null ? '正在下载更新…' : '正在打开安装器…';
    });
    try {
      final file =
          downloaded ??
          await updater.download(update, current, (value) {
            if (mounted) {
              setState(() {
                progress = value;
                if (value == 1) status = '正在校验更新包…';
              });
            }
          });
      if (!mounted) {
        await updater.discard(file.parent);
        return;
      }
      downloaded = file;
      setState(() {
        progress = null;
        status = '正在准备安装…';
      });
      if (current.os == 'android') {
        handedOff = await updater.installAndroid(file, update.build!);
        if (!mounted) return;
        setState(
          () => status = handedOff
              ? '请在系统安装器中确认更新。'
              : '开启「允许安装未知应用」后，返回并点击「安装更新」。',
        );
      } else {
        await widget.beforeRestart();
        await updater.startWindowsInstaller(file);
        handedOff = true;
        await ServicesBinding.instance.exitApplication(AppExitType.required);
      }
    } catch (error) {
      if (mounted) setState(() => status = message(error, '无法安装更新，请重试。'));
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
        });
      }
    }
  }

  String message(Object error, String fallback) => switch (error) {
    UpdateProblem(:final message) => message,
    PlatformException(:final message?) => message,
    TimeoutException() => '连接更新站超时，请重试。',
    FormatException() => '更新站的版本清单格式无效。',
    _ => fallback,
  };

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: const Text('检查更新'),
      content: SizedBox(
        width: 390,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (installed case final release?) Text('当前版本 ${release.name}'),
              Text(status),
              if (available case AppUpdate(:final notes)
                  when notes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(notes),
              ],
              if (busy) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(value: progress),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
        if (available != null)
          FilledButton(
            onPressed: busy ? null : install,
            child: Text(
              downloaded != null
                  ? '安装更新'
                  : installed?.os == 'windows'
                  ? '更新并重启'
                  : '下载并安装',
            ),
          )
        else
          FilledButton(
            onPressed: busy ? null : check,
            child: const Text('重新检查'),
          ),
      ],
    ),
  );
}
