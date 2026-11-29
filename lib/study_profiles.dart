import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show AppExitType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'study.dart';
import 'study_ui.dart';

typedef StudyProfile = ({String id, String label});

class StudyProfiles {
  StudyProfiles(this.root, this.active, this.canSwitch);

  final Directory root;
  final String active;
  final bool canSwitch;
  static const primary = (id: '', label: '默认档案');
  static const limit = 12;
  static final _id = RegExp(r'^[0-9a-f]{24}$');
  static const _channel = MethodChannel('study_alarm/profiles');

  static Future<StudyProfiles> open() async {
    final directory = await getApplicationSupportDirectory();
    if (Platform.isAndroid) {
      final native = await _channel.invokeMapMethod<String, Object?>('current');
      final current = native?['id'];
      return StudyProfiles(
        directory,
        current is String && _id.hasMatch(current) ? current : '',
        native?['available'] == true,
      );
    }
    final file = File('${directory.path}/active-profile.txt');
    String? selected;
    if (await file.exists()) selected = (await file.readAsString()).trim();
    return StudyProfiles(
      directory,
      selected != null && _id.hasMatch(selected) ? selected : '',
      Platform.isWindows,
    );
  }

  static Future<StudyProfiles> background(String id) async =>
      StudyProfiles(await getApplicationSupportDirectory(), id, false);

  File get _index => File('${root.path}/profiles.json');

  Future<List<StudyProfile>> list() async {
    if (!await _index.exists()) return [primary];
    final value = jsonDecode(await _index.readAsString());
    if (value is! List || value.length >= limit) {
      throw const FormatException('无法读取档案目录。');
    }
    final used = <String>{};
    return [
      primary,
      for (final row in value)
        if (row case {'id': final String id, 'label': final String label}
            when _id.hasMatch(id) &&
                label.isNotEmpty &&
                label.length <= 48 &&
                used.add(id))
          (id: id, label: label)
        else
          throw const FormatException('无法读取档案目录。'),
    ];
  }

  StudyStore store(String id) {
    if (id.isEmpty) return StudyStore(supportDirectory: root);
    if (!_id.hasMatch(id)) throw const FormatException('无效的档案标识。');
    return StudyStore(
      supportDirectory: Directory('${root.path}/profiles/$id'),
      storageKeyPrefix: 'profile.$id.',
    );
  }

  Future<StudyProfile> create(String name, {bool imported = false}) async {
    final profiles = await list();
    if (profiles.length >= limit) {
      throw const FormatException('本机档案数已达上限（12 个）。');
    }
    var label = name.trim();
    if (label.isEmpty ||
        label.length > 48 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(label)) {
      throw const FormatException('请输入 1–48 个字符的档案名称。');
    }
    if (profiles.any((item) => item.label == label)) {
      if (!imported) throw const FormatException('已有同名档案。');
      final namePrefix = StringBuffer();
      for (final character in label.characters) {
        if (namePrefix.length + character.length > 36) break;
        namePrefix.write(character);
      }
      final base = namePrefix.toString();
      var order = 1;
      do {
        label = '$base（恢复 $order）';
        order++;
      } while (profiles.any((item) => item.label == label));
    }
    final random = Random.secure();
    final id = List.generate(
      12,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final created = (id: id, label: label);
    final temporary = File('${_index.path}.tmp');
    await root.create(recursive: true);
    await temporary.writeAsString(
      jsonEncode([
        for (final profile in [...profiles.skip(1), created])
          {'id': profile.id, 'label': profile.label},
      ]),
      flush: true,
    );
    await temporary.rename(_index.path);
    return created;
  }

  Future<void> select(String id) async {
    if (!canSwitch || !(await list()).any((profile) => profile.id == id)) {
      throw const FormatException('无法切换到此档案。');
    }
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('select', id);
    } else {
      final temporary = File('${root.path}/active-profile.tmp');
      await temporary.writeAsString(id, flush: true);
      await temporary.rename('${root.path}/active-profile.txt');
    }
  }

  Future<void> quitAndroid() => _channel.invokeMethod<void>('quit');
}

class StudyProfilesPage extends StatefulWidget {
  const StudyProfilesPage({super.key, required this.profiles});
  final StudyProfiles profiles;

  @override
  State<StudyProfilesPage> createState() => _StudyProfilesPageState();
}

class _StudyProfilesPageState extends State<StudyProfilesPage> {
  List<StudyProfile>? _list;
  String? _message;
  String? _next;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final list = await widget.profiles.list();
      if (mounted) setState(() => _list = list);
    } catch (_) {
      if (mounted) setState(() => _message = '无法读取本机档案。');
    }
  }

  Future<void> _create() async {
    final form = GlobalKey<FormState>();
    var name = '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('创建账号 / 学期档案'),
        content: Form(
          key: form,
          child: TextFormField(
            autofocus: true,
            maxLength: 48,
            decoration: const InputDecoration(labelText: '如：大一 · 下学期'),
            onChanged: (value) => name = value.trim(),
            validator: (_) => name.isEmpty ? '请输入名称' : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, name);
            },
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    await _operate(() async {
      await widget.profiles.create(result);
      await _refresh();
    });
  }

  Future<void> _operate(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (problem) {
      if (mounted) {
        setState(
          () => _message = problem is FormatException
              ? problem.message
              : '档案设置未保存。',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('账号与学期档案')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const InlineStatus('每个档案有独立的账号、登录会话、课表、作业和资料。可创建新学期档案，旧档案继续保留。'),
        if (!widget.profiles.canSwitch)
          const InlineStatus('此设备不支持隔离的 WebView 档案。Android 需要系统 9 或以上。'),
        if (_message case final message?) InlineStatus(message),
        for (final profile in _list ?? const <StudyProfile>[])
          ListTile(
            title: Text(profile.label),
            subtitle: Text(
              profile.id == widget.profiles.active ? '当前档案' : '独立档案',
            ),
            trailing: profile.id == _next ? const StudyTag('下次启动') : null,
            enabled: !_busy && widget.profiles.canSwitch,
            onTap: !_busy && widget.profiles.canSwitch
                ? () => _operate(() async {
                    await widget.profiles.select(profile.id);
                    if (mounted) {
                      setState(() {
                        _next = profile.id;
                        _message = '下次完整启动时使用「${profile.label}」。';
                      });
                    }
                  })
                : null,
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy || !widget.profiles.canSwitch ? null : _create,
          icon: const Icon(Icons.add),
          label: const Text('创建新档案'),
        ),
        if (_next != null)
          TextButton(
            onPressed: () async {
              if (Platform.isAndroid) {
                await _operate(widget.profiles.quitAndroid);
              } else {
                await ServicesBinding.instance.exitApplication(
                  AppExitType.cancelable,
                );
              }
            },
            child: const Text('退出，然后重新打开学习台'),
          ),
      ],
    ),
  );
}
