import 'dart:async';
import 'dart:math';

import 'gdut_api.dart';

/// 探测间隔下限（秒）。
const gdutMonitorMinDelay = Duration(seconds: 90);

/// 探测间隔上限（秒）。与下限之间均匀随机。
const gdutMonitorMaxDelay = Duration(seconds: 300);

/// 没有会话时的重看间隔。这一步只读本地状态、不碰网络，可以短些。
const gdutMonitorNoSessionDelay = Duration(seconds: 45);

/// 抢课提交期间的重看间隔。
const gdutMonitorFiringDelay = Duration(seconds: 20);

/// 会话的实时状态。
enum GdutSessionStatus {
  /// 还没有探测过，或当前没有会话。
  unknown,

  /// 最近一次探测：会话有效。
  valid,

  /// 最近一次探测：服务端已作废这个会话（响应是登录页）。
  expired,

  /// 最近一次探测：网络层面失败，判断不了有效与否。
  error,
}

/// 一轮探测的判定结果。
enum GdutProbeOutcome {
  valid,

  /// 服务端已把会话作废（返回登录页）。
  expired,

  /// 断网、超时或 DNS 失败。不代表会话失效，**不能**据此清会话。
  networkError,
}

/// 下一次探测的随机间隔。
///
/// 固定周期的请求是风控最容易识别的特征之一。间隔在上下限之间均匀随机，
/// 长时间统计看不出规律；对学校服务器而言，一个 IP 每几分钟来一次 GET
/// 完全在正常访问范围内。
Duration gdutNextProbeDelay({Random? random}) {
  final source = random ?? Random();
  final span = gdutMonitorMaxDelay.inSeconds - gdutMonitorMinDelay.inSeconds;
  return Duration(
    seconds: gdutMonitorMinDelay.inSeconds + source.nextInt(span + 1),
  );
}

/// 把探测结果映射成会话状态。
///
/// 网络错误只标状态、**不动会话**：断网时把会话清了，网络一恢复用户会被
/// 无故登出。
GdutSessionStatus gdutStatusFromProbe(GdutProbeOutcome outcome) =>
    switch (outcome) {
      GdutProbeOutcome.valid => GdutSessionStatus.valid,
      GdutProbeOutcome.expired => GdutSessionStatus.expired,
      GdutProbeOutcome.networkError => GdutSessionStatus.error,
    };

/// 广工教务会话与选课监测。
///
/// 后台定期用已保存的会话探一次教务系统，发现会话被服务端作废就立即标记
/// 失效。抢课进入高频提交时暂停探测——提交循环本身就在持续证明会话有效，
/// 多一次探测只是噪音；而等待阶段照常探测，那时没有流量，会话要是失效了
/// 必须提前知道，否则定时到点才发现登录态没了。
class GdutMonitor {
  GdutMonitor({required this.probe, required this.isFiring, Random? random})
    : _random = random ?? Random();

  /// 探测一次会话是否仍然有效。
  final Future<GdutProbeOutcome> Function() probe;

  /// 抢课是否正在高频提交。
  final bool Function() isFiring;
  final Random _random;

  final _status = StreamController<GdutSessionStatus>.broadcast();
  GdutSessionStatus current = GdutSessionStatus.unknown;
  Timer? _timer;
  bool _disposed = false;

  Stream<GdutSessionStatus> get status => _status.stream;

  /// 开始后台监测。
  void start() {
    if (_disposed || _timer != null) return;
    // 首次探测错开启动瞬间，别和其他请求挤在一起。
    _schedule(Duration(seconds: 5 + _random.nextInt(16)));
  }

  void _schedule(Duration delay) {
    if (_disposed) return;
    _timer = Timer(delay, () async {
      if (_disposed) return;
      final next = await _tick();
      if (_disposed) return;
      _schedule(next);
    });
  }

  /// 执行一轮探测，返回下一轮要等多久。
  Future<Duration> _tick() async {
    if (isFiring()) return gdutMonitorFiringDelay;
    GdutProbeOutcome outcome;
    try {
      outcome = await probe();
    } catch (_) {
      outcome = GdutProbeOutcome.networkError;
    }
    _publish(gdutStatusFromProbe(outcome));
    return gdutNextProbeDelay(random: _random);
  }

  /// 立即探测一次（手动刷新时用）。
  Future<GdutSessionStatus> refresh() async {
    if (_disposed) return current;
    GdutProbeOutcome outcome;
    try {
      outcome = await probe();
    } catch (_) {
      outcome = GdutProbeOutcome.networkError;
    }
    final value = gdutStatusFromProbe(outcome);
    _publish(value);
    return value;
  }

  void _publish(GdutSessionStatus value) {
    current = value;
    if (!_status.isClosed) _status.add(value);
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    await _status.close();
  }
}

/// 用一个课程列表探测会话是否有效。
///
/// 拿可选课程列表比单请求欢迎页更能代表「选课需要的会话」，而且它本身就是
/// 一次正常业务查询。
Future<GdutProbeOutcome> probeGdutSession(GdutClient client) async {
  try {
    await client.listCourses(page: 1, rows: 1);
    return GdutProbeOutcome.valid;
  } on GdutProblem catch (problem) {
    return problem.needsLogin
        ? GdutProbeOutcome.expired
        : GdutProbeOutcome.networkError;
  } catch (_) {
    return GdutProbeOutcome.networkError;
  }
}
