import 'dart:math';

import 'package:html/dom.dart';

const chaoxingAttemptLimit = 5;

class ChapterProgress {
  const ChapterProgress({
    this.lastAttempt,
    this.remaining,
    this.retryAvailable = false,
  });

  final int? lastAttempt;
  final int? remaining;
  final bool retryAvailable;

  bool get exhausted =>
      remaining == 0 || (lastAttempt ?? 0) >= chaoxingAttemptLimit;

  String get label => [
    '最多 $chaoxingAttemptLimit 次（含首次）',
    if (lastAttempt != null) '记录到第 $lastAttempt 次',
    if (remaining != null) '原站显示剩余 $remaining 次' else '剩余次数待确认',
  ].join(' · ');

  Map<String, Object?> toJson() => {
    'attempt': lastAttempt,
    'remaining': remaining,
    'retryAvailable': retryAvailable,
  };

  factory ChapterProgress.fromJson(Map data) {
    final attempt = data['attempt'];
    final remaining = data['remaining'];
    return ChapterProgress(
      lastAttempt: attempt is int && attempt > 0 && attempt <= 100
          ? attempt
          : null,
      remaining: remaining is int && remaining >= 0 && remaining <= 5
          ? remaining
          : null,
      retryAvailable: data['retryAvailable'] == true,
    );
  }

  factory ChapterProgress.fromDocument(Document document) {
    final panel = document.querySelector('#RightCon');
    if (panel == null) return const ChapterProgress();
    final clone = panel.clone(true);
    clone
        .querySelectorAll(
          'script, style, template, [hidden], [aria-hidden=true]',
        )
        .forEach((node) => node.remove());
    for (final node in clone.querySelectorAll('[style]')) {
      if (RegExp(
        r'display\s*:\s*none|visibility\s*:\s*hidden',
        caseSensitive: false,
      ).hasMatch(node.attributes['style'] ?? '')) {
        node.remove();
      }
    }
    final attempts = [
      for (final node in clone.querySelectorAll('.ans_number'))
        if (int.tryParse(
              RegExp(r'第\s*(\d+)\s*次作答').firstMatch(node.text)?.group(1) ?? '',
            )
            case final int attempt when attempt > 0 && attempt <= 100)
          attempt,
    ];
    final remaining = int.tryParse(
      RegExp(r'(?:剩余|还可)(?:作答|重做)?(?:次数)?\s*[:：]?\s*(\d+)\s*次')
              .firstMatch(clone.text)
              ?.group(1) ??
          '',
    );
    final retry = clone
        .querySelectorAll('a, button, input[type=button]')
        .any(
          (node) =>
              !node.attributes.containsKey('disabled') &&
              node.attributes['aria-disabled'] != 'true' &&
              !RegExp(
                r'disabled|disable',
                caseSensitive: false,
              ).hasMatch(node.className) &&
              RegExp(r'^(?:重做|重新作答|重新答题|再做一次)$').hasMatch(
                (node.localName == 'input'
                        ? node.attributes['value'] ?? ''
                        : node.text)
                    .trim(),
              ),
        );
    return ChapterProgress(
      lastAttempt: attempts.isEmpty ? null : attempts.reduce(max),
      remaining: remaining != null && remaining >= 0 && remaining <= 5
          ? remaining
          : null,
      retryAvailable: retry,
    );
  }
}
