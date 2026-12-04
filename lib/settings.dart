import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'ai_config.dart';
import 'answer.dart';
import 'backup_protection.dart';
import 'local_speech_panel.dart';
import 'question_media.dart';
import 'school_login.dart';
import 'school_session.dart';
import 'sites.dart';
import 'study.dart';
import 'study_ui.dart';
import 'transfer_selection.dart';

class PlatformsPage extends StatelessWidget {
  const PlatformsPage({
    super.key,
    required this.store,
    required this.session,
    required this.messages,
    required this.synced,
    required this.running,
    required this.ready,
    required this.courses,
    required this.selectedCourses,
    required this.onCoursesChanged,
    required this.onOpen,
    required this.onLogin,
    required this.onSync,
    this.onTools,
    this.onFullBackup,
    this.onPlatformBackup,
    this.onDiagnostics,
  });

  final StudyStore store;
  final SchoolSession? session;
  final Map<Site, String> messages;
  final Map<Site, DateTime> synced;
  final Set<Site> running;
  final bool ready;
  final Map<Site, List<String>> courses;
  final Map<Site, Set<String>> selectedCourses;
  final Future<void> Function(Site, Set<String>) onCoursesChanged;
  final Future<void> Function(Site) onOpen;
  final Future<void> Function(Site) onLogin;
  final Future<void> Function(Site) onSync;
  final Future<void> Function()? onTools;
  final Future<void> Function()? onFullBackup;
  final Future<void> Function()? onPlatformBackup;
  final VoidCallback? onDiagnostics;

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

  Future<void> _manageUnipusMicrophone(BuildContext context) async {
    try {
      final allowed = await store.unipusMicrophoneAllowed();
      if (!context.mounted) return;
      final revoke = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('U校园麦克风'),
          content: Text(
            allowed
                ? '已记住 U校园录音作答的麦克风授权。撤回后，下次录音会重新询问。'
                : '首次在 U校园录音练习中使用麦克风时，学习台会请求授权。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
            if (allowed)
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('撤回授权'),
              ),
          ],
        ),
      );
      if (revoke != true) return;
      await store.saveUnipusMicrophonePermission(false);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已撤回学习台的 U校园麦克风授权。')));
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('暂时无法读取或更新麦克风授权。')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      const gap = 16.0;
      final width = bounds.maxWidth >= 760
          ? (bounds.maxWidth - gap) / 2
          : bounds.maxWidth;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          SizedBox(
            width: bounds.maxWidth,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (onFullBackup != null)
                    FilledButton.icon(
                      onPressed: ready ? onFullBackup : null,
                      icon: const Icon(Icons.lock_outline),
                      label: const Text('全量备份与恢复'),
                    ),
                  if (onTools != null)
                    FilledButton.tonalIcon(
                      onPressed: ready ? onTools : null,
                      icon: const Icon(Icons.inventory_2_outlined),
                      label: const Text('数据与工具'),
                    ),
                  if (onDiagnostics != null)
                    OutlinedButton.icon(
                      onPressed: ready ? onDiagnostics : null,
                      icon: const Icon(Icons.monitor_heart_outlined),
                      label: const Text('同步诊断'),
                    ),
                  OutlinedButton.icon(
                    onPressed: ready ? onPlatformBackup : null,
                    icon: const Icon(Icons.backup_outlined),
                    label: const Text('平台账号与会话备份'),
                  ),
                ],
              ),
            ),
          ),
          for (final site in Site.values)
            SizedBox(width: width, child: _siteCard(context, site)),
        ],
      );
    },
  );

  String _courseLabel(Site site) {
    final selected = selectedCourses[site] ?? const <String>{};
    if (selected.isEmpty) return '同步全部课程';
    return '已选 ${selected.length} 门课程';
  }

  Future<void> _selectCourses(BuildContext context, Site site) async {
    final options = courses[site] ?? const <String>[];
    final selected = {...(selectedCourses[site] ?? options)};
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('选择${site.title}课程'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CheckboxListTile(
                    value: selected.length == options.length,
                    title: const Text('全部课程'),
                    subtitle: const Text('不限制同步课程'),
                    onChanged: (value) => setDialogState(() {
                      selected
                        ..clear()
                        ..addAll(value == true ? options : const <String>[]);
                    }),
                  ),
                  const Divider(),
                  for (final course in options)
                    CheckboxListTile(
                      value: selected.contains(course),
                      title: Text(course),
                      onChanged: (value) => setDialogState(() {
                        if (value == true) {
                          selected.add(course);
                        } else {
                          selected.remove(course);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(context, selected), child: const Text('保存')),
          ],
        ),
      ),
    );
    if (result != null) {
      await onCoursesChanged(
        site,
        result.length == options.length ? const <String>{} : result,
      );
    }
  }

  Widget _siteCard(BuildContext context, Site site) {
    final theme = Theme.of(context);
    final reading = running.contains(site);
    final lastSync = synced[site];
    final status = reading
        ? '正在读取原站…'
        : messages[site] ?? (lastSync == null ? '等待首次同步' : '已载入缓存');
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StudyIcon(switch (site) {
                Site.gdut => Icons.calendar_today_outlined,
                Site.classviva => Icons.functions_rounded,
                Site.chaoxing => Icons.menu_book_outlined,
                Site.unipus => Icons.translate_rounded,
              }),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      site.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      site.subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          InlineStatus(
            status,
            icon: reading ? Icons.sync_rounded : Icons.history_rounded,
          ),
          if (site != Site.gdut && courses[site]?.isNotEmpty == true) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: ready && !reading
                  ? () => _selectCourses(context, site)
                  : null,
              icon: const Icon(Icons.filter_alt_outlined, size: 17),
              label: Text(_courseLabel(site)),
            ),
          ],
          if (lastSync != null) ...[
            const SizedBox(height: 7),
            Text(
              '上次同步 ${formatChina(lastSync)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton.tonalIcon(
                onPressed: ready ? () => onLogin(site) : null,
                icon: const Icon(Icons.login_rounded, size: 17),
                label: const Text('登录'),
              ),
              OutlinedButton.icon(
                onPressed: ready ? () => editAccount(context, site) : null,
                icon: const Icon(Icons.key_outlined, size: 17),
                label: const Text('账号设置'),
              ),
              TextButton.icon(
                onPressed: !ready || reading ? null : () => onSync(site),
                icon: const Icon(Icons.sync_rounded, size: 17),
                label: const Text('同步'),
              ),
              TextButton.icon(
                onPressed: ready ? () => onOpen(site) : null,
                icon: const Icon(Icons.open_in_new_rounded, size: 17),
                label: const Text('打开原站'),
              ),
              if (site == Site.unipus)
                TextButton.icon(
                  onPressed: ready
                      ? () => _manageUnipusMicrophone(context)
                      : null,
                  icon: const Icon(Icons.mic_none_rounded, size: 17),
                  label: const Text('麦克风授权'),
                ),
            ],
          ),
        ],
      ),
    );
  }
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
  late var classvivaRoute =
      widget.account?.classvivaRoute ?? ClassvivaLoginRoute.automatic;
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
        remember
            ? SiteCredentials(
                name,
                secret,
                autoLogin: autoLogin,
                classvivaRoute: classvivaRoute,
              )
            : null,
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
    title: SectionHeading('${widget.site.title}账号', icon: Icons.key_outlined),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: username,
            decoration: const InputDecoration(labelText: '账号'),
            textInputAction: TextInputAction.next,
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
          const SizedBox(height: 8),
          CheckboxListTile(
            value: remember,
            onChanged: busy
                ? null
                : (value) => setState(() => remember = value == true),
            contentPadding: EdgeInsets.zero,
            title: const Text('在此设备记住账号和密码'),
          ),
          const Divider(height: 10),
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
          if (widget.site == Site.classviva) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<ClassvivaLoginRoute>(
              initialValue: classvivaRoute,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '登录入口'),
              items: [
                for (final route in ClassvivaLoginRoute.values)
                  DropdownMenuItem(value: route, child: Text(route.label)),
              ],
              onChanged: busy || !remember || !autoLogin
                  ? null
                  : (value) {
                      if (value != null) setState(() => classvivaRoute = value);
                    },
            ),
          ],
          const SizedBox(height: 12),
          const InlineStatus('登录状态和密码均只保存在此设备。', icon: Icons.lock_outline),
          if (error case final message?) ...[
            const SizedBox(height: 8),
            InlineStatus(message, error: true),
          ],
        ],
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
        child: InlineStatus(
          _message ?? '请完成平台要求的验证。',
          icon: Icons.verified_user_outlined,
        ),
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
    body: SafeArea(
      top: false,
      child: _verifying
          ? _verificationPage()
          : Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: 460,
                  child: Panel(
                    padding: const EdgeInsets.all(22),
                    child: _loading
                        ? const Center(
                            child: CircularProgressIndicator(
                              semanticsLabel: '正在读取账号',
                            ),
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SectionHeading(
                                _account?.username ?? '保存平台账号',
                                icon: Icons.account_circle_outlined,
                              ),
                              const SizedBox(height: 10),
                              const Text('学习台优先恢复会话，失效后使用保存的账号继续登录。'),
                              const SizedBox(height: 18),
                              FilledButton.icon(
                                onPressed: _busy ? null : _signIn,
                                icon: const Icon(Icons.login_rounded),
                                label: Text(_busy ? '正在登录…' : '自动登录'),
                              ),
                              const SizedBox(height: 8),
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
                              if (_message case final message?) ...[
                                const SizedBox(height: 10),
                                InlineStatus(message),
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

class AiPage extends StatefulWidget {
  const AiPage({super.key, required this.store});
  final StudyStore store;

  @override
  State<AiPage> createState() => _AiPageState();
}

enum _AiTransfer { answer, transcription, answerKey, transcriptionKey }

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
  TranscriptionMode audioMode = TranscriptionMode.remote;
  LocalSpeechModel localModel = LocalSpeechModel.tiny;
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
  AiSettings? _savedSettings;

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
      _savedSettings = settings;
      _fillSettings(settings);
    } catch (_) {
      invalid = true;
      message = '无法读取本机 AI 配置。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _fillSettings(
    AiSettings? settings, {
    bool answer = true,
    bool audioSection = true,
  }) {
    if (answer) {
      address.text = settings?.baseUrl ?? '';
      model.text = settings?.model ?? '';
      secret.text = settings?.apiKey ?? '';
      vision = settings?.vision ?? false;
      reasoning = settings?.reasoning;
    }
    if (!audioSection) return;
    final audio = settings?.transcription;
    transcription = audio != null;
    audioMode = audio?.mode ?? TranscriptionMode.remote;
    localModel = audio?.localModel ?? LocalSpeechModel.tiny;
    audioProvider = audio?.provider ?? TranscriptionProvider.compatible;
    final compatible = usingMimo ? null : audio;
    final mimo = usingMimo ? audio : null;
    audioAddress.text = compatible?.baseUrl ?? '';
    audioModel.text = compatible?.model ?? '';
    audioSecret.text = compatible?.apiKey ?? '';
    audioFormat = compatible?.format ?? TranscriptionFormat.json;
    audioAutoChunking = compatible?.autoChunking ?? false;
    mimoAddress.text = mimo == null || mimo.baseUrl.isEmpty
        ? mimoAsrDefaultUrl
        : mimo.baseUrl;
    mimoModel.text = mimo?.model ?? mimoAsrDefaultModel;
    mimoSecret.text = mimo?.apiKey ?? '';
    mimoLanguage = mimo?.mimoLanguage ?? MimoAsrLanguage.auto;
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
      _savedSettings = settings;
      if (clear) _fillSettings(null);
      invalid = false;
      message = clear ? '已清除 AI 配置。' : 'AI 配置已保存到本机。';
    } catch (_) {
      invalid = true;
      message = '系统凭据保存失败。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _importConfig() async {
    setState(() => busy = true);
    try {
      var bytes = await openAiConfig();
      if (bytes == null || !mounted) return;
      if (isProtectedBackup(bytes)) {
        final password = await askBackupPassword(context, creating: false);
        if (!mounted || password == null) return;
        bytes = await unlockBackup(bytes, password);
      }
      final document = AiConfigDocument.parse(bytes);
      if (!mounted) return;
      final selection = await _selectAiConfig(
        importing: true,
        answer: document.hasAnswer,
        audio: document.hasTranscription,
        audioEnabled: document.transcriptionEnabled,
        answerKey: document.hasAnswerKey,
        audioKey: document.hasTranscriptionKey,
      );
      if (!mounted || selection == null) return;
      final answer = selection.contains(_AiTransfer.answer);
      final audio = selection.contains(_AiTransfer.transcription);
      final settings = document.read(
        saved: _savedSettings,
        currentAnswerAddress: address.text,
        includeAnswer: answer,
        includeTranscription: audio,
        includeAnswerKey: selection.contains(_AiTransfer.answerKey),
        includeTranscriptionKey: selection.contains(
          _AiTransfer.transcriptionKey,
        ),
      );
      _fillSettings(settings, answer: answer, audioSection: audio);
      invalid = false;
      message = '已导入所选配置，未选项不变。核对后点击「保存 AI 配置」。';
    } on FormatException catch (problem) {
      invalid = true;
      message = problem.message;
    } catch (_) {
      invalid = true;
      message = '无法读取 AI 配置文件。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<List<_AiTransfer>?> _selectAiConfig({
    required bool importing,
    required bool answer,
    required bool audio,
    required bool audioEnabled,
    required bool answerKey,
    required bool audioKey,
  }) async => (await selectTransferItems(
    context,
    title: importing ? '选择要导入的 AI 配置' : '选择要导出的 AI 配置',
    action: importing ? '导入所选' : '继续导出',
    description: importing
        ? 'API Key 默认不导入；未选的设置不变。'
        : 'API Key 默认不导出；勾选任一密钥后需设置备份口令。',
    items: [
      if (answer)
        (
          value: _AiTransfer.answer,
          title: '答题模型',
          subtitle: '服务地址、模型、图片输入和思考模式',
        ),
      if (answer && answerKey)
        (
          value: _AiTransfer.answerKey,
          title: '答题 API Key',
          subtitle: '敏感数据，需单独勾选',
        ),
      if (audio)
        (
          value: _AiTransfer.transcription,
          title: '音视频转写',
          subtitle: audioEnabled ? '转写服务、模型及识别选项' : '保持转写关闭',
        ),
      if (audio && audioKey)
        (
          value: _AiTransfer.transcriptionKey,
          title: '独立转写 API Key',
          subtitle: '敏感数据，需单独勾选',
        ),
    ],
    sensitive: const {_AiTransfer.answerKey, _AiTransfer.transcriptionKey},
    requires: const {
      _AiTransfer.answerKey: _AiTransfer.answer,
      _AiTransfer.transcriptionKey: _AiTransfer.transcription,
    },
  ))?.items;

  Future<void> _exportConfig() async {
    setState(() => busy = true);
    try {
      final selection = await _selectAiConfig(
        importing: false,
        answer: address.text.trim().isNotEmpty || model.text.trim().isNotEmpty,
        audio: true,
        audioEnabled: transcription,
        answerKey: secret.text.trim().isNotEmpty,
        audioKey:
            transcription &&
            audioMode.usesRemote &&
            (usingMimo
                ? mimoSecret.text.trim().isNotEmpty
                : audioAddress.text.trim().isNotEmpty &&
                      audioSecret.text.trim().isNotEmpty),
      );
      if (!mounted || selection == null) return;
      final answer = selection.contains(_AiTransfer.answer);
      final audio = selection.contains(_AiTransfer.transcription);
      if (answer &&
          (aiEndpoint(address.text) == null || model.text.trim().isEmpty)) {
        throw const FormatException('请填写 HTTPS 服务地址和模型名称，或取消选择答题模型。');
      }
      final speech = audio && transcription
          ? _readAudioSettings(requireKey: false)
          : null;
      if (audio && transcription && speech == null) return;
      final includeAnswerKey = selection.contains(_AiTransfer.answerKey);
      final includeTranscriptionKey = selection.contains(
        _AiTransfer.transcriptionKey,
      );
      String? password;
      if (includeAnswerKey || includeTranscriptionKey) {
        password = await askBackupPassword(context, creating: true);
        if (!mounted || password == null) return;
      }
      final settings = AiSettings(
        address.text.trim(),
        model.text.trim(),
        secret.text.trim(),
        vision: vision,
        reasoning: reasoning,
        transcription: speech,
      );
      if (await exportAiConfig(
        settings,
        includeAnswer: answer,
        includeTranscription: audio,
        includeAnswerKey: includeAnswerKey,
        includeTranscriptionKey: includeTranscriptionKey,
        password: password,
      )) {
        invalid = false;
        message = 'AI 配置已导出。';
      }
    } on FormatException catch (problem) {
      invalid = true;
      message = problem.message;
    } catch (_) {
      invalid = true;
      message = '无法导出 AI 配置文件，请检查保存位置。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  AiSettings? _readSettings({bool requireAudioKey = true}) {
    final speechOnly =
        transcription &&
        address.text.trim().isEmpty &&
        model.text.trim().isEmpty &&
        secret.text.trim().isEmpty;
    if (!speechOnly &&
        (aiEndpoint(address.text) == null || model.text.trim().isEmpty)) {
      setState(() {
        invalid = true;
        message = '请填写 HTTPS 服务地址和模型名称。';
      });
      return null;
    }
    final audio = transcription
        ? _readAudioSettings(requireKey: requireAudioKey)
        : null;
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

  TranscriptionSettings? _readAudioSettings({bool requireKey = true}) {
    final url = (usingMimo ? mimoAddress : audioAddress).text.trim();
    final name = (usingMimo ? mimoModel : audioModel).text.trim();
    final key = (usingMimo ? mimoSecret : audioSecret).text.trim();
    final endpoint = transcriptionEndpoint(
      !usingMimo && url.isEmpty ? address.text : url,
      provider: audioProvider,
    );
    if (audioMode.usesRemote &&
        (name.isEmpty ||
            endpoint == null ||
            requireKey &&
                usingMimo &&
                endpoint.host == 'api.xiaomimimo.com' &&
                key.isEmpty)) {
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
      mode: audioMode,
      localModel: localModel,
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

  Future<void> _clearConfig() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除 AI 配置？'),
        content: const Text('会删除本机保存的服务地址、模型、API Key 和转写配置。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清除配置'),
          ),
        ],
      ),
    );
    if (confirmed == true) await save(clear: true);
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1040),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final modelSettings = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _connectionPanel(),
              const SizedBox(height: 16),
              _capabilitiesPanel(),
            ],
          );
          final audio = _audioPanel();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (bounds.maxWidth >= 800)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: modelSettings),
                    const SizedBox(width: 16),
                    Expanded(child: audio),
                  ],
                )
              else ...[
                modelSettings,
                const SizedBox(height: 16),
                audio,
              ],
              const SizedBox(height: 16),
              _actionsPanel(),
            ],
          );
        },
      ),
    ),
  );

  Widget _connectionPanel() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeading('答题模型', icon: Icons.hub_outlined),
        const SizedBox(height: 8),
        const Text('使用兼容 Chat Completions 的服务。AI 填答会向此服务发送题目和相关资料。'),
        const SizedBox(height: 16),
        TextField(
          enabled: !busy,
          controller: address,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: '服务地址',
            hintText: 'https://api.example.com/v1',
            prefixIcon: Icon(Icons.link_rounded),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          enabled: !busy,
          controller: model,
          decoration: const InputDecoration(labelText: '模型名称'),
          textInputAction: TextInputAction.next,
          autocorrect: false,
          enableSuggestions: false,
        ),
        const SizedBox(height: 12),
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
      ],
    ),
  );

  Widget _capabilitiesPanel() => Panel(
    child: Column(
      children: [
        const SectionHeading('模型能力', icon: Icons.tune_rounded),
        const SizedBox(height: 6),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('模型支持图片输入'),
          subtitle: const Text('允许发送题图、文档图片页或视频抽帧，支持识别扫描资料。'),
          value: vision,
          onChanged: busy
              ? null
              : (enabled) => setState(() => vision = enabled),
        ),
        const Divider(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Reasoning mode'),
          subtitle: const Text(
            'Send reasoning_effort with the selected level.',
          ),
          value: reasoning != null,
          onChanged: busy
              ? null
              : (enabled) => setState(
                  () => reasoning = enabled ? ReasoningLevel.medium : null,
                ),
        ),
        if (reasoning != null) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<ReasoningLevel>(
            initialValue: reasoning,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Reasoning effort'),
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
      ],
    ),
  );

  Widget _audioPanel() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeading('转写设置', icon: Icons.graphic_eq_rounded),
        const SizedBox(height: 6),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('音视频转写'),
          subtitle: const Text('优先读取原站字幕。无字幕时，可选择远程服务或本地模型识别音轨。'),
          value: transcription,
          onChanged: busy
              ? null
              : (enabled) => setState(() => transcription = enabled),
        ),
        if (transcription) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<TranscriptionMode>(
            key: ValueKey(audioMode),
            initialValue: audioMode,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '转写方式'),
            items: [
              for (final mode in TranscriptionMode.values)
                DropdownMenuItem(value: mode, child: Text(mode.label)),
            ],
            onChanged: busy
                ? null
                : (value) {
                    if (value != null) setState(() => audioMode = value);
                  },
          ),
          if (audioMode.usesLocal) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<LocalSpeechModel>(
              key: ValueKey(localModel),
              initialValue: localModel,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '本地转写模型'),
              items: [
                for (final model in LocalSpeechModel.values)
                  DropdownMenuItem(value: model, child: Text(model.label)),
              ],
              onChanged: busy
                  ? null
                  : (value) {
                      if (value != null) setState(() => localModel = value);
                    },
            ),
            const SizedBox(height: 8),
            LocalSpeechDownload(key: ValueKey(localModel), model: localModel),
            const SizedBox(height: 8),
            InlineStatus(
              audioMode == TranscriptionMode.local
                  ? '音轨在设备上识别，不上传到转写服务；使用远程 AI 答题时仍会发送转写文字。'
                  : '仅在限流、连接失败、超时或服务端故障时切换本地。密钥和配置错误会提示修正。',
            ),
          ],
          if (audioMode.usesRemote) ..._remoteAudioFields(),
        ],
      ],
    ),
  );

  List<Widget> _remoteAudioFields() => [
    const SizedBox(height: 12),
    DropdownButtonFormField<TranscriptionProvider>(
      key: const ValueKey('transcription-provider'),
      initialValue: audioProvider,
      isExpanded: true,
      decoration: const InputDecoration(labelText: '转写服务'),
      items: [
        for (final provider in TranscriptionProvider.values)
          DropdownMenuItem(
            value: provider,
            child: Text(provider.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: busy
          ? null
          : (value) {
              if (value != null) setState(() => audioProvider = value);
            },
    ),
    const SizedBox(height: 12),
    TextField(
      controller: usingMimo ? mimoModel : audioModel,
      enabled: !busy,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: '转写模型',
        hintText: usingMimo ? mimoAsrDefaultModel : '第三方服务的模型名称',
      ),
      autocorrect: false,
      enableSuggestions: false,
    ),
    const SizedBox(height: 12),
    TextField(
      controller: usingMimo ? mimoAddress : audioAddress,
      onChanged: usingMimo ? null : (_) => setState(() {}),
      enabled: !busy,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: usingMimo ? 'MiMo 服务地址' : '独立转写服务地址（选填）',
        hintText: usingMimo ? mimoAsrDefaultUrl : null,
        helperText: usingMimo
            ? '留空使用 MiMo 官方地址'
            : '填写 API 基础地址或 /audio/transcriptions 完整地址',
      ),
    ),
    const SizedBox(height: 12),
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
          helperText: usingMimo ? '填写小米平台的 API Key' : '独立服务使用此密钥，免认证可留空',
        ),
      )
    else
      const InlineStatus('转写复用答题模型的服务地址与 API Key。', icon: Icons.link_rounded),
    const SizedBox(height: 12),
    if (usingMimo)
      DropdownButtonFormField<MimoAsrLanguage>(
        initialValue: mimoLanguage,
        isExpanded: true,
        decoration: const InputDecoration(labelText: '识别语种'),
        items: [
          for (final language in MimoAsrLanguage.values)
            DropdownMenuItem(value: language, child: Text(language.label)),
        ],
        onChanged: busy
            ? null
            : (value) {
                if (value != null) setState(() => mimoLanguage = value);
              },
      )
    else ...[
      DropdownButtonFormField<TranscriptionFormat>(
        key: ValueKey(audioFormat),
        initialValue: audioFormat,
        isExpanded: true,
        decoration: const InputDecoration(labelText: '转写响应格式'),
        items: [
          for (final format in TranscriptionFormat.values)
            DropdownMenuItem(value: format, child: Text(format.value)),
        ],
        onChanged: busy
            ? null
            : (value) {
                if (value == null) return;
                setState(() {
                  audioFormat = value;
                  audioAutoChunking = value == TranscriptionFormat.diarizedJson;
                });
              },
      ),
      const SizedBox(height: 8),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('服务端自动分段'),
        subtitle: const Text('发送 chunking_strategy=auto。按转写服务要求开启。'),
        value: audioAutoChunking,
        onChanged: busy
            ? null
            : (enabled) => setState(() => audioAutoChunking = enabled),
      ),
    ],
  ];

  Widget _actionsPanel() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: busy ? null : () => save(),
              icon: const Icon(Icons.save_outlined, size: 18),
              label: const Text('保存 AI 配置'),
            ),
            OutlinedButton(
              onPressed: busy ? null : () => _testConnection(),
              child: const Text('测试连接'),
            ),
            if (transcription && audioMode.usesRemote)
              OutlinedButton(
                onPressed: busy ? null : () => _testConnection(audio: true),
                child: const Text('测试转写连接'),
              ),
            OutlinedButton.icon(
              onPressed: busy ? null : _importConfig,
              icon: const Icon(Icons.file_open_outlined, size: 18),
              label: const Text('导入配置'),
            ),
            OutlinedButton.icon(
              onPressed: busy ? null : _exportConfig,
              icon: const Icon(Icons.file_download_outlined, size: 18),
              label: const Text('导出配置'),
            ),
            TextButton(
              onPressed: busy ? null : _clearConfig,
              child: const Text('清除配置'),
            ),
          ],
        ),
        if (testing) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(minHeight: 3, semanticsLabel: '测试中…'),
        ],
        if (message case final status?) ...[
          const SizedBox(height: 12),
          InlineStatus(
            status,
            error: invalid,
            icon: invalid ? null : Icons.check_circle_outline,
          ),
        ],
      ],
    ),
  );
}
