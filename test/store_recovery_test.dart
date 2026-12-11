import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/study.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('启动失败后同一存储实例可以重新打开并保留数据', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('study-retry-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/study.json');
    await file.writeAsString('{invalid');
    final store = StudyStore(supportDirectory: directory);
    await expectLater(
      store.open(recoverCorruption: false),
      throwsFormatException,
    );
    await file.writeAsString('{"read":["previous-notice"]}');
    expect((await store.open()).read, {'previous-notice'});
  });

  test('保存后的快照可以连续打开且仍是对象 JSON', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('study-save-');
    addTearDown(() => directory.delete(recursive: true));
    final store = StudyStore(supportDirectory: directory);
    await store.open();
    final data = StudyData()..nearDays = 3;

    await store.save(data);
    data.nearDays = 7;
    await store.save(data);
    await store.writesSettled;
    final reopened = await store.open();
    expect(reopened.nearDays, 7);
    final decoded = jsonDecode(
      await File('${directory.path}/study.json').readAsString(),
    );
    expect(decoded, isA<Map>());
  });

  test('同一 settings 文件的连续保存不会互相覆盖临时文件', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('study-settings-');
    addTearDown(() => directory.delete(recursive: true));
    final store = StudyStore(supportDirectory: directory);
    await store.open();

    await Future.wait([
      store.saveLocalSettings('reminders', {'value': 1}),
      store.saveLocalSettings('reminders', {'value': 2}),
    ]);
    expect(await store.readLocalSettings('reminders'), {'value': 2});
  });

  test('替换中断后会从备份恢复学习快照', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('study-backup-');
    addTearDown(() => directory.delete(recursive: true));
    final backup = File('${directory.path}/study.json.bak');
    await backup.writeAsString('{"nearDays": 4}');

    final data = await StudyStore(supportDirectory: directory).open();
    expect(data.nearDays, 4);
    expect(await File('${directory.path}/study.json').exists(), isTrue);
    expect(await backup.exists(), isFalse);
  });

  test('损坏的学习数据会先备份再以空数据启动', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('study-store-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/study.json');
    await file.writeAsString('{"work": "not-a-list"}');

    final data = await StudyStore(supportDirectory: directory).open();

    expect(data.work, isEmpty);
    expect(data.notices, isEmpty);
    expect(await file.exists(), isFalse);
    final backups = directory
        .listSync()
        .whereType<File>()
        .where((entry) => entry.path.contains('study.corrupt-'))
        .toList();
    expect(backups, hasLength(1));
    expect(await backups.single.readAsString(), contains('not-a-list'));
  });
}
