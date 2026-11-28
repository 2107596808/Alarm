import 'package:flutter/material.dart';

import 'chaoxing_review.dart';

enum WorksheetAction {
  submit,
  next,
  previous,
  step,
  finish,
  confirm,
  cancel,
  resume,
  review,
  allResults,
  redo,
}

enum WorksheetPhase {
  editor,
  summary,
  confirm,
  receipt,
  review,
  redoConfirm,
  blocked,
}

typedef WorksheetQuiz = ({String key, String slot, String instance});

typedef _ReviewRow = ({
  String number,
  String outcome,
  String score,
  String prompt,
  String feedback,
});

class WorksheetFlowPage {
  WorksheetFlowPage._(
    this._rows, {
    required this.key,
    required this.attempt,
    required this.source,
    required this.version,
    required this.phase,
    required this.tickets,
    required this.title,
    required this.score,
    required this.message,
    required this.summary,
    required this.published,
    required this.quiz,
    required this.rejected,
  });

  final String key, attempt, source, version, title, score, message;
  final WorksheetPhase phase;
  final Map<WorksheetAction, String> tickets;
  final List<({String label, String value})> summary;
  final List<_ReviewRow> _rows;
  final PublishedReview? published;
  final WorksheetQuiz? quiz;
  final bool rejected;

  bool supports(WorksheetAction action) => tickets.containsKey(action);

  Map<String, Object> toRequest([WorksheetAction? action]) => {
    'key': key,
    'attempt': attempt,
    if (quiz case final quiz?) ...{
      'instance': quiz.instance,
      'slot': quiz.slot,
    },
    if (action != null) ...{
      'action': action.name,
      'ticket': tickets[action]!,
      'version': version,
    },
  };

  static WorksheetFlowPage? fromWeb(Object? data) {
    if (data is! Map ||
        data['key'] is! String ||
        data['attempt'] is! String ||
        data['source'] is! String ||
        data['version'] is! String ||
        data['tickets'] is! Map) {
      return null;
    }
    final phase = WorksheetPhase.values
        .where((phase) => phase.name == data['phase'])
        .firstOrNull;
    if (phase == null) return null;
    String text(Map row, String field, int max) {
      final value = row[field];
      if (value is! String) return '';
      return value.length > max ? value.substring(0, max) : value;
    }

    return WorksheetFlowPage._(
      [
        if (data['rows'] case final List rows)
          for (final row in rows.whereType<Map>().take(400))
            (
              number: text(row, 'number', 40),
              outcome: text(row, 'outcome', 20),
              score: text(row, 'score', 160),
              prompt: text(row, 'prompt', 450),
              feedback: text(row, 'feedback', 2000),
            ),
      ],
      key: data['key'] as String,
      attempt: data['attempt'] as String,
      source: data['source'] as String,
      version: data['version'] as String,
      phase: phase,
      tickets: {
        for (final action in WorksheetAction.values)
          if (data['tickets'][action.name] case final String ticket)
            action: ticket,
      },
      title: text(data, 'title', 180),
      score: text(data, 'score', 400),
      message: text(data, 'message', 1200),
      summary: [
        if (data['summary'] case final List summary)
          for (final row in summary.whereType<Map>().take(24))
            if (text(row, 'value', 400).isNotEmpty)
              (label: text(row, 'label', 80), value: text(row, 'value', 400)),
      ],
      published: data['published'] is Map
          ? PublishedReview.fromJson(data['published'] as Map)
          : null,
      quiz: switch (data['quiz']) {
        {
          'quizKey': final String key,
          'slot': final String slot,
          'instance': final String instance,
        } =>
          (key: key, slot: slot, instance: instance),
        _ => null,
      },
      rejected: data['rejected'] == true,
    );
  }
}

class WorksheetOutcomeView extends StatelessWidget {
  const WorksheetOutcomeView({
    super.key,
    required this.title,
    required this.page,
    required this.waitingMessage,
    required this.problem,
    required this.actions,
  });

  final String title;
  final WorksheetFlowPage? page;
  final String? waitingMessage;
  final String? problem;
  final List<Widget> actions;

  Widget _reviewBadge(String outcome, ColorScheme color) {
    final (label, background, foreground) = switch (outcome) {
      'right' => ('正确', color.primaryContainer, color.onPrimaryContainer),
      'wrong' => ('错误', color.errorContainer, color.onErrorContainer),
      'partial' => ('部分正确', color.tertiaryContainer, color.onTertiaryContainer),
      'pending' => ('待批阅', color.surfaceContainerHigh, color.onSurfaceVariant),
      'answered' => ('已作答', color.surfaceContainerHigh, color.onSurfaceVariant),
      'unanswered' => (
        '未作答',
        color.surfaceContainerHigh,
        color.onSurfaceVariant,
      ),
      _ => ('对错待确认', color.surfaceContainerHigh, color.onSurfaceVariant),
    };
    return Badge(
      label: Text(label),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      backgroundColor: background,
      textColor: foreground,
      largeSize: 26,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    final result = page;
    final review = result?.phase == WorksheetPhase.review;
    final rows = result?._rows ?? const <_ReviewRow>[];
    return Container(
      alignment: Alignment.topCenter,
      color: color.surfaceContainerLow,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (waitingMessage case final message?) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(semanticsLabel: message),
              const SizedBox(height: 8),
              Text(message),
            ],
            if (problem case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(message, style: TextStyle(color: color.error)),
              ),
            if (result != null) ...[
              if (review)
                Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: color.surfaceContainerLowest,
                    border: Border.all(color: color.outlineVariant),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    result.score.isEmpty ? '平台暂未提供分数' : '本次得分 ${result.score}',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: color.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              if (result.quiz != null &&
                  (review || result.phase == WorksheetPhase.redoConfirm))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(switch (result.published?.progress.remaining) {
                    final int remaining => '剩余重做 $remaining 次',
                    _ => '剩余重做次数待确认',
                  }),
                ),
              if (result.message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SelectableText(result.message),
                ),
              for (final info in result.summary)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SelectableText('${info.label}  ${info.value}'),
                ),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
            if (rows.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                review ? '逐题结果' : '作答情况',
                style: theme.textTheme.titleMedium,
              ),
              for (final row in rows)
                Card.outlined(
                  color: color.surfaceContainerLowest,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: color.outlineVariant),
                  ),
                  margin: const EdgeInsets.only(top: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 14,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text('第 ${row.number} 题'),
                            if (review) _reviewBadge(row.outcome, color),
                            if (row.score.isNotEmpty) Text(row.score),
                          ],
                        ),
                        if (row.prompt.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: SelectableText(row.prompt),
                          ),
                        if (row.feedback.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: SelectableText(row.feedback),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
