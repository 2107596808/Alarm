import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'answer.dart';
import 'backup_file.dart';
import 'material_backup.dart';
import 'materials.dart';
import 'study.dart';
import 'study_ui.dart';
import 'transfer_selection.dart';

const _sampleTitle = '端午节补充阅读 · Smithsonian Magazine';
const _sampleChapter = 'Unit 3 · Holidays and Traditions · Text B';

class MaterialsPage extends StatefulWidget {
  const MaterialsPage({
    super.key,
    required this.library,
    required this.courseId,
    required this.readAiSettings,
    this.courseTitle,
  });

  final MaterialLibrary library;
  final String courseId;
  final Future<AiSettings?> Function() readAiSettings;
  final String? courseTitle;

  @override
  State<MaterialsPage> createState() => _MaterialsPageState();
}

class _MaterialsPageState extends State<MaterialsPage> {
  List<CourseMaterial> materials = [];
  bool busy = false;
  String? error;
  String? notice;
  String? progress;
  int skipped = 0;

  @override
  void initState() {
    super.initState();
    _update();
  }

  Future<void> _update([Future<void> Function()? change]) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      await change?.call();
      var failures = 0;
      final items = await widget.library.load(
        widget.courseId,
        onSkipped: () => failures++,
      );
      if (mounted) {
        setState(() {
          materials = items;
          skipped = failures;
        });
      }
    } catch (problem) {
      if (mounted) {
        error = problem is MaterialProblem
            ? problem.message
            : '无法读取或保存资料，请检查文件后再试。';
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
        });
      }
    }
  }

  Future<void> _addFile() async {
    List<BackupInputFile> files;
    try {
      files = await pickBackupInputs(const [
        XTypeGroup(
          label: '课程资料',
          extensions: ['pdf', 'docx', 'pptx', 'txt', 'md'],
          mimeTypes: [
            'application/pdf',
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            'application/vnd.openxmlformats-officedocument.presentationml.presentation',
            'text/plain',
            'text/markdown',
          ],
        ),
      ], multiple: true);
    } catch (_) {
      if (mounted) setState(() => error = '无法打开系统文件选择器。');
      return;
    }
    if (!mounted || files.isEmpty) return;
    if (files.length == 1) {
      await _add(files.single);
      return;
    }
    final settings = files.any((file) => _canRecognize(file))
        ? await widget.readAiSettings().onError((_, _) => null)
        : null;
    if (!mounted) return;
    final selection = await selectTransferItems(
      context,
      title: '选择要导入的文件',
      action: '导入所选',
      items: [
        for (final file in files)
          (value: file, title: file.name, subtitle: null),
      ],
      description: '批量导入以文件名作为资料名称。可先把单元和课文编号写在文件名里。',
      optionLabel: settings?.vision == true ? '识别扫描页和插图' : null,
      optionDescription: '每份文档最多发送 18 张图片到已配置的图片模型。',
    );
    if (!mounted || selection == null) return;
    await _mergeMaterials(selection.items, (file) => file.name, (file) async {
      final (excerpts, issues) = await _readFile(
        file,
        selection.option ? settings : null,
      );
      return (CourseMaterial('', file.name, '', excerpts), issues);
    });
  }

  String _extension(BackupInputFile file) =>
      file.name.split('.').last.toLowerCase();

  bool _canRecognize(BackupInputFile file) =>
      const {'pdf', 'docx', 'pptx'}.contains(_extension(file));

  Future<(List<MaterialExcerpt>, List<String>)> _readFile(
    BackupInputFile file,
    AiSettings? settings,
  ) async {
    final content = await readMaterialFile(
      await file.read(
        materialFileLimit,
        const MaterialProblem('文件超过 32 MB，请按章节分开导入。'),
      ),
      _extension(file),
      imageLimit: settings == null ? 0 : 18,
      isCurrent: () => mounted,
    );
    final excerpts = [...content.excerpts];
    final issues = [?content.notice];
    if (settings != null) {
      for (final page in content.images) {
        if (!mounted) break;
        try {
          excerpts.addAll(await recognizeMaterialImage(settings, page));
        } on MaterialProblem catch (problem) {
          issues.add(problem.message);
        } catch (_) {
          issues.add('${page.location}识别失败。');
        }
      }
    }
    if (excerpts.isEmpty && issues.isNotEmpty) {
      throw MaterialProblem(
        '${issues.join('。')}。${settings == null ? '可在导入时开启扫描页和插图识别。' : '可按章节分开导入。'}',
      );
    }
    return (excerpts, issues);
  }

  List<TransferItem<CourseMaterial>> _choices(List<CourseMaterial> entries) => [
    for (final entry in entries)
      (value: entry, title: entry.title, subtitle: _description(entry)),
  ];

  String _description(CourseMaterial material) => [
    if (material.chapter.isNotEmpty) material.chapter,
    '${material.excerpts.length} 个可检索片段',
  ].join(' · ');

  Future<void> _importBackup() async {
    List<CourseMaterial>? entries;
    await _update(() async => entries = await openMaterialBackup());
    if (!mounted || entries == null) return;
    final selection = await selectTransferItems(
      context,
      title: '选择要恢复的资料',
      action: '恢复所选',
      description: '仅添加到当前课程，不覆盖已有资料。完全相同的资料会跳过。',
      items: _choices(entries!),
    );
    if (!mounted || selection == null) return;
    await _mergeMaterials(
      selection.items,
      (entry) => entry.title,
      (entry) async => (entry, <String>[]),
    );
  }

  Future<void> _exportBackup() async {
    final selection = await selectTransferItems(
      context,
      title: '选择要导出的资料',
      action: '导出所选',
      description: '资料包保留摘录、章节和页码，不包括原文件或账号。可在另一台设备的课程资料页恢复。',
      items: _choices(materials),
    );
    if (!mounted || selection == null) return;
    await _update(() async {
      if (await saveMaterialBackup(selection.items)) {
        notice = '已导出 ${selection.items.length} 份课程资料。';
      }
    });
  }

  Future<void> _mergeMaterials<T>(
    List<T> items,
    String Function(T) title,
    Future<(CourseMaterial, List<String>)> Function(T) read,
  ) => _update(() async {
    final known = (await widget.library.load(widget.courseId))
        .map(materialBackupKey)
        .toSet();
    var added = 0;
    var duplicates = 0;
    var failures = 0;
    final details = <String>[];
    for (final (index, item) in items.indexed) {
      if (!mounted) return;
      setState(
        () => progress = '正在处理 ${index + 1} / ${items.length}：${title(item)}',
      );
      try {
        final (material, issues) = await read(item);
        if (!mounted) return;
        final key = materialBackupKey(material);
        if (known.contains(key)) {
          duplicates++;
          continue;
        }
        await widget.library.add(
          widget.courseId,
          title: material.title,
          chapter: material.chapter,
          excerpts: material.excerpts,
        );
        known.add(key);
        added++;
        if (issues.isNotEmpty && details.length < 5) {
          details.add('${material.title}：${issues.join('；')}');
        }
      } catch (problem) {
        failures++;
        if (details.length < 5) {
          details.add(
            '${title(item)}：${problem is MaterialProblem ? problem.message : '无法读取或保存。'}',
          );
        }
      }
    }
    notice = '已导入 $added 份，跳过 $duplicates 份重复资料，$failures 份失败。';
    if (details.isNotEmpty) notice = '$notice\n${details.join('\n')}';
  });

  Future<void> _add([BackupInputFile? file]) async {
    final settings = file != null && _canRecognize(file)
        ? await widget.readAiSettings().onError((_, _) => null)
        : null;
    if (!mounted) return;
    final selected = await showDialog<_MaterialInput>(
      context: context,
      builder: (_) =>
          _MaterialEditor(file: file, canRecognize: settings?.vision == true),
    );
    if (!mounted || selected == null) return;
    await _update(() async {
      final (excerpts, issues) = file == null
          ? (textExcerpts(selected.text), <String>[])
          : await _readFile(file, selected.recognize ? settings : null);
      if (!mounted) return;
      await widget.library.add(
        widget.courseId,
        title: selected.title,
        chapter: selected.chapter,
        excerpts: excerpts,
      );
      if (issues.isNotEmpty) notice = issues.join('。');
    });
  }

  Future<void> _addSample() => _update(() async {
    final text = await rootBundle.loadString('assets/unit3_dragon_boat.md');
    await widget.library.add(
      widget.courseId,
      title: _sampleTitle,
      chapter: _sampleChapter,
      excerpts: textExcerpts(text),
    );
  });

  Future<void> _remove(CourseMaterial material) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移除课程资料'),
        content: Text('从本课程中移除「${material.title}」的本地摘录？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _update(() => widget.library.remove(widget.courseId, material.id));
  }

  @override
  Widget build(BuildContext context) {
    final canAddSample =
        widget.courseTitle?.contains('领航大学英语') == true &&
        !materials.any((material) => material.title == _sampleTitle);
    return Scaffold(
      appBar: AppBar(title: const Text('课程资料')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: StudyWidth.form),
            child: ListView(
              padding: const EdgeInsets.all(StudySpace.lg),
              children: [
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionHeading(
                        widget.courseTitle ?? '超星课程 ${widget.courseId}',
                        icon: Icons.menu_book_outlined,
                      ),
                      const SizedBox(height: StudySpace.sm),
                      const Text(
                        '可一次选择多份 PDF、DOCX、PPTX、UTF-8 TXT 或 Markdown。AI 填答时会使用匹配的片段。',
                      ),
                      const SizedBox(height: StudySpace.md),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          FilledButton.icon(
                            onPressed: busy ? null : _addFile,
                            icon: const Icon(
                              Icons.upload_file_rounded,
                              size: 18,
                            ),
                            label: const Text('导入文件'),
                          ),
                          OutlinedButton.icon(
                            onPressed: busy ? null : _importBackup,
                            icon: const Icon(
                              Icons.folder_open_outlined,
                              size: 18,
                            ),
                            label: const Text('导入资料包'),
                          ),
                          OutlinedButton.icon(
                            onPressed: busy || materials.isEmpty
                                ? null
                                : _exportBackup,
                            icon: const Icon(Icons.download_outlined, size: 18),
                            label: const Text('导出资料'),
                          ),
                          OutlinedButton.icon(
                            onPressed: busy ? null : () => _add(),
                            icon: const Icon(Icons.edit_note_rounded, size: 18),
                            label: const Text('粘贴摘录'),
                          ),
                          if (canAddSample)
                            TextButton(
                              onPressed: busy ? null : _addSample,
                              child: const Text('添加第三单元补充阅读'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (busy ||
                    error != null ||
                    notice != null ||
                    skipped > 0 ||
                    materials.isEmpty) ...[
                  const SizedBox(height: StudySpace.md),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (busy) ...[
                          const LinearProgressIndicator(minHeight: 3),
                          const SizedBox(height: StudySpace.sm),
                          InlineStatus(progress ?? '正在准备课程资料…'),
                        ],
                        if (error case final problem?)
                          InlineStatus(problem, error: true),
                        if (notice case final result?) InlineStatus(result),
                        if (skipped > 0)
                          InlineStatus('已跳过 $skipped 份损坏或无法读取的资料，原文件未修改。'),
                        if (!busy &&
                            error == null &&
                            skipped == 0 &&
                            materials.isEmpty)
                          const InlineStatus('这门课程还没有资料。'),
                      ],
                    ),
                  ),
                ],
                if (materials.isNotEmpty) ...[
                  const SizedBox(height: StudySpace.md),
                  Panel(
                    child: Column(
                      children: [
                        SectionHeading(
                          '${materials.length} 份资料',
                          icon: Icons.folder_outlined,
                        ),
                        const SizedBox(height: StudySpace.sm),
                        for (final (index, material) in materials.indexed) ...[
                          if (index > 0) const Divider(height: 1),
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: StudySpace.xs,
                            ),
                            leading: const Icon(Icons.description_outlined),
                            title: Text(material.title),
                            subtitle: Text(_description(material)),
                            trailing: IconButton(
                              tooltip: '移除 ${material.title}',
                              onPressed: busy ? null : () => _remove(material),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

typedef _MaterialInput = ({
  String title,
  String chapter,
  String text,
  bool recognize,
});

class _MaterialEditor extends StatefulWidget {
  const _MaterialEditor({this.file, required this.canRecognize});
  final BackupInputFile? file;
  final bool canRecognize;

  @override
  State<_MaterialEditor> createState() => _MaterialEditorState();
}

class _MaterialEditorState extends State<_MaterialEditor> {
  late final title = TextEditingController(text: widget.file?.name ?? '');
  final chapter = TextEditingController();
  final text = TextEditingController();
  final form = GlobalKey<FormState>();
  bool recognize = false;

  @override
  void dispose() {
    title.dispose();
    chapter.dispose();
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: SectionHeading(
      widget.file == null ? '粘贴课程摘录' : '导入课程资料',
      icon: widget.file == null
          ? Icons.edit_note_rounded
          : Icons.upload_file_outlined,
    ),
    scrollable: true,
    content: SizedBox(
      width: 500,
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: title,
              decoration: const InputDecoration(labelText: '资料名称'),
              maxLength: 160,
              validator: (value) => value!.trim().isEmpty ? '请填写资料名称' : null,
            ),
            const SizedBox(height: StudySpace.md),
            TextFormField(
              controller: chapter,
              decoration: const InputDecoration(
                labelText: '对应章节（可选）',
                hintText: '例如 Unit 3 · Text B',
              ),
              maxLength: 120,
            ),
            if (widget.file == null) ...[
              const SizedBox(height: StudySpace.md),
              TextFormField(
                controller: text,
                decoration: const InputDecoration(labelText: '摘录内容'),
                minLines: 5,
                maxLines: 9,
                validator: (value) => value!.trim().isEmpty ? '请粘贴摘录' : null,
              ),
            ],
            if (widget.canRecognize)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('识别扫描页和插图'),
                subtitle: const Text('将选中的资料图片发送到 AI 配置中的图片模型，每份最多 18 张。'),
                value: recognize,
                onChanged: (value) => setState(() => recognize = value),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (form.currentState!.validate()) {
            Navigator.pop(context, (
              title: title.text,
              chapter: chapter.text,
              text: text.text,
              recognize: recognize,
            ));
          }
        },
        child: const Text('保存资料'),
      ),
    ],
  );
}
