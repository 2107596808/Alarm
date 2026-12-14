import 'dart:async';
import 'dart:io' show PathAccessException, Platform, SocketException;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'android_background_sync.dart';
import 'ai_governance.dart';
import 'answer_bank.dart';
import 'app_update.dart';
import 'chaoxing.dart';
import 'chaoxing_quick_answer.dart';
import 'chaoxing_review.dart';
import 'gdut_api.dart';
import 'gdut_page.dart';
import 'gdut_task_controller.dart';
import 'historical_answer_bank_page.dart';
import 'school_browser.dart';
import 'school_session.dart';
import 'school_login.dart';
import 'settings.dart';
import 'sites.dart';
import 'study.dart';
import 'study_appearance.dart';
import 'study_profiles.dart';
import 'study_tools.dart';
import 'platform_backup_page.dart';
import 'study_ui.dart';
import 'sync_diagnostics.dart';
import 'system_reminders.dart';
import 'timetable.dart';
import 'unipus.dart';
import 'update_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) StudyStore.useWindowsCredentialStore();
  StudyProfiles? profiles;
  try {
    profiles = await StudyProfiles.open();
  } catch (_) {}
  AppearanceStore? appearanceStore;
  var appearance = const StudyAppearance();
  try {
    appearanceStore = await AppearanceStore.open();
    appearance = await appearanceStore.read();
  } catch (_) {}
  runApp(
    StudyApp(
      appearance: appearance,
      appearanceStore: appearanceStore,
      home: StudyHome(
        updater: AppUpdater.supported ? AppUpdater() : null,
        profiles: profiles,
        store: profiles?.store(profiles.active),
        systemServices: AppUpdater.supported,
      ),
    ),
  );
}

@pragma('vm:entry-point')
Future<void> studyBackgroundSync() => runAndroidBackgroundSync();

class StudyApp extends StatefulWidget {
  const StudyApp({
    super.key,
    this.home = const StudyHome(),
    this.appearance = const StudyAppearance(),
    this.appearanceStore,
  });

  final StudyHome home;
  final StudyAppearance appearance;
  final AppearanceStore? appearanceStore;

  @override
  State<StudyApp> createState() => _StudyAppState();
}

class _StudyAppState extends State<StudyApp> {
  late StudyAppearance _appearance = widget.appearance;

  Future<void> _changeAppearance(StudyAppearance appearance) async {
    await widget.appearanceStore?.write(appearance);
    if (mounted) setState(() => _appearance = appearance);
  }

  @override
  Widget build(BuildContext context) => AppearanceScope(
    value: _appearance,
    onChanged: _changeAppearance,
    child: MaterialApp(
      title: '学习台',
      debugShowCheckedModeBanner: false,
      themeMode: _appearance.mode,
      theme: studyTheme(palette: _appearance.palette),
      darkTheme: studyTheme(
        palette: _appearance.palette,
        brightness: Brightness.dark,
      ),
      builder: (context, child) {
        final colors = Theme.of(context).colorScheme;
        final overlay = colors.brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlay.copyWith(
            systemNavigationBarColor: colors.surfaceContainerLowest,
          ),
          child: child!,
        );
      },
      home: widget.home,
    ),
  );
}

enum Shelf {
  home('工作台', Icons.space_dashboard_outlined, Icons.space_dashboard_rounded),
  timetable('课表', Icons.calendar_view_week_outlined, Icons.calendar_view_week),
  work(
    '作业',
    Icons.fact_check_outlined,
    Icons.fact_check_rounded,
    title: '我的作业',
  ),
  catalog(
    '目录',
    Icons.folder_outlined,
    Icons.folder_open_rounded,
    title: '统一目录',
  ),
  platforms('平台', Icons.hub_outlined, Icons.hub_rounded, title: '学习平台'),
  ai('AI 配置', Icons.auto_awesome_outlined, Icons.auto_awesome_rounded);

  const Shelf(this.label, this.icon, this.selectedIcon, {String? title})
    : title = title ?? label;
  final String label;
  final String title;
  final IconData icon;
  final IconData selectedIcon;
}

enum _TaskFilter {
  all('全部'),
  pending('待完成'),
  active('进行中'),
  done('已完成'),
  expired('已过期');

  const _TaskFilter(this.label);
  final String label;
  bool matches(Work task, StudyData data, DateTime now) => switch (this) {
    all => true,
    pending => task.incomplete && !data.isExpired(task, now),
    active => task.state == WorkState.inProgress && !data.isExpired(task, now),
    done => task.state == WorkState.submitted,
    expired => task.incomplete && data.isExpired(task, now),
  };
}

enum WorkFilter {
  all('全部'),
  upcoming('待办'),
  near('临期'),
  pending('待完成'),
  below('未满分'),
  full('已满分');

  const WorkFilter(this.label);
  final String label;

  bool allows(Work work, StudyData data, DateTime now) => switch (this) {
    all => true,
    upcoming =>
      data.isDueSoon(work, now) ||
          (work.needsAttention &&
              !work.full &&
              (data.reminderDeadline(work, now)?.isAfter(now) ?? true)),
    near => data.isDueSoon(work, now),
    pending => work.incomplete && !data.isExpired(work, now),
    below => work.below,
    full => work.full,
  };
}

class StudyHome extends StatefulWidget {
  const StudyHome({
    super.key,
    this.store,
    this.updater,
    this.profiles,
    this.systemServices = false,
    this.siteClient = SiteHttp.new,
    this.unipusReader = const UnipusReader(),
    this.interceptBrowserRequest,
    this.syncTimeout = const Duration(minutes: 3),
    this.targetSyncTimeout = const Duration(seconds: 45),
  });

  final StudyStore? store;
  final AppUpdater? updater;
  final StudyProfiles? profiles;
  final bool systemServices;
  final SiteHttp Function(Site, ReadCookies, WriteCookies) siteClient;
  final UnipusReader unipusReader;
  final Duration syncTimeout;
  final Duration targetSyncTimeout;
  final Future<WebResourceResponse?> Function(WebResourceRequest)?
  interceptBrowserRequest;

  @override
  State<StudyHome> createState() => _StudyHomeState();
}

class _SiteRefresh {
  _SiteRefresh(this.target);

  final Work? target;
  final clock = Stopwatch()..start();
  late final Future<void> result;
  SiteHttp? client;
  bool cancelled = false;
  String stage = '读取原站数据';
  SyncOutcome outcome = SyncOutcome.success;
  String? failedStage;

  void fail(SyncOutcome reason) {
    if (outcome == SyncOutcome.success || reason == SyncOutcome.timeout) {
      outcome = reason;
      failedStage = stage;
    }
  }

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    client?.close();
  }
}

class _StudyHomeState extends State<StudyHome> with WidgetsBindingObserver {
  static const _freshFor = Duration(minutes: 5);
  static const _retryAfter = Duration(minutes: 2);
  late final store = widget.store ?? StudyStore();
  late final _reminders = SystemReminders(store);
  Timer? _backgroundRefresh;
  final inFlight = <Site, _SiteRefresh>{};
  final refreshQueued = <Site, Map<String?, Work?>>{};
  final lastFullAttempt = <Site, DateTime>{};
  final messages = <Site, String>{};
  final _syncRecords = <Site, SyncRecord>{};
  StudyData data = StudyData();
  SchoolSession? session;
  SchoolLogin? login;
  GdutTaskController? _gdutTasks;
  ChaoxingQuickAnswer? _quickAnswer;
  final _activityCourses = ValueNotifier(<String, ChaoxingActivityCourse>{});
  Shelf shelf = Shelf.home;
  WorkFilter filter = WorkFilter.all;
  final _todayAnchor = GlobalKey();
  Site? selectedSite;
  Site? _catalogSite;
  _TaskFilter _taskFilter = _TaskFilter.all;
  final _catalogSearch = TextEditingController();
  ({String directory, String unit, String title})? _catalogUnit;
  int? selectedWeek;
  bool ready = false;
  final syncPaused = <Site>{};
  String? startupError;
  String? lastOpenedChapter;
  Future<UpdateCheck?>? _startupUpdateCheck;
  bool _updateDialogOpen = false;
  bool _toolsOpen = false;

  Set<Site> get running => inFlight.keys.toSet();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.systemServices) {
      _reminders.listenForTimetable(_openCurrentTimetable);
    }
    unawaited(start());
    if (widget.updater != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_updateDialogOpen) unawaited(_checkUpdatesOnStartup());
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _catalogSearch.dispose();
    _backgroundRefresh?.cancel();
    _reminders.dispose();
    _gdutTasks?.dispose();
    _quickAnswer?.dispose();
    _activityCourses.dispose();
    for (final run in inFlight.values) {
      run.cancel();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      unawaited(session?.checkpoint().catchError((Object _) {}));
    }
    if (state == AppLifecycleState.resumed && ready) {
      if (widget.systemServices) unawaited(_reminders.refresh(data));
      unawaited(_refreshDue());
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    _quickAnswer?.stop();
    try {
      await session?.checkpoint();
    } catch (_) {}
    return AppExitResponse.exit;
  }

  Future<void> _checkUpdatesOnStartup() async {
    final check = () async {
      try {
        if (await store.autoCheckUpdates() && mounted) {
          return await widget.updater!.checkStatus();
        }
      } catch (_) {}
      return null;
    }();
    _startupUpdateCheck = check;
    final result = await check;
    _startupUpdateCheck = null;
    if (!mounted || _updateDialogOpen || result == null) return;
    if (result.available != null && result.error == null) {
      await _showUpdate(initialCheck: Future.value(result));
    }
  }

  Future<void> _showUpdate({Future<UpdateCheck?>? initialCheck}) async {
    if (_updateDialogOpen) return;
    final check = initialCheck ?? _startupUpdateCheck;
    _updateDialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => UpdateDialog(
          updater: widget.updater,
          store: store,
          initialCheck: check,
          beforeRestart: () async {
            _quickAnswer?.stop();
            await session?.checkpoint();
            if (ready) await store.save(data);
          },
        ),
      );
    } finally {
      _updateDialogOpen = false;
    }
  }

  Future<void> start() async {
    try {
      final snapshot = await store.open();
      if (!mounted) return;
      if (widget.systemServices) {
        try {
          if (await consumeAndroidBackgroundSync(snapshot)) {
            await store.save(snapshot);
          }
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() => data = snapshot);
      session = await SchoolSession.open(
        store.directory,
        store: store,
        allowDefaultWindowsProfile:
            widget.systemServices && store.storageKeyPrefix.isEmpty,
      );
      login = SchoolLogin(store, session: session);
      if (!mounted) return;
      setState(() => ready = true);
      unawaited(_refreshSystemReminders());
      await _refreshDue();
    } catch (error, stack) {
      debugPrint('StudyHome startup: ${error.runtimeType}\n$stack');
      if (mounted) {
        setState(() {
          startupError = error is SiteProblem
              ? error.message
              : '无法初始化本地资料或内嵌浏览器。';
        });
      }
    }
  }

  Future<void> _refreshDue() async {
    if (_toolsOpen) return;
    final now = DateTime.now();
    final count = data.notices.length;
    setState(() => data.checkDeadlines(now));
    if (count != data.notices.length) unawaited(persist());
    await Future.wait([
      for (final site in Site.values)
        if (!inFlight.containsKey(site) &&
            !syncPaused.contains(site) &&
            now.difference(data.synced[site] ?? DateTime(2000)) >= _freshFor &&
            now.difference(lastFullAttempt[site] ?? DateTime(2000)) >=
                _retryAfter)
          sync(site),
    ]);
  }

  Future<void> _refreshSystemReminders() async {
    if (!widget.systemServices) return;
    await _reminders.refresh(data);
    if (!mounted) return;
    _backgroundRefresh?.cancel();
    if (!AppUpdater.supported) return;
    try {
      final preferences = await _reminders.load();
      if (!mounted) return;
      await scheduleAndroidBackgroundSync(preferences.backgroundSync);
      if (preferences.backgroundSync && mounted) {
        _backgroundRefresh = Timer(const Duration(minutes: 15), () async {
          if (!mounted) return;
          await _refreshDue();
          if (mounted) unawaited(_refreshSystemReminders());
        });
      }
    } catch (_) {}
  }

  void _openCurrentTimetable() {
    if (!mounted) return;
    setState(() {
      shelf = Shelf.timetable;
      selectedWeek = data.timetable?.weekOn(DateTime.now());
    });
  }

  Future<void> _editTimetableNotifications() async {
    await editSystemReminders(context, _reminders);
    if (mounted) await _refreshSystemReminders();
  }

  Future<void> _showTimetableWidget() async {
    String? type;
    if (Platform.isAndroid) {
      type = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('添加到主屏幕'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'today'),
              child: const ListTile(
                leading: Icon(Icons.today_outlined),
                title: Text('今日课表'),
                subtitle: Text('按时间查看今天的课程和教室'),
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'next'),
              child: const ListTile(
                leading: Icon(Icons.schedule_outlined),
                title: Text('下一节课'),
                subtitle: Text('显示上课中或下一节的时间和教室'),
              ),
            ),
          ],
        ),
      );
      if (type == null || !mounted) return;
    }
    String? message;
    try {
      await _reminders.refresh(data);
      if (type == null) {
        await _reminders.showWindowsWidget();
      } else if (!await _reminders.addAndroidWidget(type)) {
        message = '请长按主屏幕，在小组件列表里找到「学习台」。';
      }
    } on PlatformException {
      message = '无法打开桌面小组件，请稍后重试。';
    }
    if (mounted && message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _changeSelectedCourses(Site site, Set<String> courses) async {
    if (!mounted || !ready) return;
    if (_quickAnswer?.course case final current?
        when site == Site.chaoxing &&
            courses.isNotEmpty &&
            !courseSelected(courses, current.title)) {
      _quickAnswer?.stop();
    }
    setState(() => data.setSelectedCourses(site, courses));
    await persist();
    if (inFlight.containsKey(site)) {
      _queueRefresh(site, null);
      return;
    }
    await sync(site);
  }

  Future<void> _changeNearDays(int days) async {
    if (!mounted || !ready) return;
    setState(() {
      data.nearDays = days;
      data.checkDeadlines(DateTime.now());
    });
    await persist();
  }

  Future<void> _showShelfFromSettings(Shelf target) async {
    if (!mounted) return;
    Navigator.of(context).pop();
    setState(() => shelf = target);
  }

  Future<void> _showHistoricalFromSettings() async {
    final works = <String, Work>{};
    for (final work in [...data.work.values, ...data.catalog.values]) {
      if (!supportsAnswerBank(work.site) ||
          work.url == null ||
          !work.site.permits(work.url!) ||
          !(work.full || work.state == WorkState.submitted) ||
          (work.site == Site.chaoxing
              ? chaoxingWorkQuizKey(work) == null
              : unipusTargetTask(work.url!) == null)) {
        continue;
      }
      works[work.key] = work;
    }
    if (works.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('当前没有可补录的已完成作业。')));
      }
      return;
    }
    Navigator.of(context).pop();
    await Future<void>.delayed(Duration.zero);
    if (mounted) await _openHistoricalAnswerBank(works.values.toList());
  }

  Future<void> _showSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SettingsPage(
          ready: ready,
          nearDays: data.nearDays,
          onNearDaysChanged: _changeNearDays,
          onReminders: () async {
            await editSystemReminders(context, _reminders);
            await _refreshSystemReminders();
          },
          onQuickAnswer: ready ? _showQuickAnswer : null,
          onPlatforms: () => _showShelfFromSettings(Shelf.platforms),
          onAi: () => _showShelfFromSettings(Shelf.ai),
          onAiGovernance: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => AiGovernancePage(store: store)),
          ),
          onAppearance: () => showAppearanceSettings(context),
          onUpdate: widget.updater == null ? null : () => _showUpdate(),
          onProfiles: widget.profiles == null
              ? null
              : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) =>
                        StudyProfilesPage(profiles: widget.profiles!),
                  ),
                ),
          onPlatformBackup: _showPlatformBackup,
          onHistoricalBank: _showHistoricalFromSettings,
          onDiagnostics: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => SyncDiagnosticsPage(
                data: data,
                records: Map.of(_syncRecords),
                retry: sync,
              ),
            ),
          ),
          onBackup: () => _showStudyTools(StudyToolsAction.backup),
          onCalendar: () => _showStudyTools(StudyToolsAction.calendar),
          onExtension: () => _showStudyTools(StudyToolsAction.extension),
          onTray: Platform.isWindows
              ? () => _showStudyTools(StudyToolsAction.tray)
              : null,
          onDataTools: _showStudyTools,
        ),
      ),
    );
  }

  Future<void> _showQuickAnswer() async {
    final school = session;
    if (!ready || !mounted || school == null || _toolsOpen) return;
    final monitor = _quickAnswer ??= ChaoxingQuickAnswer(
      session: school,
      interceptRequest: widget.interceptBrowserRequest,
      connect: (current) => widget.siteClient(
        Site.chaoxing,
        (url) => school.cookies(url, isCurrent: current),
        (url, cookies) => school.receive(url, cookies, isCurrent: current),
      ),
      onResult: (activity, outcome) {
        if (!mounted) return;
        final now = DateTime.now();
        setState(() {
          data.addNotices([
            Notice(
              'quick:${activity.key}:${now.microsecondsSinceEpoch}',
              '${activity.title} · $outcome',
              '超星自动抢答',
              now,
            ),
          ]);
        });
        unawaited(persist());
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('${activity.title} · $outcome')));
      },
    );
    final selected = data.coursesFor(Site.chaoxing);
    List<ChaoxingActivityCourse> courses() =>
        _activityCourses.value.values
            .where(
              (course) =>
                  selected.isEmpty || courseSelected(selected, course.title),
            )
            .toList()
          ..sort((left, right) => left.title.compareTo(right.title));
    final loading = courses().isEmpty;
    final directory = loading
        ? (inFlight[Site.chaoxing]?.result ?? sync(Site.chaoxing))
        : Future<void>.value();
    String? selectedClass;
    await showDialog<void>(
      context: context,
      builder: (context) => FutureBuilder<void>(
        future: directory,
        builder: (context, refresh) => ListenableBuilder(
          listenable: Listenable.merge([monitor, _activityCourses]),
          builder: (context, _) => StatefulBuilder(
            builder: (context, setDialogState) {
              final choices = courses();
              final active = monitor.until;
              final current = active == null
                  ? choices
                            .where(
                              (course) =>
                                  course.page.queryParameters['clazzid'] ==
                                  selectedClass,
                            )
                            .firstOrNull ??
                        choices.firstOrNull
                  : monitor.course;
              return AlertDialog(
                title: const Text('超星自动抢答'),
                scrollable: true,
                content: SizedBox(
                  width: 430,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      if (active == null && choices.isNotEmpty)
                        DropdownButtonFormField<String>(
                          initialValue:
                              current?.page.queryParameters['clazzid'],
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: '监测课程'),
                          items: [
                            for (final course in choices)
                              DropdownMenuItem(
                                value: course.page.queryParameters['clazzid'],
                                child: Text(
                                  course.title,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) =>
                              setDialogState(() => selectedClass = value),
                        ),
                      if (active != null)
                        Text(
                          '${current?.title ?? ''} · ${formatChina(active)} 结束',
                        ),
                      if (choices.isEmpty && active == null)
                        Text(
                          refresh.connectionState == ConnectionState.done
                              ? '没有读到课程任务入口。请确认超星已经登录并同步课程。'
                              : '正在同步超星课程…',
                        ),
                      const Text(
                        '开启后每 3 秒检查这门课，最多运行 90 分钟。请保持学习台运行。需要先输入答案的活动会提示手动处理。',
                      ),
                      Text(monitor.state),
                      if (monitor.latest case final latest?) Text(latest),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('关闭面板'),
                  ),
                  if (active != null)
                    FilledButton(
                      onPressed: monitor.stop,
                      child: const Text('停止'),
                    ),
                  if (active == null)
                    FilledButton(
                      onPressed: current == null || !monitor.canStart
                          ? null
                          : () => monitor.start(current),
                      child: const Text('开启自动抢答'),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> sync([Site? only, Work? target]) async {
    if (!mounted || !ready || _toolsOpen) return;
    final queue = only == null ? Site.values : [only];
    final operations = <Future<void>>[];
    setState(() {
      for (final site in queue) {
        if (syncPaused.contains(site)) continue;
        final run = inFlight.putIfAbsent(site, () {
          final run = _SiteRefresh(target);
          if (target == null) lastFullAttempt[site] = DateTime.now();
          run.result = refreshSite(site, run);
          return run;
        });
        operations.add(run.result);
      }
    });
    await Future.wait(operations);
  }

  Future<void> _showStudyTools([StudyToolsAction? action]) async {
    if (!ready || _toolsOpen) return;
    _toolsOpen = true;
    await _cancelSyncForTransfer();
    if (!mounted) return;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => StudyToolsPage(
            store: store,
            data: () => data,
            session: session,
            beforeRestore: _cancelSyncForTransfer,
            reminders: _reminders,
            refreshReminders: _refreshSystemReminders,
            profiles: widget.profiles,
            initialAction: action,
            onRestored: (snapshot) {
              if (!mounted) return;
              setState(() {
                data = snapshot;
                selectedWeek = null;
                messages.clear();
                _syncRecords.clear();
                lastFullAttempt.clear();
                login = SchoolLogin(store, session: session!);
              });
              unawaited(_refreshSystemReminders());
            },
          ),
        ),
      );
    } finally {
      _toolsOpen = false;
    }
  }

  Future<void> _cancelSyncForTransfer() async {
    _quickAnswer?.stop();
    final pending = inFlight.values.map((run) {
      run.cancel();
      return run.result;
    }).toList();
    await Future.wait(pending)
        .timeout(const Duration(seconds: 2), onTimeout: () => []);
  }

  Future<void> _showPlatformBackup() async {
    if (!ready || _toolsOpen) return;
    _toolsOpen = true;
    await _cancelSyncForTransfer();
    if (!mounted) return;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => PlatformBackupPage(
            store: store,
            session: session,
            beforeImport: _cancelSyncForTransfer,
          ),
        ),
      );
    } finally {
      _toolsOpen = false;
    }
  }

  Future<void> refreshSite(Site site, _SiteRefresh run) async {
    // Future.timeout returns as soon as the deadline fires while the source
    // future keeps running. Keep that source future attached to this run so
    // inFlight is not released early and a retry cannot overlap the stale
    // request. Cancellation closes the active client; the await below then
    // settles only after the old task has actually stopped.
    final task = syncSite(site, DateTime.now(), run);
    try {
      await task.timeout(
        run.target == null ? widget.syncTimeout : widget.targetSyncTimeout,
        onTimeout: () {
          if (run.cancelled) return task;
          run.fail(SyncOutcome.timeout);
          run.cancel();
          if (mounted) {
            setState(() {
              messages[site] = '${run.stage}超时，已保留已有记录。可立即重试。';
              data.checkDeadlines(DateTime.now(), site: site);
            });
            unawaited(persist());
          }
          return task;
        },
      );
    } finally {
      if (mounted && identical(inFlight[site], run)) {
        setState(() {
          run.clock.stop();
          _syncRecords[site] = SyncRecord(
            DateTime.now(),
            run.clock.elapsed,
            run.failedStage ?? run.stage,
            run.outcome,
            run.target != null,
          );
          inFlight.remove(site);
        });
        _resumeRefresh(site);
      }
    }
  }

  void _queueRefresh(Site site, Work? target) {
    final key = target == null
        ? null
        : chaoxingChapterKey(target) ?? target.key;
    (refreshQueued[site] ??= {})[key] = target;
  }

  void _resumeRefresh(Site site) {
    if (!mounted || syncPaused.contains(site) || inFlight.containsKey(site)) {
      return;
    }
    final queue = refreshQueued[site];
    if (queue == null) return;
    final next = queue.containsKey(null)
        ? MapEntry<String?, Work?>(null, queue[null])
        : queue.entries.first;
    queue.remove(next.key);
    if (queue.isEmpty) refreshQueued.remove(site);
    unawaited(sync(site, next.value));
  }

  Future<void> syncSite(Site site, DateTime now, _SiteRefresh run) async {
    SiteHttp connect() => run.client = widget.siteClient(
      site,
      (url) => session!.cookies(url, isCurrent: () => !run.cancelled),
      (url, cookies) async {
        if (!run.cancelled) {
          await session!.receive(url, cookies, isCurrent: () => !run.cancelled);
        }
      },
    );
    var client = connect();
    var added = 0;
    final target = run.target;
    final chapter = target == null ? null : chaoxingChapterKey(target);
    final selectedCourses = data.coursesFor(site);
    bool inScope(Work item) => chapter != null
        ? chaoxingChapterKey(item) == chapter
        : item.key == target?.key;
    final chapterResults = <String, Work>{};
    bool Function(Work)? updateScope;
    if (target != null) {
      updateScope = inScope;
    } else if (selectedCourses.isNotEmpty) {
      updateScope = (item) => courseSelected(selectedCourses, item.course);
    }
    try {
      Future<SiteSync> read() => switch (site) {
        Site.gdut => syncGdut(client),
        Site.classviva when target != null => syncClassvivaQuiz(client, target),
        Site.classviva => syncClassviva(
          client,
          selectedCourses: target == null ? selectedCourses : const {},
        ),
        Site.chaoxing when target != null => syncChaoxingChapter(
          client,
          target,
        ),
        Site.chaoxing => syncChaoxing(
          client,
          chapterPriority: _chapterPriority(now),
          selectedCourses: target == null ? selectedCourses : const {},
          onActivityCourse: (course) {
            if (!mounted || run.cancelled) return;
            final id = course.page.queryParameters['clazzid']!;
            final known = _activityCourses.value;
            if (known[id] != course) {
              _activityCourses.value = {...known, id: course};
            }
          },
          onActivities: (activities) {
            if (!mounted || run.cancelled) return;
            setState(() {
              final unread = data.unread.map((notice) => notice.id).toSet();
              data.updateClassroomActivities(activities, DateTime.now());
              added += data.unread
                  .where((notice) => !unread.contains(notice.id))
                  .length;
            });
            unawaited(persist());
          },
          onWork: (works) {
            if (!mounted || run.cancelled) return;
            final visible = selectedCourses.isEmpty
                ? works
                : works
                      .where(
                        (item) => courseSelected(selectedCourses, item.course),
                      )
                      .toList();
            chapterResults.addEntries(
              visible.map((item) => MapEntry(item.key, item)),
            );
            setState(() => data.mergeWork(visible));
          },
        ),
        Site.unipus => widget.unipusReader.read(
          session!.environment,
          now,
          cancelled: () => run.cancelled,
          target: target,
          selectedCourses: target == null ? selectedCourses : const {},
        ),
      };
      SiteSync result;
      try {
        result = await read();
      } on SiteProblem catch (problem) {
        if (!problem.login || run.cancelled) rethrow;
        client.close();
        run.stage = '自动续登';
        final restored = await login!.ensure(
          site,
          isCurrent: () => !run.cancelled,
        );
        if (run.cancelled) return;
        if (!restored.success) {
          throw SiteProblem(restored.message, login: true);
        }
        run.stage = '续登后读取原站数据';
        client = connect();
        result = await read();
      }
      if (!mounted || run.cancelled) return;
      login!.authenticated(site);
      if (target == null && site != Site.gdut) {
        data.availableCourses[site] = {
          ...result.courses.map(courseSelectionKey),
          for (final item in [...result.work, ...result.catalog])
            if (item.course.trim().isNotEmpty) courseSelectionKey(item.course),
        };
        if (selectedCourses.isNotEmpty) {
          final visibleWork = result.work
              .where((item) => courseSelected(selectedCourses, item.course))
              .toList();
          final visibleCatalog = result.catalog
              .where((item) => courseSelected(selectedCourses, item.course))
              .toList();
          result = SiteSync(
            timetable: result.timetable,
            work: visibleWork,
            catalog: visibleCatalog,
            failures: result.failures,
            workCount: visibleWork.where((item) => !item.stale).length,
            excludedWork: result.excludedWork,
          );
        }
      }
      setState(() {
        final before = data.notices.length;
        final emptyChapterResult =
            site == Site.chaoxing &&
            result.workCount == 0 &&
            data.work.values.any(
              (item) =>
                  item.site == site &&
                  (updateScope == null || updateScope(item)),
            );
        final emptyDirectoryResult =
            target == null &&
            site != Site.gdut &&
            result.courses.isEmpty &&
            [
              ...data.work.values,
              ...data.catalog.values,
            ].any((item) => item.site == site);
        final complete =
            result.failures == 0 &&
            !emptyChapterResult &&
            !emptyDirectoryResult;
        if (!complete) run.fail(SyncOutcome.partial);
        if (site == Site.gdut) {
          data.updateTimetable(result.timetable!, now);
        } else {
          data.updateWork(
            site,
            result.work,
            complete: complete,
            excluded: result.excludedWork,
            scope: updateScope,
          );
          if (site == Site.unipus) {
            data.updateCatalog(
              result.catalog,
              complete: target == null && complete,
              scope: updateScope,
            );
          }
        }
        if (target == null && complete) data.synced[site] = DateTime.now();
        added += data.notices.length - before;
        final count = switch (site) {
          Site.gdut => '${result.workCount} 周课表',
          Site.unipus => '${result.workCount} 个必修单元',
          _ => '${result.workCount} 项作业',
        };
        messages[site] = target != null && result.failures == 0
            ? (site == Site.chaoxing ? '已刷新当前章节' : '已刷新当前作业')
            : result.failures == 0
            ? '已同步 $count'
            : '已同步 $count · ${result.failures} 处读取失败';
      });
    } catch (error) {
      if (mounted && !run.cancelled) {
        run.fail(switch (error) {
          SiteProblem(login: true) => SyncOutcome.login,
          TimeoutException() => SyncOutcome.timeout,
          SocketException() => SyncOutcome.network,
          _ => SyncOutcome.unknown,
        });
        setState(() {
          if (site != Site.gdut) {
            data.updateWork(
              site,
              chapterResults.values,
              complete: false,
              scope: updateScope,
            );
          }
          messages[site] = switch (error) {
            SiteProblem() => error.message,
            TimeoutException() => '${run.stage}超时，已保留已有记录。可立即重试。',
            SocketException() => '连接原站失败，稍后可重试。',
            _ => '原站数据暂时无法读取。',
          };
        });
      }
    } finally {
      client.close();
      if (!run.cancelled) {
        try {
          run.stage = '保存登录状态';
          await session!
              .checkpoint(site: site, isCurrent: () => !run.cancelled)
              .timeout(const Duration(seconds: 10));
        } catch (_) {
          if (mounted && !run.cancelled) {
            run.fail(SyncOutcome.storage);
            setState(() {
              messages[site] = '${messages[site]} · 登录状态未保存';
            });
          }
        }
      }
    }
    if (!mounted || run.cancelled) return;
    setState(() {
      final before = data.notices.length;
      data.checkDeadlines(DateTime.now(), site: site);
      added += data.notices.length - before;
    });
    run.stage = '保存本地快照';
    await persist(
      onFailure: () {
        if (!mounted || run.cancelled) return;
        run.fail(SyncOutcome.storage);
        setState(() {
          messages[site] = '${messages[site]} · 本地快照未保存';
        });
      },
    );
    if (mounted && !run.cancelled && added > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('有 $added 条新提醒'),
          action: SnackBarAction(label: '查看', onPressed: showNotices),
        ),
      );
    }
  }

  Map<String, int> _chapterPriority(DateTime now) {
    final priority = <String, int>{?lastOpenedChapter: 1};
    for (final item in data.work.values) {
      final chapter = chaoxingChapterKey(item);
      if (chapter == null) continue;
      if (data.isDueSoon(item, now)) {
        priority[chapter] = 0;
      } else if (item.needsAttention && !item.full) {
        priority.putIfAbsent(chapter, () => 2);
      }
    }
    return priority;
  }

  Future<void> persist({VoidCallback? onFailure}) async {
    try {
      await store.save(data);
      if (mounted && widget.systemServices) unawaited(_reminders.refresh(data));
    } catch (error) {
      onFailure?.call();
      if (mounted) {
        final message = error is PathAccessException
            ? '本地快照保存失败。系统拒绝写入学习台数据目录。'
            : '本地快照保存失败。';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  Future<void> openSite(
    Site site, {
    Uri? page,
    String? courseTitle,
    String? chapterTitle,
    String? targetQuizKey,
    bool readPublishedAnswers = false,
    bool preferWorksheet = false,
    Work? refreshTarget,
  }) async {
    if (!ready || !mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final entry = page ?? Uri.parse(site.entry);
    if (!site.permits(entry) || !syncPaused.add(site)) return;
    if (inFlight[site] case final running?) {
      _queueRefresh(site, running.target);
      running.cancel();
    }
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SchoolBrowser(
            site: site,
            entry: entry,
            store: store,
            environment: session?.environment,
            session: session,
            login: login,
            interceptRequest: widget.interceptBrowserRequest,
            courseTitle: courseTitle,
            chapterTitle: chapterTitle,
            targetQuizKey: targetQuizKey,
            knownChaoxingQuizKeys: site == Site.chaoxing
                ? data.work.values.map(chaoxingWorkQuizKey).nonNulls.toSet()
                : const {},
            readPublishedAnswers: readPublishedAnswers,
            preferWorksheet: preferWorksheet,
          ),
        ),
      );
    } finally {
      syncPaused.remove(site);
      if (mounted) {
        _queueRefresh(site, refreshTarget);
        _resumeRefresh(site);
      }
    }
  }

  Future<void> _showPlatformLogin(Site site) async {
    final authenticated = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PlatformLoginPage(
          site: site,
          store: store,
          login: login!,
          session: session,
        ),
      ),
    );
    if (authenticated == true && mounted) {
      syncPaused.remove(site);
      await sync(site);
    }
  }

  Future<void> _showCourseSelection() async {
    final gdutSession = session;
    final gdutLogin = login;
    if (gdutSession == null || gdutLogin == null) return;
    final tasks = _gdutTasks ??= GdutTaskController(
      GdutClient(
        readCookies: (url) =>
            gdutSession.cookies(url, isCurrent: () => mounted),
        writeCookies: (url, cookies) =>
            gdutSession.receive(url, cookies, isCurrent: () => mounted),
      ),
    );
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => GdutPage(
          store: store,
          session: gdutSession,
          login: gdutLogin,
          tasks: tasks,
        ),
      ),
    );
  }

  Future<void> openWork(Work work, {bool readPublishedAnswers = false}) async {
    if (chaoxingChapterKey(work) case final chapter?) {
      lastOpenedChapter = chapter;
    }
    final resolved = data.work[work.key]?.url ?? work.url;
    if (work.site == Site.unipus && resolved != null) {
      final unit = unipusTargetUnit(resolved);
      if (unit != null) {
        setState(() {
          shelf = Shelf.catalog;
          _catalogSite = Site.unipus;
          final now = DateTime.now();
          _taskFilter =
              data.catalog.values.any(
                (task) =>
                    task.url?.path == resolved.path &&
                    task.url != null &&
                    unipusTaskUnit(task.url!) == unit &&
                    _TaskFilter.pending.matches(task, data, now),
              )
              ? _TaskFilter.pending
              : _TaskFilter.all;
          _catalogSearch.clear();
          _catalogUnit = (
            directory: resolved.path,
            unit: unit,
            title: work.title.split(' · 必修').first,
          );
        });
        return;
      }
    }
    final titles = work.course.split(' · ');
    await openSite(
      work.site,
      page: resolved,
      courseTitle: titles.first,
      chapterTitle: titles.skip(1).join(' · '),
      targetQuizKey:
          chaoxingWorkQuizKey(data.work[work.key] ?? work) ??
          chaoxingWorkQuizKey(work),
      readPublishedAnswers: readPublishedAnswers && resolved != null,
      preferWorksheet: !readPublishedAnswers && resolved != null,
      refreshTarget: resolved == null ? null : data.work[work.key] ?? work,
    );
  }

  Future<void> openCatalogWork(Work work) async {
    if (work.site != Site.unipus) {
      await openWork(work);
      return;
    }
    final current = data.catalog[work.key] ?? work;
    final page = current.url;
    if (page == null) return;
    final titles = current.course.split(' · ');
    final unit = unipusTaskUnit(page);
    final task = unipusTargetTask(page);
    final unitKey =
        task == null || unit == null || !current.id.endsWith(':$task')
        ? null
        : '${current.key.substring(0, current.key.length - task.length)}$unit';
    await openSite(
      Site.unipus,
      page: page,
      courseTitle: titles.first,
      chapterTitle: current.title,
      refreshTarget: data.work[unitKey],
      preferWorksheet: true,
    );
  }

  Future<void> _openHistoricalAnswerBank(List<Work> works) async {
    if (!ready || !mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final sites = works.map((work) => work.site).toSet();
    if (sites.isEmpty || sites.any(syncPaused.contains)) return;
    syncPaused.addAll(sites);
    for (final site in sites) {
      if (inFlight[site] case final running?) {
        _queueRefresh(site, running.target);
        running.cancel();
      }
    }
    final quizKeys = data.work.values.map(chaoxingWorkQuizKey).nonNulls.toSet();
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => HistoricalAnswerBankPage(
            works: works,
            reader: (work, accepted) => SchoolBrowser(
              site: work.site,
              entry: work.url!,
              store: store,
              environment: session?.environment,
              session: session,
              login: login,
              interceptRequest: widget.interceptBrowserRequest,
              courseTitle: work.course,
              chapterTitle: work.title,
              targetQuizKey: chaoxingWorkQuizKey(work),
              knownChaoxingQuizKeys: quizKeys,
              onHistoricalBankRead: accepted,
            ),
          ),
        ),
      );
    } finally {
      syncPaused.removeAll(sites);
      for (final site in sites) {
        _resumeRefresh(site);
      }
    }
  }

  Future<void> _editLocalDeadline(Work work, {required bool edit}) async {
    DateTime? due;
    if (edit) {
      final initial = chinaTime(data.localDeadline(work) ?? DateTime.now());
      final date = await showDatePicker(
        context: context,
        initialDate: DateTime(initial.year, initial.month, initial.day),
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
        helpText: '选择截止日期（北京时间）',
        cancelText: '取消',
        confirmText: '下一步',
      );
      if (date == null || !mounted) return;
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(initial),
        helpText: '选择截止时间（北京时间）',
        cancelText: '取消',
        confirmText: '保存',
      );
      if (time == null || !mounted) return;
      due = DateTime.utc(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ).subtract(const Duration(hours: 8));
    }
    setState(() => data.setLocalDeadline(work, due, DateTime.now()));
    await persist();
  }

  Future<void> showNotices() async {
    if (!mounted) return;
    final chosen = await showDialog<Notice>(
      context: context,
      builder: (context) => AlertDialog(
        title: const SectionHeading('提醒', icon: Icons.notifications_outlined),
        content: SizedBox(
          width: 540,
          child: data.notices.isEmpty
              ? const InlineStatus('暂无提醒', icon: Icons.notifications_none)
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 430),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: data.notices.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final notice = data.notices[index];
                      final read = data.read.contains(notice.id);
                      final activity = notice.activityPage != null;
                      final canOpen = activity || notice.workKey != null;
                      final colors = Theme.of(context).colorScheme;
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        leading: Icon(
                          activity
                              ? Icons.record_voice_over_outlined
                              : notice.workKey == null
                              ? Icons.event_note_outlined
                              : Icons.schedule_outlined,
                          color: read
                              ? colors.onSurfaceVariant
                              : colors.primary,
                        ),
                        title: Text(
                          notice.title,
                          style: TextStyle(
                            fontWeight: read
                                ? FontWeight.w400
                                : FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          activity
                              ? '${notice.detail} · 同步时进行中'
                              : notice.detail,
                        ),
                        trailing: canOpen
                            ? const Icon(Icons.chevron_right)
                            : null,
                        onTap: canOpen
                            ? () => Navigator.pop(context, notice)
                            : null,
                      );
                    },
                  ),
                ),
        ),
        actions: [
          if (data.unread.isNotEmpty)
            TextButton(
              onPressed: () {
                setState(
                  () =>
                      data.read.addAll(data.notices.map((notice) => notice.id)),
                );
                unawaited(persist());
                Navigator.pop(context);
              },
              child: const Text('全部已读'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (chosen != null && mounted) {
      setState(() => data.read.add(chosen.id));
      unawaited(persist());
      if (chosen.activityPage case final page?) {
        await openSite(Site.chaoxing, page: page);
        return;
      }
      if (chosen.id.startsWith('classroom:')) {
        // Notices saved before the activity page carried `fid` cannot be opened
        // as-is: the original page only reports a missing parameter. Reuse the
        // address found for the same class in the latest sync, and otherwise
        // open the course list so the tap still lands on something usable.
        final clazz = chosen.id.split(':').elementAtOrNull(1);
        await openSite(
          Site.chaoxing,
          page: clazz == null ? null : _activityCourses.value[clazz]?.page,
        );
        return;
      }
      final work = data.work[chosen.workKey];
      if (work != null && mounted) await openWork(work);
    }
  }

  List<Work> orderedWork(Iterable<Work> source, DateTime now) => source.toList()
    ..sort((left, right) {
      final leftDate = data.reminderDeadline(left, now)?.millisecondsSinceEpoch;
      final rightDate = data
          .reminderDeadline(right, now)
          ?.millisecondsSinceEpoch;
      if (leftDate == null && rightDate == null) {
        return left.title.compareTo(right.title);
      }
      if (leftDate == null) return 1;
      if (rightDate == null) return -1;
      final compared = leftDate.compareTo(rightDate);
      return compared == 0 ? left.title.compareTo(right.title) : compared;
    });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final desktop = bounds.maxWidth >= 850;
      final colors = Theme.of(context).colorScheme;
      return Scaffold(
        bottomNavigationBar: desktop
            ? null
            : DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: colors.outlineVariant)),
                ),
                position: DecorationPosition.foreground,
                child: NavigationBar(
                  height: 68,
                  selectedIndex: shelf.index,
                  onDestinationSelected: (index) =>
                      setState(() => shelf = Shelf.values[index]),
                  destinations: [
                    for (final page in Shelf.values)
                      NavigationDestination(
                        icon: Icon(page.icon),
                        label: page.label,
                        tooltip: page.title,
                      ),
                  ],
                ),
              ),
        body: SafeArea(
          bottom: desktop,
          child: Row(
            children: [
              if (desktop) sidebar(),
              Expanded(
                child: Column(
                  children: [
                    topBar(desktop),
                    if (running.isNotEmpty || !ready && startupError == null)
                      const LinearProgressIndicator(
                        minHeight: 2,
                        semanticsLabel: '正在同步',
                      )
                    else
                      const Divider(height: 2),
                    if (startupError != null)
                      Padding(
                        padding: const EdgeInsets.all(StudySpace.md),
                        child: Row(
                          children: [
                            Expanded(
                              child: InlineStatus(startupError!, error: true),
                            ),
                            const SizedBox(width: StudySpace.sm),
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  startupError = null;
                                  ready = false;
                                });
                                unawaited(start());
                              },
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, content) {
                          final calendar = data.timetable;
                          if (shelf == Shelf.timetable &&
                              calendar != null &&
                              calendar.weeks.isNotEmpty) {
                            return TimetablePage(
                              timetable: calendar,
                              selectedWeek: selectedWeek,
                              onWeekChanged: (week) =>
                                  setState(() => selectedWeek = week),
                              now: DateTime.now(),
                              desktop: desktop,
                              onNotifications: widget.systemServices
                                  ? _editTimetableNotifications
                                  : null,
                              onDesktopWidget: widget.systemServices
                                  ? _showTimetableWidget
                                  : null,
                            );
                          }
                          final wideContent =
                              desktop && content.maxWidth >= 860;
                          return SingleChildScrollView(
                            key: PageStorageKey(shelf),
                            padding: EdgeInsets.fromLTRB(
                              desktop ? 34 : StudySpace.lg,
                              desktop ? 28 : StudySpace.lg,
                              desktop ? 34 : StudySpace.lg,
                              28,
                            ),
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: StudyWidth.wide,
                                ),
                                child: switch (shelf) {
                                  Shelf.home => overview(wideContent),
                                  Shelf.timetable => emptyTimetable(),
                                  Shelf.work => workList(),
                                  Shelf.catalog => unifiedCatalog(),
                                  Shelf.platforms => PlatformsPage(
                                    store: store,
                                    session: session,
                                    messages: messages,
                                    synced: data.synced,
                                    running: running,
                                    ready: ready,
                                    onOpen: openSite,
                                    onLogin: _showPlatformLogin,
                                    onSync: sync,
                                    courses: {
                                      for (final site in Site.values)
                                        site: data.courseOptions(site),
                                    },
                                    selectedCourses: {
                                      for (final site in Site.values)
                                        site: data.coursesFor(site),
                                    },
                                    onCoursesChanged: _changeSelectedCourses,
                                    onCourseSelection: _showCourseSelection,
                                  ),
                                  Shelf.ai => AiPage(store: store),
                                },
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget sidebar() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SizedBox(
      width: 208,
      child: Material(
        color: colors.surfaceContainerLowest,
        shape: Border(right: BorderSide(color: colors.outlineVariant)),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 18),
              child: Row(
                children: [
                  const StudyIcon(Icons.school_outlined),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      '学习台',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            const SizedBox(height: StudySpace.md),
            for (final page in Shelf.values)
              Padding(
                padding: const EdgeInsets.only(bottom: StudySpace.xs),
                child: ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(StudyRadius.control),
                  ),
                  minTileHeight: 48,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 13),
                  horizontalTitleGap: 12,
                  leading: Icon(
                    shelf == page ? page.selectedIcon : page.icon,
                    size: 21,
                  ),
                  title: Text(
                    page.label,
                    style: TextStyle(
                      fontWeight: shelf == page
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                  selected: shelf == page,
                  selectedTileColor: colors.primaryContainer,
                  selectedColor: colors.onPrimaryContainer,
                  textColor: colors.onSurfaceVariant,
                  mouseCursor: SystemMouseCursors.click,
                  onTap: () => setState(() => shelf = page),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget topBar(bool desktop) {
    final theme = Theme.of(context);
    final unread = data.unread.length;
    return Material(
      color: theme.colorScheme.surfaceContainerLowest,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: desktop ? 34 : StudySpace.md,
          vertical: desktop ? StudySpace.md : StudySpace.sm,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                shelf.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (shelf == Shelf.work)
              IconButton(
                tooltip: '定位到今天',
                icon: const Icon(Icons.today_outlined),
                onPressed: _scrollToToday,
              ),
            IconButton(
              tooltip: '设置',
              icon: const Icon(Icons.settings_outlined),
              onPressed: _showSettings,
            ),
            const AppearanceButton(),
            if (widget.updater != null)
              IconButton(
                tooltip: '检查更新',
                icon: const Icon(Icons.system_update_alt_rounded),
                onPressed: _showUpdate,
              ),
            IconButton(
              onPressed: showNotices,
              tooltip: '提醒',
              icon: Badge.count(
                isLabelVisible: unread > 0,
                count: unread,
                backgroundColor: theme.colorScheme.primary,
                child: const Icon(Icons.notifications_none_rounded),
              ),
            ),
            SizedBox(width: desktop ? StudySpace.md : StudySpace.xs),
            if (desktop)
              FilledButton.icon(
                onPressed: ready && running.isEmpty ? () => sync() : null,
                icon: const Icon(Icons.sync_rounded, size: 18),
                label: Text(running.isEmpty ? '同步全部' : '正在同步'),
              )
            else
              IconButton.filledTonal(
                onPressed: ready && running.isEmpty ? () => sync() : null,
                tooltip: '同步全部',
                icon: const Icon(Icons.sync_rounded),
              ),
          ],
        ),
      ),
    );
  }

  Widget overview(bool wide) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final time = chinaTime(now);
    final today = time.toIso8601String().substring(0, 10);
    final calendar = data.timetable;
    final lessons =
        calendar?.weeks.values
            .expand((week) => week.lessons)
            .where((lesson) => lesson.date == today)
            .toList() ??
        [];
    final upcoming = orderedWork(
      data.work.values.where(
        (item) => WorkFilter.upcoming.allows(item, data, now),
      ),
      now,
    );
    final near = upcoming.where((item) => data.isDueSoon(item, now)).length;
    final date =
        '${time.year}年${time.month}月${time.day}日 · '
        '星期${const ['一', '二', '三', '四', '五', '六', '日'][time.weekday - 1]}';

    void openToday() => setState(() {
      selectedWeek = calendar?.weekOn(now);
      shelf = Shelf.timetable;
    });
    void openTasks(WorkFilter selected) => setState(() {
      selectedSite = null;
      filter = selected;
      shelf = Shelf.work;
    });

    final day = section('今日课表', Icons.calendar_today_outlined, [
      if (lessons.isEmpty)
        empty(
          calendar == null ? '登录广工教务后显示今日课程。' : '今天没有已同步的课程。',
          icon: Icons.event_busy_outlined,
        )
      else
        ...lessons.map(lessonTile),
    ], action: TextButton(onPressed: openToday, child: const Text('查看课表')));
    final tasks = section(
      '作业待办',
      Icons.checklist_rounded,
      upcoming.isEmpty
          ? [empty('暂无待办作业。', icon: Icons.task_alt_outlined)]
          : upcoming.take(5).map(workTile).toList(),
      action: TextButton(
        onPressed: () => openTasks(WorkFilter.upcoming),
        child: const Text('查看待办'),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          padding: EdgeInsets.all(wide ? StudySpace.xl : StudySpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                date,
                style:
                    (wide
                            ? theme.textTheme.headlineSmall
                            : theme.textTheme.titleLarge)
                        ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: StudySpace.lg),
              LayoutBuilder(
                builder: (context, bounds) {
                  const gap = StudySpace.sm;
                  final labelSize = MediaQuery.textScalerOf(context).scale(14);
                  final width =
                      bounds.maxWidth >= (labelSize * 4 + 28) * 3 + gap * 2
                      ? (bounds.maxWidth - gap * 2) / 3
                      : bounds.maxWidth;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      SizedBox(
                        width: width,
                        child: overviewCount(
                          lessons.length,
                          '节课',
                          Icons.calendar_today_outlined,
                          openToday,
                        ),
                      ),
                      SizedBox(
                        width: width,
                        child: overviewCount(
                          upcoming.length,
                          '项待办',
                          Icons.checklist_rounded,
                          () => openTasks(WorkFilter.upcoming),
                        ),
                      ),
                      SizedBox(
                        width: width,
                        child: overviewCount(
                          near,
                          '项临期',
                          Icons.alarm_rounded,
                          () => openTasks(WorkFilter.near),
                          urgent: near > 0,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: StudySpace.lg),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: day),
              const SizedBox(width: StudySpace.lg),
              Expanded(child: tasks),
            ],
          )
        else ...[
          day,
          const SizedBox(height: StudySpace.md),
          tasks,
        ],
        if (data.synced.length < Site.values.length && running.isEmpty) ...[
          const SizedBox(height: StudySpace.lg),
          section(
            '平台同步',
            Icons.hub_outlined,
            [
              for (final site in Site.values.where(
                (site) => !data.synced.containsKey(site),
              ))
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: StudySpace.xs,
                  ),
                  title: Text(site.title),
                  subtitle: Text(messages[site] ?? '等待首次同步'),
                  trailing: const Icon(Icons.chevron_right, size: 18),
                  onTap: ready
                      ? () => messages[site]?.contains('登录') == true
                            ? _showPlatformLogin(site)
                            : sync(site)
                      : null,
                ),
            ],
            action: TextButton(
              onPressed: () => setState(() => shelf = Shelf.platforms),
              child: const Text('查看平台'),
            ),
          ),
        ],
      ],
    );
  }

  Widget overviewCount(
    int count,
    String label,
    IconData icon,
    VoidCallback onTap, {
    bool urgent = false,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final warning = studyWarningColors(colors.brightness);
    final foreground = urgent ? warning.foreground : colors.primary;
    return Material(
      color: urgent ? warning.background : colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(StudyRadius.control),
      child: InkWell(
        borderRadius: BorderRadius.circular(StudyRadius.control),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: StudySpace.md,
            vertical: 13,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: foreground, size: 19),
              const SizedBox(height: StudySpace.sm),
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '$count',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(label, style: TextStyle(color: foreground)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget emptyTimetable() =>
      section('广工教务', Icons.calendar_view_week_outlined, [
        empty('连接广工教务，读取本周及接下来三周的安排。', icon: Icons.school_outlined),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonal(
            onPressed: ready ? () => openSite(Site.gdut) : null,
            child: const Text('打开广工教务'),
          ),
        ),
      ]);

  void _scrollToToday() {
    setState(() {}); // Refresh the marker if the page stayed open overnight.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || shelf != Shelf.work) return;
      final target = _todayAnchor.currentContext;
      if (target == null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('当前列表没有可定位的截止日期。')));
        return;
      }
      Scrollable.ensureVisible(
        target,
        alignment: 0.18,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Widget workList() {
    final now = DateTime.now();
    final tasks = orderedWork(
      data.work.values.where(
        (item) =>
            (selectedSite == null || item.site == selectedSite) &&
            filter.allows(item, data, now),
      ),
      now,
    );
    final today = chinaTime(now);
    final start = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).subtract(const Duration(hours: 8));
    final dated = tasks
        .takeWhile((task) => data.reminderDeadline(task, now) != null)
        .length;
    final boundary = tasks.takeWhile((task) {
      final due = data.reminderDeadline(task, now);
      if (due == null) return false;
      // Date-only chapter hints expire at the following midnight.
      final hint = task.site == Site.chaoxing && task.due == null;
      return due.isBefore(start) || hint && due.isAtSameMomentAs(start);
    }).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          padding: const EdgeInsets.symmetric(
            horizontal: StudySpace.md,
            vertical: StudySpace.md,
          ),
          child: Wrap(
            spacing: StudySpace.sm,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final value in WorkFilter.values)
                ChoiceChip(
                  label: Text(value.label),
                  selected: filter == value,
                  onSelected: (_) => setState(() => filter = value),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<Site?>(
                    value: selectedSite,
                    items: [
                      const DropdownMenuItem(value: null, child: Text('全部平台')),
                      for (final site in Site.values.where(
                        (site) => site != Site.gdut,
                      ))
                        DropdownMenuItem(value: site, child: Text(site.title)),
                    ],
                    onChanged: (value) => setState(() => selectedSite = value),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: StudySpace.lg),
        section(
          '${tasks.length} 项作业',
          Icons.fact_check_outlined,
          tasks.isEmpty
              ? [empty('当前筛选下没有作业。', icon: Icons.filter_list_off_outlined)]
              : [
                  for (var i = 0; i <= tasks.length; i++) ...[
                    if (dated > 0 && i == boundary)
                      Padding(
                        key: _todayAnchor,
                        padding: const EdgeInsets.symmetric(
                          vertical: StudySpace.sm,
                        ),
                        child: Text(
                          '今天 · ${today.month}月${today.day}日',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                      ),
                    if (i < tasks.length) workTile(tasks[i]),
                  ],
                ],
        ),
      ],
    );
  }

  Widget unifiedCatalog() {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final query = _catalogSearch.text.trim().toLowerCase();
    final unit = _catalogUnit;
    final showFilters = _catalogSite == Site.unipus;
    final counts = {for (final f in _TaskFilter.values) f: 0};
    final totals = <String, int>{};
    final courses = <Site, Map<String, List<Work>>>{};
    for (final item in [
      ...data.work.values.where((item) => item.site != Site.unipus),
      ...data.catalog.values,
    ]) {
      if ((_catalogSite != null && item.site != _catalogSite) ||
          !'${item.site.title} ${item.course} ${item.title}'
              .toLowerCase()
              .contains(query)) {
        continue;
      }
      if (unit != null) {
        final url = item.url;
        if (url == null ||
            url.path != unit.directory ||
            unipusTaskUnit(url) != unit.unit) {
          continue;
        }
      }
      if (showFilters) {
        for (final f in _TaskFilter.values) {
          if (f.matches(item, data, now)) counts[f] = counts[f]! + 1;
        }
        totals.update(item.course, (n) => n + 1, ifAbsent: () => 1);
        if (!_taskFilter.matches(item, data, now)) continue;
      }
      (courses[item.site] ??= {}).putIfAbsent(item.course, () => []).add(item);
    }
    final historicalWorks = [
      for (final group in courses.values)
        for (final item in group.values.expand((items) => items))
          if (supportsAnswerBank(item.site) &&
              item.url != null &&
              item.site.permits(item.url!) &&
              (item.full || item.state == WorkState.submitted) &&
              (item.site == Site.chaoxing
                  ? chaoxingWorkQuizKey(item) != null
                  : unipusTargetTask(item.url!) != null))
            item,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _catalogSearch,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: '搜索课程、章节或作业',
                  suffixIcon: _catalogSearch.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          onPressed: () => setState(_catalogSearch.clear),
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
              const SizedBox(height: StudySpace.md),
              Wrap(
                spacing: StudySpace.sm,
                runSpacing: 2,
                children: [
                  for (final site in <Site?>[
                    null,
                    ...Site.values.where((site) => site != Site.gdut),
                  ])
                    ChoiceChip(
                      label: Text(site?.title ?? '全部作业'),
                      selected: site == _catalogSite,
                      onSelected: (_) => setState(() {
                        _catalogSite = site;
                        _taskFilter = _TaskFilter.all;
                        _catalogUnit = null;
                      }),
                    ),
                  if (unit != null)
                    InputChip(
                      label: Text(unit.title),
                      onDeleted: () => setState(() {
                        _catalogUnit = null;
                        _taskFilter = _TaskFilter.all;
                      }),
                    ),
                  ActionChip(
                    avatar: const Icon(
                      Icons.calendar_view_week_outlined,
                      size: 17,
                    ),
                    label: const Text('广工课表'),
                    onPressed: () => setState(() => shelf = Shelf.timetable),
                  ),
                  if (_catalogSite == null || supportsAnswerBank(_catalogSite!))
                    ActionChip(
                      avatar: const Icon(Icons.playlist_add_rounded, size: 18),
                      label: const Text('批量补录历史作业'),
                      onPressed: ready && historicalWorks.isNotEmpty
                          ? () => _openHistoricalAnswerBank(historicalWorks)
                          : null,
                    ),
                ],
              ),
              if (showFilters) ...[
                const Divider(),
                Wrap(
                  spacing: StudySpace.sm,
                  children: [
                    for (final filter in _TaskFilter.values)
                      if (filter != _TaskFilter.expired ||
                          counts[filter] != 0 ||
                          filter == _taskFilter)
                        ChoiceChip(
                          label: Text('${filter.label} ${counts[filter]}'),
                          tooltip: filter == _TaskFilter.pending
                              ? '包含未开始和进行中的任务'
                              : null,
                          selected: _taskFilter == filter,
                          onSelected: (_) =>
                              setState(() => _taskFilter = filter),
                        ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: StudySpace.lg),
        if (courses.isEmpty)
          Panel(
            child: empty(
              showFilters && counts[_TaskFilter.all]! > 0
                  ? '当前范围没有${_taskFilter.label}任务。'
                  : query.isNotEmpty
                  ? '没有匹配的课程或作业。'
                  : unit != null
                  ? '尚未同步到本单元的必修任务。'
                  : '平台同步后，作业和必修任务会出现在这里。',
              icon: Icons.folder_off_outlined,
            ),
          ),
        for (final site in Site.values)
          if (courses[site] case final groups?) ...[
            section(site.title, Icons.folder_open_outlined, [
              for (final entry in groups.entries)
                ExpansionTile(
                  key: PageStorageKey((
                    site,
                    entry.key,
                    query.isNotEmpty,
                    unit?.unit,
                    _taskFilter,
                  )),
                  tilePadding: const EdgeInsets.symmetric(
                    horizontal: StudySpace.xs,
                  ),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  initiallyExpanded:
                      groups.length == 1 ||
                      query.isNotEmpty ||
                      unit != null ||
                      showFilters && _taskFilter != _TaskFilter.all,
                  title: Text(
                    entry.key,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    showFilters && _taskFilter != _TaskFilter.all
                        ? '${_taskFilter.label} ${entry.value.length} / ${totals[entry.key]} 项'
                        : '${entry.value.length} 项${site == Site.unipus ? '必修任务' : '作业'}',
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  childrenPadding: const EdgeInsets.only(bottom: StudySpace.sm),
                  children: [
                    for (final task in entry.value)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: StudySpace.md,
                          vertical: StudySpace.xs,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            StudyRadius.control,
                          ),
                        ),
                        tileColor: theme.colorScheme.surfaceContainerLow,
                        title: Text(task.title),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: workMetadata(task, now),
                        ),
                        trailing: const Icon(Icons.chevron_right, size: 18),
                        onTap: ready && task.url != null
                            ? () => openCatalogWork(task)
                            : null,
                      ),
                  ],
                ),
            ]),
            const SizedBox(height: StudySpace.md),
          ],
      ],
    );
  }

  Widget section(
    String title,
    IconData icon,
    List<Widget> content, {
    Widget? action,
  }) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(title, icon: icon, action: action),
        const SizedBox(height: StudySpace.sm),
        for (var index = 0; index < content.length; index++) ...[
          if (index > 0) const Divider(height: 1),
          content[index],
        ],
      ],
    ),
  );

  Widget empty(String message, {IconData icon = Icons.inbox_outlined}) =>
      StudyEmpty(message, icon: icon);

  Widget lessonTile(Lesson lesson) => ListTile(
    contentPadding: const EdgeInsets.symmetric(
      horizontal: StudySpace.xs,
      vertical: 5,
    ),
    title: Text(
      lesson.title,
      style: const TextStyle(fontWeight: FontWeight.w600),
    ),
    subtitle: Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Wrap(
        spacing: StudySpace.sm,
        runSpacing: 5,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          StudyTag('${lesson.periods.join('、')}节'),
          if (lesson.timeLabel.isNotEmpty) Text(lesson.timeLabel),
          for (final text in [lesson.room, lesson.teacher])
            if (text.isNotEmpty) Text(text),
        ],
      ),
    ),
  );

  Widget workMetadata(Work work, DateTime now) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dueSoon = data.isDueSoon(work, now);
    final expired = work.needsAttention && data.isExpired(work, now);
    final positive =
        work.full || work.state == WorkState.submitted && !work.below;
    final tone = expired || work.state == WorkState.closed
        ? (
            background: colors.errorContainer,
            foreground: colors.onErrorContainer,
          )
        : dueSoon || work.needsAttention
        ? studyWarningColors(colors.brightness)
        : positive
        ? (
            background: colors.primaryContainer,
            foreground: colors.onPrimaryContainer,
          )
        : (background: null, foreground: null);
    return DefaultTextStyle.merge(
      style: theme.textTheme.bodySmall?.copyWith(
        color: colors.onSurfaceVariant,
      ),
      child: Wrap(
        spacing: StudySpace.sm,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          StudyTag(
            expired
                ? '已截止'
                : dueSoon
                ? '临期 · ${work.status}'
                : work.status,
            background: tone.background,
            foreground: tone.foreground,
          ),
          Text(data.deadlineLabel(work, now)),
          if (work.score != null && work.maximum != null)
            Text('${work.score}/${work.maximum} 分'),
          if (work.quizAttempts case final attempts?) StudyTag(attempts.label),
          if (work.stale) const StudyTag('待刷新'),
          if (workSyncExplanation(data, work, now) case final reason?)
            Tooltip(
              message: reason,
              triggerMode: TooltipTriggerMode.tap,
              child: const Icon(Icons.info_outline, size: 16),
            ),
          if (work.progress case final progress?) Text(progress.label),
          if (work.chapterTasks case final tasks?) StudyTag(tasks.label),
        ],
      ),
    );
  }

  Widget workTile(Work work) {
    final localDue = data.localDeadline(work);
    final canSetDeadline =
        work.site == Site.unipus && (work.due == null || localDue != null);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(
        horizontal: StudySpace.xs,
        vertical: 9,
      ),
      horizontalTitleGap: 6,
      title: Text(
        work.title,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      trailing: canSetDeadline
          ? PopupMenuButton<bool>(
              enabled: ready,
              tooltip: '本地截止时间',
              icon: const Icon(Icons.event_outlined, size: 19),
              onSelected: (edit) => _editLocalDeadline(work, edit: edit),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: true,
                  child: Text(localDue == null ? '设置截止时间' : '修改本地截止时间'),
                ),
                if (localDue != null)
                  const PopupMenuItem(value: false, child: Text('清除本地截止时间')),
              ],
            )
          : ready
          ? const Icon(Icons.chevron_right, size: 18)
          : null,
      onTap: ready ? () => openWork(work) : null,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: StudySpace.xs),
          Text(
            [
              work.site.title,
              work.course,
            ].where((text) => text.isNotEmpty).join(' · '),
          ),
          const SizedBox(height: StudySpace.sm),
          workMetadata(work, DateTime.now()),
          if (work.site == Site.chaoxing)
            TextButton.icon(
              onPressed: ready
                  ? () => openWork(work, readPublishedAnswers: true)
                  : null,
              icon: const Icon(Icons.assignment_turned_in_outlined, size: 17),
              label: const Text('获取答案'),
            ),
        ],
      ),
    );
  }
}
