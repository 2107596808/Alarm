import 'dart:async';
import 'dart:math';

import 'gdut_api.dart';

const gdutDefaultMaxAttempts = 120;
const gdutDefaultMaxMinutes = 10;

/// 抢课配置。
class GdutGrabConfig {
  const GdutGrabConfig({
    this.interval = const Duration(milliseconds: 400),
    this.slowInterval = const Duration(seconds: 3),
    this.jitter = 0.3,
    this.maxAttempts = gdutDefaultMaxAttempts,
    this.maxDuration = const Duration(minutes: gdutDefaultMaxMinutes),
    this.continueOnSuccess = false,
    this.startAt,
    this.warmup = const Duration(seconds: 3),
    this.criticalWindow = const Duration(seconds: 30),
  });

  /// 正常轮询间隔。
  final Duration interval;

  /// 窗口未开放时的降速间隔。
  final Duration slowInterval;

  /// 重试间隔抖动比例。
  final double jitter;

  /// 最大尝试次数，0 表示不限。
  final int maxAttempts;

  /// 最大运行时长（从真正开始提交算起），零表示不限。
  final Duration maxDuration;

  /// 抢到一门后是否继续抢后面的。
  ///
  /// 默认 false：多选时按给定顺序严格串行，第一个成功即结束整个任务。
  final bool continueOnSuccess;

  /// 定时启动的目标时刻，null 表示立即开始。
  final DateTime? startAt;

  /// 提前量：在目标时刻之前这么久就开始提交。
  final Duration warmup;

  /// 临界区：目标时刻之后这段时间内禁止降速。
  ///
  /// 少了它会踩一个很隐蔽的坑：提前提交时服务端回「当前不是选课时间」，
  /// 自适应逻辑判定窗口没开而降速，正好在窗口开放那一刻睡过去。
  final Duration criticalWindow;

  /// 开始提交的时刻。未设定时启动则为 null（立即）。
  DateTime? get fireFrom {
    final target = startAt;
    if (target == null) return null;
    final from = target.subtract(warmup);
    final now = DateTime.now();
    return from.isBefore(now) ? now : from;
  }
}

/// 抢课目标。
class GdutGrabTarget {
  const GdutGrabTarget({
    required this.kcrwdm,
    required this.kcmc,
    this.jxbdm = '',
  });
  final String kcrwdm;
  final String kcmc;
  final String jxbdm;
}

/// 日志级别。
enum GdutEventLevel { info, success, warn, error }

/// 一条运行日志。
class GdutGrabEvent {
  const GdutGrabEvent(this.level, this.message, this.time);
  final GdutEventLevel level;
  final String message;
  final DateTime time;
}

/// 任务阶段。
enum GdutGrabPhase {
  idle,

  /// 已启动、后台任务还没跑起来。
  ///
  /// 这个阶段是必须的：「检查是否已在运行」和真正开始之间隔着一次 await，
  /// 若此间仍报空闲，两个并发请求可以各起一个循环，同一门课被两个循环
  /// 同时提交。
  started,
  waiting,
  firing,
  done;

  bool get active => this == started || this == waiting || this == firing;
}

/// 单个目标的进度。
class GdutTargetState {
  GdutTargetState(this.target);
  final GdutGrabTarget target;
  GdutSelectStatus? status;
  int attempts = 0;
  bool finished = false;
}

class GdutGrabber {
  GdutGrabber({
    required this.select,
    required this.listSelected,
    required List<GdutGrabTarget> targets,
    this.config = const GdutGrabConfig(),
    Random? random,
  }) : states = [for (final target in targets) GdutTargetState(target)],
       _random = random ?? Random();

  final Future<GdutSelectStatus> Function(String kcrwdm, String kcmc) select;
  final Future<List<GdutCourse>> Function() listSelected;
  final GdutGrabConfig config;
  final List<GdutTargetState> states;
  final Random _random;
  final _events = StreamController<GdutGrabEvent>.broadcast();
  final _runtime = Stopwatch();
  Timer? _waitTimer;
  Completer<void>? _waiter;
  bool _stopping = false;

  GdutGrabPhase phase = GdutGrabPhase.idle;
  int totalAttempts = 0;
  int successCount = 0;
  DateTime? startedAt;
  DateTime? fireAt;
  DateTime? endedAt;
  String? lastError;
  bool _started = false;

  Stream<GdutGrabEvent> get events => _events.stream;

  /// 是否已启动（同步置位，关闭并发窗口）。
  bool get isStarted => _started;

  /// 是否仍在运行。
  bool get isRunning => _started && phase.active;

  bool get isStopping => _stopping;

  /// 同步标记为已启动。必须在真正开始前调用，返回 false 表示已有任务在跑。
  bool markStarted() {
    if (_started) return false;
    _started = true;
    phase = GdutGrabPhase.started;
    startedAt = DateTime.now();
    return true;
  }

  void stop() {
    _stopping = true;
    _waitTimer?.cancel();
    _waiter?.complete();
    _waiter = null;
  }

  void _emit(GdutEventLevel level, String message) {
    if (_events.isClosed) return;
    _events.add(GdutGrabEvent(level, message, DateTime.now()));
  }

  /// 决定下一轮休眠时长。
  ///
  /// 三条规则按优先级：窗口已开 → 全速；处在临界区内 → 全速；否则降速。
  Duration pickInterval(DateTime now, bool allNotTime) {
    if (!allNotTime) return config.interval;
    final target = config.startAt;
    if (target != null && now.isBefore(target.add(config.criticalWindow))) {
      return config.interval;
    }
    return config.slowInterval;
  }

  /// 主循环。
  Future<void> run() async {
    _emit(GdutEventLevel.info, '任务已创建：${states.length} 个目标');
    for (final (index, state) in states.indexed) {
      final prefix = states.length > 1
          ? '  ${index + 1}/${states.length} 目标：'
          : '  目标：';
      _emit(
        GdutEventLevel.info,
        '$prefix${state.target.kcmc}（kcrwdm=${state.target.kcrwdm}）',
      );
    }
    if (states.length > 1) {
      _emit(
        GdutEventLevel.info,
        '按上面顺序串行抢：'
        '${config.continueOnSuccess ? '抢到一门后继续下一门' : '第一个成功即结束'}'
        '（共 ${states.length} 门）',
      );
    }

    try {
      if (config.fireFrom case final from? when DateTime.now().isBefore(from)) {
        phase = GdutGrabPhase.waiting;
        await _waitForStart(from);
      }
      if (isStopping) return;

      phase = GdutGrabPhase.firing;
      fireAt = DateTime.now();
      _runtime.start();
      _emit(
        GdutEventLevel.info,
        '开始提交：重试间隔 ${config.interval.inMilliseconds}ms',
      );
      await _loop();
    } finally {
      _finish();
    }
  }

  Future<void> _waitForStart(DateTime target) async {
    while (!isStopping) {
      final remain = target.difference(DateTime.now());
      if (remain.isNegative || remain == Duration.zero) return;
      _emit(GdutEventLevel.info, '倒计时 ${formatGdutDuration(remain)} → 开始提交');
      // 每 5 秒报一次，避免日志刷屏。
      final step = remain < const Duration(seconds: 5)
          ? remain
          : const Duration(seconds: 5);
      await _sleep(step);
    }
  }

  void _finish() {
    _runtime.stop();
    phase = GdutGrabPhase.done;
    endedAt = DateTime.now();
    final ranFor = _runtime.elapsedMilliseconds / 1000;
    _emit(
      GdutEventLevel.info,
      '任务结束：共尝试 $totalAttempts 次，成功 $successCount 门，'
      '提交耗时 ${ranFor.toStringAsFixed(1)} 秒',
    );
  }

  Future<void> _loop() async {
    var heartbeatAt = Duration.zero;
    while (!isStopping) {
      final index = states.indexWhere((state) => !state.finished);
      if (index < 0) {
        _emit(GdutEventLevel.info, '所有目标已处理完毕');
        return;
      }

      if (config.maxAttempts > 0 && totalAttempts >= config.maxAttempts) {
        _emit(GdutEventLevel.warn, '达到最大尝试次数 ${config.maxAttempts}，停止');
        return;
      }
      if (config.maxDuration > Duration.zero &&
          _runtime.elapsed >= config.maxDuration) {
        _emit(
          GdutEventLevel.warn,
          '达到最大运行时长 ${config.maxDuration.inSeconds}s，停止',
        );
        return;
      }

      final (status, minimumDelay) = await _attempt(states[index]);

      if (status != null && status.terminal) {
        states[index].finished = true;
        if (status == GdutSelectStatus.success) successCount++;
        final name = states[index].target.kcmc;
        final remaining = states.where((state) => !state.finished).length;
        if (status == GdutSelectStatus.success) {
          _emit(GdutEventLevel.success, '✓ 抢到：$name');
          if (!config.continueOnSuccess) {
            _emit(
              GdutEventLevel.info,
              remaining > 0 ? '已成功，按配置停止任务（还有 $remaining 门未抢）' : '已成功，任务结束',
            );
            return;
          }
          _emit(GdutEventLevel.info, '继续抢下一门（还剩 $remaining 门）');
        } else {
          // 硬失败：这门重试也没用，跳过它换下一门。
          _emit(GdutEventLevel.error, '✗ 放弃 $name：${status.label}（重试无意义）');
          if (remaining > 0) {
            final next = states.indexWhere((state) => !state.finished);
            if (next >= 0) {
              _emit(GdutEventLevel.info, '改抢下一门：${states[next].target.kcmc}');
            }
          }
        }
      }

      // 心跳：每 20 秒报一次进度。
      if (isStopping || states.every((state) => state.finished)) continue;
      if (config.maxAttempts > 0 && totalAttempts >= config.maxAttempts) {
        continue;
      }
      final elapsed = _runtime.elapsed;
      if (elapsed - heartbeatAt >= const Duration(seconds: 20)) {
        heartbeatAt = elapsed;
        final parts = [
          for (final state in states.where((state) => !state.finished))
            '${state.target.kcmc}:${state.status?.label ?? '待开始'}×${state.attempts}',
        ];
        if (parts.isNotEmpty) {
          _emit(GdutEventLevel.info, '心跳 | ${parts.join(' | ')}');
        }
      }

      final base = pickInterval(
        DateTime.now(),
        status == GdutSelectStatus.notTime,
      );
      final factor = 1 + (_random.nextDouble() * 2 - 1) * config.jitter;
      var delay = Duration(
        milliseconds: max(50, (base.inMilliseconds * factor).round()),
      );
      if (delay < minimumDelay) delay = minimumDelay;
      if (config.maxDuration > Duration.zero) {
        final remaining = config.maxDuration - _runtime.elapsed;
        if (remaining < delay) delay = remaining;
      }
      await _sleep(delay);
    }
  }

  Future<(GdutSelectStatus?, Duration)> _attempt(GdutTargetState state) async {
    final target = state.target;
    GdutSelectStatus status;
    var delay = Duration.zero;
    totalAttempts++;
    state.attempts++;
    try {
      status = await select(target.kcrwdm, target.kcmc);
    } on GdutProblem catch (problem) {
      if (problem.needsLogin) {
        _fail('会话失效：${problem.message}');
        return (null, delay);
      }
      if (problem.retryAfter case final retryAfter?) {
        status = GdutSelectStatus.rateLimited;
        delay = retryAfter;
        _emit(GdutEventLevel.warn, problem.message);
      } else {
        status = GdutSelectStatus.unknown;
      }
    } catch (_) {
      status = GdutSelectStatus.unknown;
    }

    if (status == GdutSelectStatus.unknown ||
        status == GdutSelectStatus.already) {
      if (status == GdutSelectStatus.unknown) {
        var settle = config.slowInterval;
        if (config.maxDuration > Duration.zero) {
          final remaining = config.maxDuration - _runtime.elapsed;
          if (remaining < settle) settle = remaining;
        }
        await _sleep(settle);
      }
      status = await _verifySelection(target, status);
    }
    final previous = state.status;
    state.status = status;

    // 状态变化时才记日志，避免同一种失败刷屏。
    // 成功也算变化，必须单独判成 success 级别，否则会被归到 warn。
    if (previous != status) {
      final level = status == GdutSelectStatus.success
          ? GdutEventLevel.success
          : status.retryable
          ? GdutEventLevel.info
          : GdutEventLevel.warn;
      _emit(level, '${target.kcmc} → ${status.label}');
    }
    return (status, delay);
  }

  Future<GdutSelectStatus> _verifySelection(
    GdutGrabTarget target,
    GdutSelectStatus status,
  ) async {
    _emit(GdutEventLevel.info, '${target.kcmc}：正在核对已选教学班。');
    try {
      final courses = await listSelected();
      if (courses.any((course) => _matchesTarget(target, course))) {
        _emit(GdutEventLevel.info, '已选列表确认了目标教学班。');
        return GdutSelectStatus.success;
      }
      _emit(GdutEventLevel.warn, '已选列表没有目标教学班。');
      return status;
    } catch (error) {
      final detail = error is GdutProblem ? '${error.message} ' : '';
      _fail('$detail未能核实 ${target.kcmc} 的提交结果。请核对已选课程后再开始。');
      return GdutSelectStatus.unknown;
    }
  }

  bool _matchesTarget(GdutGrabTarget target, GdutCourse course) {
    if (course.kcrwdm.isNotEmpty && target.kcrwdm != course.kcrwdm) {
      return false;
    }
    if (target.jxbdm.isNotEmpty && course.jxbdm.isNotEmpty) {
      return target.jxbdm == course.jxbdm;
    }
    return course.kcrwdm.isNotEmpty && target.kcrwdm == course.kcrwdm;
  }

  void _fail(String message) {
    lastError = message;
    _emit(GdutEventLevel.error, message);
    stop();
  }

  Future<void> _sleep(Duration delay) async {
    if (isStopping || delay <= Duration.zero) return;
    final waiter = _waiter = Completer<void>();
    _waitTimer = Timer(delay, () {
      _waiter = null;
      waiter.complete();
    });
    await waiter.future;
  }

  Future<void> dispose() async {
    stop();
    await _events.close();
  }
}

/// 把时长格式化成 `1:05` 或 `2:03:04`。
String formatGdutDuration(Duration value) {
  final total = value.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  String pad(int number) => number.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:${pad(minutes)}:${pad(seconds)}';
  return '$minutes:${pad(seconds)}';
}

/// 把用户输入的时间解析成目标时刻。
///
/// 支持 `2026-09-23 12:30:00` / `2026-09-23 12:30` / `2026-09-23T12:30` /
/// `12:30:00` / `12:30`。只给时分秒时按今天算。
DateTime? parseGdutStartTime(String text) {
  final value = text.trim();
  if (value.isEmpty) return null;
  DateTime? build(
    int year,
    int month,
    int day,
    int hour,
    int minute,
    int second,
  ) {
    // DateTime 会把越界值自动进位（25 时变成次日 1 时），这里必须先拦掉。
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    if (hour > 23 || minute > 59 || second > 59) return null;
    final result = DateTime(year, month, day, hour, minute, second);
    // 2 月 30 日这类会被进位到 3 月，构造后核对各字段是否仍然一致。
    if (result.month != month || result.day != day) return null;
    return result;
  }

  DateTime? withDate(String pattern) {
    final match = RegExp(pattern).firstMatch(value);
    if (match == null) return null;
    return build(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      int.parse(match.group(4)!),
      int.parse(match.group(5)!),
      int.parse(match.group(6) ?? '0'),
    );
  }

  final full = withDate(
    r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})(?::(\d{2}))?$',
  );
  if (full != null) return full;

  final timeOnly = RegExp(r'^(\d{2}):(\d{2})(?::(\d{2}))?$').firstMatch(value);
  if (timeOnly == null) return null;
  final now = DateTime.now();
  return build(
    now.year,
    now.month,
    now.day,
    int.parse(timeOnly.group(1)!),
    int.parse(timeOnly.group(2)!),
    int.parse(timeOnly.group(3) ?? '0'),
  );
}
