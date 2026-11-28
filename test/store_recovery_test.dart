import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/study.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
