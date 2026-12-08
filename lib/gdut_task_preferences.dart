import 'gdut_grabber.dart';

const gdutTaskSettingsKey = 'gdut-task';

enum GdutRetryPace {
  normal('标准', Duration(milliseconds: 400), Duration(seconds: 3)),
  relaxed('低频', Duration(seconds: 2), Duration(seconds: 10)),
  slow('更低频', Duration(seconds: 5), Duration(seconds: 30));

  const GdutRetryPace(this.label, this.interval, this.closedInterval);

  final String label;
  final Duration interval;
  final Duration closedInterval;
}

class GdutTaskPreferences {
  const GdutTaskPreferences({
    this.pace = GdutRetryPace.normal,
    this.continueOnSuccess = false,
    this.useServerTime = false,
    this.maxAttempts = gdutDefaultMaxAttempts,
    this.maxMinutes = gdutDefaultMaxMinutes,
  });

  static const maxDurationMinutes = 0x7fffffffffffffff ~/ 60000000;

  final GdutRetryPace pace;
  final bool continueOnSuccess;
  final bool useServerTime;
  final int maxAttempts;
  final int maxMinutes;

  factory GdutTaskPreferences.fromJson(Object? value) {
    if (value is! Map) return const GdutTaskPreferences();
    final attempts = value['maxAttempts'];
    final minutes = value['maxMinutes'];
    final explicitLimits = value['explicitLimits'] == true;
    final minimum = explicitLimits ? 0 : 1;
    return GdutTaskPreferences(
      pace:
          GdutRetryPace.values
              .where((pace) => pace.name == value['pace'])
              .firstOrNull ??
          GdutRetryPace.normal,
      continueOnSuccess: value['continueOnSuccess'] == true,
      useServerTime: value['useServerTime'] == true,
      maxAttempts: attempts is int && attempts >= minimum
          ? attempts
          : gdutDefaultMaxAttempts,
      maxMinutes:
          minutes is int && minutes >= minimum && minutes <= maxDurationMinutes
          ? minutes
          : gdutDefaultMaxMinutes,
    );
  }

  Map<String, Object> toJson() => {
    'pace': pace.name,
    'continueOnSuccess': continueOnSuccess,
    'useServerTime': useServerTime,
    'maxAttempts': maxAttempts,
    'maxMinutes': maxMinutes,
    'explicitLimits': true,
  };

  GdutGrabConfig config({DateTime? startAt, double? serverOffset}) {
    if (startAt != null && useServerTime && serverOffset?.isFinite == true) {
      startAt = startAt.subtract(
        Duration(milliseconds: (serverOffset! * 1000).round()),
      );
    }
    return GdutGrabConfig(
      interval: pace.interval,
      slowInterval: pace.closedInterval,
      continueOnSuccess: continueOnSuccess,
      maxAttempts: maxAttempts,
      maxDuration: Duration(minutes: maxMinutes),
      startAt: startAt,
    );
  }
}
