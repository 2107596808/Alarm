import 'dart:convert';

import 'package:html/dom.dart';

import 'sites.dart';
import 'study.dart';
import 'chapter_progress.dart';

typedef _Course = ({Uri entry, String title});
typedef ChaoxingActivityCourse = ({Uri page, String title, String fid});
typedef ChaoxingQuickActivity = ({String key, String title, Uri page});
typedef _Chapter = ({
  Uri link,
  String title,
  String id,
  String courseId,
  String clazz,
  String cpi,
  ChaoxingChapterTasks? tasks,
});

String _value(Document document, String id) =>
    document.querySelector('#$id')?.attributes['value'] ?? '';

String? chaoxingChapterKey(Work item) {
  if (item.site != Site.chaoxing) return null;
  final parts = item.id.split(':');
  return parts.length >= 3 ? '${parts[0]}:${parts[1]}' : null;
}

Future<SiteSync> syncChaoxingChapter(SiteHttp http, Work item) async {
  final link = item.url?.removeFragment();
  if (link == null ||
      link.host != chaoxingStudyHost ||
      link.path != '/mycourse/studentstudy' ||
      !Site.chaoxing.permits(link)) {
    throw const SiteProblem('请先同步超星课程目录，再刷新章节。');
  }
  final params = link.queryParameters;
  final ids = [
    params['chapterId'],
    params['courseId'],
    params['clazzid'],
    params['cpi'],
  ];
  if (ids.any((value) => value == null || !RegExp(r'^\d+$').hasMatch(value)) ||
      '${ids[2]}:${ids[0]}' != chaoxingChapterKey(item)) {
    throw const SiteProblem('超星章节链接已变化，请重新同步课程目录。');
  }
  final course = item.course.split(' · ').first;
  final title = item.course.startsWith('$course · ')
      ? item.course.substring(course.length + 3)
      : '';
  var failures = 0;
  final excluded = <String>{};
  final work = await _readChapter(
    http,
    (
      link: link,
      title: title,
      id: ids[0]!,
      courseId: ids[1]!,
      clazz: ids[2]!,
      cpi: ids[3]!,
      tasks: item.chapterTasks,
    ),
    course,
    () => failures++,
    excluded,
    refreshChapterTasks: true,
  );
  return SiteSync(
    work: work,
    failures: failures,
    workCount: work.where((item) => !item.stale).length,
    excludedWork: excluded,
  );
}

Future<SiteSync> syncChaoxing(
  SiteHttp http, {
  Map<String, int> chapterPriority = const {},
  void Function(List<Work>)? onWork,
  void Function(List<ClassroomActivities>)? onActivities,
  void Function(ChaoxingActivityCourse)? onActivityCourse,
  Set<String> selectedCourses = const {},
}) async {
  final interaction = await http.fetch(
    Uri.https(chaoxingCourseHost, '/visit/interaction'),
  );
  if (interaction.document.querySelector(
        '#fileList, #courselistArea, #courseList',
      ) ==
      null) {
    throw const SiteProblem('请登录超星学习通后同步。', login: true);
  }
  final root = Uri.https(chaoxingCourseHost, '/mooc-ans/visit/courselistdata');
  final courses = <Uri, _Course>{};
  final folders = <String>['0'];
  final visited = <String>{};
  while (folders.isNotEmpty) {
    final folder = folders.removeAt(0);
    if (!visited.add(folder)) continue;
    final page = await http.fetch(
      root,
      from: interaction.url,
      form: {
        'courseType': '1',
        'courseFolderId': folder,
        'baseEducation': '0',
        'superstarClass': '',
        'courseFolderSize': '0',
      },
    );
    final document = page.document;
    if (document.querySelector(
          '#courseList, #fileList, .course-list, .nodata, .noneData',
        ) ==
        null) {
      throw const SiteProblem('无法识别超星的课程列表。');
    }
    for (final anchor in document.querySelectorAll(
      'a[href*="/visit/stucoursemiddle"]',
    )) {
      final entry = page.url.resolve(anchor.attributes['href'] ?? '');
      if (!Site.chaoxing.permits(entry)) continue;
      final title = elementText(anchor);
      if (title.isNotEmpty) courses[entry] = (entry: entry, title: title);
    }
    for (final element in document.querySelectorAll('#fileList [onclick]')) {
      final match = RegExp(
        r'''(?:getFolderCourse|getFolderCourseList|openFolder|folderCourse)\(\s*['"]?(\d+)''',
      ).firstMatch(element.attributes['onclick'] ?? '');
      if (match != null) folders.add(match[1]!);
    }
  }

  final allWork = <String, Work>{};
  final excludedWork = <String>{};
  final classroomActivities = <ClassroomActivities>[];
  var failures = 0;
  final directories = await readBatches(
    courses.values.where(
      (course) =>
          selectedCourses.isEmpty ||
          courseSelected(selectedCourses, course.title),
    ),
    (course) async {
      final chapters = await _chapters(
        http,
        course,
        classroomActivities.add,
        onActivityCourse,
      );
      return [
        for (final chapter in chapters)
          (chapter: chapter, course: course.title),
      ];
    },
    failed: (_) => failures++,
  );
  if (classroomActivities.isNotEmpty) onActivities?.call(classroomActivities);
  final queue = directories.nonNulls.expand((list) => list).indexed.toList();
  int priority(_Chapter chapter) =>
      chapterPriority['${chapter.clazz}:${chapter.id}'] ?? 3;
  queue.sort((left, right) {
    final order = priority(left.$2.chapter)
        .compareTo(priority(right.$2.chapter));
    return order == 0 ? left.$1.compareTo(right.$1) : order;
  });
  await readBatches(
    queue.map((entry) => entry.$2),
    (entry) => _readChapter(
      http,
      entry.chapter,
      entry.course,
      () => failures++,
      excludedWork,
    ),
    failed: (_) => failures++,
    onBatch: (batch) {
      final found = batch.nonNulls.expand((items) => items).toList();
      for (final item in found) {
        allWork[item.key] = item;
      }
      if (found.isNotEmpty) onWork?.call(found);
    },
  );
  return SiteSync(
    work: allWork.values.toList(),
    courses: courses.values.map((course) => course.title).toSet(),
    failures: failures,
    workCount: allWork.values.where((item) => !item.stale).length,
    excludedWork: excludedWork,
    classroomActivities: classroomActivities,
  );
}

Future<List<_Chapter>> _chapters(
  SiteHttp http,
  _Course course,
  void Function(ClassroomActivities) onActivities,
  void Function(ChaoxingActivityCourse)? onActivityCourse,
) async {
  final page = await http.fetch(course.entry);
  final document = page.document;
  final path = document
      .querySelector('a[data-url*="/mycourse/studentcourse"]')
      ?.attributes['data-url'];
  if (path == null) throw const SiteProblem('超星课程缺少章节入口。');
  final courseId = _value(document, 'courseid');
  final clazz = _value(document, 'clazzid');
  final cpi = _value(document, 'cpi');
  final fid = _value(document, 'fid');
  final activityEntry = document
      .querySelector('a[data-url*="/page/active/stuActiveList"]')
      ?.attributes['data-url'];
  if (activityEntry != null) {
    final taskPage = page.url.resolve(activityEntry);
    final activityFid = RegExp(r'^\d{1,20}$').hasMatch(fid)
        ? fid
        : taskPage.queryParameters['fid'];
    final activityPage = activityFid == null
        ? null
        : classroomActivityPage(
            chaoxingActivityPage(
              courseId: courseId,
              clazzId: clazz,
              cpi: cpi,
              fid: activityFid,
            ).toString(),
          );
    if (activityPage != null) {
      final target = (
        page: activityPage,
        title: course.title,
        fid: activityFid!,
      );
      onActivityCourse?.call(target);
      try {
        final activity = await readChaoxingActivities(http, target);
        if (activity != null) onActivities(activity.snapshot);
      } catch (_) {}
    }
  }
  final url = page.url
      .resolve(path)
      .replace(
        queryParameters: {
          'courseid': courseId,
          'clazzid': clazz,
          'cpi': cpi,
          'ut': 's',
          'stuenc': _value(document, 'enc'),
          't': _value(document, 't'),
        },
      );
  final directory = await http.fetch(url, from: page.url);
  final list = directory.document;
  final elements = list.querySelectorAll('.chapter_item');
  if (elements.isEmpty &&
      list.querySelector('#searchChapterListByName') == null) {
    throw const SiteProblem('无法读取超星章节目录。');
  }
  final enc = _value(list, 'enc');
  final version =
      RegExp(r'\bvar\s+fanyaVersion\s*=\s*(\d+)')
          .firstMatch(directory.text)
          ?.group(1) ??
      '0';
  final chapters = <_Chapter>[];
  for (final element in elements) {
    final match = RegExp(
      r'''toOld\(\s*["']?(\d+)["']?\s*,\s*["']?(\d+)["']?\s*,\s*["']?(\d+)["']?\s*,\s*["']?(\d+)''',
    ).firstMatch(element.attributes['onclick'] ?? '');
    final href = Uri.tryParse(element.attributes['href'] ?? '');
    final parameters = href?.queryParameters.map(
      (name, value) => MapEntry(name.toLowerCase(), value),
    );
    String? attribute(String name) =>
        element.attributes[name] ??
        element.attributes['data-$name'] ??
        element.querySelector('[data-$name]')?.attributes['data-$name'] ??
        parameters?[name];
    final courseId = match?[1] ?? attribute('courseid');
    final chapterId = match?[2] ?? attribute('chapterid');
    final clazz = match?[3] ?? attribute('clazzid');
    final hideType = match?[4] ?? attribute('hidetype') ?? '0';
    if (courseId == null || chapterId == null || clazz == null) continue;
    final title = clean(element.attributes['title'] ?? elementText(element));
    final link = Uri.https(chaoxingStudyHost, '/mycourse/studentstudy', {
      'chapterId': chapterId,
      'courseId': courseId,
      'clazzid': clazz,
      'cpi': cpi,
      'enc': enc,
      'mooc2': '1',
      'hidetype': hideType,
      'fanyaVersion': version,
    });
    chapters.add((
      link: link,
      id: chapterId,
      title: title,
      courseId: courseId,
      clazz: clazz,
      cpi: cpi,
      tasks: ChaoxingChapterTasks.fromDirectoryRow(element),
    ));
  }
  if (elements.isNotEmpty && chapters.isEmpty) {
    throw const SiteProblem('无法识别超星章节的打开方式。');
  }
  return chapters;
}

Future<({ClassroomActivities snapshot, List<ChaoxingQuickActivity> quick})?>
readChaoxingActivities(SiteHttp http, ChaoxingActivityCourse course) async {
  final params = course.page.queryParameters;
  final query = {
    'fid': course.fid,
    'courseId': params['courseid']!,
    'classId': params['clazzid']!,
  };
  final response = await http.fetch(
    course.page.replace(
      path: '/v2/apis/active/student/activelist',
      queryParameters: {...query, 'showNotStartedActive': '1'},
    ),
    from: course.page,
  );
  final raw = jsonDecode(response.text);
  final snapshot = parseChaoxingActivities(raw, course.page, course.title);
  if (snapshot == null) return null;
  final quick = <String, ChaoxingQuickActivity>{};
  final now = DateTime.now();
  for (final row in (raw as Map)['data']['activeList'] as List) {
    if (row is! Map ||
        '${row['activeType']}' != '4' ||
        '${row['status']}' != '1') {
      continue;
    }
    final id = '${row['id']}';
    final activity = snapshot.active[id];
    if (activity == null || !(activity.end?.isAfter(now) ?? true)) continue;
    final key = '${query['classId']}:$id';
    quick[key] = (
      key: key,
      title: activity.title,
      page: course.page.replace(
        path: '/page/answer/stuAnswer',
        queryParameters: {...query, 'activeId': id, 'timetable': '0'},
      ),
    );
  }
  return (snapshot: snapshot, quick: quick.values.toList());
}

ClassroomActivities? parseChaoxingActivities(
  Object? response,
  Uri page,
  String course,
) {
  if (response is! Map ||
      '${response['result']}' != '1' ||
      response['data'] is! Map ||
      response['data']['activeList'] is! List) {
    return null;
  }
  final active = <String, ({String title, DateTime? end})>{};
  for (final row in response['data']['activeList'] as List) {
    if (row is! Map || '${row['status']}' != '1') continue;
    final id = '${row['id']}';
    final type = '${row['activeType']}';
    if (!RegExp(r'^\d{1,20}$').hasMatch(id) ||
        !RegExp(r'^\d{1,4}$').hasMatch(type)) {
      return null;
    }
    if (const {'19', '27', '38', '40', '50', '52', '53'}.contains(type)) {
      continue;
    }
    final category = switch (type) {
      '2' => '签到',
      '4' => '抢答',
      '5' => '主题讨论',
      '42' => '随堂练习',
      _ => '课堂活动',
    };
    final name = clean(
      [row['nameOne'], row['nameTwo']]
          .whereType<String>()
          .map(clean)
          .where((value) => value.isNotEmpty)
          .toSet()
          .join(' · '),
    );
    final millis = int.tryParse('${row['endTime']}');
    active[id] = (
      title: name.isEmpty || name == category
          ? category
          : '$category · ${String.fromCharCodes(name.runes.take(180))}',
      end: millis != null && millis >= 946684800000 && millis < 4133980800000
          ? DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true)
          : null,
    );
  }
  return (page: page, course: course, active: active);
}

Future<List<Work>> _readChapter(
  SiteHttp http,
  _Chapter chapter,
  String course,
  void Function() failed,
  Set<String> excludedWork, {
  bool refreshChapterTasks = false,
}) async {
  final transfer = Uri.https(chaoxingStudyHost, '/mycourse/transfer', {
    'moocId': chapter.courseId,
    'clazzid': chapter.clazz,
    'ut': 's',
    'linkTime': '${DateTime.now().millisecondsSinceEpoch}',
    'refer': chapter.link.toString(),
  });
  final view = await http.fetch(transfer);
  final document = view.document;
  if (view.url.path != '/mycourse/studentstudy') {
    throw const SiteProblem('超星章节入口无法打开。');
  }
  final userAccess = RegExp(r'''\bvar\s+utEnc\s*=\s*["']([^"']+)''')
      .firstMatch(view.text)
      ?.group(1);
  final ajax = view.url
      .resolve('/mooc-ans/mycourse/studentstudyAjax')
      .replace(
        queryParameters: {
          'courseId': chapter.courseId,
          'clazzid': chapter.clazz,
          'chapterId': chapter.id,
          'cpi': chapter.cpi,
          'mooc2': '1',
          'cardIndex': '0',
          'verificationcode': '',
          'editorPreview': _value(document, 'editorPreview').isEmpty
              ? '0'
              : _value(document, 'editorPreview'),
          'microTopicId': _value(document, 'microTopicId').isEmpty
              ? '0'
              : _value(document, 'microTopicId'),
          'toComputer': 'false',
          'isPreviewVideo': 'false',
          'videoWidth': '0',
          'videoHeight': '0',
          'targetVideoJobId': '',
        },
      );
  final tabs = await http.fetch(ajax, from: view.url);
  final tabDocument = tabs.document;
  final frame = tabDocument.querySelector(
    'iframe#mediaiframe, iframe#iframe[src*="/knowledge/cards"], '
    'iframe[src*="/knowledge/cards"]',
  );
  if (frame == null) {
    throw const SiteProblem('超星未提供章节内容。');
  }
  final first = tabs.url.resolve(frame.attributes['src'] ?? '');
  final tabCount = tabDocument
      .querySelectorAll('li[cardid][id^=dct], li[cardid], [data-cardid]')
      .map(
        (element) =>
            element.attributes['cardid'] ??
            element.attributes['data-cardid'] ??
            element.id,
      )
      .where((value) => value.isNotEmpty)
      .toSet()
      .length;
  var chapterTasks = chapter.tasks;
  if (refreshChapterTasks) {
    try {
      final directory = await http.fetch(
        view.url
            .resolve('/mooc-ans/mycourse/studentstudycourselist')
            .replace(
              queryParameters: {
                'courseId': chapter.courseId,
                'chapterId': chapter.id,
                'clazzid': chapter.clazz,
                'cpi': chapter.cpi,
                'mooc2': '1',
                'isMicroCourse': 'false',
              },
            ),
        from: view.url,
      );
      final row = directory.document.getElementById('cur${chapter.id}');
      if (row?.classes.contains('posCatalog_select') == true) {
        chapterTasks = ChaoxingChapterTasks.fromDirectoryRow(row);
      }
    } catch (_) {}
  }
  final work = <Work>[];
  for (var card = 0; card < (tabCount == 0 ? 1 : tabCount); card++) {
    try {
      final url = first.replace(
        queryParameters: {...first.queryParameters, 'num': '$card'},
      );
      final content = await http.fetch(url, from: view.url);
      if (content.document.querySelector('iframe.ans-work-module') == null) {
        continue;
      }
      final found = await _readWork(
        http,
        content,
        first,
        view.url,
        userAccess,
        chapter,
        chapterTasks,
        course,
        card,
        failed,
        excludedWork,
      );
      work.addAll(found);
    } catch (error) {
      if (error is SiteProblem && error.login) rethrow;
      failed();
    }
  }
  return work;
}

Future<List<Work>> _readWork(
  SiteHttp http,
  SitePage content,
  Uri first,
  Uri view,
  String? userAccess,
  _Chapter chapter,
  ChaoxingChapterTasks? chapterTasks,
  String course,
  int card,
  void Function() failed,
  Set<String> excludedWork,
) async {
  final match = RegExp(r'\bmArg\s*=\s*(\{[^\n]*\})\s*;')
      .firstMatch(content.text);
  final config = match == null ? const {} : jsonDecode(match[1]!) as Map;
  final defaults = config['defaults'] as Map? ?? {};
  final attachments = (config['attachments'] as List? ?? []).whereType<Map>();
  final tasks = <Work>[];
  for (final frame in content.document.querySelectorAll(
    'iframe.ans-work-module',
  )) {
    final raw = frame.attributes['data'];
    if (raw == null) {
      failed();
      continue;
    }
    final data = jsonDecode(raw) as Map;
    final workId = '${data['workid'] ?? ''}';
    final jobId = '${data['jobid'] ?? ''}';
    final moduleId = '${data['mid'] ?? ''}';
    if (workId.isEmpty) {
      failed();
      continue;
    }
    final id =
        '${chapter.clazz}:${chapter.id}:$workId:${jobId.isEmpty ? card : jobId}';
    String mid(Map entry) =>
        '${(entry['property'] as Map?)?['mid'] ?? entry['mid']}';
    final sameModule = attachments.where(
      (entry) => moduleId.isNotEmpty && mid(entry) == moduleId,
    );
    final attached =
        sameModule
            .where((entry) => '${entry['jobid'] ?? ''}' == jobId)
            .firstOrNull ??
        attachments
            .where((entry) => '${entry['jobid'] ?? ''}' == jobId)
            .firstOrNull;
    if (const {'', '0', 'null', 'undefined'}.contains(jobId.toLowerCase()) ||
        attached == null &&
            sameModule.any((entry) => '${entry['jobid'] ?? ''}'.isEmpty)) {
      excludedWork.add('${Site.chaoxing.name}:$id');
      continue;
    }
    if (attached == null) {
      failed();
      continue;
    }
    final title = clean('${data['title'] ?? chapter.title}');
    final date = _titleDeadline(title) ?? _titleDeadline(chapter.title);
    final item = Work(
      id: id,
      site: Site.chaoxing,
      title: title.isEmpty ? chapter.title : title,
      course: '$course · ${chapter.title}',
      state: WorkState.unknown,
      chapterTasks: chapterTasks,
      dateHint: date,
      url: card == 0
          ? view
          : view.replace(fragment: 'chapter-card-${card + 1}'),
    );
    if (attached['enc'] == null || userAccess == null) {
      failed();
      tasks.add(item.markStale());
      continue;
    }
    final source = frame.attributes['src'] ?? '';
    final module = content.url.resolve(
      source.isEmpty && frame.attributes['module'] == 'work'
          ? '/ananas/modules/work/index.html'
          : source,
    );
    if (!Site.chaoxing.permits(module) ||
        module.path != '/ananas/modules/work/index.html') {
      failed();
      tasks.add(item.markStale());
      continue;
    }
    final url = content.url
        .resolve('/mooc-ans/api/work')
        .replace(
          queryParameters: {
            'api': '1',
            'workId': data['schoolid'] == null
                ? workId
                : '${data['schoolid']}-$workId',
            'jobid': jobId,
            'originJobId': '${data['_jobid'] ?? ''}',
            'needRedirect': 'true',
            'skipHeader': 'true',
            'ut': 's',
            'knowledgeid': '${defaults['knowledgeid'] ?? chapter.id}',
            'ktoken': '${defaults['ktoken'] ?? ''}',
            'cpi': '${defaults['cpi'] ?? chapter.cpi}',
            'clazzId': '${defaults['clazzId'] ?? chapter.clazz}',
            'enc': '${attached['enc']}',
            'utenc': userAccess,
            'type': data['worktype'] == 'workB' ? 'b' : '',
            'mooc2': first.queryParameters['mooc2'] ?? '1',
            'courseid': chapter.courseId,
          },
        );
    try {
      final page = await http.fetch(url, from: module);
      tasks.add(parseChaoxingWork(page.document, item));
    } catch (error) {
      if (error is SiteProblem && error.login) rethrow;
      failed();
      tasks.add(item.markStale());
    }
  }
  return tasks;
}

const _titleDate = r'(?:(?:\d{4})\s*[-/年]\s*)?\d{1,2}\s*[-/月]\s*\d{1,2}(?:日)?';

final _parenthesizedDeadline = RegExp(
  '[（(]\\s*(?:截止\\s*[:：]?\\s*)?($_titleDate)\\s*(?:截止)?\\s*[）)]',
);
final _markedDeadline = RegExp(
  '(?:截止(?:日期|时间)?\\s*[:：]?\\s*($_titleDate)|($_titleDate)\\s*截止)',
);
final _trailingDeadline = RegExp('(?:^|\\s)($_titleDate)\\s*\$');

String? _titleDeadline(String title) {
  final marked = _markedDeadline.firstMatch(title);
  return _parenthesizedDeadline.firstMatch(title)?.group(1) ??
      marked?.group(1) ??
      marked?.group(2) ??
      _trailingDeadline.firstMatch(title)?.group(1);
}

Work parseChaoxingWork(Document document, Work item) {
  final panel = document.querySelector('#RightCon');
  if (panel == null) throw const SiteProblem('无法识别超星章节测验。');
  final status = elementText(panel.querySelector('.testTit_status'));
  final heading = panel.querySelector('.ceyan_name');
  final details = elementText(heading);
  final maximum = _labelledNumber(details, r'满分');
  final total = panel.querySelector('.achievement');
  final score =
      double.tryParse(elementText(total?.querySelector('i'))) ??
      _labelledNumber(elementText(total), r'本次成绩|总分|得分');
  final deadline = RegExp(r'(?:截止(?:时间)?|结束时间)\s*[:：]\s*(.{1,100})')
      .firstMatch(elementText(panel))
      ?.group(1);
  final title = elementText(heading?.querySelector('h3'));
  final awaitingReview = RegExp(r'待批阅|未批阅|批阅中').hasMatch(status);
  final submitted = awaitingReview || RegExp(r'已完成|已提交|已批阅').hasMatch(status);
  final closed = RegExp(r'已截止\s*[,，、]?\s*不能作答').hasMatch(details);
  final state = submitted
      ? WorkState.submitted
      : closed
      ? WorkState.closed
      : RegExp(r'待完成|未完成').hasMatch(status)
      ? WorkState.pending
      : RegExp(r'进行中|未提交|继续').hasMatch(status)
      ? WorkState.inProgress
      : score != null
      ? WorkState.submitted
      : WorkState.unknown;
  return Work(
    id: item.id,
    site: item.site,
    title: title.isEmpty ? item.title : title,
    course: item.course,
    state: state,
    due: deadline == null ? null : parseDeadline(deadline),
    dateHint: _titleDeadline(title) ?? item.dateHint,
    score: score,
    maximum: maximum,
    gradeStatus: awaitingReview
        ? WorkGradeStatus.awaitingReview
        : state == WorkState.submitted && (score == null || maximum == null)
        ? WorkGradeStatus.notShown
        : null,
    url: item.url,
    progress: ChapterProgress.fromDocument(document),
    chapterTasks: item.chapterTasks,
  );
}

double? _labelledNumber(String text, String label) => double.tryParse(
  RegExp('(?:$label)\\s*[:：]?\\s*(\\d+(?:\\.\\d+)?)')
          .firstMatch(text)
          ?.group(1) ??
      '',
);
