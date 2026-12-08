import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/gdut_task_preferences.dart';

void main() {
  test('选课设置重新加载后应用于任务配置', () {
    const saved = GdutTaskPreferences(
      pace: GdutRetryPace.relaxed,
      continueOnSuccess: true,
      useServerTime: true,
      maxAttempts: 7,
      maxMinutes: 4,
    );
    final loaded = GdutTaskPreferences.fromJson(saved.toJson());
    final target = DateTime(2026, 12, 9, 9);
    final config = loaded.config(startAt: target, serverOffset: 1.5);
    expect(config.interval, const Duration(seconds: 2));
    expect(config.slowInterval, const Duration(seconds: 10));
    expect(config.continueOnSuccess, isTrue);
    expect(config.maxAttempts, 7);
    expect(config.maxDuration, const Duration(minutes: 4));
    expect(config.startAt, target.subtract(const Duration(milliseconds: 1500)));
  });

  test('没有有效校时数据时按本机时间启动', () {
    const preferences = GdutTaskPreferences(useServerTime: true);
    final target = DateTime(2026, 12, 9);
    expect(preferences.config().startAt, isNull);
    expect(preferences.config(startAt: target).startAt, target);
    expect(
      preferences.config(startAt: target, serverOffset: double.nan).startAt,
      target,
    );
  });

  test('无效的本地设置回退到有界的新默认值', () {
    final loaded = GdutTaskPreferences.fromJson({
      'pace': 'unknown',
      'maxAttempts': -5,
      'maxMinutes': GdutTaskPreferences.maxDurationMinutes + 1,
    });
    final config = loaded.config();
    expect(config.interval, const Duration(milliseconds: 400));
    expect(config.slowInterval, const Duration(seconds: 3));
    expect(config.maxAttempts, 120);
    expect(config.maxDuration, const Duration(minutes: 10));
    expect(config.continueOnSuccess, isFalse);
  });

  test('迁移原默认零值并保留新设置明确保存的不限', () {
    final legacy = GdutTaskPreferences.fromJson({
      'maxAttempts': 0,
      'maxMinutes': 0,
    });
    expect(legacy.maxAttempts, 120);
    expect(legacy.maxMinutes, 10);
    final explicit = GdutTaskPreferences.fromJson(
      const GdutTaskPreferences(maxAttempts: 0, maxMinutes: 0).toJson(),
    );
    expect(explicit.maxAttempts, 0);
    expect(explicit.maxMinutes, 0);
  });
}
