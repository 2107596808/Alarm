import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_update.dart';
import 'study.dart';
import 'study_ui.dart';

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.beforeRestart,
    this.updater,
    this.store,
    this.initialCheck,
  });

  final Future<void> Function() beforeRestart;
  final AppUpdater? updater;
  final StudyStore? store;
  final Future<UpdateCheck?>? initialCheck;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  late final updater = widget.updater ?? AppUpdater();
  late final AppLifecycleListener lifecycle;
  InstalledRelease? installed;
  AppUpdate? available;
  AndroidUpdateStatus? androidDownload;
  File? downloaded;
  Timer? poll;
  bool refreshing = false;
  bool autoInstall = false;
  bool busy = true;
  double? progress;
  String status = '正在检查更新…';
  bool? autoCheckUpdates;
  bool savingPreference = false;
  String? preferenceError;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.resumed) {
          if (androidDownload?.inProgress == true) {
            unawaited(refreshAndroidDownload());
          }
        } else {
          autoInstall = false;
          poll?.cancel();
        }
      },
    );
    if (widget.store != null) unawaited(loadPreference());
    unawaited(check(widget.initialCheck));
  }

  @override
  void dispose() {
    lifecycle.dispose();
    poll?.cancel();
    if (downloaded != null) {
      unawaited(updater.discard(downloaded!.parent));
    }
    super.dispose();
  }

  Future<void> loadPreference() async {
    try {
      final enabled = await widget.store!.autoCheckUpdates();
      if (mounted) setState(() => autoCheckUpdates = enabled);
    } catch (_) {
      if (mounted) setState(() => preferenceError = '无法读取自动检查设置。');
    }
  }

  Future<void> savePreference(bool enabled) async {
    setState(() {
      savingPreference = true;
      preferenceError = null;
    });
    try {
      await widget.store!.saveAutoCheckUpdates(enabled);
      if (mounted) setState(() => autoCheckUpdates = enabled);
    } catch (_) {
      if (mounted) setState(() => preferenceError = '无法保存自动检查设置，请重试。');
    } finally {
      if (mounted) setState(() => savingPreference = false);
    }
  }

  Future<void> check([Future<UpdateCheck?>? initialCheck]) async {
    setState(() {
      busy = true;
      status = '正在检查更新…';
    });
    try {
      final result = await initialCheck ?? await updater.checkStatus();
      if (!mounted) return;
      installed = result.installed;
      if (result.androidDownload case final download?) {
        showAndroidDownload(download);
        return;
      }
      final update = result.available;
      setState(() {
        androidDownload = null;
        available = update;
        status = switch (result.error) {
          final error? => message(error, '无法检查更新，请重试。'),
          null => update == null ? '当前已是最新版本。' : '发现新版本 ${update.version}',
        };
      });
    } finally {
      if (mounted) {
        setState(() => busy = false);
        scheduleAndroidPoll();
      }
    }
  }

  bool get foreground =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  void showAndroidDownload(AndroidUpdateStatus download) {
    setState(() {
      available = download.update;
      androidDownload = download;
      final percent = (download.progress * 100).floor();
      status = switch (download.phase) {
        AndroidUpdatePhase.queued => '等待系统开始下载…',
        AndroidUpdatePhase.active => '正在下载更新… $percent%',
        AndroidUpdatePhase.paused => '系统已暂停下载（$percent%），条件允许后会继续。',
        AndroidUpdatePhase.ready => '更新包已下载，可以安装。',
        AndroidUpdatePhase.failed => '下载未完成，请重新下载。',
      };
    });
  }

  void scheduleAndroidPoll() {
    poll?.cancel();
    if (foreground && !busy && androidDownload?.inProgress == true) {
      poll = Timer(
        const Duration(seconds: 1),
        () => unawaited(refreshAndroidDownload()),
      );
    }
  }

  Future<void> refreshAndroidDownload() async {
    if (!mounted || busy || refreshing) return;
    refreshing = true;
    try {
      final download = await updater.androidUpdateStatus();
      if (!mounted) return;
      if (download == null) {
        setState(() {
          androidDownload = null;
          status = '下载任务已结束，可重新下载。';
        });
        return;
      }
      showAndroidDownload(download);
      if (autoInstall &&
          foreground &&
          download.phase == AndroidUpdatePhase.ready) {
        await installAndroid();
      }
    } catch (error) {
      if (mounted) {
        setState(() => status = message(error, '暂时无法读取下载进度。'));
      }
    } finally {
      refreshing = false;
      if (mounted) scheduleAndroidPoll();
    }
  }

  Future<void> downloadAndroid() async {
    autoInstall = foreground;
    setState(() {
      busy = true;
      status = '正在启动系统下载…';
    });
    try {
      final download = await updater.downloadAndroid(available!);
      if (mounted) showAndroidDownload(download);
    } catch (error) {
      if (mounted) setState(() => status = message(error, '无法启动下载。'));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        scheduleAndroidPoll();
      }
    }
    if (mounted &&
        autoInstall &&
        foreground &&
        androidDownload?.phase == AndroidUpdatePhase.ready) {
      await installAndroid();
    }
  }

  Future<void> installAndroid() async {
    autoInstall = false;
    setState(() {
      busy = true;
      status = '正在校验更新包…';
    });
    try {
      final opened = await updater.installAndroid(available!.build!);
      if (!mounted) return;
      setState(
        () => status = opened ? '请在系统安装器中确认更新。' : '开启「允许安装未知应用」后，返回并点击「安装更新」。',
      );
    } catch (error) {
      if (!mounted) return;
      try {
        final pending = await updater.androidUpdateStatus();
        if (mounted) androidDownload = pending;
      } catch (_) {}
      if (mounted) setState(() => status = message(error, '无法安装更新，请重试。'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> installWindows() async {
    setState(() {
      busy = true;
      progress = downloaded == null ? 0 : null;
      status = downloaded == null ? '正在下载更新…' : '正在打开安装器…';
    });
    try {
      final file =
          downloaded ??
          await updater.downloadWindows(available!, (value) {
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
      await widget.beforeRestart();
      await updater.startWindowsInstaller(file);
    } catch (error) {
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
          status = message(error, '无法安装更新，请重试。');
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
  Widget build(BuildContext context) {
    final inProgress = androidDownload?.inProgress == true;
    final androidReady = androidDownload?.phase == AndroidUpdatePhase.ready;
    final isAndroid = installed?.os == 'android';
    final downloadProgress = inProgress ? androidDownload!.progress : progress;
    return PopScope(
      canPop: !busy || inProgress,
      child: AlertDialog(
        title: const SectionHeading(
          '检查更新',
          icon: Icons.system_update_alt_rounded,
        ),
        scrollable: true,
        content: SizedBox(
          width: 390,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (installed case final release?) ...[
                StudyTag('当前版本 ${release.name}'),
                const SizedBox(height: 12),
              ],
              InlineStatus(
                status,
                icon: androidReady
                    ? Icons.check_circle_outline
                    : Icons.download_outlined,
                error: androidDownload?.phase == AndroidUpdatePhase.failed,
              ),
              if (busy || inProgress) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  minHeight: 4,
                  value: downloadProgress,
                  semanticsLabel: '更新进度',
                ),
                if (!isAndroid && downloadProgress != null) ...[
                  const SizedBox(height: 6),
                  Text('${(downloadProgress * 100).floor()}%'),
                ],
              ],
              if (available case AppUpdate(:final notes)
                  when notes.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 6),
                const SectionHeading('更新内容'),
                const SizedBox(height: 8),
                Text(notes),
              ],
              if (widget.store != null) ...[
                const SizedBox(height: 12),
                const Divider(),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启动时自动检查更新'),
                  value: autoCheckUpdates ?? true,
                  onChanged: autoCheckUpdates == null || savingPreference
                      ? null
                      : savePreference,
                ),
                if (preferenceError case final error?)
                  InlineStatus(error, error: true),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy && !inProgress
                ? null
                : () => Navigator.pop(context),
            child: Text(inProgress ? '后台下载' : '关闭'),
          ),
          if (available != null)
            FilledButton(
              onPressed: busy || inProgress
                  ? null
                  : !isAndroid
                  ? installWindows
                  : androidReady
                  ? installAndroid
                  : downloadAndroid,
              child: Text(
                downloaded != null || androidReady
                    ? '安装更新'
                    : !isAndroid
                    ? '更新并重启'
                    : inProgress
                    ? '下载中'
                    : androidDownload?.phase == AndroidUpdatePhase.failed
                    ? '重新下载'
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
}
