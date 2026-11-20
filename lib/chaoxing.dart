import 'dart:convert';

import 'package:html/dom.dart';

import 'sites.dart';
import 'study.dart';
import 'chapter_progress.dart';

typedef _Course = ({Uri entry, String title});
typedef _Chapter = ({
  Uri link,
  String title,
  String id,
  String courseId,
  String clazz,
  String cpi,
});

String _value(Document document, String id) =>
    document.querySelector('#$id')?.attributes['value'] ?? '';

Future<SiteSync> syncChaoxing(SiteHttp http) async {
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
  var failures = 0;
  for (final course in courses.values) {
    try {
      final chapters = await _chapters(http, course);
      final batches = await readBatches(
        chapters,
        (chapter) =>
            _readChapter(http, chapter, course.title, () => failures++),
        failed: (_) => failures++,
      );
      for (final item in batches.whereType<List<Work>>().expand(
        (items) => items,
      )) {
        allWork[item.key] = item;
      }
    } catch (error) {
      if (error is SiteProblem && error.login) rethrow;
      failures++;
    }
  }
  return SiteSync(
    work: allWork.values.toList(),
    failures: failures,
    workCount: allWork.values.where((item) => !item.stale).length,
  );
}

Future<List<_Chapter>> _chapters(SiteHttp http, _Course course) async {
  final page = await http.fetch(course.entry);
  final document = page.document;
  final path = document
      .querySelector('a[data-url*="/mycourse/studentcourse"]')
      ?.attributes['data-url'];
  if (path == null) throw const SiteProblem('超星课程缺少章节入口。');
  final courseId = _value(document, 'courseid');
  final clazz = _value(document, 'clazzid');
  final cpi = _value(document, 'cpi');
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
      r'''toOld\(\s*'(\d+)'\s*,\s*'(\d+)'\s*,\s*'(\d+)'\s*,\s*(\d+)''',
    ).firstMatch(element.attributes['onclick'] ?? '');
    if (match == null) continue;
    final chapterId = match[2]!;
    final title = clean(element.attributes['title'] ?? elementText(element));
    final link = Uri.https(chaoxingStudyHost, '/mycourse/studentstudy', {
      'chapterId': chapterId,
      'courseId': match[1]!,
      'clazzid': match[3]!,
      'cpi': cpi,
      'enc': enc,
      'mooc2': '1',
      'hidetype': match[4]!,
      'fanyaVersion': version,
    });
    chapters.add((
      link: link,
      id: chapterId,
      title: title,
      courseId: match[1]!,
      clazz: match[3]!,
      cpi: cpi,
    ));
  }
  if (elements.isNotEmpty && chapters.isEmpty) {
    throw const SiteProblem('无法识别超星章节的打开方式。');
  }
  return chapters;
}

Future<List<Work>> _readChapter(
  SiteHttp http,
  _Chapter chapter,
  String course,
  void Function() failed,
) async {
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
  final tabCount = tabDocument.querySelectorAll('li[cardid][id^=dct]').length;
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
        course,
        card,
        failed,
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
  String course,
  int card,
  void Function() failed,
) async {
  final match = RegExp(r'\bmArg\s*=\s*(\{[^\n]*\})\s*;')
      .firstMatch(content.text);
  if (match == null) throw const SiteProblem('超星章节测验的任务信息不可用。');
  final config = jsonDecode(match[1]!) as Map;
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
    if (workId.isEmpty) {
      failed();
      continue;
    }
    final attached = attachments
        .where(
          (entry) =>
              '${entry['jobid'] ?? ''}' == jobId &&
              '${(entry['property'] as Map?)?['mid'] ?? entry['mid']}' ==
                  '${data['mid']}',
        )
        .firstOrNull;
    final title = clean('${data['title'] ?? chapter.title}');
    final date = RegExp(
      r'[（(]\s*(?:截止\s*[:：]?\s*)?(\d{1,2}[-/月]\d{1,2}(?:日)?)\s*(?:截止)?\s*[）)]',
    ).firstMatch(chapter.title)?.group(1);
    final item = Work(
      id: '${chapter.clazz}:${chapter.id}:$workId:${jobId.isEmpty ? card : jobId}',
      site: Site.chaoxing,
      title: title.isEmpty ? chapter.title : title,
      course: '$course · ${chapter.title}',
      state: WorkState.unknown,
      dateHint: date,
      url: card == 0
          ? view
          : view.replace(fragment: 'chapter-card-${card + 1}'),
    );
    if (attached == null || attached['enc'] == null || userAccess == null) {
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

Work parseChaoxingWork(Document document, Work item) {
  final panel = document.querySelector('#RightCon');
  if (panel == null) throw const SiteProblem('无法识别超星章节测验。');
  final status = elementText(panel.querySelector('.testTit_status'));
  final heading = panel.querySelector('.ceyan_name');
  final maximum = _labelledNumber(elementText(heading), r'满分');
  final score = double.tryParse(
    elementText(
      panel.querySelector(
        '.achievement i, .newAnswerScore .scoreNum, .answerScore .scoreNum',
      ),
    ),
  );
  final deadline = RegExp(r'(?:截止(?:时间)?|结束时间)\s*[:：]\s*(.{1,100})')
      .firstMatch(elementText(panel))
      ?.group(1);
  final title = elementText(heading?.querySelector('h3'));
  final state = RegExp(r'待完成|未完成').hasMatch(status)
      ? WorkState.pending
      : RegExp(r'进行中|未提交|继续').hasMatch(status)
      ? WorkState.inProgress
      : RegExp(r'已完成|已提交|待批阅|已批阅').hasMatch(status) || score != null
      ? WorkState.submitted
      : WorkState.unknown;
  return Work(
    id: item.id,
    site: item.site,
    title: title.isEmpty ? item.title : title,
    course: item.course,
    state: state,
    due: deadline == null ? null : parseDeadline(deadline),
    dateHint: item.dateHint,
    score: score,
    maximum: maximum,
    url: item.url,
    progress: ChapterProgress.fromDocument(document),
  );
}

double? _labelledNumber(String text, String label) => double.tryParse(
  RegExp('$label\\s*[:：]?\\s*(\\d+(?:\\.\\d+)?)').firstMatch(text)?.group(1) ??
      '',
);
