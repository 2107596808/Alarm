import 'dart:async';
import 'dart:io' show SocketException;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'app_update.dart';
import 'chaoxing.dart';
import 'school_browser.dart';
import 'school_session.dart';
import 'school_login.dart';
import 'settings.dart';
import 'sites.dart';
import 'study.dart';
import 'unipus.dart';
import 'update_dialog.dart';

const ink = Color(0xff152925);
const pine = Color(0xff1d4539);
const mist = Color(0xfff2f5ee);
const lime = Color(0xffddf3a4);
const muted = Color(0xff5e7068);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const StudyApp());
}

class StudyApp extends StatelessWidget {
  const StudyApp({super.key, this.home = const StudyHome()});

  final StudyHome home;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '学习台',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: pine, surface: mist),
      scaffoldBackgroundColor: mist,
      appBarTheme: const AppBarTheme(
        backgroundColor: mist,
        foregroundColor: ink,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
    ),
    home: home,
  );
}

enum Shelf {
  home('工作台', Icons.space_dashboard_outlined),
  timetable('课表', Icons.calendar_view_week_outlined),
  work('作业', Icons.fact_check_outlined),
  catalog('目录', Icons.folder_open_outlined),
  platforms('平台', Icons.hub_outlined),
  ai('AI 配置', Icons.auto_awesome_outlined);

  const Shelf(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum WorkFilter {
  all('全部'),
  pending('待完成'),
  below('未满分'),
  full('已满分');

  const WorkFilter(this.label);
  final String label;

  bool allows(Work work, {required bool expired}) => switch (this) {
    all => true,
    pending => work.incomplete && !expired,
    below => work.below,
    full => work.full,
  };
}

class StudyHome extends StatefulWidget {
  const StudyHome({
    super.key,
    this.store,
    this.siteClient = SiteHttp.new,
    this.unipusReader = const UnipusReader(),
    this.interceptBrowserRequest,
  });

  final StudyStore? store;
  final SiteHttp Function(Site, ReadCookies, WriteCookies) siteClient;
  final UnipusReader unipusReader;
  final Future<WebResourceResponse?> Function(WebResourceRequest)?
  interceptBrowserRequest;

  @override
  State<StudyHome> createState() => _StudyHomeState();
}

class _SiteRefresh {
  _SiteRefresh(this.target);

  final Work? target;
  late final Future<void> result;
  SiteHttp? client;
  bool cancelled = false;

  void cancel() {
    cancelled = true;
    client?.close();
  }
}

class _StudyHomeState extends State<StudyHome> with WidgetsBindingObserver {
  static const _freshFor = Duration(minutes: 5);
  static const _retryAfter = Duration(minutes: 2);
  late final store = widget.store ?? StudyStore();
  final inFlight = <Site, _SiteRefresh>{};
  final refreshQueued = <Site, Map<String?, Work?>>{};
  final lastFullAttempt = <Site, DateTime>{};
  final messages = <Site, String>{};
  StudyData data = StudyData();
  SchoolSession? session;
  SchoolLogin? login;
  Shelf shelf = Shelf.home;
  WorkFilter filter = WorkFilter.all;
  Site? selectedSite;
  Site? _catalogSite;
  String _catalogQuery = '';
  ({String directory, String unit, String title})? _catalogUnit;
  int? selectedWeek;
  bool ready = false;
  final syncPaused = <Site>{};
  String? startupError;
  String? lastOpenedChapter;

  Set<Site> get running => inFlight.keys.toSet();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
    if (state == AppLifecycleState.resumed && ready) unawaited(_refreshDue());
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    try {
      await session?.checkpoint();
    } catch (_) {}
    return AppExitResponse.exit;
  }

  Future<void> start() async {
    try {
      final snapshot = await store.open();
      if (!mounted) return;
      setState(() => data = snapshot);
      session = await SchoolSession.open(store.directory, store: store);
      login = SchoolLogin(store, session: session);
      if (!mounted) return;
      setState(() => ready = true);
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

  Future<void> sync([Site? only, Work? target]) async {
    if (!mounted || !ready) return;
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

  Future<void> refreshSite(Site site, _SiteRefresh run) async {
    try {
      await syncSite(site, DateTime.now(), run);
    } finally {
      if (mounted) {
        setState(() {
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
    final next = queue.entries.firstWhere(
      (entry) => entry.key != null,
      orElse: () => queue.entries.first,
    );
    queue.remove(next.key);
    if (queue.isEmpty) refreshQueued.remove(site);
    unawaited(sync(site, next.value));
  }

  Future<void> syncSite(Site site, DateTime now, _SiteRefresh run) async {
    SiteHttp connect() => run.client = widget.siteClient(
      site,
      session!.cookies,
      (url, cookies) async {
        if (!run.cancelled) await session!.receive(url, cookies);
      },
    );
    var client = connect();
    var added = 0;
    final target = run.target;
    final chapter = target == null ? null : chaoxingChapterKey(target);
    bool inScope(Work item) => chapter != null
        ? chaoxingChapterKey(item) == chapter
        : item.key == target?.key;
    final chapterResults = <String, Work>{};
    try {
      Future<SiteSync> read() => switch (site) {
        Site.gdut => syncGdut(client),
        Site.classviva when target != null => syncClassvivaQuiz(client, target),
        Site.classviva => syncClassviva(client),
        Site.chaoxing when target != null => syncChaoxingChapter(
          client,
          target,
        ),
        Site.chaoxing => syncChaoxing(
          client,
          chapterPriority: _chapterPriority(now),
          onWork: (works) {
            if (!mounted || run.cancelled) return;
            chapterResults.addEntries(
              works.map((item) => MapEntry(item.key, item)),
            );
            setState(() => data.mergeWork(works));
          },
        ),
        Site.unipus => widget.unipusReader.read(
          session!.environment,
          now,
          cancelled: () => run.cancelled,
          target: target,
        ),
      };
      SiteSync result;
      try {
        result = await read();
      } on SiteProblem catch (problem) {
        if (!problem.login || run.cancelled) rethrow;
        client.close();
        final restored = await login!.ensure(site);
        if (run.cancelled) return;
        if (!restored.success) {
          throw SiteProblem(restored.message, login: true);
        }
        client = connect();
        result = await read();
      }
      if (!mounted || run.cancelled) return;
      login!.authenticated(site);
      setState(() {
        final before = data.notices.length;
        if (site == Site.gdut) {
          data.updateTimetable(result.timetable!, now);
        } else {
          data.updateWork(
            site,
            result.work,
            complete: result.failures == 0,
            excluded: result.excludedWork,
            scope: target == null ? null : inScope,
          );
          if (site == Site.unipus) {
            data.updateCatalog(
              result.catalog,
              complete: target == null && result.failures == 0,
            );
          }
        }
        added += data.notices.length - before;
        if (target == null && (result.failures == 0 || result.workCount > 0)) {
          data.synced[site] = DateTime.now();
        }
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
        setState(() {
          if (site != Site.gdut) {
            data.updateWork(
              site,
              chapterResults.values,
              complete: false,
              scope: target == null ? null : inScope,
            );
          }
          messages[site] = switch (error) {
            SiteProblem() => error.message,
            TimeoutException() || SocketException() => '连接原站失败，稍后可重试。',
            _ => '原站数据暂时无法读取。',
          };
        });
      }
    } finally {
      client.close();
      if (!run.cancelled) {
        try {
          await session!.checkpoint(site: site);
        } catch (_) {
          if (mounted && !run.cancelled) {
            setState(() => messages[site] = '本次登录状态未能保存，请检查系统凭据存储。');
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
    await persist();
    if (mounted && added > 0) {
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

  Future<void> persist() async {
    try {
      await store.save(data);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('本地快照保存失败。')));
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
          _catalogQuery = '';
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
    final identity = work.id.split(':');
    final courseId = resolved?.queryParameters['courseId'];
    await openSite(
      work.site,
      page: resolved,
      courseTitle: titles.first,
      chapterTitle: titles.skip(1).join(' · '),
      targetQuizKey:
          work.site == Site.chaoxing && identity.length >= 3 && courseId != null
          ? '$courseId:${identity[0]}:${identity[1]}:${identity[2]}'
          : null,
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
        title: const Text('提醒'),
        content: SizedBox(
          width: 520,
          child: data.notices.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Text('暂无提醒'),
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 430),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: data.notices.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final notice = data.notices[index];
                      final read = data.read.contains(notice.id);
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          notice.workKey == null
                              ? Icons.event_note_outlined
                              : Icons.schedule_outlined,
                          color: read ? muted : pine,
                        ),
                        title: Text(
                          notice.title,
                          style: TextStyle(
                            fontWeight: read
                                ? FontWeight.w400
                                : FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(notice.detail),
                        trailing: notice.workKey == null
                            ? null
                            : const Icon(Icons.chevron_right),
                        onTap: notice.workKey == null
                            ? null
                            : () => Navigator.pop(context, notice),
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
      return Scaffold(
        bottomNavigationBar: desktop
            ? null
            : NavigationBar(
                height: 65,
                selectedIndex: shelf.index,
                onDestinationSelected: (index) =>
                    setState(() => shelf = Shelf.values[index]),
                destinations: [
                  for (final page in Shelf.values)
                    NavigationDestination(
                      icon: Icon(page.icon),
                      label: page.label,
                    ),
                ],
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
                      const LinearProgressIndicator(minHeight: 2)
                    else
                      const Divider(height: 2, color: Color(0xffe1e8db)),
                    if (startupError != null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(startupError!),
                      ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, content) {
                          final wideContent = content.maxWidth >= 960;
                          return SingleChildScrollView(
                            key: PageStorageKey(shelf),
                            padding: EdgeInsets.fromLTRB(
                              desktop ? 34 : 16,
                              desktop ? 27 : 18,
                              desktop ? 34 : 16,
                              28,
                            ),
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 1330,
                                ),
                                child: switch (shelf) {
                                  Shelf.home => overview(wideContent),
                                  Shelf.timetable => timetable(wideContent),
                                  Shelf.work => workList(),
                                  Shelf.catalog => unifiedCatalog(),
                                  Shelf.platforms => PlatformsPage(
                                    store: store,
                                    messages: messages,
                                    synced: data.synced,
                                    running: running,
                                    ready: ready,
                                    onOpen: openSite,
                                    onLogin: _showPlatformLogin,
                                    onSync: sync,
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

  Widget sidebar() => SizedBox(
    width: 211,
    child: Material(
      color: ink,
      child: Padding(
        padding: const EdgeInsets.all(17),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 13),
            Row(
              children: [
                Container(
                  width: 39,
                  height: 39,
                  decoration: BoxDecoration(
                    color: lime,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.school_outlined,
                    color: ink,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 11),
                const Text(
                  '学习台',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 35),
            for (final page in Shelf.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  leading: Icon(page.icon, size: 22),
                  title: Text(page.label),
                  mouseCursor: SystemMouseCursors.click,
                  tileColor: shelf == page
                      ? const Color(0xff2d4940)
                      : Colors.transparent,
                  textColor: shelf == page ? lime : const Color(0xffdde7de),
                  iconColor: shelf == page ? lime : const Color(0xffb8cec1),
                  onTap: () => setState(() => shelf = page),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Widget topBar(bool desktop) {
    final unread = data.unread.length;
    return SizedBox(
      height: 62,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: desktop ? 30 : 12),
        child: Row(
          children: [
            if (!desktop)
              const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Icon(Icons.school_outlined, color: pine),
              ),
            Expanded(
              child: Text(
                desktop ? shelf.label : '学习台',
                style: const TextStyle(
                  fontSize: 21,
                  color: ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (AppUpdater.supported)
              IconButton(
                tooltip: '检查更新',
                icon: const Icon(Icons.system_update_alt_rounded),
                onPressed: () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => UpdateDialog(
                    beforeRestart: () async {
                      await session?.checkpoint();
                      if (ready) await store.save(data);
                    },
                  ),
                ),
              ),
            IconButton(
              onPressed: showNotices,
              tooltip: '提醒',
              icon: Badge.count(
                isLabelVisible: unread > 0,
                count: unread,
                child: const Icon(Icons.notifications_none_rounded),
              ),
            ),
            const SizedBox(width: 8),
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
        (item) =>
            data.isDueSoon(item, now) ||
            (item.needsAttention &&
                !item.full &&
                (data.reminderDeadline(item, now)?.isAfter(now) ?? true)),
      ),
      now,
    );
    final near = upcoming.where((item) => data.isDueSoon(item, now)).length;
    final subtitle =
        '${time.year}年${time.month}月${time.day}日 · '
        '星期${const ['一', '二', '三', '四', '五', '六', '日'][time.weekday - 1]}';

    final day = section(
      '今日课表',
      Icons.calendar_today_outlined,
      () => setState(() => shelf = Shelf.timetable),
      lessons.isEmpty
          ? [empty(calendar == null ? '登录广工教务后显示今日课程。' : '今天没有已同步的课程。')]
          : lessons.map(lessonTile).toList(),
    );
    final tasks = section(
      '作业待办',
      Icons.checklist_rounded,
      () => setState(() => shelf = Shelf.work),
      upcoming.isEmpty
          ? [empty('暂无待办作业。')]
          : upcoming.take(5).map(workTile).toList(),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: EdgeInsets.all(wide ? 30 : 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(23),
            gradient: const LinearGradient(
              colors: [ink, pine],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                subtitle,
                style: const TextStyle(
                  color: Color(0xffc1d8c5),
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 9),
              const Text(
                '今日学习',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  heroCount(
                    '${lessons.length}',
                    '节课',
                    Icons.calendar_today_outlined,
                  ),
                  heroCount(
                    '${upcoming.length}',
                    '项待办',
                    Icons.checklist_rounded,
                  ),
                  heroCount('$near', '项临期', Icons.alarm_rounded),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 21),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: day),
              const SizedBox(width: 18),
              Expanded(child: tasks),
            ],
          )
        else ...[
          day,
          const SizedBox(height: 15),
          tasks,
        ],
        if (data.synced.length < Site.values.length && running.isEmpty) ...[
          const SizedBox(height: 16),
          section(
            '平台同步',
            Icons.hub_outlined,
            () => setState(() => shelf = Shelf.platforms),
            [
              for (final site in Site.values.where(
                (site) => !data.synced.containsKey(site),
              ))
                ListTile(
                  contentPadding: EdgeInsets.zero,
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
          ),
        ],
      ],
    );
  }

  Widget heroCount(String count, String label, IconData icon) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.08),
      border: Border.all(color: Colors.white.withValues(alpha: 0.13)),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: lime, size: 17),
        const SizedBox(width: 8),
        Text(
          count,
          style: const TextStyle(
            color: lime,
            fontSize: 19,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(color: Colors.white)),
      ],
    ),
  );

  Widget timetable(bool wide) {
    final calendar = data.timetable;
    if (calendar == null) {
      return section('个人课表', Icons.calendar_view_week_outlined, null, [
        empty('连接广工教务，读取本周及接下来三周的安排。'),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonal(
            onPressed: ready ? () => openSite(Site.gdut) : null,
            child: const Text('打开广工教务'),
          ),
        ),
      ]);
    }
    final available = calendar.weeks.keys.toList()..sort();
    final current = calendar.weekOn(DateTime.now());
    final fallback =
        current ??
        (calendar.weeks.containsKey(calendar.currentWeek)
            ? calendar.currentWeek
            : available.first);
    final week = available.contains(selectedWeek) ? selectedWeek! : fallback;
    final selected = calendar.weeks[week]!;
    const labels = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 20,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              calendar.label,
              style: const TextStyle(
                fontSize: 28,
                color: ink,
                fontWeight: FontWeight.w700,
              ),
            ),
            DropdownButton<int>(
              value: week,
              onChanged: (value) => setState(() => selectedWeek = value),
              items: [
                for (final index in available)
                  DropdownMenuItem(
                    value: index,
                    child: Text('第 $index 周${index == current ? ' · 本周' : ''}'),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, box) => Wrap(
            spacing: 14,
            runSpacing: 14,
            children: [
              for (var index = 0; index < selected.days.length; index++)
                SizedBox(
                  width: wide ? (box.maxWidth - 14) / 2 : box.maxWidth,
                  child: section(
                    '${labels[index]} · ${selected.days[index].substring(5)}',
                    Icons.event_outlined,
                    null,
                    selected.lessons.any(
                          (lesson) => lesson.date == selected.days[index],
                        )
                        ? selected.lessons
                              .where(
                                (lesson) => lesson.date == selected.days[index],
                              )
                              .map(lessonTile)
                              .toList()
                        : [empty('无课')],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget workList() {
    final now = DateTime.now();
    final tasks = orderedWork(
      data.work.values.where(
        (item) =>
            (selectedSite == null || item.site == selectedSite) &&
            filter.allows(item, expired: data.isExpired(item, now)),
      ),
      now,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '我的作业',
          style: TextStyle(
            fontSize: 29,
            fontWeight: FontWeight.w700,
            color: ink,
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final value in WorkFilter.values)
              ChoiceChip(
                label: Text(value.label),
                selected: filter == value,
                onSelected: (_) => setState(() => filter = value),
              ),
            const SizedBox(width: 4),
            DropdownButton<Site?>(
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
          ],
        ),
        const SizedBox(height: 12),
        section(
          '${tasks.length} 项作业',
          Icons.fact_check_outlined,
          null,
          tasks.isEmpty ? [empty('当前筛选下没有作业。')] : tasks.map(workTile).toList(),
        ),
      ],
    );
  }

  Widget unifiedCatalog() {
    final query = _catalogQuery.trim().toLowerCase();
    final unit = _catalogUnit;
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
      (courses[item.site] ??= {}).putIfAbsent(item.course, () => []).add(item);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('统一目录', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 6),
        TextFormField(
          key: ValueKey(unit),
          initialValue: _catalogQuery,
          onChanged: (value) => setState(() => _catalogQuery = value),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: '搜索课程、章节或作业',
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 4,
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
                  _catalogUnit = null;
                }),
              ),
            if (unit != null)
              InputChip(
                label: Text(unit.title),
                onDeleted: () => setState(() => _catalogUnit = null),
              ),
            ActionChip(
              avatar: const Icon(Icons.calendar_view_week_outlined, size: 17),
              label: const Text('广工课表'),
              onPressed: () => setState(() => shelf = Shelf.timetable),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (courses.isEmpty)
          empty(
            query.isNotEmpty
                ? '没有匹配的课程或作业。'
                : unit != null
                ? '尚未同步到本单元的必修任务。'
                : '平台同步后，作业和必修任务会出现在这里。',
          ),
        for (final site in Site.values)
          if (courses[site] case final groups?)
            section(site.title, Icons.folder_open_outlined, null, [
              for (final entry in groups.entries)
                ExpansionTile(
                  key: PageStorageKey((site, entry.key, query.isNotEmpty)),
                  tilePadding: EdgeInsets.zero,
                  initiallyExpanded: groups.length == 1 || query.isNotEmpty,
                  title: Text(entry.key),
                  subtitle: Text(
                    '${entry.value.length} 项${site == Site.unipus ? '必修任务' : '作业'}',
                  ),
                  children: [
                    for (final task in entry.value)
                      ListTile(
                        title: Text(task.title),
                        subtitle: Text(
                          '${task.status} · ${data.deadlineLabel(task, DateTime.now())}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: ready && task.url != null
                            ? () => openCatalogWork(task)
                            : null,
                      ),
                  ],
                ),
            ]),
      ],
    );
  }

  Widget section(
    String title,
    IconData icon,
    VoidCallback? details,
    List<Widget> content,
  ) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, color: pine, size: 20),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  color: ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (details != null)
              TextButton(onPressed: details, child: const Text('查看全部')),
          ],
        ),
        const SizedBox(height: 7),
        for (var index = 0; index < content.length; index++) ...[
          if (index > 0) const Divider(height: 1, color: Color(0xffeaf0e8)),
          content[index],
        ],
      ],
    ),
  );

  Widget empty(String message) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Text(message, style: const TextStyle(color: muted)),
  );

  Widget lessonTile(Lesson lesson) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: statusTag(
      '${lesson.periods.join('、')}节',
      const Color(0xffe9f1e1),
      pine,
    ),
    title: Text(
      lesson.title,
      style: const TextStyle(fontWeight: FontWeight.w600),
    ),
    subtitle: [lesson.room, lesson.teacher].any((value) => value.isNotEmpty)
        ? Text(
            [
              lesson.room,
              lesson.teacher,
            ].where((value) => value.isNotEmpty).join(' · '),
          )
        : null,
  );

  Widget workTile(Work work) {
    final now = DateTime.now();
    final dueSoon = data.isDueSoon(work, now);
    final expired = work.needsAttention && data.isExpired(work, now);
    final pendingColor = work.needsAttention || dueSoon
        ? const Color(0xfff7efdb)
        : const Color(0xffe7f0e3);
    final score = work.score == null || work.maximum == null
        ? ''
        : ' · ${work.score}/${work.maximum}';
    final due = data.deadlineLabel(work, now);
    final localDue = data.localDeadline(work);
    final canSetDeadline =
        work.site == Site.unipus && (work.due == null || localDue != null);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        work.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          statusTag(
            expired
                ? '已截止'
                : dueSoon
                ? '临期 · ${work.status}'
                : work.status,
            pendingColor,
            expired ? const Color(0xff994e25) : pine,
          ),
          if (canSetDeadline)
            PopupMenuButton<bool>(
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
            ),
        ],
      ),
      onTap: ready ? () => openWork(work) : null,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${work.site.title} · ${work.course}\n$due$score${work.stale ? ' · 待刷新' : ''}'
            '${work.progress == null ? '' : '\n${work.progress!.label}'}',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          if (work.site == Site.chaoxing)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: ready
                    ? () => openWork(work, readPublishedAnswers: true)
                    : null,
                icon: const Icon(Icons.assignment_turned_in_outlined, size: 17),
                label: const Text('获取答案'),
              ),
            ),
        ],
      ),
    );
  }

  Widget statusTag(String text, Color background, Color foreground) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: foreground,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
}
