import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/sites.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/unipus.dart';

const _book = (id: '2030', courseId: 'course-v2:fixture+book+1', title: '英语教材');
final _now = DateTime.utc(2026, 11, 24);

Map _leaf({bool required = true, Object? pass = 0, Object? due}) => {
  'strategies': {'required': required, 'end_time': due},
  'state': {'pass': pass},
};

Work? _unit(Map leafs, {Map overview = const {}}) => parseUnipusUnit(
  book: _book,
  unit: 'u2',
  label: 'Unit 2',
  overview: overview,
  progress: {'unit_id': 'u2', 'leafs': leafs},
  now: _now,
);

const _course = {
  'units': [
    {
      'name': 'Person to person',
      'url': 'u2',
      'children': [
        {
          'name': 'Listening 2',
          'url': 'u2g1',
          'children': [
            {
              'name': 'While you listen',
              'url': 'u2g2',
              'children': [
                {'name': 'Task 1', 'url': 'u2g3', 'role': 'group'},
                {'name': 'Task 2', 'url': 'u2g4', 'role': 'group'},
              ],
            },
          ],
        },
      ],
    },
  ],
};

void main() {
  test('U校园课程列表读取教材标识，确认空列表与错误响应有区别', () {
    const resource = {'id': 2030, 'instanceId': 'course-v2:fixture+book+1'};
    expect(
      parseUnipusBooks({
        'code': 1,
        'value': {
          'courseList': [
            {
              'name': '英语教材',
              'courseResourceList': [
                resource,
                resource,
                {'instanceId': 'pdf:1'},
              ],
            },
          ],
        },
      }),
      [_book],
    );
    expect(
      parseUnipusBooks({
        'code': 1,
        'value': {'courseList': []},
      }),
      isEmpty,
    );
    expect(
      () => parseUnipusBooks({'code': 1, 'value': {}}),
      throwsA(isA<SiteProblem>()),
    );
    expect(
      () => unipusProgress({'code': 1, 'rt': {}}),
      throwsA(isA<SiteProblem>()),
    );
  });

  test('仅按任务的必修标记统计，忽略选修状态和截止时间', () {
    final upcoming = _now.add(const Duration(hours: 8));
    final work = _unit({
      'g1': _leaf(
        pass: 1,
        due: _now.add(const Duration(hours: 2)).millisecondsSinceEpoch,
      ),
      'g2': _leaf(due: '${upcoming.millisecondsSinceEpoch ~/ 1000}'),
      'g3': _leaf(
        due: _now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
      ),
      'g4': _leaf(
        required: false,
        due: _now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      ),
    })!;
    expect(work.title, 'Unit 2 · 必修 1/3');
    expect(work.state, WorkState.inProgress);
    expect(work.due, upcoming);
    final restored = Work.fromJson(work.toJson());
    expect(restored.url, work.url);
    expect(unipusTargetUnit(restored.url!), 'u2');
    expect(
      unipusTargetUnit(restored.url!.replace(host: 'example.test')),
      isNull,
    );
    final data = StudyData()
      ..updateWork(Site.unipus, [restored], complete: true);
    data.checkDeadlines(_now, site: Site.unipus);
    data.checkDeadlines(_now, site: Site.unipus);
    expect(data.unread.single.workKey, work.key);
  });

  test('纯选修不生成待办，完成和缺失状态分别处理', () {
    const requiredOverview = {
      'state': {'required': true},
    };
    expect(
      _unit({'g1': _leaf(required: false)}, overview: requiredOverview),
      isNull,
    );
    expect(
      () => _unit({}, overview: requiredOverview),
      throwsA(isA<SiteProblem>()),
    );
    final done = _unit({'g1': _leaf(pass: '1'), 'g2': _leaf(required: false)})!;
    expect(done.title, 'Unit 2 · 必修 1/1');
    expect(done.status, '已完成');
    expect(done.due, isNull);
    final unknown = _unit({'g1': _leaf(pass: null)})!;
    expect(unknown.state, WorkState.unknown);
    expect(unknown.due, isNull);
    final data = StudyData()..updateWork(Site.unipus, [done], complete: true);
    data.checkDeadlines(_now, site: Site.unipus);
    expect(data.notices, isEmpty);
    data.updateWork(Site.unipus, [], complete: false);
    expect(data.work[done.key]?.state, WorkState.submitted);
    expect(data.work[done.key]?.stale, isTrue);
    data.updateWork(Site.unipus, [], complete: true);
    expect(data.work, isEmpty);
  });

  test('任务目录保留教材层级，只收录必修并持久化', () {
    final tasks = parseUnipusTasks(
      book: _book,
      unit: 'u2',
      label: 'Unit 2',
      overview: const {},
      progress: {
        'unit_id': 'u2',
        'leafs': {
          'u2g3': _leaf(pass: 1),
          'u2g4': _leaf(),
          'optional': _leaf(required: false),
        },
      },
      course: _course,
    );
    expect(tasks.map((task) => task.title), ['Task 1', 'Task 2']);
    expect(
      tasks.first.course,
      '英语教材 · Unit 2 · Listening 2 · While you listen',
    );
    expect(tasks.last.state, WorkState.pending);
    expect(unipusTargetTask(tasks.last.url!), 'u2g4');
    expect(unipusTargetUnit(tasks.last.url!), isNull);
    expect(unipusTaskUnit(tasks.last.url!), 'u2');
    final data = StudyData()..updateCatalog(tasks, complete: true);
    expect(data.catalog, hasLength(2));
    expect(data.work, isEmpty);
    final restored = StudyData.fromJson(data.toJson());
    expect(restored.catalog.keys, data.catalog.keys);
    expect(restored.catalog[data.catalog.keys.last]?.url, tasks.last.url);
    restored.updateCatalog([tasks.last], complete: true);
    expect(restored.catalog, hasLength(1));
  });

  test('本地截止时间随作业恢复，修改和清除时更新提醒', () {
    final work = _unit({'g1': _leaf()})!;
    final local = _now.add(const Duration(hours: 6));
    final data = StudyData()..mergeWork([work]);
    data.setLocalDeadline(work, local, _now);
    expect(data.deadlineLabel(work, _now), '本地截止 ${formatChina(local)}');
    expect(data.unread.single.workKey, work.key);
    final previous = data.notices.single.id;
    data.read.add(previous);

    final restored = StudyData.fromJson(data.toJson());
    final cached = restored.work[work.key]!;
    expect(restored.localDeadline(cached), local);
    expect(restored.reminderDeadline(cached, _now), local);
    expect(restored.unread, isEmpty);

    final later = local.add(const Duration(hours: 1));
    restored.setLocalDeadline(cached, later, _now);
    expect(restored.unread.single.id, isNot(previous));
    expect(restored.read, isEmpty);
    restored.setLocalDeadline(cached, null, _now);
    expect(restored.reminderDeadline(cached, _now), isNull);
    expect(restored.notices, isEmpty);
    expect(StudyData.fromJson(restored.toJson()).localDeadline(cached), isNull);
  });

  test('原站截止时间优先，作业完成后撤下本地截止提醒', () {
    final pending = _unit({'g1': _leaf()})!;
    final local = _now.add(const Duration(hours: 4));
    final official = _now.add(const Duration(hours: 10));
    final done = _unit({'g1': _leaf(pass: 1)})!;
    final data = StudyData()..mergeWork([pending]);
    data.setLocalDeadline(pending, local, _now);
    expect(data.notices.single.detail, contains('本地截止'));
    data.mergeWork([done]);
    expect(data.notices, isEmpty);

    final scheduled = _unit({
      'g1': _leaf(due: official.millisecondsSinceEpoch),
    })!;
    data.mergeWork([scheduled]);
    data.checkDeadlines(_now, site: Site.unipus);
    expect(data.localDeadline(scheduled), local);
    expect(data.reminderDeadline(scheduled, _now), official);
    expect(data.notices.single.detail, contains(formatChina(official)));
    expect(data.notices.single.detail, isNot(contains('本地截止')));

    data.mergeWork([done]);
    expect(data.notices, isEmpty);
    data.updateWork(Site.unipus, [], complete: true);
    expect(data.localDeadline(pending), isNull);
  });

  final harDirectory = Platform.environment['ALARM_HAR_DIR'];
  test('U校园 HAR 回放统计六个单元的 129 个必修任务点', () {
    final capture = jsonDecode(
      File('$harDirectory/ucontent.unipus.cn.har').readAsStringSync(),
    ) as Map;
    final latest = <String, Map>{};
    final detailBindings = <String>{};
    final tutorialIds = <String>{};
    Map? overview;
    for (final entry in (capture['log']['entries'] as List).cast<Map>()) {
      final request = entry['request'] as Map;
      final url = Uri.parse(request['url'] as String);
      if (url.host == 'uai.unipus.cn' &&
          url.path == '/api/tla/courseStudy/courseDetail' &&
          request['method'] == 'POST' &&
          entry['response']['status'] == 200) {
        final referer = (request['headers'] as List).cast<Map>().firstWhere(
          (header) => (header['name'] as String).toLowerCase() == 'referer',
        );
        final directory = Uri.parse(referer['value'] as String);
        final body = jsonDecode(request['postData']['text'] as String) as Map;
        expect(directory.path, startsWith('/app/cmgt/resource-detail/'));
        expect(directory.pathSegments.last, '${body['courseResourceId']}');
        expect(body['resourceId'] == body['courseInstanceId'], isFalse);
        detailBindings.add(body['courseInstanceId'] as String);
      }
      if (request['method'] != 'GET' ||
          url.host != 'ucontent.unipus.cn' ||
          !url.path.startsWith('/course/api/v2/course_progress/')) {
        continue;
      }
      final content = entry['response']['content'] as Map;
      final text = content['text'];
      if (text is! String) continue;
      final payload = content['encoding'] == 'base64'
          ? utf8.decode(base64Decode(text))
          : text;
      final result = unipusProgress(jsonDecode(payload) as Map);
      final tutorial = result['tutorialId'] as String;
      expect(tutorial == url.pathSegments[4], isTrue);
      tutorialIds.add(tutorial);
      if (result['unit_id'] case final String unit) {
        latest[unit] = result;
      } else {
        overview = result['units'] as Map;
      }
    }
    expect(
      detailBindings.isNotEmpty && detailBindings.containsAll(tutorialIds),
      isTrue,
    );
    expect(overview?.keys, ['u1', 'u2', 'u3', 'u4', 'u5', 'u6']);
    expect(latest, hasLength(6));
    final works = [
      for (final unit in overview!.keys.cast<String>())
        parseUnipusUnit(
          book: _book,
          unit: unit,
          label: '',
          overview: overview[unit] as Map,
          progress: latest[unit]!,
          now: _now,
        )!,
    ];
    expect(works.map((work) => work.title), [
      '第 1 单元 · 必修 2/21',
      '第 2 单元 · 必修 0/21',
      '第 3 单元 · 必修 0/21',
      '第 4 单元 · 必修 0/23',
      '第 5 单元 · 必修 0/21',
      '第 6 单元 · 必修 0/22',
    ]);
    expect(works.map((work) => work.due), everyElement(isNull));
  }, skip: harDirectory == null);
}
