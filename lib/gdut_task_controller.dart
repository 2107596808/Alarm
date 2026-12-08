import 'dart:async';

import 'package:flutter/foundation.dart';

import 'gdut_api.dart';
import 'gdut_grabber.dart';

class GdutTaskController extends ChangeNotifier {
  GdutTaskController(this.client);

  final GdutClient client;
  final _logs = <GdutGrabEvent>[];
  GdutGrabber? _grabber;
  bool _running = false;
  bool _disposed = false;

  List<GdutGrabEvent> get logs => List.unmodifiable(_logs);
  GdutGrabber? get grabber => _grabber;
  bool get isRunning => _running;

  bool start(
    List<GdutGrabTarget> targets,
    GdutGrabConfig config, {
    String? clockWarning,
  }) {
    if (_running || _disposed || targets.isEmpty) return false;
    final grabber = GdutGrabber(
      select: client.select,
      listSelected: client.listSelected,
      targets: targets,
      config: config,
    );
    grabber.markStarted();
    _grabber = grabber;
    _running = true;
    _logs.clear();
    if (clockWarning != null) {
      _logs.add(
        GdutGrabEvent(GdutEventLevel.warn, clockWarning, DateTime.now()),
      );
    }
    final subscription = grabber.events.listen(_append);
    notifyListeners();
    unawaited(_run(grabber, subscription));
    return true;
  }

  Future<void> _run(
    GdutGrabber grabber,
    StreamSubscription<GdutGrabEvent> subscription,
  ) async {
    try {
      await grabber.run();
    } catch (_) {
      _append(GdutGrabEvent(GdutEventLevel.error, '选课任务意外结束。', DateTime.now()));
    } finally {
      await grabber.dispose();
      await subscription.cancel();
      _running = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _append(GdutGrabEvent event) {
    if (_disposed) return;
    _logs.add(event);
    if (_logs.length > 60) _logs.removeAt(0);
    notifyListeners();
  }

  void stop() {
    if (!_running) return;
    _grabber?.stop();
    notifyListeners();
  }

  void clearLogs() {
    _logs.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _grabber?.stop();
    client.close();
    super.dispose();
  }
}
