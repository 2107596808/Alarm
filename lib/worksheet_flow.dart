import 'package:flutter/material.dart';

import 'answer.dart' show QuestionImage;
import 'chaoxing_review.dart';
import 'study_ui.dart';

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

enum WorksheetBankGrade { unknown, incomplete, full }

typedef WorksheetQuiz = ({String key, String slot, String instance});

typedef _ReviewRow = ({
  String number,
  String outcome,
  String score,
  String prompt,
  String feedback,
});

typedef WorksheetRecording = ({
  String word,
  String phonetic,
  String prompt,
  String score,
  String detail,
  bool recording,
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
    required this.recordings,
    required this.recordingTickets,
    required this.instructions,
    required this.oralImages,
    required this.recordingNotice,
    required this.answerBankScope,
    required this.answerBankGrade,
  });

  final String key, attempt, source, version, title, score, message;
  final WorksheetPhase phase;
  final Map<WorksheetAction, String> tickets;
  final List<({String label, String value})> summary;
  final List<_ReviewRow> _rows;
  final PublishedReview? published;
  final WorksheetQuiz? quiz;
  final bool rejected;
  final List<WorksheetRecording> recordings;
  final Map<String, String> recordingTickets;
  final String instructions, recordingNotice;
  final List<QuestionImage> oralImages;
  final String answerBankScope;
  final WorksheetBankGrade answerBankGrade;

  bool get recording => recordings.any((row) => row.recording);
  bool get explicitFullMarks => answerBankGrade == WorksheetBankGrade.full;

  bool supports(WorksheetAction action) => tickets.containsKey(action);

  Map<String, Object> toRequest({
    WorksheetAction? action,
    String? recordingAction,
  }) => {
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
    if (recordingAction != null) ...{
      'action': recordingAction,
      'ticket': recordingTickets[recordingAction]!,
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
      recordings: [
        if (data['recordings'] case final List rows)
          for (final row in rows.whereType<Map>().take(100))
            (
              word: text(row, 'word', 500),
              phonetic: text(row, 'phonetic', 150),
              prompt: text(row, 'prompt', 6000),
              score: text(row, 'score', 120),
              detail: text(row, 'detail', 450),
              recording: row['recording'] == true,
            ),
      ],
      recordingTickets: {
        for (final entry in (data['tickets'] as Map).entries)
          if (entry.key is String &&
              entry.value is String &&
              _recordingAction.hasMatch(entry.key as String))
            entry.key as String: entry.value as String,
      },
      instructions: text(data, 'instructions', 6000),
      oralImages: [
        if (data['oralImages'] case final List pictures)
          for (final picture in pictures.whereType<Map>().take(12))
            if (picture['key'] is String) QuestionImage.fromJson(picture),
      ],
      recordingNotice: text(data, 'recordingNotice', 450),
      answerBankScope: text(data, 'answerBankScope', 4000),
      answerBankGrade: switch (data['answerBankGrade']) {
        'full' => WorksheetBankGrade.full,
        'incomplete' => WorksheetBankGrade.incomplete,
        _ => WorksheetBankGrade.unknown,
      },
    );
  }

  static final _recordingAction = RegExp(
    r'^(?:record|stop|prepare|replay|previousWord|nextWord|sample[0-7]|questionAudio):\d{1,2}$',
  );
}

class WorksheetRecordingView extends StatelessWidget {
  const WorksheetRecordingView({
    super.key,
    required this.page,
    required this.busy,
    required this.stale,
    required this.status,
    required this.onReload,
    this.figures,
    required this.onRecordingAction,
    required this.onWorksheetAction,
  });

  final WorksheetFlowPage page;
  final bool busy, stale;
  final String? status;
  final VoidCallback onReload;
  final Widget? figures;
  final ValueChanged<String> onRecordingAction;
  final ValueChanged<WorksheetAction> onWorksheetAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canAct = !busy && !stale;
    VoidCallback? run(WorksheetAction action) =>
        canAct ? () => onWorksheetAction(action) : null;
    return ColoredBox(
      color: theme.colorScheme.surfaceContainerLow,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (stale) ...[
                  InlineStatus('平台题页已切换。', icon: Icons.info_outline),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: busy ? null : onReload,
                      child: const Text('重新读取'),
                    ),
                  ),
                ] else if (status ??
                        (page.recordingNotice.isEmpty
                            ? null
                            : page.recordingNotice)
                    case final message?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: InlineStatus(message, icon: Icons.info_outline),
                    ),
                  ),
                if (page.instructions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SelectableText(page.instructions),
                  ),
                ?figures,
                for (var i = 0; i < 8; i++)
                  if (page.recordingTickets.containsKey('questionAudio:$i'))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: OutlinedButton.icon(
                        onPressed: canAct
                            ? () => onRecordingAction('questionAudio:$i')
                            : null,
                        icon: const Icon(Icons.headphones_rounded),
                        label: Text(
                          page.recordingTickets.containsKey('questionAudio:1')
                              ? '问题音频 ${i + 1}'
                              : '问题音频',
                        ),
                      ),
                    ),
                for (final (index, row) in page.recordings.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SectionHeading(
                            row.word.isNotEmpty
                                ? '请朗读'
                                : page.recordings.length == 1
                                ? '录音作答'
                                : '第 ${index + 1} 题',
                            icon: Icons.mic_none_rounded,
                          ),
                          if (row.word.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            SelectableText(
                              row.word,
                              style: theme.textTheme.headlineSmall,
                            ),
                            if (row.phonetic.isNotEmpty)
                              SelectableText(
                                row.phonetic,
                                style: theme.textTheme.bodyMedium,
                              ),
                          ],
                          if (row.prompt.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            SelectableText(
                              row.prompt,
                              style: theme.textTheme.bodyLarge,
                            ),
                          ],
                          if (row.recording || row.score.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                row.recording
                                    ? '正在录音…'
                                    : RegExp(r'^\d+(?:\.\d+)?$')
                                          .hasMatch(row.score)
                                    ? '${row.score} 分'
                                    : row.score,
                              ),
                            ),
                          ],
                          if (row.detail.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(row.detail),
                          ],
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final (action, label, icon) in [
                                ('record', '开始录音', Icons.mic_rounded),
                                ('stop', '结束录音', Icons.stop_rounded),
                                ('prepare', '开始练习', Icons.play_arrow_rounded),
                                for (var sample = 0; sample < 8; sample++)
                                  (
                                    'sample$sample',
                                    sample == 0 &&
                                            !page.recordingTickets.containsKey(
                                              'sample1:$index',
                                            )
                                        ? '播放范读'
                                        : '播放范读 ${sample + 1}',
                                    Icons.volume_up_outlined,
                                  ),
                                ('replay', '回放录音', Icons.headphones_rounded),
                                (
                                  'previousWord',
                                  '上一个词',
                                  Icons.chevron_left_rounded,
                                ),
                                (
                                  'nextWord',
                                  '下一个词',
                                  Icons.chevron_right_rounded,
                                ),
                              ])
                                if (page.recordingTickets.containsKey(
                                  '$action:$index',
                                ))
                                  FilledButton.tonalIcon(
                                    onPressed: canAct
                                        ? () => onRecordingAction(
                                            '$action:$index',
                                          )
                                        : null,
                                    icon: Icon(icon),
                                    label: Text(label),
                                  ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (page.supports(WorksheetAction.previous))
                      OutlinedButton(
                        onPressed: run(WorksheetAction.previous),
                        child: const Text('上一页'),
                      ),
                    if (page.supports(WorksheetAction.next))
                      OutlinedButton(
                        onPressed: run(WorksheetAction.next),
                        child: const Text('下一页'),
                      ),
                    if (page.supports(WorksheetAction.step))
                      FilledButton(
                        onPressed: run(WorksheetAction.step),
                        child: const Text('确认本题'),
                      ),
                    if (page.supports(WorksheetAction.submit))
                      FilledButton(
                        onPressed: run(WorksheetAction.submit),
                        child: const Text('提交作答'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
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
    this.bankStatus,
  });

  final String title;
  final WorksheetFlowPage? page;
  final String? waitingMessage;
  final String? problem;
  final String? bankStatus;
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
            if (bankStatus case final status?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(status),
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
