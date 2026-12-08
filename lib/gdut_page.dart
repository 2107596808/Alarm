import 'dart:async';

import 'package:flutter/material.dart';

import 'gdut_api.dart';
import 'gdut_grabber.dart';
import 'gdut_monitor.dart';
import 'gdut_task_controller.dart';
import 'gdut_task_preferences.dart';
import 'school_login.dart';
import 'school_session.dart';
import 'settings.dart';
import 'study.dart';
import 'study_ui.dart';

class GdutPage extends StatefulWidget {
  const GdutPage({
    super.key,
    required this.store,
    required this.session,
    required this.login,
    required this.tasks,
  });

  final StudyStore store;
  final SchoolSession session;
  final SchoolLogin login;
  final GdutTaskController tasks;

  @override
  State<GdutPage> createState() => _GdutPageState();
}

class _GdutPageState extends State<GdutPage> {
  static const _pageSize = 50;
  final _startAt = TextEditingController();
  final _selected = <String, GdutCourse>{};

  GdutMonitor? _monitor;
  StreamSubscription<GdutSessionStatus>? _statusEvents;

  List<GdutCourse> _courses = const [];
  List<GdutCourse> _enrolled = const [];
  int _coursePage = 0;
  int _courseTotal = 0;
  bool _hasMoreCourses = false;
  String _courseSearch = '';
  GdutSessionStatus _session = GdutSessionStatus.unknown;
  bool _loggedIn = false;
  bool _wasRunning = false;
  bool _busy = false;
  bool _showSelected = false;
  bool _selectionOpen = false;
  double? _serverOffset;
  DateTime? _relativeStart;
  GdutTaskPreferences _preferences = const GdutTaskPreferences();
  bool _loadingPreferences = true;
  bool _savingPreferences = false;
  String? _message;
  bool _error = false;

  GdutClient get _client => widget.tasks.client;
  bool get _running => widget.tasks.isRunning;

  @override
  void initState() {
    super.initState();
    _wasRunning = _running;
    widget.tasks.addListener(_taskChanged);
    unawaited(_loadPreferences());
    if (!_running) unawaited(_connect());
  }

  @override
  void dispose() {
    widget.tasks.removeListener(_taskChanged);
    unawaited(_statusEvents?.cancel());
    unawaited(_monitor?.dispose());
    _startAt.dispose();
    super.dispose();
  }

  void _taskChanged() {
    final finished = _wasRunning && !_running;
    _wasRunning = _running;
    setState(() {});
    if (!finished) return;
    if (_loggedIn) {
      unawaited(_refreshEnrollment());
    } else {
      unawaited(_connect(renew: false));
    }
  }

  void _report(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = message;
      _error = error;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _error = false;
    });
    try {
      await action();
    } on GdutProblem catch (problem) {
      if (mounted && _loggedIn && problem.needsLogin) {
        setState(() => _session = GdutSessionStatus.expired);
      }
      _report(problem.message, error: true);
    } catch (error) {
      _report('操作未完成：$error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _login() async {
    if (_running) return;
    final authenticated = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PlatformLoginPage(
          site: Site.gdut,
          store: widget.store,
          session: widget.session,
          login: widget.login,
        ),
      ),
    );
    if (authenticated == true && mounted) {
      await _connect(renew: false);
    }
  }

  Future<void> _connect({bool renew = true}) async {
    if (_running) return;
    await _run(() async {
      try {
        await _readCourses();
      } on GdutProblem catch (problem) {
        if (!problem.needsLogin || !renew || !mounted) rethrow;
        final result = await widget.login.ensure(
          Site.gdut,
          isCurrent: () => mounted,
        );
        if (!result.success) {
          throw GdutProblem(result.message, needsLogin: true);
        }
        if (!mounted) return;
        await _readCourses();
      }
      if (mounted) _startMonitor();
    });
  }

  void _startMonitor() {
    unawaited(_monitor?.dispose());
    unawaited(_statusEvents?.cancel());
    final monitor = GdutMonitor(
      probe: () => probeGdutSession(_client),
      isFiring: () => _running || _busy,
    );
    _monitor = monitor;
    _statusEvents = monitor.status.listen((status) {
      if (mounted) setState(() => _session = status);
    });
    monitor.start();
  }

  Future<void> _logout() async {
    if (_running || _busy) return;
    await _monitor?.dispose();
    _monitor = null;
    if (!mounted) return;
    setState(() {
      _loggedIn = false;
      _courses = const [];
      _enrolled = const [];
      _selected.clear();
      _session = GdutSessionStatus.unknown;
    });
    _report('已断开选课连接。');
  }

  Future<void> _refreshCourses() async {
    if (!_loggedIn || _running) return;
    await _run(() => _readCourses(pages: _coursePage));
  }

  Future<void> _refreshEnrollment() async {
    await _run(() async {
      final enrolled = await _client.listSelected();
      if (mounted) setState(() => _enrolled = enrolled);
    });
  }

  Future<void> _loadPreferences() async {
    try {
      final saved = await widget.store.readLocalSettings(gdutTaskSettingsKey);
      if (mounted) _preferences = GdutTaskPreferences.fromJson(saved);
    } catch (_) {
      _report('无法读取选课设置，已使用默认值。', error: true);
    } finally {
      if (mounted) setState(() => _loadingPreferences = false);
    }
  }

  Future<void> _editTaskSettings() async {
    final selected = await showDialog<GdutTaskPreferences>(
      context: context,
      builder: (_) => _GdutTaskSettingsDialog(initial: _preferences),
    );
    if (!mounted || selected == null) return;
    setState(() => _savingPreferences = true);
    try {
      await widget.store.saveLocalSettings(
        gdutTaskSettingsKey,
        selected.toJson(),
      );
      if (mounted) setState(() => _preferences = selected);
    } catch (_) {
      _report('无法保存选课设置，请重试。', error: true);
    } finally {
      if (mounted) setState(() => _savingPreferences = false);
    }
  }

  Future<void> _calibrateClock() async {
    if (!_loggedIn || _running) return;
    await _run(() async {
      final sample = await _client.probePage();
      if (!mounted) return;
      setState(() => _serverOffset = sample.serverOffset);
      final offset = sample.serverOffset;
      _report(
        offset == null
            ? '教务服务器未返回可用时间。'
            : '已校时，服务器与本机相差 ${offset.toStringAsFixed(1)} 秒。',
        error: offset == null,
      );
    });
  }

  void _setStartTime(DateTime? time, {bool relative = false}) {
    _relativeStart = relative ? time : null;
    _startAt.text = time == null
        ? ''
        : time.toIso8601String().split('.').first.replaceFirst('T', ' ');
  }

  void _setStartIn(int minutes) {
    _setStartTime(
      DateTime.now().add(Duration(minutes: minutes)),
      relative: true,
    );
  }

  Future<void> _pickStartTime() async {
    final now = DateTime.now();
    final previous = parseGdutStartTime(_startAt.text);
    final initial = previous != null && previous.isAfter(now) ? previous : now;
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateUtils.dateOnly(now),
      lastDate: DateTime(9999, 12, 31),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null || !mounted) return;
    _setStartTime(
      DateTime(date.year, date.month, date.day, time.hour, time.minute),
    );
  }

  void _moveQueuedCourse(int index, int offset) {
    final entries = _selected.entries.toList();
    entries.insert(index + offset, entries.removeAt(index));
    setState(() {
      _selected
        ..clear()
        ..addEntries(entries);
    });
  }

  Future<void> _readCourses({int pages = 1}) async {
    final available = <String, GdutCourse>{};
    var page = 0;
    var total = 0;
    var hasMore = true;
    while (page < pages && hasMore && mounted) {
      final (courses, count) = await _client.listCourses(
        page: ++page,
        rows: _pageSize,
      );
      final previousCount = available.length;
      available.addEntries(
        courses.map((course) => MapEntry(course.kcrwdm, course)),
      );
      total = count;
      hasMore = available.length < total && available.length > previousCount;
    }
    if (!mounted) return;
    final enrolled = await _client.listSelected();
    final probe = await _client.probePage();
    if (!mounted) return;
    setState(() {
      _loggedIn = true;
      _session = GdutSessionStatus.valid;
      _courses = available.values.toList();
      _coursePage = page;
      _courseTotal = total;
      _hasMoreCourses = hasMore;
      _enrolled = enrolled;
      _selectionOpen = probe.selectionOpen;
      _serverOffset = probe.serverOffset;
      _selected.removeWhere((code, _) => !available.containsKey(code));
      _selected.updateAll((code, _) => available[code]!);
    });
    _report('可选课程共 $total 门，已选 ${enrolled.length} 门。');
  }

  Future<void> _loadMoreCourses() async {
    if (_running || !_hasMoreCourses) return;
    await _run(() async {
      final page = _coursePage + 1;
      final (courses, total) = await _client.listCourses(
        page: page,
        rows: _pageSize,
      );
      if (!mounted) return;
      final merged = {
        for (final course in _courses) course.kcrwdm: course,
        for (final course in courses) course.kcrwdm: course,
      };
      setState(() {
        _hasMoreCourses =
            merged.length < total && merged.length > _courses.length;
        _courseTotal = total;
        _coursePage = page;
        _courses = merged.values.toList();
        _selected.updateAll((code, current) => merged[code] ?? current);
      });
    });
  }

  Future<void> _cancelCourse(GdutCourse course) async {
    if (!_loggedIn || _running) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('退选这门课？'),
        content: Text('${course.kcmc}\n退选后需要重新选课才能恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('退选'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _running) return;
    await _run(() async {
      final status = await _client.cancel(
        course.jxbdm,
        course.kcrwdm,
        course.kcmc,
      );
      await _readCourses(pages: _coursePage);
      _report(status.label, error: status != GdutSelectStatus.success);
    });
  }

  Future<void> _startGrab() async {
    if (_running || _busy || _loadingPreferences || _savingPreferences) return;
    if (!_loggedIn || _session == GdutSessionStatus.expired) {
      _report('请先登录广工教务。', error: true);
      return;
    }
    final targets = [
      for (final course in _selected.values)
        GdutGrabTarget(
          kcrwdm: course.kcrwdm,
          kcmc: course.kcmc,
          jxbdm: course.jxbdm,
        ),
    ];
    if (targets.isEmpty) {
      _report('请先勾选要抢的课程。', error: true);
      return;
    }
    final text = _startAt.text.trim();
    final relative = _relativeStart;
    final startAt = relative ?? parseGdutStartTime(text);
    if (text.isNotEmpty && startAt == null) {
      _report('请输入时分或完整日期时间。', error: true);
      return;
    }
    await _run(() async {
      double? offset;
      String? clockWarning;
      if (startAt != null && relative == null && _preferences.useServerTime) {
        try {
          final sample = await _client.probePage();
          offset = sample.serverOffset;
        } on GdutProblem catch (problem) {
          if (problem.needsLogin) rethrow;
        } catch (_) {}
        if (!mounted) return;
        setState(() => _serverOffset = offset);
        if (offset == null) clockWarning = '本次校时失败，已改用本机时间。';
      }
      final config = _preferences.config(
        startAt: startAt,
        serverOffset: offset,
      );
      if (config.startAt?.isBefore(DateTime.now()) == true) {
        _report('定时时刻已过，请重新选择开始时间。', error: true);
        return;
      }
      if (!widget.tasks.start(targets, config, clockWarning: clockWarning)) {
        return;
      }
      final fireFrom = config.fireFrom;
      final time = fireFrom
          ?.toIso8601String()
          .split('.')
          .first
          .replaceFirst('T', ' ');
      _report(
        time == null
            ? '已开始选课，共 ${targets.length} 门。'
            : '${clockWarning ?? ''}已排定 ${targets.length} 门，本机 $time 开始提交。',
      );
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('广工选课'),
      actions: [
        IconButton(
          tooltip: '选课设置',
          onPressed: _running || _loadingPreferences || _savingPreferences
              ? null
              : _editTaskSettings,
          icon: const Icon(Icons.tune_rounded),
        ),
        if (_loggedIn)
          IconButton(
            tooltip: '刷新课程',
            onPressed: _busy || _running ? null : _refreshCourses,
            icon: const Icon(Icons.refresh),
          ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: StudyWidth.content),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              StudySpace.lg,
              StudySpace.lg,
              StudySpace.lg,
              StudySpace.xxl,
            ),
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (_message case final message?) ...[
                InlineStatus(message, error: _error),
                const SizedBox(height: StudySpace.md),
              ],
              if (!_running || _loggedIn) ...[
                _accountPanel(),
                const SizedBox(height: StudySpace.md),
              ],
              if (widget.tasks.grabber case final grabber?) ...[
                _taskPanel(grabber),
                const SizedBox(height: StudySpace.md),
              ],
              if (_loggedIn) ...[
                _grabPanel(),
                const SizedBox(height: StudySpace.md),
                _coursePanel(),
              ],
              if (widget.tasks.grabber != null) ...[
                const SizedBox(height: StudySpace.md),
                _logPanel(),
              ],
            ],
          ),
        ),
      ),
    ),
  );

  Widget _accountPanel() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeading('教务账号', icon: Icons.badge_outlined),
        const SizedBox(height: StudySpace.xs),
        const Text('与课表同步共用广工教务账号和登录会话。'),
        const SizedBox(height: StudySpace.md),
        if (!_loggedIn || _session == GdutSessionStatus.expired) ...[
          FilledButton.icon(
            onPressed: _busy || _running ? null : _login,
            icon: const Icon(Icons.login_rounded),
            label: const Text('登录教务系统'),
          ),
          OutlinedButton(
            onPressed: _busy || _running ? null : () => _connect(),
            child: const Text('重新连接'),
          ),
        ] else ...[
          InlineStatus(
            switch (_session) {
              GdutSessionStatus.valid => '会话有效',
              GdutSessionStatus.expired => '会话已被服务端作废，请重新登录',
              GdutSessionStatus.error => '网络异常，暂时无法确认会话状态',
              GdutSessionStatus.unknown => '尚未确认会话状态',
            },
            error: _session == GdutSessionStatus.expired,
            icon: _session == GdutSessionStatus.valid
                ? Icons.verified_outlined
                : Icons.help_outline,
          ),
          if (_serverOffset case final offset?) ...[
            const SizedBox(height: StudySpace.sm),
            Text(
              '服务器时间差 ${offset.toStringAsFixed(1)} 秒',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: StudySpace.md),
          OutlinedButton.icon(
            onPressed: _busy || _running ? null : _logout,
            icon: const Icon(Icons.logout_rounded),
            label: const Text('断开选课连接'),
          ),
        ],
      ],
    ),
  );

  Widget _taskPanel(GdutGrabber grabber) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(
          switch (grabber.phase) {
            GdutGrabPhase.waiting => '等待定时启动',
            GdutGrabPhase.done => '选课任务已结束',
            _ => '选课任务进行中',
          },
          icon: Icons.playlist_play_rounded,
          action: _running
              ? OutlinedButton(
                  onPressed: grabber.isStopping ? null : widget.tasks.stop,
                  child: Text(grabber.isStopping ? '正在停止' : '停止任务'),
                )
              : null,
        ),
        if (_running) const Text('离开此页面后，只要学习台仍在运行，任务就会继续。'),
        if (grabber.lastError case final message?)
          InlineStatus(message, error: true),
        Text('已尝试 ${grabber.totalAttempts} 次，已确认 ${grabber.successCount} 门'),
        for (final state in grabber.states)
          Text('${state.target.kcmc} · ${state.status?.label ?? '待开始'}'),
      ],
    ),
  );

  Widget _grabPanel() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeading('抢课', icon: Icons.bolt_outlined),
        const SizedBox(height: StudySpace.xs),
        Text(_selectionOpen ? '选课窗口已开放，可以直接提交。' : '选课窗口未开放。可以先排定时间，到点自动开始提交。'),
        const SizedBox(height: StudySpace.md),
        TextField(
          controller: _startAt,
          enabled: !_running && !_busy,
          onChanged: (_) => _relativeStart = null,
          decoration: InputDecoration(
            labelText: '定时开始（留空立即开始）',
            hintText: '12:30 或 2026-09-23 12:30',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: '选择日期和时间',
              onPressed: _running || _busy ? null : _pickStartTime,
              icon: const Icon(Icons.event_outlined),
            ),
          ),
        ),
        const SizedBox(height: StudySpace.xs),
        Wrap(
          spacing: StudySpace.xs,
          children: [
            TextButton(
              onPressed: _running || _busy ? null : () => _setStartTime(null),
              child: const Text('立即'),
            ),
            for (final minutes in [1, 5])
              TextButton(
                onPressed: _running || _busy
                    ? null
                    : () => _setStartIn(minutes),
                child: Text('$minutes 分钟后'),
              ),
            TextButton(
              onPressed: _running || _busy ? null : _calibrateClock,
              child: const Text('校时'),
            ),
          ],
        ),
        if (_selected.isNotEmpty) _queuePanel(),
        const SizedBox(height: StudySpace.md),
        Wrap(
          spacing: StudySpace.sm,
          runSpacing: StudySpace.sm,
          children: [
            FilledButton.icon(
              onPressed:
                  _running ||
                      _busy ||
                      _loadingPreferences ||
                      _savingPreferences ||
                      _selected.isEmpty ||
                      _session == GdutSessionStatus.expired
                  ? null
                  : _startGrab,
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text('开始抢课（已选 ${_selected.length} 门）'),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _queuePanel() {
    final courses = _selected.values.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        const SectionHeading('课程优先级', icon: Icons.low_priority_rounded),
        for (final (index, course) in courses.indexed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(course.kcmc),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '上移 ${course.kcmc}',
                  onPressed: _running || _busy || index == 0
                      ? null
                      : () => _moveQueuedCourse(index, -1),
                  icon: const Icon(Icons.arrow_upward_rounded),
                ),
                IconButton(
                  tooltip: '下移 ${course.kcmc}',
                  onPressed: _running || _busy || index == courses.length - 1
                      ? null
                      : () => _moveQueuedCourse(index, 1),
                  icon: const Icon(Icons.arrow_downward_rounded),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _coursePanel() {
    final query = _courseSearch.trim().toLowerCase();
    final courses = (_showSelected ? _enrolled : _courses)
        .where(
          (course) => [
            course.kcmc,
            course.teacher,
            course.kcrwdm,
            course.jxbdm,
            course.schedule,
          ].any((text) => text.toLowerCase().contains(query)),
        )
        .toList();
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeading(
            _showSelected ? '已选课程' : '可选课程',
            icon: Icons.menu_book_outlined,
            action: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('可选')),
                ButtonSegment(value: true, label: Text('已选')),
              ],
              selected: {_showSelected},
              onSelectionChanged: (values) =>
                  setState(() => _showSelected = values.first),
            ),
          ),
          const SizedBox(height: StudySpace.sm),
          TextFormField(
            initialValue: _courseSearch,
            decoration: const InputDecoration(
              labelText: '搜索已加载课程',
              hintText: '课程、教师、教学班或上课地点',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (value) => setState(() => _courseSearch = value),
          ),
          const SizedBox(height: StudySpace.sm),
          if (courses.isEmpty)
            StudyEmpty(
              query.isNotEmpty
                  ? '已加载的课程中没有匹配项。'
                  : (_showSelected ? '当前没有已选课程。' : '没有读取到可选课程。'),
              icon: Icons.menu_book_outlined,
            )
          else
            for (final course in courses)
              _showSelected ? _enrolledTile(course) : _courseTile(course),
          if (!_showSelected && (_courses.isNotEmpty || _hasMoreCourses)) ...[
            Text('已加载 ${_courses.length} / $_courseTotal 门'),
            if (_hasMoreCourses)
              OutlinedButton(
                onPressed: _busy || _running ? null : _loadMoreCourses,
                child: const Text('加载更多课程'),
              ),
          ],
        ],
      ),
    );
  }

  Widget _courseTile(GdutCourse course) {
    final checked = _selected.containsKey(course.kcrwdm);
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      value: checked,
      onChanged: _running || _busy || course.kcrwdm.isEmpty
          ? null
          : (value) => setState(() {
              if (value == true) {
                _selected[course.kcrwdm] = course;
              } else {
                _selected.remove(course.kcrwdm);
              }
            }),
      title: Text(course.kcmc),
      subtitle: Text(
        '${course.teacher} · ${course.credit} 学分\n'
        '${course.schedule}\n'
        '剩余 ${course.remaining} / ${course.capacity}',
      ),
      isThreeLine: true,
      secondary: course.isFull
          ? const Icon(Icons.block_outlined)
          : const Icon(Icons.check_circle_outline),
    );
  }

  Widget _enrolledTile(GdutCourse course) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(course.kcmc),
    subtitle: Text('${course.teacher} · ${course.schedule}'),
    trailing: IconButton(
      tooltip: '退选',
      onPressed: _busy || _running ? null : () => _cancelCourse(course),
      icon: const Icon(Icons.remove_circle_outline),
    ),
  );

  Widget _logPanel() {
    final logs = widget.tasks.logs;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeading(
            '运行日志',
            icon: Icons.terminal_outlined,
            action: logs.isEmpty
                ? null
                : TextButton(
                    onPressed: widget.tasks.clearLogs,
                    child: const Text('清空'),
                  ),
          ),
          const SizedBox(height: StudySpace.sm),
          if (logs.isEmpty)
            const Text('开始抢课后这里会显示提交进度。')
          else
            for (final event in logs.reversed)
              Padding(
                padding: const EdgeInsets.only(bottom: StudySpace.xs),
                child: Text(
                  event.message,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: switch (event.level) {
                      GdutEventLevel.error => Theme.of(
                        context,
                      ).colorScheme.error,
                      GdutEventLevel.success => Theme.of(
                        context,
                      ).colorScheme.tertiary,
                      _ => null,
                    },
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _GdutTaskSettingsDialog extends StatefulWidget {
  const _GdutTaskSettingsDialog({required this.initial});

  final GdutTaskPreferences initial;

  @override
  State<_GdutTaskSettingsDialog> createState() =>
      _GdutTaskSettingsDialogState();
}

class _GdutTaskSettingsDialogState extends State<_GdutTaskSettingsDialog> {
  final _form = GlobalKey<FormState>();
  late GdutRetryPace _pace = widget.initial.pace;
  late bool _continueOnSuccess = widget.initial.continueOnSuccess;
  late bool _useServerTime = widget.initial.useServerTime;
  late int _maxAttempts = widget.initial.maxAttempts;
  late int _maxMinutes = widget.initial.maxMinutes;

  Widget _limitField({
    required String label,
    required int initial,
    required ValueChanged<int> onSaved,
    int? maximum,
  }) => TextFormField(
    initialValue: initial.toString(),
    keyboardType: TextInputType.number,
    decoration: InputDecoration(
      labelText: label,
      helperText: '0 表示不限',
      border: const OutlineInputBorder(),
    ),
    validator: (text) {
      final number = int.tryParse(text?.trim() ?? '');
      if (number == null || number < 0) return '请输入非负整数';
      if (maximum != null && number > maximum) return '数值过大';
      return null;
    },
    onSaved: (text) => onSaved(int.parse(text!.trim())),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('选课设置'),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<GdutRetryPace>(
              initialValue: _pace,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: '重试节奏',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final pace in GdutRetryPace.values)
                  DropdownMenuItem(
                    value: pace,
                    child: Text(
                      '${pace.label} · '
                      '${pace.interval.inMilliseconds / 1000} 秒 / '
                      '未开放 ${pace.closedInterval.inSeconds} 秒',
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _pace = value);
              },
            ),
            const SizedBox(height: StudySpace.md),
            _limitField(
              label: '最多尝试次数',
              initial: _maxAttempts,
              onSaved: (value) => _maxAttempts = value,
            ),
            const SizedBox(height: StudySpace.sm),
            _limitField(
              label: '最长运行时间（分钟）',
              initial: _maxMinutes,
              maximum: GdutTaskPreferences.maxDurationMinutes,
              onSaved: (value) => _maxMinutes = value,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('成功后继续下一门'),
              subtitle: const Text('关闭时，第一门选课成功后结束任务。'),
              value: _continueOnSuccess,
              onChanged: (value) => setState(() => _continueOnSuccess = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('按服务器时间校准'),
              subtitle: const Text('定时任务创建时重新校时，失败时使用本机时间。'),
              value: _useServerTime,
              onChanged: (value) => setState(() => _useServerTime = value),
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
          final form = _form.currentState!;
          if (!form.validate()) return;
          form.save();
          Navigator.pop(
            context,
            GdutTaskPreferences(
              pace: _pace,
              continueOnSuccess: _continueOnSuccess,
              useServerTime: _useServerTime,
              maxAttempts: _maxAttempts,
              maxMinutes: _maxMinutes,
            ),
          );
        },
        child: const Text('保存'),
      ),
    ],
  );
}
