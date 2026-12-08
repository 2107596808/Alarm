import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/gdut_api.dart';
import 'package:study_alarm/gdut_grabber.dart';

/// 固定抖动为 0 的随机数，让间隔可预测。
class _NoJitter implements Random {
  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0.5;
  @override
  int nextInt(int max) => 0;
}

void main() {
  group('间隔决策', () {
    GdutGrabber build(GdutGrabConfig config) => GdutGrabber(
      select: (_, _) async => GdutSelectStatus.success,
      listSelected: () async => [],
      targets: const [GdutGrabTarget(kcrwdm: '1', kcmc: '高数')],
      config: config,
      random: _NoJitter(),
    );

    const config = GdutGrabConfig(
      interval: Duration(milliseconds: 400),
      slowInterval: Duration(seconds: 3),
    );

    test('窗口已开时全速，不降速', () {
      expect(
        build(config).pickInterval(DateTime(2026, 9, 23, 12, 30), false),
        const Duration(milliseconds: 400),
      );
    });

    test('窗口未开且没有定时时降速', () {
      expect(
        build(config).pickInterval(DateTime(2026, 9, 23, 12, 30), true),
        const Duration(seconds: 3),
      );
    });

    test('临界区内即使窗口未开也保持全速', () {
      // 少了这条，提前提交收到「当前不是选课时间」会降速，正好在窗口开放
      // 那一刻睡过去。
      final startAt = DateTime(2026, 9, 23, 12, 30);
      final withStart = GdutGrabConfig(
        interval: Duration(milliseconds: 400),
        slowInterval: Duration(seconds: 3),
        criticalWindow: Duration(seconds: 30),
        startAt: startAt,
      );
      expect(
        build(withStart)
            .pickInterval(startAt.subtract(const Duration(seconds: 2)), true),
        const Duration(milliseconds: 400),
      );
      expect(
        build(withStart)
            .pickInterval(startAt.add(const Duration(seconds: 10)), true),
        const Duration(milliseconds: 400),
      );
    });

    test('过了临界区才允许降速', () {
      final startAt = DateTime(2026, 9, 23, 12, 30);
      final config = GdutGrabConfig(
        slowInterval: const Duration(seconds: 3),
        startAt: startAt,
        criticalWindow: const Duration(seconds: 30),
      );
      expect(
        build(config)
            .pickInterval(startAt.add(const Duration(seconds: 31)), true),
        const Duration(seconds: 3),
      );
    });
  });

  group('提前量', () {
    test('开始提交时刻是目标时刻减去提前量', () {
      final startAt = DateTime.now().add(const Duration(minutes: 10));
      final config = GdutGrabConfig(
        startAt: startAt,
        warmup: const Duration(seconds: 3),
      );
      final from = config.fireFrom!;
      expect(startAt.difference(from).inSeconds, closeTo(3, 1));
    });

    test('目标时刻已过时不倒推，直接立即开始', () {
      final config = GdutGrabConfig(
        startAt: DateTime.now().subtract(const Duration(hours: 1)),
      );
      expect(
        config.fireFrom!.isAfter(
          DateTime.now().subtract(const Duration(seconds: 2)),
        ),
        isTrue,
      );
    });

    test('没有定时时为 null，表示立即开始', () {
      expect(const GdutGrabConfig().fireFrom, isNull);
    });

    test('定时任务在目标时刻之前按提前量启动', () async {
      final target = DateTime.now().add(const Duration(seconds: 2));
      final grabber = GdutGrabber(
        select: (_, _) async => GdutSelectStatus.success,
        listSelected: () async => [],
        targets: const [GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲')],
        config: GdutGrabConfig(
          startAt: target,
          warmup: const Duration(milliseconds: 1600),
          jitter: 1,
        ),
        random: _NoJitter(),
      );
      grabber.markStarted();
      final run = grabber.run();
      expect(grabber.phase, GdutGrabPhase.waiting);
      await run.timeout(const Duration(milliseconds: 1400));
      expect(grabber.fireAt!.isBefore(target), isTrue);
      expect(
        grabber.fireAt!.isBefore(target.subtract(grabber.config.warmup)),
        isFalse,
      );
      await grabber.dispose();
    });
  });

  group('并发保护', () {
    test('markStarted 只能成功一次，第二个循环起不来', () {
      final grabber = GdutGrabber(
        select: (_, _) async => GdutSelectStatus.success,
        listSelected: () async => [],
        targets: const [GdutGrabTarget(kcrwdm: '1', kcmc: '高数')],
      );
      expect(grabber.markStarted(), isTrue);
      expect(grabber.markStarted(), isFalse);
      expect(grabber.isRunning, isTrue);
    });

    test('启动前不报运行中', () {
      final grabber = GdutGrabber(
        select: (_, _) async => GdutSelectStatus.success,
        listSelected: () async => [],
        targets: const [GdutGrabTarget(kcrwdm: '1', kcmc: '高数')],
      );
      expect(grabber.isRunning, isFalse);
      expect(grabber.phase, GdutGrabPhase.idle);
    });
  });

  group('串行提交', () {
    test('一轮只打队首目标，按给定顺序严格串行', () async {
      final calls = <String>[];
      final grabber = GdutGrabber(
        listSelected: () async => [],
        select: (kcrwdm, _) async {
          calls.add(kcrwdm);
          // 第一个目标硬失败，才轮到下一个。
          return kcrwdm == 'A'
              ? GdutSelectStatus.conflict
              : GdutSelectStatus.success;
        },
        targets: const [
          GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲'),
          GdutGrabTarget(kcrwdm: 'B', kcmc: '课程乙'),
        ],
        config: const GdutGrabConfig(interval: Duration(milliseconds: 1)),
        random: _NoJitter(),
      );
      grabber.markStarted();
      await grabber.run();
      // A 失败后换 B，B 成功后默认结束。
      expect(calls, ['A', 'B']);
      expect(grabber.successCount, 1);
      expect(grabber.phase, GdutGrabPhase.done);
    });

    test('第一个成功即结束，不继续抢后面的', () async {
      final calls = <String>[];
      final grabber = GdutGrabber(
        listSelected: () async => [],
        select: (kcrwdm, _) async {
          calls.add(kcrwdm);
          return GdutSelectStatus.success;
        },
        targets: const [
          GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲'),
          GdutGrabTarget(kcrwdm: 'B', kcmc: '课程乙'),
        ],
        config: const GdutGrabConfig(interval: Duration(milliseconds: 1)),
        random: _NoJitter(),
      );
      grabber.markStarted();
      await grabber.run();
      expect(calls, ['A']);
      expect(grabber.states[1].finished, isFalse);
    });

    test('continueOnSuccess 时抢到一门后继续', () async {
      final calls = <String>[];
      final grabber = GdutGrabber(
        listSelected: () async => [],
        select: (kcrwdm, _) async {
          calls.add(kcrwdm);
          return GdutSelectStatus.success;
        },
        targets: const [
          GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲'),
          GdutGrabTarget(kcrwdm: 'B', kcmc: '课程乙'),
        ],
        config: const GdutGrabConfig(
          interval: Duration(milliseconds: 1),
          continueOnSuccess: true,
        ),
        random: _NoJitter(),
      );
      grabber.markStarted();
      await grabber.run();
      expect(calls, ['A', 'B']);
      expect(grabber.successCount, 2);
    });

    test('名额已满时继续轮询，直到成功', () async {
      var attempts = 0;
      final grabber = GdutGrabber(
        listSelected: () async => [],
        select: (_, _) async {
          attempts++;
          return attempts < 3
              ? GdutSelectStatus.full
              : GdutSelectStatus.success;
        },
        targets: const [GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲')],
        config: const GdutGrabConfig(interval: Duration(milliseconds: 1)),
        random: _NoJitter(),
      );
      grabber.markStarted();
      await grabber.run();
      expect(attempts, 3);
      expect(grabber.totalAttempts, 3);
      expect(grabber.successCount, 1);
    });

    test('达到最大尝试次数后停止', () async {
      final grabber = GdutGrabber(
        select: (_, _) async => GdutSelectStatus.full,
        listSelected: () async => [],
        targets: const [GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲')],
        config: const GdutGrabConfig(
          interval: Duration(milliseconds: 1),
          maxAttempts: 3,
        ),
        random: _NoJitter(),
      );
      grabber.markStarted();
      await grabber.run();
      expect(grabber.totalAttempts, 3);
      expect(grabber.phase, GdutGrabPhase.done);
    });
  });

  group('会话失效', () {
    test('登录失效时停止整个任务', () async {
      var attempts = 0;
      final grabber = GdutGrabber(
        listSelected: () async => fail('登录失效后不可继续核对'),
        select: (_, _) async {
          attempts++;
          throw const GdutProblem('会话已失效', needsLogin: true);
        },
        targets: const [GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲')],
        config: const GdutGrabConfig(interval: Duration(milliseconds: 1)),
        random: _NoJitter(),
      );
      grabber.markStarted();
      await grabber.run();
      expect(attempts, 1);
      expect(grabber.lastError, contains('失效'));
      expect(grabber.isStopping, isTrue);
    });

    test('请求超时且已选列表确认目标教学班时成功，只提交一次', () async {
      final calls = <String>[];
      final grabber = GdutGrabber(
        select: (_, _) async {
          calls.add('选课');
          throw TimeoutException('请求超时');
        },
        listSelected: () async {
          calls.add('核对');
          return [
            GdutCourse.fromRow({'kcrwdm': 'A', 'jxbdm': '1', 'kcmc': '课程甲'}),
          ];
        },
        targets: const [GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲', jxbdm: '1')],
        config: const GdutGrabConfig(slowInterval: Duration.zero),
      );
      grabber.markStarted();
      await grabber.run();
      expect(calls, ['选课', '核对']);
      expect(grabber.successCount, 1);
      await grabber.dispose();
    });

    test('超时后查明未选才按顺序重试', () async {
      final calls = <String>[];
      final grabber = GdutGrabber(
        select: (_, _) async {
          calls.add('选课');
          if (calls.length == 1) throw TimeoutException('请求超时');
          return GdutSelectStatus.success;
        },
        listSelected: () async {
          calls.add('核对');
          return [];
        },
        targets: const [GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲')],
        config: const GdutGrabConfig(
          interval: Duration(milliseconds: 1),
          slowInterval: Duration.zero,
        ),
        random: _NoJitter(),
      );
      grabber.markStarted();
      await grabber.run();
      expect(calls, ['选课', '核对', '选课']);
      expect(grabber.successCount, 1);
      await grabber.dispose();
    });

    test('结果不明且核对失败时停止，不提交下一项', () async {
      final grabber = GdutGrabber(
        select: (_, _) async => GdutSelectStatus.unknown,
        listSelected: () async => throw const GdutProblem('列表读取失败'),
        targets: const [
          GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲'),
          GdutGrabTarget(kcrwdm: 'B', kcmc: '课程乙'),
        ],
        config: const GdutGrabConfig(slowInterval: Duration.zero),
      );
      grabber.markStarted();
      await grabber.run();
      expect(grabber.totalAttempts, 1);
      expect(grabber.successCount, 0);
      expect(grabber.lastError, contains('未能核实'));
      await grabber.dispose();
    });

    test('已选只在教学班匹配时计为成功', () async {
      for (final code in ['1', '2']) {
        final grabber = GdutGrabber(
          select: (_, _) async => GdutSelectStatus.already,
          listSelected: () async => [
            GdutCourse.fromRow({'kcrwdm': 'A', 'jxbdm': code, 'kcmc': '课程甲'}),
          ],
          targets: const [GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲', jxbdm: '1')],
        );
        grabber.markStarted();
        await grabber.run();
        expect(grabber.totalAttempts, 1);
        expect(grabber.successCount, code == '1' ? 1 : 0);
        await grabber.dispose();
      }
    });

    test('限流等待尊重服务端最短时间，且不做额外核对请求', () async {
      const retryAfter = Duration(milliseconds: 160);
      final clock = Stopwatch()..start();
      final times = <Duration>[];
      final grabber = GdutGrabber(
        select: (_, _) async {
          times.add(clock.elapsed);
          if (times.length == 1) {
            throw const GdutProblem('请求受限', retryAfter: retryAfter);
          }
          return GdutSelectStatus.success;
        },
        listSelected: () async => fail('受限期间不可请求已选列表'),
        targets: const [GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲')],
        config: const GdutGrabConfig(interval: Duration(milliseconds: 1)),
      );
      grabber.markStarted();
      await grabber.run();
      expect(times, hasLength(2));
      expect(times.last - times.first, greaterThanOrEqualTo(retryAfter));
      await grabber.dispose();
    });

    test('运行上限会结束长时间限流等待', () async {
      final grabber = GdutGrabber(
        select: (_, _) async =>
            throw const GdutProblem('请求受限', retryAfter: Duration(minutes: 10)),
        listSelected: () async => [],
        targets: const [GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲')],
        config: const GdutGrabConfig(maxDuration: Duration(milliseconds: 100)),
      );
      grabber.markStarted();
      await grabber.run().timeout(const Duration(seconds: 3));
      expect(grabber.totalAttempts, 1);
      expect(grabber.phase, GdutGrabPhase.done);
      await grabber.dispose();
    });
  });

  group('日志与停止', () {
    test('发出创建、抢到和结束日志', () async {
      final events = <GdutGrabEvent>[];
      final grabber = GdutGrabber(
        select: (_, _) async => GdutSelectStatus.success,
        listSelected: () async => [],
        targets: const [GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲')],
        config: const GdutGrabConfig(interval: Duration(milliseconds: 1)),
        random: _NoJitter(),
      );
      grabber.events.listen(events.add);
      grabber.markStarted();
      await grabber.run();
      await Future<void>.delayed(Duration.zero);
      expect(events.any((event) => event.message.contains('任务已创建')), isTrue);
      expect(events.any((event) => event.message.contains('抢到')), isTrue);
      expect(events.any((event) => event.message.contains('任务结束')), isTrue);
      expect(
        events.any((event) => event.level == GdutEventLevel.success),
        isTrue,
      );
    });

    test('stop 后循环退出', () async {
      late final GdutGrabber grabber;
      grabber = GdutGrabber(
        listSelected: () async => [],
        select: (_, _) async {
          grabber.stop();
          return GdutSelectStatus.full;
        },
        targets: const [GdutGrabTarget(kcrwdm: 'A', kcmc: '课程甲')],
        config: const GdutGrabConfig(interval: Duration(milliseconds: 1)),
        random: _NoJitter(),
      );
      grabber.markStarted();
      await grabber.run();
      expect(grabber.phase, GdutGrabPhase.done);
    });
  });

  group('时间解析', () {
    test('带日期的格式', () {
      expect(
        parseGdutStartTime('2026-09-23 12:30:00'),
        DateTime(2026, 9, 23, 12, 30),
      );
      expect(
        parseGdutStartTime('2026-09-23 12:30'),
        DateTime(2026, 9, 23, 12, 30),
      );
      expect(
        parseGdutStartTime('2026-09-23T12:30:45'),
        DateTime(2026, 9, 23, 12, 30, 45),
      );
    });

    test('只给时分秒时按今天算', () {
      final now = DateTime.now();
      final parsed = parseGdutStartTime('08:15')!;
      expect(parsed.year, now.year);
      expect(parsed.month, now.month);
      expect(parsed.day, now.day);
      expect(parsed.hour, 8);
      expect(parsed.minute, 15);
    });

    test('空输入和非法输入返回 null', () {
      expect(parseGdutStartTime(''), isNull);
      expect(parseGdutStartTime('   '), isNull);
      expect(parseGdutStartTime('明天中午'), isNull);
      expect(parseGdutStartTime('25:99'), isNull);
    });
  });

  group('时长格式化', () {
    test('分钟和秒', () {
      expect(formatGdutDuration(const Duration(seconds: 65)), '1:05');
      expect(formatGdutDuration(const Duration(seconds: 5)), '0:05');
    });

    test('超过一小时带小时', () {
      expect(formatGdutDuration(const Duration(seconds: 3725)), '1:02:05');
    });
  });
}
