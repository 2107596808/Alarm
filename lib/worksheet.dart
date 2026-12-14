import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'answer.dart';
import 'materials.dart';
import 'math_text.dart';
import 'question_media.dart';
import 'question_media_processing.dart';
import 'study_ui.dart';

class WorksheetDraft {
  WorksheetDraft(this.blank, Map row)
    : instance = row['worksheetInstance'] as String,
      _worksheetContentKey = row['worksheetContentKey'] as String?,
      _initialOnly = row['initialOnly'] == true,
      _originalText = blank.existing,
      _originalSelection = (row['selection'] as List?)?.cast<String>().toSet(),
      text = blank.existing,
      selection = (row['selection'] as List?)?.cast<String>().toSet() ?? {};

  final Blank blank;
  String instance;
  String? _worksheetContentKey;
  bool _initialOnly;
  String _originalText;
  Set<String>? _originalSelection;
  String text;
  Set<String> selection;
  int textRevision = 0;

  bool get sequence => blank.sequence;
  bool get editable =>
      !blank.isChoice ||
      _originalSelection != null &&
          (!_initialOnly || _originalSelection!.isEmpty);
  bool get changed => blank.isChoice
      ? _originalSelection != null && !setEquals(selection, _originalSelection)
      : text != _originalText;
  bool get answered => blank.isChoice
      ? selection.isNotEmpty || _originalSelection == null && blank.choiceFilled
      : text.trim().isNotEmpty;
  bool get canUseSuggestion => editable && !changed && (sequence || !answered);
  bool get canClearSingle => _originalSelection?.isEmpty == true;
  bool get valid => blank.isChoice || text.length <= blank.maxLength;

  bool sameShape(Blank other) =>
      blank.prompt == other.prompt &&
      blank.mediaKey == other.mediaKey &&
      blank.kind == other.kind &&
      blank.number == other.number &&
      blank.total == other.total &&
      sequence == other.sequence &&
      setEquals(
        blank.options.map((option) => option.key).toSet(),
        other.options.map((option) => option.key).toSet(),
      );

  bool matches(Blank other) => blank.id == other.id && sameShape(other);

  bool sameQuestion(WorksheetDraft other) =>
      matches(other.blank) && blank.maxLength == other.blank.maxLength;

  bool sameStableSource(WorksheetDraft other) {
    if (instance != other.instance ||
        blank.id != other.blank.id ||
        _initialOnly != other._initialOnly ||
        _worksheetContentKey != other._worksheetContentKey ||
        blank.kind != other.blank.kind ||
        sequence != other.sequence ||
        blank.number != other.blank.number ||
        blank.total != other.blank.total ||
        blank.maxLength != other.blank.maxLength ||
        blank.isChoice != other.blank.isChoice ||
        !setEquals(
          blank.options.map((option) => option.key).toSet(),
          other.blank.options.map((option) => option.key).toSet(),
        )) {
      return false;
    }
    return blank.questionId == other.blank.questionId &&
        blank.questionSignature == other.blank.questionSignature &&
        blank.questionStemSignature == other.blank.questionStemSignature;
  }

  bool sameOriginalAnswer(WorksheetDraft other) {
    if (blank.isChoice) {
      return setEquals(_originalSelection, other._originalSelection);
    }
    return _originalText == other._originalText;
  }

  bool sameStructure(WorksheetDraft other) =>
      blank.questionKey == other.blank.questionKey &&
      blank.prompt == other.blank.prompt &&
      blank.mediaKey == other.blank.mediaKey &&
      blank.kind == other.blank.kind &&
      blank.number == other.blank.number &&
      blank.total == other.blank.total &&
      sequence == other.sequence &&
      blank.maxLength == other.blank.maxLength &&
      setEquals(
        blank.options.map((option) => option.key).toSet(),
        other.blank.options.map((option) => option.key).toSet(),
      );

  bool sameSource(WorksheetDraft other) =>
      instance == other.instance &&
      sameQuestion(other) &&
      _worksheetContentKey == other._worksheetContentKey &&
      _initialOnly == other._initialOnly &&
      _originalText == other._originalText &&
      setEquals(_originalSelection, other._originalSelection);

  void refreshSource(WorksheetDraft other) {
    if (!sameQuestion(other)) {
      throw ArgumentError.value(other, 'other', '不是同一道题');
    }
    instance = other.instance;
    _worksheetContentKey = other._worksheetContentKey;
    _initialOnly = other._initialOnly;
    _originalText = other._originalText;
    _originalSelection = other._originalSelection == null
        ? null
        : {...other._originalSelection!};
    text = other.text;
    selection = {...other.selection};
    textRevision++;
  }

  void resume(WorksheetDraft other) {
    text = other.text;
    selection = {...other.selection};
  }

  bool useSuggestion(DraftAnswer suggestion) {
    if (!canUseSuggestion || !matches(suggestion.blank)) {
      return false;
    }
    if (blank.isChoice) {
      selection = suggestion.chosenOptions.map((option) => option.key).toSet();
    } else {
      text = suggestion.value;
      textRevision++;
    }
    return answered;
  }

  Map<String, Object> toEdit() => {
    'id': blank.id,
    'prompt': blank.prompt,
    'mediaKey': blank.mediaKey,
    'questionId': blank.questionId,
    'questionSignature': blank.questionSignature,
    'questionStemSignature': blank.questionStemSignature,
    'worksheetInstance': instance,
    'worksheetContentKey': ?_worksheetContentKey,
    if (blank.isChoice) ...{
      'choiceKind': blank.kind,
      'optionSet': blank.options.map((option) => option.key).toList(),
      'optionKeys': selection.toList(),
      'previousOptions': _originalSelection!.toList(),
    } else ...{
      'value': text,
      'previousValue': _originalText,
    },
  };

  Map<String, Object?> toSubmissionCheck() => {
    'id': blank.id,
    'prompt': blank.prompt,
    'mediaKey': blank.mediaKey,
    'questionId': blank.questionId,
    'questionSignature': blank.questionSignature,
    'questionStemSignature': blank.questionStemSignature,
    'worksheetInstance': instance,
    'worksheetContentKey': ?_worksheetContentKey,
    if (blank.isChoice) ...{
      'optionKeys': _originalSelection?.toList(),
      'options': blank.options
          .map((option) => {'key': option.key, 'text': option.text})
          .toList(),
      'answered': answered,
    } else
      'value': text,
  };

  bool confirm(Map row) {
    if (blank.isChoice) {
      final keys = row['selection'];
      if (keys is! List) return false;
      _originalSelection = keys.cast<String>().toSet();
    } else {
      final value = row['value'];
      if (value is! String) return false;
      _originalText = value;
    }
    return !changed;
  }
}

class WorksheetView extends StatefulWidget {
  const WorksheetView({
    super.key,
    required this.drafts,
    required this.busy,
    required this.stale,
    required this.onWrite,
    required this.onSource,
    required this.readImages,
    this.readMedia,
    this.readDocument,
    this.environment,
    this.showMaterials = true,
    this.status,
    this.onSubmit,
    this.onNextPage,
    this.onPreviousPage,
    this.submitLabel = '提交作答',
  });

  final List<WorksheetDraft> drafts;
  final bool busy;
  final bool stale;
  final String? status;
  final VoidCallback onWrite;
  final VoidCallback onSource;
  final VoidCallback? onSubmit, onNextPage, onPreviousPage;
  final String submitLabel;
  final Future<Map<String, Uint8List>> Function(List<QuestionImage>) readImages;
  final Future<PreparedQuestionMedia?> Function(QuestionMedia clip)? readMedia;
  final Future<MaterialContent> Function(QuestionDocument document)?
  readDocument;
  final WebViewEnvironment? environment;
  final bool showMaterials;

  @override
  State<WorksheetView> createState() => _WorksheetViewState();
}

class _WorksheetViewState extends State<WorksheetView> {
  static final _blankMarker = RegExp(r'【第\s*(\d+)\s*空】');
  static final _trailingBlankLine = RegExp(
    r'\n(?:[ \t]*【第\s*\d+\s*空】)+[ \t]*$',
  );

  late var _questions = _groupQuestions();
  final _images = <String, Future<Map<String, Uint8List>>>{};
  final _blankAnchors = <WorksheetDraft, GlobalKey>{};
  final _blankFocus = <WorksheetDraft, FocusNode>{};
  int _index = 0;

  @override
  void didUpdateWidget(WorksheetView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.drafts, oldWidget.drafts)) return;
    final selected = _questions[_index].first.blank.questionKey;
    _questions = _groupQuestions();
    final matching = _questions.indexWhere(
      (group) => group.first.blank.questionKey == selected,
    );
    _index = matching >= 0 ? matching : min(_index, _questions.length - 1);
    _images.clear();
    final current = widget.drafts.toSet();
    _blankAnchors.removeWhere((draft, _) => !current.contains(draft));
    final removed = [
      for (final draft in _blankFocus.keys)
        if (!current.contains(draft)) draft,
    ];
    for (final draft in removed) {
      final focus = _blankFocus.remove(draft)!;
      WidgetsBinding.instance.addPostFrameCallback((_) => focus.dispose());
    }
  }

  @override
  void dispose() {
    for (final focus in _blankFocus.values) {
      focus.dispose();
    }
    super.dispose();
  }

  List<List<WorksheetDraft>> _groupQuestions() {
    final groups = <String, List<WorksheetDraft>>{};
    for (final draft in widget.drafts) {
      final blank = draft.blank;
      (groups[blank.group ?? blank.id] ??= []).add(draft);
    }
    return groups.values.toList();
  }

  void _select(int index) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _index = index);
  }

  void _jumpToBlank(WorksheetDraft draft) {
    final target = _blankAnchors[draft]?.currentContext;
    if (target == null) return;
    _blankFocus[draft]?.requestFocus();
    unawaited(
      Scrollable.ensureVisible(
        target,
        alignment: 0.25,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _selectSingle(WorksheetDraft draft, String? value) {
    setState(() {
      if (draft.sequence) {
        if (value == null || draft.selection.contains(value)) return;
        final partner = _questions[_index]
            .where((other) => other.selection.contains(value))
            .firstOrNull;
        if (partner == null && draft.blank.kind != 'dropdown') return;
        if (partner != null) {
          if (!partner.editable) return;
          partner.selection = {...draft.selection};
        }
      }
      draft.selection = {?value};
    });
  }

  Future<void> _pickQuestion() async {
    final index = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => _QuestionNavigation(
        questions: _questions,
        current: _index,
        onSelect: (index) => Navigator.pop(context, index),
      ),
    );
    if (mounted && index != null) _select(index);
  }

  /// Picks a semantic tone from the status wording so the message carries an
  /// icon and background instead of a plain grey line.
  static StudyStatus _statusTone(String message) {
    if (RegExp('失败|错误|无法|未找到|变化|超时|已不在|拒绝').hasMatch(message)) {
      return StudyStatus.error;
    }
    if (RegExp('请|需要|尚未|暂无|待').hasMatch(message)) {
      return StudyStatus.warning;
    }
    if (RegExp('已写入|已完成|成功|已添加|一致').hasMatch(message)) {
      return StudyStatus.success;
    }
    return StudyStatus.info;
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final changed = widget.drafts.where((draft) => draft.changed).length;
    final canAct =
        !widget.busy &&
        !widget.stale &&
        widget.drafts.every((draft) => !draft.changed || draft.valid);
    final canWrite = canAct && changed > 0;
    return ColoredBox(
      color: color.surfaceContainerLow,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 800;
          final keyboardOpen = View.of(context).viewInsets.bottom > 0;
          final question = _questionCard(wide);
          final workspace = Column(
            children: [
              if (widget.stale)
                MaterialBanner(
                  content: const Text('原站题页已切换。请重新读取当前题目。'),
                  actions: [
                    TextButton(
                      onPressed: widget.onSource,
                      child: const Text('重新读取'),
                    ),
                  ],
                ),
              if (widget.status case final message?
                  when !widget.stale &&
                      !keyboardOpen &&
                      constraints.maxHeight >= 240)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    StudySpace.lg,
                    StudySpace.md,
                    StudySpace.lg,
                    0,
                  ),
                  child: InlineStatus(message, status: _statusTone(message)),
                ),
              Expanded(child: question),
              if (constraints.maxHeight >= (keyboardOpen ? 260 : 150))
                _actionBar(wide, canAct, canWrite, changed),
            ],
          );
          return wide && _questions.length > 1
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 216,
                      child: ColoredBox(
                        color: color.surfaceContainerLowest,
                        child: _QuestionNavigation(
                          questions: _questions,
                          current: _index,
                          onSelect: _select,
                        ),
                      ),
                    ),
                    VerticalDivider(width: 1, color: color.outlineVariant),
                    Expanded(child: workspace),
                  ],
                )
              : workspace;
        },
      ),
    );
  }

  Widget _actionBar(bool wide, bool canAct, bool canWrite, int changed) {
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    final navigationStyle = IconButton.styleFrom(
      minimumSize: const Size.square(StudySize.controlHeight),
      padding: const EdgeInsets.all(StudySpace.sm),
    );
    final actionStyle = FilledButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: StudySpace.md),
      minimumSize: const Size(0, StudySize.controlHeight),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(StudyRadius.control),
      ),
    );
    return Material(
      color: color.surfaceContainerLowest,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: color.outlineVariant)),
        ),
        child: Center(
          heightFactor: 1,
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxWidth: 912),
            padding: EdgeInsets.symmetric(
              horizontal: wide ? StudySpace.xl : StudySpace.sm,
              vertical: StudySpace.sm,
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: StudySpace.sm,
              runSpacing: StudySpace.xs,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      tooltip: '上一题',
                      style: navigationStyle,
                      onPressed: _index == 0
                          ? (canAct ? widget.onPreviousPage : null)
                          : () => _select(_index - 1),
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Tooltip(
                      message: '选择题目',
                      child: TextButton(
                        onPressed: _pickQuestion,
                        style: TextButton.styleFrom(
                          backgroundColor: color.surfaceContainer,
                          foregroundColor: color.onSurface,
                          minimumSize: const Size(44, 40),
                          padding: const EdgeInsets.symmetric(
                            horizontal: StudySpace.md,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              StudyRadius.chip,
                            ),
                          ),
                        ),
                        child: Text('${_index + 1} / ${_questions.length}'),
                      ),
                    ),
                    IconButton(
                      tooltip: '下一题',
                      style: navigationStyle,
                      onPressed: _index + 1 == _questions.length
                          ? (canAct ? widget.onNextPage : null)
                          : () => _select(_index + 1),
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
                Wrap(
                  spacing: StudySpace.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (wide && changed > 0)
                      Padding(
                        padding: const EdgeInsets.only(right: StudySpace.md),
                        child: Text(
                          '$changed 项待写入',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: color.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (widget.onSubmit case final submit?) ...[
                      IconButton(
                        tooltip: '写入原站',
                        style: navigationStyle,
                        onPressed: canWrite ? widget.onWrite : null,
                        icon: const Icon(Icons.save_outlined, size: 20),
                      ),
                      FilledButton(
                        onPressed: canAct ? submit : null,
                        style: actionStyle,
                        child: Text(widget.submitLabel),
                      ),
                    ] else
                      FilledButton(
                        onPressed: canWrite ? widget.onWrite : null,
                        style: actionStyle,
                        child: const Text('写入原站'),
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

  Widget _questionCard(bool wide) {
    final drafts = _questions[_index];
    final question = drafts.first.blank;
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    final questionImages = question.images
        .where((image) => !image.optionImage)
        .toList();
    final figureData = questionImages.isEmpty || widget.stale
        ? null
        : _images.putIfAbsent(
            'question:$_index',
            () => widget.readImages(questionImages),
          );
    final hasMaterials =
        question.clips.isNotEmpty || question.documents.isNotEmpty;
    final answered = drafts.where((draft) => draft.answered).length;
    return SingleChildScrollView(
      key: PageStorageKey(('worksheet-question', _index)),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.all(wide ? StudySpace.xl : StudySpace.md),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: StudyWidth.content),
          child: SizedBox(
            width: double.infinity,
            child: Material(
              color: color.surfaceContainerLowest,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(StudyRadius.card),
                side: BorderSide(color: color.outlineVariant),
              ),
              child: Padding(
                padding: EdgeInsets.all(wide ? StudySpace.xl : StudySpace.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '第 ${_index + 1} 题',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (drafts.length > 1)
                          Text(
                            '已答 $answered / ${drafts.length} 项',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: color.onSurfaceVariant,
                            ),
                          )
                        else if (answered == 1)
                          Tooltip(
                            message: '已答',
                            child: Icon(
                              Icons.check_circle_outline_rounded,
                              size: 21,
                              color: color.primary,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: StudySpace.md),
                    _prompt(question, drafts),
                    if (figureData != null)
                      WorksheetFigures(questionImages, figureData),
                    if (hasMaterials && widget.showMaterials) ...[
                      const SizedBox(height: StudySpace.lg),
                      _WorksheetMaterials(
                        key: ValueKey(_index),
                        clips: question.clips,
                        documents: question.documents,
                        busy: widget.busy || widget.stale,
                        readMedia: widget.readMedia,
                        readDocument: widget.readDocument,
                        environment: widget.environment,
                      ),
                    ],
                    Divider(
                      height: StudySpace.xxl,
                      color: color.outlineVariant,
                    ),
                    if (drafts.first.sequence && drafts.first.editable) ...[
                      Text(
                        '每个选项使用一次。改选时会交换两项的位置。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: color.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: StudySpace.md),
                    ],
                    _answerControls(drafts),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _prompt(Blank question, List<WorksheetDraft> drafts) {
    final prompt = question.appendedBlankMarkers
        ? question.prompt.replaceFirst(_trailingBlankLine, '').trimRight()
        : question.prompt;
    final numbers = {
      for (final draft in drafts)
        if (!draft.blank.isChoice || draft.blank.kind == 'dropdown')
          draft.blank.number: draft,
    };
    final style = Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.6);
    final spans = <InlineSpan>[];
    var offset = 0;
    for (final match in _blankMarker.allMatches(prompt)) {
      final number = int.tryParse(match[1]!);
      final draft = numbers[number];
      if (number == null || draft == null) continue;
      if (offset < match.start) {
        spans.addAll(
          mathTextSpans(prompt.substring(offset, match.start), style),
        );
      }
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: _BlankNumber(
            number: number,
            answered: draft.answered,
            onTap: widget.busy || widget.stale
                ? null
                : () => _jumpToBlank(draft),
          ),
        ),
      );
      offset = match.end;
    }
    if (offset < prompt.length) {
      spans.addAll(mathTextSpans(prompt.substring(offset), style));
    }
    if (!spans.any((span) => span is WidgetSpan)) {
      return SelectableText(prompt, style: style);
    }
    return SelectionArea(
      child: Text.rich(TextSpan(children: spans), style: style),
    );
  }

  Widget _answerControls(List<WorksheetDraft> drafts) {
    final shortAnswers =
        drafts.length > 1 &&
        drafts.every((draft) => !draft.blank.isChoice && !draft.blank.isEssay);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = shortAnswers && constraints.maxWidth >= 520 ? 2 : 1;
        const gap = StudySpace.md;
        final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final draft in drafts)
              SizedBox(
                key: _blankAnchors.putIfAbsent(draft, GlobalKey.new),
                width: width,
                child: _control(draft),
              ),
          ],
        );
      },
    );
  }

  Widget _control(WorksheetDraft draft) {
    final blank = draft.blank;
    final enabled = draft.editable && !widget.stale && !widget.busy;
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    if (!blank.isChoice) {
      final border = OutlineInputBorder(
        borderRadius: BorderRadius.circular(StudyRadius.control),
        borderSide: BorderSide(color: color.outlineVariant),
      );
      final showNumber =
          !blank.isEssay &&
          (blank.total > 1 || _blankMarker.hasMatch(blank.prompt));
      return Semantics(
        label: blank.isEssay ? blank.label : '第 ${blank.number} 空',
        child: TextFormField(
          key: ValueKey((draft, draft.textRevision)),
          focusNode: _blankFocus.putIfAbsent(draft, FocusNode.new),
          initialValue: draft.text,
          enabled: enabled,
          minLines: blank.isEssay ? 4 : 1,
          maxLines: blank.isEssay ? 12 : 1,
          maxLength: blank.maxLength > 0 ? blank.maxLength : null,
          autocorrect: blank.isEssay,
          style: theme.textTheme.bodyLarge,
          decoration: InputDecoration(
            hintText: blank.isEssay
                ? '输入作答内容'
                : showNumber
                ? null
                : '输入答案',
            hintStyle: TextStyle(color: color.onSurfaceVariant),
            filled: true,
            fillColor: color.surfaceContainerLow,
            border: border,
            enabledBorder: border,
            disabledBorder: border,
            focusedBorder: border.copyWith(
              borderSide: BorderSide(color: color.primary, width: 1.5),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: StudySpace.md,
              vertical: StudySpace.md,
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 50),
            prefixIcon: showNumber
                ? ExcludeSemantics(
                    child: Center(
                      widthFactor: 1,
                      child: _BlankNumber(
                        number: blank.number,
                        answered: draft.answered,
                      ),
                    ),
                  )
                : null,
            counterText: '',
            errorText: draft.valid ? null : '超出原站输入长度',
          ),
          onChanged: (value) => setState(() => draft.text = value),
        ),
      );
    }
    final multiple = blank.kind == 'multiple';
    if (blank.kind == 'dropdown') {
      return InputDecorator(
        decoration: InputDecoration(labelText: '第 ${blank.number} 空 · 下拉选填'),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            isExpanded: true,
            value: draft.selection.firstOrNull,
            hint: const Text('请选择'),
            items: [
              for (final option in blank.options)
                DropdownMenuItem(
                  value: option.key,
                  child: MathText(option.display),
                ),
            ],
            onChanged: enabled ? (value) => _selectSingle(draft, value) : null,
          ),
        ),
      );
    }
    final options = Column(
      children: [
        for (final option in blank.options)
          _optionTile(option, draft, enabled, multiple),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (blank.total > 1)
          Align(
            alignment: Alignment.centerLeft,
            child: _BlankNumber(number: blank.number, answered: draft.answered),
          )
        else
          Text(switch (blank.kind) {
            'multiple' => '多选题',
            'boolean' => '判断题',
            _ => '单选题',
          }, style: theme.textTheme.labelLarge),
        if (!draft.editable) const Text('这项答案需在原站修改。'),
        const SizedBox(height: StudySpace.sm),
        if (multiple)
          options
        else
          RadioGroup<String>(
            groupValue: draft.selection.firstOrNull,
            onChanged: (value) {
              if (enabled) _selectSingle(draft, value);
            },
            child: options,
          ),
      ],
    );
  }

  Widget _optionContent(ChoiceOption option) {
    final imageData = option.images.isEmpty || widget.stale
        ? null
        : _images.putIfAbsent(
            'option:$_index:${option.key}',
            () => widget.readImages(option.images),
          );
    final text = MathText(option.display);
    if (imageData == null) return text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [text, WorksheetFigures(option.images, imageData)],
    );
  }

  Widget _optionTile(
    ChoiceOption option,
    WorksheetDraft draft,
    bool enabled,
    bool multiple,
  ) {
    final color = Theme.of(context).colorScheme;
    final selected = draft.selection.contains(option.key);
    return Padding(
      padding: const EdgeInsets.only(bottom: StudySpace.sm),
      child: Material(
        color: selected ? color.primaryContainer : color.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(StudyRadius.control),
          side: BorderSide(
            color: selected ? color.primary : color.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: multiple
            ? CheckboxListTile(
                title: _optionContent(option),
                value: selected,
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: !enabled
                    ? null
                    : (checked) => setState(() {
                        if (checked == true) {
                          draft.selection.add(option.key);
                        } else {
                          draft.selection.remove(option.key);
                        }
                      }),
              )
            : RadioListTile<String>(
                value: option.key,
                title: _optionContent(option),
                enabled: enabled,
                toggleable: draft.canClearSingle,
              ),
      ),
    );
  }
}

class _BlankNumber extends StatelessWidget {
  const _BlankNumber({
    required this.number,
    required this.answered,
    this.onTap,
  });

  final int number;
  final bool answered;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    final radius = BorderRadius.circular(StudyRadius.chip);
    final digit = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: StudySpace.sm,
          vertical: StudySpace.xs,
        ),
        child: Center(
          widthFactor: 1,
          child: Text(
            '$number',
            style: theme.textTheme.labelMedium?.copyWith(
              color: answered ? color.onPrimaryContainer : color.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
    final badge = Material(
      color: answered ? color.primaryContainer : color.surfaceContainerHigh,
      borderRadius: radius,
      child: onTap == null
          ? digit
          : InkWell(borderRadius: radius, onTap: onTap, child: digit),
    );
    return onTap == null
        ? badge
        : Tooltip(message: '定位第 $number 空', child: badge);
  }
}

class _QuestionNavigation extends StatelessWidget {
  const _QuestionNavigation({
    required this.questions,
    required this.current,
    required this.onSelect,
  });

  final List<List<WorksheetDraft>> questions;
  final int current;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    final filled = questions
        .where((row) => row.every((draft) => draft.answered))
        .toSet();
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        StudySpace.lg,
        StudySpace.lg,
        StudySpace.lg,
        StudySpace.lg,
      ),
      children: [
        Text(
          '题目导航',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: StudySpace.sm),
        Text(
          '已答 ${filled.length} / ${questions.length} 题',
          style: theme.textTheme.bodySmall?.copyWith(
            color: color.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: StudySpace.sm),
        LinearProgressIndicator(
          value: filled.length / questions.length,
          minHeight: 4,
          borderRadius: BorderRadius.circular(StudyRadius.chip),
          backgroundColor: color.surfaceContainerHigh,
        ),
        const SizedBox(height: StudySpace.lg),
        Wrap(
          spacing: StudySpace.sm,
          runSpacing: StudySpace.sm,
          children: [
            for (final (index, row) in questions.indexed)
              Semantics(
                selected: index == current,
                label: '第 ${index + 1} 题${filled.contains(row) ? '，已答' : ''}',
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: index == current
                        ? color.onPrimary
                        : filled.contains(row)
                        ? color.onPrimaryContainer
                        : color.onSurfaceVariant,
                    backgroundColor: index == current
                        ? color.primary
                        : filled.contains(row)
                        ? color.primaryContainer
                        : color.surfaceContainerLowest,
                    minimumSize: const Size.square(StudySize.controlHeight),
                    padding: const EdgeInsets.symmetric(
                      horizontal: StudySpace.sm,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(StudyRadius.chip),
                    ),
                    side: BorderSide(
                      color: index == current || filled.contains(row)
                          ? Colors.transparent
                          : color.outlineVariant,
                    ),
                  ),
                  onPressed: () => onSelect(index),
                  child: Text('${index + 1}'),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _WorksheetMaterials extends StatefulWidget {
  const _WorksheetMaterials({
    super.key,
    required this.clips,
    required this.documents,
    required this.busy,
    required this.readMedia,
    required this.readDocument,
    required this.environment,
  });

  final List<QuestionMedia> clips;
  final List<QuestionDocument> documents;
  final bool busy;
  final Future<PreparedQuestionMedia?> Function(QuestionMedia clip)? readMedia;
  final Future<MaterialContent> Function(QuestionDocument document)?
  readDocument;
  final WebViewEnvironment? environment;

  @override
  State<_WorksheetMaterials> createState() => _WorksheetMaterialsState();
}

class _WorksheetMaterialsState extends State<_WorksheetMaterials> {
  PreparedQuestionMedia? _media;
  ({File file, String mime})? _playback;
  String? _message;
  bool _loading = false;

  @override
  void dispose() {
    unawaited(_media?.dispose());
    super.dispose();
  }

  Future<void> _load(QuestionMedia clip) async {
    final read = widget.readMedia;
    if (read == null || widget.busy || _loading) return;
    final previous = _media;
    setState(() {
      _loading = true;
      _message = null;
      _playback = null;
      _media = null;
    });
    PreparedQuestionMedia? media;
    try {
      await previous?.dispose();
      media = await read(clip);
      final wave = media?.playback == null
          ? await media?.playableAudio()
          : null;
      final playback =
          media?.playback ??
          (wave == null ? null : (file: wave, mime: 'audio/wav'));
      if (!mounted) return;
      setState(() {
        _media = media;
        _playback = playback;
        if (clip.isVideo &&
            playback?.mime.startsWith('video/') != true &&
            media?.frames.isNotEmpty == true) {
          _message = '已读取音轨和视频画面。';
        } else if (playback == null) {
          _message = '暂时无法播放这段材料。';
        }
      });
    } on TranscriptionProblem catch (problem) {
      if (mounted) setState(() => _message = problem.message);
    } catch (_) {
      if (mounted) setState(() => _message = '无法加载题干音视频，请重试。');
    } finally {
      if (media != _media) await media?.dispose();
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showDocument(QuestionDocument document) async {
    final read = widget.readDocument;
    if (read == null || widget.busy) return;
    final pending = read(document);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(document.title),
        content: SizedBox(
          width: StudyWidth.form,
          child: FutureBuilder<MaterialContent>(
            future: pending,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              if (snapshot.data case final content?) {
                return SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final page in content.excerpts)
                        Padding(
                          padding: const EdgeInsets.only(bottom: StudySpace.md),
                          child: SelectableText(
                            '${page.location}\n${page.text}',
                          ),
                        ),
                      for (final page in content.images)
                        Image.memory(
                          base64Decode(page.data.split(',').last),
                          semanticLabel: page.location,
                        ),
                      if (content.notice case final notice?) Text(notice),
                    ],
                  ),
                );
              }
              return Text(switch (snapshot.error) {
                MaterialProblem(:final message) => message,
                _ => '暂时无法读取这份材料。',
              });
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final frames = _media?.frames ?? const [];
    return Card.filled(
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(StudyRadius.control),
      ),
      child: Padding(
        padding: const EdgeInsets.all(StudySpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  widget.clips.isEmpty
                      ? Icons.description_outlined
                      : Icons.headphones_rounded,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: StudySpace.sm),
                Expanded(
                  child: Text(
                    widget.clips.isEmpty ? '配套材料' : '题干音视频',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            if (widget.clips.any((clip) => clip.isVideo))
              Padding(
                padding: const EdgeInsets.only(top: StudySpace.sm),
                child: Text(
                  '材料预览不计入原站视频任务进度。',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            for (final (index, clip) in widget.clips.indexed)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  clip.isVideo
                      ? Icons.movie_outlined
                      : Icons.audiotrack_outlined,
                ),
                title: Text('${clip.isVideo ? '视频' : '音频'} ${index + 1}'),
                trailing: TextButton(
                  onPressed: widget.busy || _loading || widget.readMedia == null
                      ? null
                      : () => _load(clip),
                  child: const Text('播放 / 读取'),
                ),
              ),
            for (final document in widget.documents)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_outlined),
                title: Text(document.title),
                trailing: widget.readDocument == null
                    ? null
                    : TextButton(
                        onPressed: widget.busy
                            ? null
                            : () => _showDocument(document),
                        child: const Text('查看'),
                      ),
              ),
            if (_loading) const LinearProgressIndicator(),
            if (_playback case final playback?)
              _WorksheetPlayer(
                key: ValueKey(playback.file.path),
                file: playback.file,
                mime: playback.mime,
                environment: widget.environment,
              ),
            if (frames.isNotEmpty) ...[
              const SizedBox(height: StudySpace.sm),
              for (final frame in frames)
                Padding(
                  padding: const EdgeInsets.only(bottom: StudySpace.sm),
                  child: Image.memory(
                    base64Decode(frame.data.split(',').last),
                    semanticLabel: '视频画面 ${frame.timestamp}',
                  ),
                ),
            ],
            if (_message case final message?)
              Text(message, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _WorksheetPlayer extends StatefulWidget {
  const _WorksheetPlayer({
    super.key,
    required this.file,
    required this.mime,
    required this.environment,
  });
  final File file;
  final String mime;
  final WebViewEnvironment? environment;

  @override
  State<_WorksheetPlayer> createState() => _WorksheetPlayerState();
}

class _WorksheetPlayerState extends State<_WorksheetPlayer> {
  static final _page = Uri.https('worksheet-media.invalid', '/player');
  static final _media = _page.replace(path: '/clip');
  bool _failed = false;
  int _length = 0;
  int _position = 0;

  String _time(int seconds) =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

  void _watch(InAppWebViewController browser) {
    browser.addJavaScriptHandler(
      handlerName: 'worksheetMediaState',
      callback: (arguments) {
        if (!mounted || arguments.length != 3) return;
        final [duration, position, failed] = arguments;
        if (duration is! int ||
            position is! int ||
            failed is! bool ||
            (duration == _length &&
                position == _position &&
                failed == _failed)) {
          return;
        }
        setState(() {
          _length = duration;
          _position = position;
          _failed = failed;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const Text('此设备无法播放这段媒体。');
    final video = widget.mime.startsWith('video/');
    final element = video ? 'video' : 'audio';
    final html =
        '''
<!doctype html><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy"
 content="default-src 'none'; media-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'">
<style>
html, body { margin: 0; width: 100%; height: 100%; overflow: hidden; }
$element { width: 100%; height: 100%; }
</style>
<$element controls autoplay playsinline preload="metadata" src="/clip"></$element>
''';
    final player = InAppWebView(
      webViewEnvironment: widget.environment,
      initialUrlRequest: URLRequest(url: WebUri.uri(_page)),
      initialSettings: InAppWebViewSettings(
        allowFileAccess: false,
        allowContentAccess: false,
        mediaPlaybackRequiresUserGesture: false,
        useShouldInterceptRequest: true,
        useShouldOverrideUrlLoading: true,
        disableContextMenu: true,
      ),
      onWebViewCreated: _watch,
      onLoadStop: (browser, url) async {
        if (!mounted || url?.uriValue != _page) return;
        await browser.evaluateJavascript(
          source:
              '''
          (() => {
            const player = document.querySelector('$element');
            if (!player || player.studyAlarmObserved) return;
            player.studyAlarmObserved = true;
            const report = () => window.flutter_inappwebview?.callHandler(
              'worksheetMediaState',
              Number.isFinite(player.duration) ? Math.floor(player.duration) : 0,
              Math.floor(player.currentTime), !!player.error
            )?.catch(() => {});
            for (const event of ['loadedmetadata', 'timeupdate', 'error']) {
              player.addEventListener(event, report);
            }
            report();
          })();
        ''',
        );
        if (Platform.isWindows && mounted) {
          try {
            await browser.callDevToolsProtocolMethod(
              methodName: 'Runtime.evaluate',
              parameters: {
                'expression':
                    '''
                  if (location.href === ${jsonEncode('$_page')}) {
                    document.querySelector('$element')?.play().catch(() => {});
                  }
                ''',
                'userGesture': true,
                'allowUnsafeEvalBlockedByCSP': false,
              },
            );
          } on PlatformException {
            return;
          }
        }
      },
      shouldOverrideUrlLoading: (_, request) async =>
          request.request.url?.uriValue == _page
          ? NavigationActionPolicy.ALLOW
          : NavigationActionPolicy.CANCEL,
      shouldInterceptRequest: (_, request) async {
        final uri = request.url.uriValue;
        if (uri == _page) {
          return WebResourceResponse(
            contentType: 'text/html',
            contentEncoding: 'utf-8',
            data: Uint8List.fromList(utf8.encode(html)),
          );
        }
        if (uri == _media) {
          try {
            return await _resource(request);
          } on FileSystemException {
            // The worksheet may close before WebView finishes loading.
          }
        }
        return WebResourceResponse(
          statusCode: 404,
          reasonPhrase: 'Not Found',
          data: Uint8List(0),
        );
      },
    );
    return Semantics(
      label:
          '${video ? '视频' : '音频'}播放器'
          '${_length == 0 ? '' : ' ${_time(_position)} / ${_time(_length)}'}',
      child: video
          ? AspectRatio(aspectRatio: 16 / 9, child: player)
          : SizedBox(height: 63, child: player),
    );
  }

  Future<WebResourceResponse> _resource(WebResourceRequest request) async {
    final size = await widget.file.length();
    final range = request.headers?.entries
        .where((entry) => entry.key.toLowerCase() == 'range')
        .firstOrNull
        ?.value;
    final match = range == null
        ? null
        : RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
    final start = match?[1] == ''
        ? max(0, size - (int.tryParse(match![2]!) ?? 0))
        : int.tryParse(match?[1] ?? '') ?? 0;
    final end = match?[1] == ''
        ? size - 1
        : min(size - 1, int.tryParse(match?[2] ?? '') ?? size - 1);
    if ((range != null && match == null) || start > end) {
      return WebResourceResponse(
        statusCode: 416,
        reasonPhrase: 'Range Not Satisfiable',
        headers: {'Content-Range': 'bytes */$size'},
        data: Uint8List(0),
      );
    }
    final count = end - start + 1;
    final input = await widget.file.open();
    try {
      await input.setPosition(start);
      return WebResourceResponse(
        contentType: widget.mime,
        statusCode: match == null ? 200 : 206,
        reasonPhrase: match == null ? 'OK' : 'Partial Content',
        headers: {
          'Accept-Ranges': 'bytes',
          'Content-Length': '$count',
          'Cache-Control': 'no-store',
          if (match != null) 'Content-Range': 'bytes $start-$end/$size',
        },
        data: request.method == 'HEAD' ? Uint8List(0) : await input.read(count),
      );
    } finally {
      await input.close();
    }
  }
}

class WorksheetFigures extends StatelessWidget {
  const WorksheetFigures(this.images, this.data, {super.key});

  final List<QuestionImage> images;
  final Future<Map<String, Uint8List>> data;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: data,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: StudySpace.md),
          child: LinearProgressIndicator(semanticsLabel: '正在加载题图'),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, image) in images.indexed)
            if (snapshot.data?[image.key] case final bytes?)
              Padding(
                padding: const EdgeInsets.only(top: StudySpace.md),
                child: InkWell(
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (context) => Dialog(
                      child: InteractiveViewer(
                        child: Image.memory(bytes, fit: BoxFit.contain),
                      ),
                    ),
                  ),
                  child: Image.memory(
                    bytes,
                    height: 210,
                    fit: BoxFit.contain,
                    semanticLabel: '题图 ${index + 1}，点按放大',
                    errorBuilder: (_, _, _) => const Text('此图可在原站查看。'),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: StudySpace.sm),
                child: Text('题图 ${index + 1} 可在原站查看。'),
              ),
        ],
      );
    },
  );
}
