import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:study_alarm/app_update.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('更新功能可从原生程序读取已安装版本', (tester) async {
    final installed = await AppUpdater().installedRelease();
    expect(() => Version.parse(installed.name), returnsNormally);
    if (installed.os == 'android') {
      expect(installed.build, greaterThan(0));
      expect(installed.arch, isIn(['aarch64', 'armv7', 'x86_64', 'i686']));
    } else {
      expect(installed.os, 'windows');
      expect(installed.arch, 'x86_64');
    }
  });

  testWidgets('Windows 安装器校验失败时保留当前进程和下载包', (tester) async {
    final staging = await Directory.systemTemp.createTemp('安装回归 ');
    addTearDown(() => staging.delete(recursive: true));

    final file = await File.fromUri(staging.uri.resolve('update.zip'))
        .writeAsString('invalid ZIP');
    final log = File.fromUri(staging.uri.resolve('windows-update.log'));
    await expectLater(
      AppUpdater().startWindowsInstaller(file, logFile: log),
      throwsA(
        isA<UpdateProblem>().having(
          (problem) => problem.message,
          'message',
          contains('安装器启动失败（1）'),
        ),
      ),
    );
    expect(await file.exists(), isTrue);
    expect(
      await File.fromUri(staging.uri.resolve('installer.ready')).exists(),
      isFalse,
    );
    expect(await log.readAsString(), contains('Update failed:'));
  }, skip: !Platform.isWindows);
}
