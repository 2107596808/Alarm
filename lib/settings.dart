import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'answer.dart';
import 'question_media.dart';
import 'school_login.dart';
import 'school_session.dart';
import 'sites.dart';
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
    required this.onLogin,
    required this.onSync,
  });

  final StudyStore store;
  final Map<Site, String> messages;
  final Map<Site, DateTime> synced;
  final Set<Site> running;
  final bool ready;
  final Future<void> Function(Site) onOpen;
  final Future<void> Function(Site) onLogin;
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
                      onPressed: ready ? () => onLogin(site) : null,
                      icon: const Icon(Icons.login, size: 16),
                      label: const Text('登录'),
                    ),
                    OutlinedButton.icon(
                      onPressed: ready
                          ? () => editAccount(context, site)
                          : null,
                      icon: const Icon(Icons.key_outlined, size: 16),
                      label: const Text('账号设置'),
                    ),
                    TextButton.icon(
                      onPressed: !ready || running.contains(site)
                          ? null
                          : () => onSync(site),
                      icon: const Icon(Icons.sync_rounded, size: 16),
                      label: const Text('同步'),
                    ),
                    TextButton.icon(
                      onPressed: ready ? () => onOpen(site) : null,
                      icon: const Icon(Icons.open_in_browser, size: 16),
                      label: const Text('打开原站'),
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
  const _AccountEditor({
    required this.store,
    required this.site,
    this.account,
    this.onSaved,
  });
  final StudyStore store;
  final Site site;
  final SiteCredentials? account;
  final VoidCallback? onSaved;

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
      widget.onSaved?.call();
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
              title: const Text('失效后自动续登'),
              subtitle: Text(
                widget.site == Site.unipus
                    ? '优先恢复本机会话。续登时使用已保存的账号密码，并勾选登录表单的常规协议。'
                    : '优先恢复本机会话。验证码或二次验证在应用内完成。',
              ),
            ),
            const Text('登录状态和密码均只保存在此设备。'),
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

class PlatformLoginPage extends StatefulWidget {
  const PlatformLoginPage({
    super.key,
    required this.site,
    required this.store,
    required this.login,
    this.session,
    this.verification,
  });

  final Site site;
  final StudyStore store;
  final SchoolLogin login;
  final SchoolSession? session;
  final ({Uri page, String message})? verification;

  @override
  State<PlatformLoginPage> createState() => _PlatformLoginPageState();
}

class _PlatformLoginPageState extends State<PlatformLoginPage> {
  SiteCredentials? _account;
  bool _loading = true;
  bool _busy = false;
  late bool _verifying = widget.verification != null;
  late String? _message = widget.verification?.message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final account = await widget.store.credentials(widget.site);
      if (mounted) setState(() => _account = account);
    } catch (_) {
      if (mounted) setState(() => _message = '无法读取本机凭据。');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _AccountEditor(
        store: widget.store,
        site: widget.site,
        account: _account,
        onSaved: _load,
      ),
    );
  }

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final result = await widget.login.ensure(widget.site, retry: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = result.message;
      _verifying = result.verification;
    });
    if (result.success) {
      await widget.session?.checkpoint(site: widget.site);
      if (mounted) Navigator.pop(context, true);
    }
  }

  Future<void> _verificationLoaded(
    InAppWebViewController browser,
    WebUri? url,
  ) async {
    final page = url?.uriValue;
    if (!mounted || !_verifying || page == null || !widget.site.permits(page)) {
      return;
    }
    try {
      if (isLoginUrl(widget.site, page)) {
        await widget.login.fill(widget.site, browser);
      } else if (await widget.login.finishVerification(
            widget.site,
            browser,
            page,
          ) &&
          mounted &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, true);
      }
    } catch (_) {
      if (mounted) setState(() => _message = '暂时无法确认登录，请完成验证后重试。');
    }
  }

  Widget _verificationPage() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Text(_message ?? '请完成平台要求的验证。'),
      ),
      Expanded(
        child: InAppWebView(
          webViewEnvironment:
              widget.session?.environment ?? widget.login.environment,
          initialUrlRequest: URLRequest(
            url: WebUri(switch (widget.verification?.page) {
              final page? when widget.site.permits(page) => '$page',
              _ => widget.site.entry,
            }),
          ),
          initialSettings: InAppWebViewSettings(
            userAgent: schoolUserAgent,
            allowFileAccess: false,
            allowContentAccess: false,
            saveFormData: false,
            supportMultipleWindows: true,
            useShouldOverrideUrlLoading: true,
            useShouldInterceptRequest: widget.login.interceptRequest != null,
            mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
          ),
          onLoadStop: _verificationLoaded,
          shouldInterceptRequest: widget.login.interceptRequest == null
              ? null
              : (_, request) => widget.login.interceptRequest!(request),
          shouldOverrideUrlLoading: (_, action) async =>
              action.isForMainFrame != true ||
                  action.request.url != null &&
                      widget.site.permits(action.request.url!)
              ? NavigationActionPolicy.ALLOW
              : NavigationActionPolicy.CANCEL,
          onCreateWindow: (browser, action) async {
            final url = action.request.url;
            if (url != null && widget.site.permits(url)) {
              await browser.loadUrl(urlRequest: URLRequest(url: url));
            }
            return false;
          },
          onPermissionRequest: (_, request) async => PermissionResponse(
            resources: request.resources,
            action: PermissionResponseAction.DENY,
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('${widget.site.title}登录')),
    body: _verifying
        ? _verificationPage()
        : Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Panel(
                child: _loading
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Icon(Icons.account_circle_outlined, size: 42),
                          const SizedBox(height: 12),
                          Text(
                            _account == null ? '保存平台账号' : _account!.username,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            '账号和密码只保存在此设备。学习台优先恢复会话，失效后使用保存的账号继续登录。',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 18),
                          FilledButton.icon(
                            onPressed: _busy ? null : _signIn,
                            icon: const Icon(Icons.login),
                            label: const Text('自动登录'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _edit,
                            icon: const Icon(Icons.key_outlined),
                            label: const Text('账号与自动登录'),
                          ),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => setState(() => _verifying = true),
                            child: const Text('应用内验证登录'),
                          ),
                          if (_message != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(
                                _message!,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ),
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
  final mimoAddress = TextEditingController(text: mimoAsrDefaultUrl);
  final mimoModel = TextEditingController(text: mimoAsrDefaultModel);
  final mimoSecret = TextEditingController();
  bool transcription = false;
  TranscriptionProvider audioProvider = TranscriptionProvider.compatible;
  MimoAsrLanguage mimoLanguage = MimoAsrLanguage.auto;
  TranscriptionFormat audioFormat = TranscriptionFormat.json;
  bool audioAutoChunking = false;
  bool busy = true;
  bool testing = false;
  bool vision = false;
  ReasoningLevel? reasoning;
  String? message;
  bool invalid = false;

  bool get usingMimo => audioProvider == TranscriptionProvider.mimo;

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
      if (audio != null) {
        audioProvider = audio.provider;
        if (usingMimo) {
          mimoAddress.text = audio.baseUrl.isEmpty
              ? mimoAsrDefaultUrl
              : audio.baseUrl;
          mimoModel.text = audio.model;
          mimoSecret.text = audio.apiKey;
          mimoLanguage = audio.mimoLanguage;
        } else {
          audioAddress.text = audio.baseUrl;
          audioModel.text = audio.model;
          audioSecret.text = audio.apiKey;
          audioFormat = audio.format;
          audioAutoChunking = audio.autoChunking;
        }
      }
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
    mimoAddress.dispose();
    mimoModel.dispose();
    mimoSecret.dispose();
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
        audioModel.clear();
        audioSecret.clear();
        mimoAddress.text = mimoAsrDefaultUrl;
        mimoModel.text = mimoAsrDefaultModel;
        mimoSecret.clear();
        audioProvider = TranscriptionProvider.compatible;
        mimoLanguage = MimoAsrLanguage.auto;
        audioFormat = TranscriptionFormat.json;
        audioAutoChunking = false;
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
    final audio = transcription ? _readAudioSettings() : null;
    if (transcription && audio == null) return null;
    return AiSettings(
      address.text.trim(),
      model.text.trim(),
      secret.text.trim(),
      vision: vision,
      reasoning: reasoning,
      transcription: audio,
    );
  }

  TranscriptionSettings? _readAudioSettings() {
    final url = (usingMimo ? mimoAddress : audioAddress).text.trim();
    final name = (usingMimo ? mimoModel : audioModel).text.trim();
    final key = (usingMimo ? mimoSecret : audioSecret).text.trim();
    final endpoint = transcriptionEndpoint(
      !usingMimo && url.isEmpty ? address.text : url,
      provider: audioProvider,
    );
    if (name.isEmpty ||
        endpoint == null ||
        usingMimo && endpoint.host == 'api.xiaomimimo.com' && key.isEmpty) {
      setState(() {
        invalid = true;
        message = name.isEmpty || endpoint == null
            ? '请填写有效的转写服务地址和模型名称。'
            : '请填写 Xiaomi MiMo 的转写服务 API Key。';
      });
      return null;
    }
    return TranscriptionSettings(
      name,
      baseUrl: url,
      apiKey: key,
      format: usingMimo ? TranscriptionFormat.json : audioFormat,
      autoChunking: !usingMimo && audioAutoChunking,
      provider: audioProvider,
      mimoLanguage: mimoLanguage,
    );
  }

  Future<void> _testConnection({bool audio = false}) async {
    final transcriptionSettings = audio ? _readAudioSettings() : null;
    final settings =
        !audio &&
            aiEndpoint(address.text) != null &&
            model.text.trim().isNotEmpty
        ? AiSettings(
            address.text.trim(),
            model.text.trim(),
            secret.text.trim(),
            vision: vision,
            reasoning: reasoning,
          )
        : null;
    if (audio ? transcriptionSettings == null : settings == null) {
      if (!audio) {
        setState(() {
          invalid = true;
          message = '请填写 HTTPS 服务地址和模型名称。';
        });
      }
      return;
    }
    setState(() {
      busy = true;
      testing = true;
      message = null;
    });
    try {
      if (transcriptionSettings != null) {
        await testTranscriptionConnection(
          transcriptionSettings,
          baseUrl: address.text,
          apiKey: secret.text.trim(),
        );
        final service =
            transcriptionSettings.provider == TranscriptionProvider.mimo
            ? transcriptionSettings.provider.label
            : transcriptionSettings.format.value;
        message = '转写服务已接受测试音频（$service）。';
      } else if (settings != null) {
        await testAiConnection(settings);
        final outcome = [
          '连接和${settings.vision ? '图片识别' : '文字答题'}测试通过',
          if (settings.reasoning != null)
            'reasoning_effort=${settings.reasoning!.value}',
        ].join('，');
        message = '$outcome。';
      }
      invalid = false;
    } on AiProblem catch (problem) {
      invalid = true;
      message = problem.message;
    } on TranscriptionProblem catch (problem) {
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
                  subtitle: const Text('允许发送题图、文档图片页和视频抽帧，也可识别导入的扫描资料。'),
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
                  subtitle: const Text(
                    '优先读取原站字幕。缺字幕时发送音轨；使用说话人分段格式时，也可补充分角色对白。',
                  ),
                  value: transcription,
                  onChanged: busy
                      ? null
                      : (enabled) => setState(() => transcription = enabled),
                ),
                if (transcription) ...[
                  DropdownButtonFormField<TranscriptionProvider>(
                    initialValue: audioProvider,
                    decoration: const InputDecoration(labelText: '转写服务'),
                    items: [
                      for (final provider in TranscriptionProvider.values)
                        DropdownMenuItem(
                          value: provider,
                          child: Text(provider.label),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => audioProvider = value);
                            }
                          },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: usingMimo ? mimoModel : audioModel,
                    enabled: !busy,
                    decoration: InputDecoration(
                      labelText: '转写模型',
                      hintText: usingMimo
                          ? mimoAsrDefaultModel
                          : '填写第三方服务提供的模型名称',
                    ),
                    autocorrect: false,
                    enableSuggestions: false,
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: usingMimo ? mimoAddress : audioAddress,
                    onChanged: usingMimo ? null : (_) => setState(() {}),
                    enabled: !busy,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      labelText: usingMimo ? 'MiMo 服务地址' : '独立转写服务地址（选填）',
                      hintText: usingMimo ? mimoAsrDefaultUrl : null,
                      helperText: usingMimo
                          ? '留空使用 MiMo 官方地址'
                          : '填写 API 基础地址或 /audio/transcriptions 完整地址',
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (usingMimo || audioAddress.text.trim().isNotEmpty)
                    TextField(
                      key: ValueKey(audioProvider),
                      controller: usingMimo ? mimoSecret : audioSecret,
                      enabled: !busy,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: usingMimo ? 'MiMo API Key' : '转写服务 API Key',
                        helperText: usingMimo
                            ? '填写小米平台的 API Key'
                            : '独立服务使用此密钥，免认证可留空',
                      ),
                    )
                  else
                    const Text('转写复用上方服务地址与 API Key。'),
                  const SizedBox(height: 8),
                  if (usingMimo)
                    DropdownButtonFormField<MimoAsrLanguage>(
                      initialValue: mimoLanguage,
                      decoration: const InputDecoration(labelText: '识别语种'),
                      items: [
                        for (final language in MimoAsrLanguage.values)
                          DropdownMenuItem(
                            value: language,
                            child: Text(language.label),
                          ),
                      ],
                      onChanged: busy
                          ? null
                          : (value) {
                              if (value != null) {
                                setState(() => mimoLanguage = value);
                              }
                            },
                    )
                  else ...[
                    DropdownButtonFormField<TranscriptionFormat>(
                      key: ValueKey(audioFormat),
                      initialValue: audioFormat,
                      decoration: const InputDecoration(labelText: '转写响应格式'),
                      items: [
                        for (final format in TranscriptionFormat.values)
                          DropdownMenuItem(
                            value: format,
                            child: Text(format.value),
                          ),
                      ],
                      onChanged: busy
                          ? null
                          : (value) {
                              if (value == null) return;
                              setState(() {
                                audioFormat = value;
                                audioAutoChunking =
                                    value == TranscriptionFormat.diarizedJson;
                              });
                            },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('服务端自动分段'),
                      subtitle: const Text(
                        '发送 chunking_strategy=auto。按转写服务要求开启。',
                      ),
                      value: audioAutoChunking,
                      onChanged: busy
                          ? null
                          : (enabled) =>
                                setState(() => audioAutoChunking = enabled),
                    ),
                  ],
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
                      onPressed: busy ? null : () => _testConnection(),
                      child: Text(testing ? '测试中…' : '测试连接'),
                    ),
                    if (transcription)
                      OutlinedButton(
                        onPressed: busy
                            ? null
                            : () => _testConnection(audio: true),
                        child: const Text('测试转写连接'),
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
