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
}
