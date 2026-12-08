import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/gdut_monitor.dart';

class _FixedRandom implements Random {
  _FixedRandom(this.value);
  final int value;
  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0.5;
  @override
  int nextInt(int max) => value.clamp(0, max - 1);
}

void main() {
  group('探测间隔', () {
    test('始终落在上下限之间', () {
      for (var index = 0; index < 200; index++) {
        final delay = gdutNextProbeDelay();
        expect(
          delay.inSeconds,
          greaterThanOrEqualTo(gdutMonitorMinDelay.inSeconds),
        );
        expect(
          delay.inSeconds,
          lessThanOrEqualTo(gdutMonitorMaxDelay.inSeconds),
        );
      }
    });

    test('不是固定值，避免形成可识别的周期', () {
      final values = {
        for (var index = 0; index < 50; index++) gdutNextProbeDelay().inSeconds,
      };
      expect(values.length, greaterThan(10));
    });

    test('上下界都能取到', () {
      expect(gdutNextProbeDelay(random: _FixedRandom(0)).inSeconds, 90);
      expect(gdutNextProbeDelay(random: _FixedRandom(999)).inSeconds, 300);
    });
  });

  group('探测结果映射', () {
    test('有效、失效和网络错误分别映射', () {
      expect(
        gdutStatusFromProbe(GdutProbeOutcome.valid),
        GdutSessionStatus.valid,
      );
      expect(
        gdutStatusFromProbe(GdutProbeOutcome.expired),
        GdutSessionStatus.expired,
      );
      expect(
        gdutStatusFromProbe(GdutProbeOutcome.networkError),
        GdutSessionStatus.error,
      );
    });

    test('网络错误不是失效，不能据此清会话', () {
      expect(
        gdutStatusFromProbe(GdutProbeOutcome.networkError),
        isNot(GdutSessionStatus.expired),
      );
    });
  });

  group('监测器', () {
    test('手动刷新会更新状态并广播', () async {
      final monitor = GdutMonitor(
        probe: () async => GdutProbeOutcome.valid,
        isFiring: () => false,
      );
      addTearDown(monitor.dispose);
      final seen = <GdutSessionStatus>[];
      monitor.status.listen(seen.add);
      expect(monitor.current, GdutSessionStatus.unknown);
      expect(await monitor.refresh(), GdutSessionStatus.valid);
      expect(monitor.current, GdutSessionStatus.valid);
      await Future<void>.delayed(Duration.zero);
      expect(seen, contains(GdutSessionStatus.valid));
    });

    test('探测抛错时记为网络错误，不当作失效', () async {
      final monitor = GdutMonitor(
        probe: () async => throw const FormatException('断网'),
        isFiring: () => false,
      );
      addTearDown(monitor.dispose);
      expect(await monitor.refresh(), GdutSessionStatus.error);
    });

    test('服务端作废会话时标记失效', () async {
      final monitor = GdutMonitor(
        probe: () async => GdutProbeOutcome.expired,
        isFiring: () => false,
      );
      addTearDown(monitor.dispose);
      expect(await monitor.refresh(), GdutSessionStatus.expired);
    });

    test('dispose 后不再响应', () async {
      final monitor = GdutMonitor(
        probe: () async => GdutProbeOutcome.valid,
        isFiring: () => false,
      );
      await monitor.dispose();
      expect(await monitor.refresh(), GdutSessionStatus.unknown);
    });

    test('start 不会重复起多个定时器', () async {
      var probes = 0;
      final monitor = GdutMonitor(
        probe: () async {
          probes++;
          return GdutProbeOutcome.valid;
        },
        isFiring: () => true,
      );
      addTearDown(monitor.dispose);
      monitor
        ..start()
        ..start()
        ..start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(probes, 0);
    });
  });
}
