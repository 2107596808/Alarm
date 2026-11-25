import 'package:flutter/material.dart';

import 'answer.dart';
import 'question_media.dart';
import 'study.dart';

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: Color(0xffdfe7da)),
      borderRadius: BorderRadius.circular(17),
    ),
    child: Padding(padding: const EdgeInsets.all(17), child: child),
  );
}

class PlatformsPage extends StatelessWidget {
  const PlatformsPage({
    super.key,
    required this.store,
    required this.messages,
    required this.synced,
    required this.running,
    required this.ready,
    required this.onOpen,
    required this.onSync,
  });

  final StudyStore store;
  final Map<Site, String> messages;
  final Map<Site, DateTime> synced;
  final Set<Site> running;
  final bool ready;
  final Future<void> Function(Site) onOpen;
  final Future<void> Function(Site) onSync;

  Future<void> editAccount(BuildContext context, Site site) async {
    try {
      final account = await store.credentials(site);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) =>
            _AccountEditor(store: store, site: site, account: account),
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法读取系统凭据存储。')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('学习平台', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 14),
      for (final site in Site.values)
        Padding(
          padding: const EdgeInsets.only(bottom: 13),
          child: Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: const Color(0xffe9f1e1),
                      foregroundColor: const Color(0xff1d4539),
                      child: Icon(switch (site) {
                        Site.gdut => Icons.calendar_today_outlined,
                        Site.classviva => Icons.functions,
                        Site.chaoxing => Icons.menu_book_outlined,
                        Site.unipus => Icons.translate_rounded,
                      }),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            site.title,
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(site.subtitle),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 13),
                Text(
                  running.contains(site)
                      ? '正在读取原站…'
                      : messages[site] ??
                            (synced.containsKey(site) ? '已载入缓存' : '等待首次同步'),
                ),
                if (synced[site] case final DateTime last)
                  Text(
                    '上次同步 ${formatChina(last)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 11),
                Wrap(
                  spacing: 8,
                  runSpacing: 7,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: ready ? () => onOpen(site) : null,
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: const Text('登录 / 打开原站'),
                    ),
                    OutlinedButton.icon(
                      onPressed: ready
                          ? () => editAccount(context, site)
                          : null,
                      icon: const Icon(Icons.key_outlined, size: 16),
                      label: const Text('账号密码'),
                    ),
                    TextButton.icon(
                      onPressed: !ready || running.contains(site)
                          ? null
                          : () => onSync(site),
                      icon: const Icon(Icons.sync_rounded, size: 16),
                      label: const Text('同步'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class _AccountEditor extends StatefulWidget {
  const _AccountEditor({required this.store, required this.site, this.account});
  final StudyStore store;
  final Site site;
  final SiteCredentials? account;

  @override
  State<_AccountEditor> createState() => _AccountEditorState();
}

class _AccountEditorState extends State<_AccountEditor> {
  late final username = TextEditingController(
    text: widget.account?.username ?? '',
  );
  final password = TextEditingController();
  late bool remember = widget.account != null;
  late bool autoLogin = widget.account?.autoLogin ?? true;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    username.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final name = username.text.trim();
    final secret = password.text.isEmpty && name == widget.account?.username
        ? widget.account?.password ?? ''
        : password.text;
    if (remember && (name.isEmpty || secret.isEmpty)) {
      setState(() => error = '请填写账号和密码。');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.store.saveCredentials(
        widget.site,
        remember ? SiteCredentials(name, secret, autoLogin: autoLogin) : null,
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = '系统凭据保存失败。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${widget.site.title}账号'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: username,
              decoration: const InputDecoration(labelText: '账号'),
              autocorrect: false,
              enableSuggestions: false,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: password,
              decoration: InputDecoration(
                labelText: '密码',
                hintText: widget.account == null ? null : '留空保留已保存的密码',
              ),
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
            ),
            CheckboxListTile(
              value: remember,
              onChanged: busy
                  ? null
                  : (value) => setState(() => remember = value == true),
              contentPadding: EdgeInsets.zero,
              title: const Text('在此设备记住账号和密码'),
            ),
            SwitchListTile(
              value: autoLogin,
              onChanged: busy || !remember
                  ? null
                  : (value) => setState(() => autoLogin = value),
              contentPadding: EdgeInsets.zero,
              title: const Text('自动登录'),
              subtitle: const Text('登录失效时使用已保存的密码；验证码或二次验证需在原站完成。'),
            ),
            const Text('登录状态会在此设备恢复，也可用原站顶部的钥匙按钮手动填入账号。'),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: busy ? null : save, child: const Text('保存')),
    ],
  );
}

class AiPage extends StatefulWidget {
  const AiPage({super.key, required this.store});
  final StudyStore store;

  @override
  State<AiPage> createState() => _AiPageState();
}

class _AiPageState extends State<AiPage> {
  final address = TextEditingController();
  final model = TextEditingController();
  final secret = TextEditingController();
  final audioAddress = TextEditingController();
  final audioModel = TextEditingController();
  final audioSecret = TextEditingController();
  bool transcription = false;
  bool busy = true;
  bool testing = false;
  bool vision = false;
  ReasoningLevel? reasoning;
  String? message;
  bool invalid = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final settings = await widget.store.aiSettings();
      if (!mounted) return;
      address.text = settings?.baseUrl ?? '';
      model.text = settings?.model ?? '';
      secret.text = settings?.apiKey ?? '';
      vision = settings?.vision ?? false;
      reasoning = settings?.reasoning;
      final audio = settings?.transcription;
      transcription = audio != null;
      audioAddress.text = audio?.baseUrl ?? '';
      audioModel.text = audio?.model ?? 'gpt-4o-transcribe-diarize';
      audioSecret.text = audio?.apiKey ?? '';
    } catch (_) {
      invalid = true;
      message = '无法读取本机 AI 配置。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    address.dispose();
    model.dispose();
    secret.dispose();
    audioAddress.dispose();
    audioModel.dispose();
    audioSecret.dispose();
    super.dispose();
  }

  Future<void> save({bool clear = false}) async {
    final settings = clear ? null : _readSettings();
    if (!clear && settings == null) return;
    setState(() => busy = true);
    try {
      await widget.store.saveAi(settings);
      if (!mounted) return;
      if (clear) {
        address.clear();
        model.clear();
        secret.clear();
        vision = false;
        reasoning = null;
        transcription = false;
        audioAddress.clear();
        audioModel.text = 'gpt-4o-transcribe-diarize';
        audioSecret.clear();
      }
      invalid = false;
      message = clear ? '已清除 AI 配置。' : 'AI 配置已保存到本机。';
    } catch (_) {
      invalid = true;
      message = '系统凭据保存失败。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  AiSettings? _readSettings() {
    if (aiEndpoint(address.text) == null || model.text.trim().isEmpty) {
      setState(() {
        invalid = true;
        message = '请填写 HTTPS 服务地址和模型名称。';
      });
      return null;
    }
    final audioUrl = audioAddress.text.trim();
    final audioName = audioModel.text.trim();
    if (transcription &&
        (audioName.isEmpty ||
            transcriptionEndpoint(audioUrl.isEmpty ? address.text : audioUrl) ==
                null)) {
      setState(() {
        invalid = true;
        message = '请填写有效的转写地址和支持说话人分段的转写模型。';
      });
      return null;
    }
    return AiSettings(
      address.text.trim(),
      model.text.trim(),
      secret.text.trim(),
      vision: vision,
      reasoning: reasoning,
      transcription: transcription
          ? TranscriptionSettings(
              audioName,
              baseUrl: audioUrl,
              apiKey: audioSecret.text.trim(),
            )
          : null,
    );
  }

  Future<void> _testConnection() async {
    final settings = _readSettings();
    if (settings == null) return;
    setState(() {
      busy = true;
      testing = true;
      message = null;
    });
    try {
      await testAiConnection(settings);
      invalid = false;
      final outcome = [
        '连接和${settings.vision ? '图片识别' : '文字答题'}测试通过',
        if (settings.reasoning != null)
          'reasoning_effort=${settings.reasoning!.value}',
      ].join('，');
      message = '$outcome。';
    } on AiProblem catch (problem) {
      invalid = true;
      message = problem.message;
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          testing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 650),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('AI 配置', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 14),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '填写兼容 Chat Completions 的服务。点击「AI 填答」时，当前题目和相关课程资料摘录会发送到此地址。',
                ),
                const SizedBox(height: 18),
                TextField(
                  enabled: !busy,
                  controller: address,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: '服务地址',
                    hintText: 'https://api.example.com/v1',
                  ),
                ),
                const SizedBox(height: 13),
                TextField(
                  enabled: !busy,
                  controller: model,
                  decoration: const InputDecoration(labelText: '模型名称'),
                  autocorrect: false,
                  enableSuggestions: false,
                ),
                const SizedBox(height: 13),
                TextField(
                  enabled: !busy,
                  controller: secret,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'API Key',
                    helperText: '服务无需密钥时可留空',
                  ),
                  autocorrect: false,
                  enableSuggestions: false,
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('模型支持图片输入'),
                  subtitle: const Text('开启后，题图会随题目发给此服务。'),
                  value: vision,
                  onChanged: busy
                      ? null
                      : (enabled) => setState(() => vision = enabled),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Reasoning mode'),
                  subtitle: const Text(
                    'Send reasoning_effort. Choose a level supported by your model.',
                  ),
                  value: reasoning != null,
                  onChanged: busy
                      ? null
                      : (enabled) => setState(
                          () => reasoning = enabled
                              ? ReasoningLevel.medium
                              : null,
                        ),
                ),
                if (reasoning != null) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<ReasoningLevel>(
                    initialValue: reasoning,
                    decoration: const InputDecoration(
                      labelText: 'Reasoning effort',
                      helperText: 'minimal / low / medium / high / xhigh / max',
                    ),
                    items: [
                      for (final level in ReasoningLevel.values)
                        DropdownMenuItem(
                          value: level,
                          child: Text(
                            level.value,
                            style: const TextStyle(fontFamily: 'monospace'),
                          ),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => setState(() => reasoning = value),
                  ),
                ],
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('音视频转写'),
                  subtitle: const Text('题目没有字幕或字幕缺少说话人标记时，将音视频片段发送到配置的转写服务。'),
                  value: transcription,
                  onChanged: busy
                      ? null
                      : (enabled) => setState(() => transcription = enabled),
                ),
                if (transcription) ...[
                  TextField(
                    controller: audioModel,
                    enabled: !busy,
                    decoration: const InputDecoration(labelText: '转写模型'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: audioAddress,
                    onChanged: (_) => setState(() {}),
                    enabled: !busy,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: '独立转写服务地址（选填）',
                      helperText: '留空时使用上方服务地址及 API Key',
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (audioAddress.text.trim().isNotEmpty)
                    TextField(
                      controller: audioSecret,
                      enabled: !busy,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        labelText: '转写服务 API Key',
                      ),
                    ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: busy ? null : () => save(),
                      child: const Text('保存 AI 配置'),
                    ),
                    OutlinedButton(
                      onPressed: busy ? null : _testConnection,
                      child: Text(testing ? '测试中…' : '测试连接'),
                    ),
                    TextButton(
                      onPressed: busy ? null : () => save(clear: true),
                      child: const Text('清除配置'),
                    ),
                  ],
                ),
                if (message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 9),
                    child: Text(
                      message!,
                      style: TextStyle(
                        color: invalid
                            ? Theme.of(context).colorScheme.error
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
