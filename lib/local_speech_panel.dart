import 'dart:async';

import 'package:flutter/material.dart';

import 'app_update.dart';
import 'local_speech.dart';
import 'study.dart';
import 'study_ui.dart';

class LocalSpeechDownload extends StatefulWidget {
  const LocalSpeechDownload({super.key, required this.model});

  final LocalSpeechModel model;

  @override
  State<LocalSpeechDownload> createState() => _LocalSpeechDownloadState();
}

class _LocalSpeechDownloadState extends State<LocalSpeechDownload> {
  late final _models = LocalSpeechModels.open();
  late final _installed = _models.then(
    (models) => models.installed(widget.model),
  );
  Completer<void>? _cancel;
  double _progress = 0;
  bool _downloaded = false;
  String? _message;
  bool _error = false;

  void _stop() {
    final cancel = _cancel;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  Future<void> _download() async {
    if (_cancel != null) return;
    final cancel = Completer<void>();
    setState(() {
      _cancel = cancel;
      _progress = 0;
      _message = null;
      _error = false;
    });
    try {
      final models = await _models;
      await models.download(
        widget.model,
        cancelled: cancel.future,
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
      if (!cancel.isCompleted) {
        _downloaded = true;
        _message = '模型完整性校验通过，可以离线转写。';
      }
    } on UpdateProblem catch (problem) {
      _error = true;
      _message = problem.message;
    } catch (_) {
      _error = true;
      _message = '无法下载模型。请检查更新站连接及本机可用空间。';
    } finally {
      if (mounted) {
        setState(() {
          if (cancel.isCompleted) {
            _error = false;
            _message = '模型下载已取消。';
          }
          _cancel = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!LocalSpeechModels.supported) {
      return const InlineStatus('本地转写仅支持 Windows 和安卓。');
    }
    final size = (LocalSpeechModels.size(widget.model) / 1048576).ceil();
    return FutureBuilder<bool>(
      future: _installed,
      builder: (context, snapshot) {
        final ready = _downloaded || snapshot.data == true;
        final loading = _cancel != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(ready ? '模型已下载 · 约 $size MiB' : '从升级站按需下载 · 约 $size MiB'),
            const SizedBox(height: 8),
            if (loading) ...[
              LinearProgressIndicator(
                value: _progress,
                semanticsLabel: '模型下载进度',
              ),
              const SizedBox(height: 6),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed:
                      loading ||
                          snapshot.connectionState == ConnectionState.waiting
                      ? null
                      : _download,
                  icon: const Icon(Icons.download_outlined),
                  label: Text(
                    loading
                        ? '下载中 ${(_progress * 100).floor()}%'
                        : ready
                        ? '校验模型'
                        : '下载模型',
                  ),
                ),
                if (loading)
                  TextButton(onPressed: _stop, child: const Text('取消下载')),
              ],
            ),
            if (_message case final message?) ...[
              const SizedBox(height: 8),
              InlineStatus(message, error: _error),
            ],
          ],
        );
      },
    );
  }
}
