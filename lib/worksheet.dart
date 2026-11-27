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
import 'question_media.dart';
import 'question_media_processing.dart';

class WorksheetDraft {
  WorksheetDraft(this.blank, Map row)
    : instance = row['worksheetInstance'] as String,
      _initialOnly = row['initialOnly'] == true,
      _originalText = blank.existing,
      _originalSelection = (row['selection'] as List?)?.cast<String>().toSet(),
      text = blank.existing,
      selection = (row['selection'] as List?)?.cast<String>().toSet() ?? {};

  final Blank blank;
  final String instance;
  final bool _initialOnly;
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

  bool matches(Blank other) =>
      blank.id == other.id &&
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

  bool sameSource(WorksheetDraft other) =>
      instance == other.instance &&
      matches(other.blank) &&
      blank.maxLength == other.blank.maxLength &&
      _initialOnly == other._initialOnly &&
      _originalText == other._originalText &&
      setEquals(_originalSelection, other._originalSelection);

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
    'worksheetInstance': instance,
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
    'worksheetInstance': instance,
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
  late final _questions = _groupQuestions();
  final _images = <int, Future<Map<String, Uint8List>>>{};
  int _index = 0;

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

  void _selectSingle(WorksheetDraft draft, String? value) {
    setState(() {
      if (draft.sequence) {
        if (value == null || draft.selection.contains(value)) return;
        final partner = _questions[_index]
            .where((other) => other.selection.contains(value))
            .firstOrNull;
        if (partner == null || !partner.editable) return;
        partner.selection = {...draft.selection};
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

  @override
  Widget build(BuildContext context) {
    final changed = widget.drafts.where((draft) => draft.changed).length;
    final canAct =
        !widget.busy &&
        !widget.stale &&
        widget.drafts.every((draft) => !draft.changed || draft.valid);
    final canWrite = canAct && changed > 0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 800;
        final question = _questionCard(wide);
        return Column(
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
                when !widget.stale && constraints.maxHeight >= 240)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Semantics(liveRegion: true, child: Text(message)),
              ),
            Expanded(
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: 224,
                          child: _QuestionNavigation(
                            questions: _questions,
                            current: _index,
                            onSelect: _select,
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(child: question),
                      ],
                    )
                  : question,
            ),
            if (constraints.maxHeight >= 150)
              Material(
                color: Theme.of(context).colorScheme.surfaceContainer,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '上一题',
                        onPressed: _index == 0
                            ? (canAct ? widget.onPreviousPage : null)
                            : () => _select(_index - 1),
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      TextButton(
                        onPressed: _pickQuestion,
                        child: Text('${_index + 1} / ${_questions.length}'),
                      ),
                      IconButton(
                        tooltip: '下一题',
                        onPressed: _index + 1 == _questions.length
                            ? (canAct ? widget.onNextPage : null)
                            : () => _select(_index + 1),
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                      const Spacer(),
                      if (wide && changed > 0)
                        Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Text('$changed 项待写入'),
                        ),
                      if (widget.onSubmit case final submit?) ...[
                        IconButton(
                          tooltip: '写入原站',
                          constraints: const BoxConstraints.tightFor(width: 36),
                          onPressed: canWrite ? widget.onWrite : null,
                          icon: const Icon(Icons.save_outlined),
                        ),
                        FilledButton(
                          onPressed: canAct ? submit : null,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: Text(widget.submitLabel),
                        ),
                      ] else
                        FilledButton(
                          onPressed: canWrite ? widget.onWrite : null,
                          child: const Text('写入原站'),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _questionCard(bool wide) {
    final drafts = _questions[_index];
    final question = drafts.first.blank;
    final theme = Theme.of(context);
    final figureData = question.images.isEmpty || widget.stale
        ? null
        : _images.putIfAbsent(_index, () => widget.readImages(question.images));
    final hasMaterials =
        question.clips.isNotEmpty ||
        question.documents.isNotEmpty ||
        question.images.isNotEmpty;
    return SingleChildScrollView(
      key: PageStorageKey(('worksheet-question', _index)),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.all(wide ? 24 : 12),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: SizedBox(
            width: double.infinity,
            child: Card(
              margin: EdgeInsets.zero,
              color: theme.colorScheme.surfaceContainerLow,
              child: Padding(
                padding: EdgeInsets.all(wide ? 24 : 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '第 ${_index + 1} 题',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    SelectableText(
                      question.prompt,
                      style: theme.textTheme.bodyLarge?.copyWith(height: 1.45),
                    ),
                    if (figureData != null)
                      _WorksheetFigures(question.images, figureData),
                    if (hasMaterials && widget.showMaterials) ...[
                      const SizedBox(height: 8),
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
                    const SizedBox(height: 16),
                    if (drafts.first.sequence && drafts.first.editable)
                      const Text('每个选项使用一次。改选时会交换两项的位置。'),
                    for (final draft in drafts) ...[
                      if (draft != drafts.first) const SizedBox(height: 14),
                      _control(draft),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _control(WorksheetDraft draft) {
    final blank = draft.blank;
    final enabled = draft.editable && !widget.stale && !widget.busy;
    if (!blank.isChoice) {
      return TextFormField(
        key: ValueKey((blank.id, draft.textRevision)),
        initialValue: draft.text,
        enabled: enabled,
        minLines: blank.isEssay ? 4 : 1,
        maxLines: blank.isEssay ? 12 : 1,
        maxLength: blank.maxLength > 0 ? blank.maxLength : null,
        autocorrect: blank.isEssay,
        decoration: InputDecoration(
          labelText: blank.isEssay ? blank.label : '第 ${blank.number} 空',
          border: const OutlineInputBorder(),
          counterText: '',
          errorText: draft.valid ? null : '超出原站输入长度',
        ),
        onChanged: (value) => setState(() => draft.text = value),
      );
    }
    final multiple = blank.kind == 'multiple';
    final title = blank.total > 1
        ? '第 ${blank.number} 项'
        : switch (blank.kind) {
            'multiple' => '多选题',
            'boolean' => '判断题',
            _ => '单选题',
          };
    final options = Column(
      children: [
        for (final option in blank.options)
          if (multiple)
            CheckboxListTile(
              title: Text(option.display),
              value: draft.selection.contains(option.key),
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: !enabled
                  ? null
                  : (selected) => setState(() {
                      if (selected == true) {
                        draft.selection.add(option.key);
                      } else {
                        draft.selection.remove(option.key);
                      }
                    }),
            )
          else
            RadioListTile<String>(
              value: option.key,
              title: Text(option.display),
              enabled: enabled,
              toggleable: draft.canClearSingle,
            ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        if (!draft.editable) const Text('这项答案需在原站修改。'),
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
    final filled = questions.where(
      (row) => row.every((draft) => draft.answered),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      children: [
        Text(
          '已答 ${filled.length} / ${questions.length} 题',
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (index, row) in questions.indexed)
              Semantics(
                selected: index == current,
                label: '第 ${index + 1} 题${filled.contains(row) ? '，已答' : ''}',
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: index == current
                        ? theme.colorScheme.primaryContainer
                        : filled.contains(row)
                        ? theme.colorScheme.secondaryContainer
                        : null,
                    minimumSize: const Size(46, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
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
          width: 620,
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
                          padding: const EdgeInsets.only(bottom: 10),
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
    final frames = _media?.frames ?? const [];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.headphones, size: 18),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    widget.clips.isEmpty ? '配套材料' : '题干音视频',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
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
              const SizedBox(height: 8),
              for (final frame in frames)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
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

class _WorksheetFigures extends StatelessWidget {
  const _WorksheetFigures(this.images, this.data);

  final List<QuestionImage> images;
  final Future<Map<String, Uint8List>> data;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: data,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: LinearProgressIndicator(semanticsLabel: '正在加载题图'),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, image) in images.indexed)
            if (snapshot.data?[image.key] case final bytes?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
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
                padding: const EdgeInsets.only(top: 8),
                child: Text('题图 ${index + 1} 可在原站查看。'),
              ),
        ],
      );
    },
  );
}
