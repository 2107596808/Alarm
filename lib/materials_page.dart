import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'materials.dart';

const _sampleTitle = '端午节补充阅读 · Smithsonian Magazine';
const _sampleChapter = 'Unit 3 · Holidays and Traditions · Text B';

class MaterialsPage extends StatefulWidget {
  const MaterialsPage({
    super.key,
    required this.library,
    required this.courseId,
    this.courseTitle,
  });

  final MaterialLibrary library;
  final String courseId;
  final String? courseTitle;

  @override
  State<MaterialsPage> createState() => _MaterialsPageState();
}

class _MaterialsPageState extends State<MaterialsPage> {
  List<CourseMaterial> materials = [];
  bool busy = false;
  String? error;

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
          XTypeGroup(label: '课程资料', extensions: ['pdf', 'txt', 'md']),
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
    final selected = await showDialog<_MaterialInput>(
      context: context,
      builder: (_) => _MaterialEditor(file: file),
    );
    if (!mounted || selected == null) return;
    await _update(() async {
      final List<MaterialExcerpt> excerpts;
      if (file == null) {
        excerpts = textExcerpts(selected.text);
      } else {
        if (await file.length() > materialFileLimit) {
          throw const MaterialProblem('文件超过 32 MB，请按章节分开导入。');
        }
        final bytes = await file.readAsBytes();
        final ext = file.name.split('.').last.toLowerCase();
        excerpts = switch (ext) {
          'pdf' => await pdfExcerpts(bytes),
          'txt' || 'md' => textExcerpts(utf8.decode(bytes)),
          _ => throw const MaterialProblem('请选择 PDF、UTF-8 TXT 或 Markdown 文件。'),
        };
      }
      await widget.library.add(
        widget.courseId,
        title: selected.title,
        chapter: selected.chapter,
        excerpts: excerpts,
      );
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
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  widget.courseTitle ?? '超星课程 ${widget.courseId}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                const Text(
                  '支持有文字层的 PDF、UTF-8 TXT、Markdown 和摘录。AI 填答时只发送匹配到的片段。',
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: busy ? null : _addFile,
                      icon: const Icon(Icons.upload_file),
                      label: const Text('导入文件'),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => _add(),
                      icon: const Icon(Icons.edit_note),
                      label: const Text('粘贴摘录'),
                    ),
                    if (canAddSample)
                      TextButton(
                        onPressed: busy ? null : _addSample,
                        child: const Text('添加第三单元补充阅读'),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                if (busy) const LinearProgressIndicator(),
                if (error != null) Text(error!),
                if (!busy && error == null && materials.isEmpty)
                  const Text('这门课程还没有资料。'),
                for (final material in materials)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.description_outlined),
                    title: Text(material.title),
                    subtitle: Text(
                      [
                        if (material.chapter.isNotEmpty) material.chapter,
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
            ),
          ),
        ),
      ),
    );
  }
}

typedef _MaterialInput = ({String title, String chapter, String text});

class _MaterialEditor extends StatefulWidget {
  const _MaterialEditor({this.file});
  final XFile? file;

  @override
  State<_MaterialEditor> createState() => _MaterialEditorState();
}

class _MaterialEditorState extends State<_MaterialEditor> {
  late final title = TextEditingController(text: widget.file?.name ?? '');
  final chapter = TextEditingController();
  final text = TextEditingController();
  final form = GlobalKey<FormState>();

  @override
  void dispose() {
    title.dispose();
    chapter.dispose();
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.file == null ? '粘贴课程摘录' : '导入课程资料'),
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
            ));
          }
        },
        child: const Text('保存资料'),
      ),
    ],
  );
}
