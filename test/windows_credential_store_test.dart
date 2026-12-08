import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/windows_credential_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const legacy = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('Windows 凭据保留旧键，删除后不会从旧存储恢复', () async {
    final directory = await Directory.systemTemp.createTemp(
      'alarm-credentials-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final legacyItems = {'account.gdut': 'fixture-legacy'};
    messenger.setMockMethodCallHandler(legacy, (call) async {
      final key = call.arguments['key'] as String;
      if (call.method == 'read') return legacyItems[key];
      if (call.method == 'delete') legacyItems.remove(key);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(legacy, null));
    final storage = WindowsCredentialStore(() async => directory);
    expect(await storage.read('account.gdut'), 'fixture-legacy');
    await storage.write('account.gdut', 'fixture-current');
    await storage.write('account.chaoxing', 'fixture-chaoxing');
    final reopened = WindowsCredentialStore(() async => directory);
    expect(await reopened.read('account.gdut'), 'fixture-current');
    expect(await reopened.read('account.chaoxing'), 'fixture-chaoxing');
    await reopened.write('account.gdut', null);
    expect(await reopened.read('account.gdut'), isNull);
    expect(await reopened.read('account.chaoxing'), 'fixture-chaoxing');
  }, skip: !Platform.isWindows);

  test('Windows 凭据无法解密时停止写入并保留原文件', () async {
    final directory = await Directory.systemTemp.createTemp(
      'alarm-credentials-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/flutter_secure_storage.dat');
    final original = Uint8List.fromList([1, 2, 3, 4]);
    await file.writeAsBytes(original);
    final storage = WindowsCredentialStore(() async => directory);
    await expectLater(
      storage.write('account.gdut', 'fixture-value'),
      throwsA(isA<Exception>()),
    );
    expect(await file.readAsBytes(), original);
  }, skip: !Platform.isWindows);
}
