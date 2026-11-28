import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'answer.dart';
import 'materials.dart';
import 'study.dart';
import 'study_ui.dart';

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
      final items = await widget.library.load(widget.courseId);
      if (mounted) setState(() => materials = items);
    } catch (problem) {
      if (mounted) {
        error = problem is MaterialProblem
            ? problem.message
            : '无法读取或保存资料，请检查文件后再试。';
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _addFile() async {
    XFile? file;
    try {
      file = await openFile(
        acceptedTypeGroups: const [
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
        ],
      );
    } catch (_) {
      if (mounted) setState(() => error = '无法打开系统文件选择器。');
      return;
    }
    if (file == null || !mounted) return;
    await _add(file);
  }

  Future<void> _add([XFile? file]) async {
    final ext = file?.name.split('.').last.toLowerCase();
    final settings = const {'pdf', 'docx', 'pptx'}.contains(ext)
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
      if (file != null && await file.length() > materialFileLimit) {
        throw const MaterialProblem('文件超过 32 MB，请按章节分开导入。');
      }
      final content = file == null
          ? MaterialContent(textExcerpts(selected.text), [])
          : await readMaterialFile(
              await file.readAsBytes(),
              ext!,
              imageLimit: selected.recognize ? 18 : 0,
              isCurrent: () => mounted,
            );
      final excerpts = [...content.excerpts];
      final issues = [?content.notice];
      if (settings != null) {
        for (final page in content.images) {
          if (!mounted) return;
          try {
            excerpts.addAll(await recognizeMaterialImage(settings, page));
          } on MaterialProblem catch (problem) {
            issues.add(problem.message);
          } catch (_) {
            issues.add('${page.location}识别失败。');
          }
        }
      }
      if (!mounted) return;
      if (excerpts.isEmpty && issues.isNotEmpty) {
        throw MaterialProblem(
          '${issues.join('。')}。${selected.recognize ? '可按章节分开导入。' : '可在导入时开启扫描页和插图识别。'}',
        );
      }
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
            constraints: const BoxConstraints(maxWidth: 700),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionHeading(
                        widget.courseTitle ?? '超星课程 ${widget.courseId}',
                        icon: Icons.menu_book_outlined,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '导入 PDF、DOCX、PPTX、UTF-8 TXT、Markdown 或粘贴摘录。AI 填答时会使用匹配的片段。',
                      ),
                      const SizedBox(height: 14),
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
                    materials.isEmpty) ...[
                  const SizedBox(height: 14),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (busy) ...[
                          const LinearProgressIndicator(minHeight: 3),
                          const SizedBox(height: 8),
                          const InlineStatus('正在准备课程资料…'),
                        ],
                        if (error case final problem?)
                          InlineStatus(problem, error: true),
                        if (notice case final result?) InlineStatus(result),
                        if (!busy && error == null && materials.isEmpty)
                          const InlineStatus('这门课程还没有资料。'),
                      ],
                    ),
                  ),
                ],
                if (materials.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Panel(
                    child: Column(
                      children: [
                        SectionHeading(
                          '${materials.length} 份资料',
                          icon: Icons.folder_outlined,
                        ),
                        const SizedBox(height: 8),
                        for (final (index, material) in materials.indexed) ...[
                          if (index > 0) const Divider(height: 1),
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 5,
                            ),
                            leading: const Icon(Icons.description_outlined),
                            title: Text(material.title),
                            subtitle: Text(
                              [
                                if (material.chapter.isNotEmpty)
                                  material.chapter,
                                '${material.excerpts.length} 个可检索片段',
                              ].join(' · '),
                            ),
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
  final XFile? file;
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
            const SizedBox(height: 10),
            TextFormField(
              controller: chapter,
              decoration: const InputDecoration(
                labelText: '对应章节（可选）',
                hintText: '例如 Unit 3 · Text B',
              ),
              maxLength: 120,
            ),
            if (widget.file == null) ...[
              const SizedBox(height: 10),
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
