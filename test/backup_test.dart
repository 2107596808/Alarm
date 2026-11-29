import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/backup_protection.dart';
import 'package:study_alarm/material_backup.dart';
import 'package:study_alarm/materials.dart';
import 'package:study_alarm/platform_backup.dart';
import 'package:study_alarm/study.dart';
import 'package:study_alarm/transfer_selection.dart';

void main() {
  test('单份资料损坏不会拦截其他资料，保留损坏文件', () async {
    final folder = await Directory.systemTemp.createTemp('study-material-');
    addTearDown(() => folder.delete(recursive: true));
    final library = MaterialLibrary(folder);
    await library.add(
      '17',
      title: 'Unit 2',
      chapter: '第二单元',
      excerpts: const [MaterialExcerpt('第 1 页', 'Valid passage.')],
    );
    const malformed = '{"title"';
    final truncated = await File('${folder.path}/materials/17/1-1.json')
        .writeAsString(malformed);
    final invalid = await File(
      '${folder.path}/materials/17/1-2.json',
    ).writeAsString('{"title":"坏资料","chapter":"","excerpts":[["第 1 页",42]]}');
    var skipped = 0;
    final result = await library.load('17', onSkipped: () => skipped++);
    expect(result.single.excerpts.single.text, 'Valid passage.');
    expect(skipped, 2);
    expect(await truncated.readAsString(), malformed);
    expect(await invalid.exists(), isTrue);
  });

  test('课程资料备份保留出处和章节，不携带本机 ID 或未选资料', () {
    const material = CourseMaterial('private-id', 'Unit 2 Text A', '第二单元', [
      MaterialExcerpt('PDF 第 15 页', 'The selected paragraph.'),
    ]);
    final bytes = encodeMaterialBackup([material]);
    expect(utf8.decode(bytes), isNot(contains('private-id')));
    final result = decodeMaterialBackup(bytes);
    expect(result.single.toJson(), material.toJson());
    expect(materialBackupKey(result.single), materialBackupKey(material));
    expect(
      () => decodeMaterialBackup(
        utf8.encode(
          '{"format":"StudyAlarm.materials","version":1,"materials":[{"id":"../","title":"Unsafe","chapter":"x","excerpts":[["PDF 第 1 页",42]]}]}',
        ),
      ),
      throwsA(isA<MaterialProblem>()),
    );
  });

  test('加密备份不泄露密钥，错误口令或篡改均无法打开', () async {
    final data = Uint8List.fromList(utf8.encode('sample-secret-key'));
    const password = 'local-backup-passphrase';
    final first = await protectBackup(data, password);
    final second = await protectBackup(data, password);
    expect(isProtectedBackup(first), isTrue);
    expect(utf8.decode(first), isNot(contains('sample-secret-key')));
    expect(first, isNot(second));
    expect(await unlockBackup(first, password), data);
    await expectLater(
      unlockBackup(first, 'wrong-password'),
      throwsFormatException,
    );
    final changed = jsonDecode(utf8.decode(first)) as Map;
    final cipher = base64Decode(changed['data'] as String);
    cipher[0] ^= 1;
    changed['data'] = base64Encode(cipher);
    final tampered = Uint8List.fromList(utf8.encode(jsonEncode(changed)));
    await expectLater(unlockBackup(tampered, password), throwsFormatException);
  });

  test('平台备份排除公共登录和过期 Cookie，保留原站 Cookie 属性', () {
    Map<String, Object?> row(String host, {int? expires, String? domain}) => {
      'url': 'https://$host/',
      'name': 'id',
      'value': 'fixture',
      'domain': domain ?? host,
      'path': '/',
      'secure': true,
      'httpOnly': true,
      'sameSite': 'Lax',
      'expires': expires,
    };
    final cookies = portableSessions([
      row('login.microsoftonline.com'),
      row('classviva.hkust-gz.edu.cn', domain: '.hkust-gz.edu.cn'),
      row('authserver.gdut.edu.cn'),
      row('sso.unipus.cn'),
      row('passport2.chaoxing.com'),
      row('ucontent.unipus.cn', expires: 1),
      row('mooc1.chaoxing.com'),
    ]);
    expect(cookies.single.site, Site.chaoxing);
    final document = PlatformBackup({
      Site.gdut: const SiteCredentials(
        'test-account',
        'test-password',
        autoLogin: false,
      ),
      Site.classviva: const SiteCredentials(
        'math-account',
        'test-password',
        classvivaRoute: ClassvivaLoginRoute.platform,
      ),
    }, cookies);
    final result = PlatformBackup.decode(document.encode());
    expect(result.accounts[Site.gdut]?.autoLogin, isFalse);
    expect(
      result.accounts[Site.classviva]?.classvivaRoute,
      ClassvivaLoginRoute.platform,
    );
    expect(result.sessions.single.toJson(), cookies.single.toJson());
  });

  testWidgets('仅选普通项会取消先前选中的敏感项', (tester) async {
    TransferSelection<int>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await selectTransferItems(
              context,
              title: '配置备份',
              action: '继续导出',
              items: const [
                (value: 1, title: '答题模型', subtitle: null),
                (value: 2, title: '答题 API Key', subtitle: null),
              ],
              sensitive: const {2},
              requires: const {2: 1},
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    final secret = find.widgetWithText(CheckboxListTile, '答题 API Key');
    expect(tester.widget<CheckboxListTile>(secret).value, isFalse);
    await tester.tap(find.text('取消全选'));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(secret).onChanged, isNull);
    await tester.tap(find.text('仅选普通项'));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(secret).value, isFalse);
    await tester.tap(find.text('全选（含敏感项）'));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(secret).value, isTrue);
    await tester.tap(find.text('仅选普通项'));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(secret).value, isFalse);
    await tester.tap(find.text('继续导出'));
    await tester.pumpAndSettle();
    expect(result?.items, [1]);
  });
}
