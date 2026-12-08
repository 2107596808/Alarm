import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/gdut_api.dart';

/// 用真实录制的广工登录页验证表单解析。
///
/// HAR 在 `ALARM_HAR_DIR` 下时才跑，没有就跳过 —— 只输出结构与计数，
/// 不回放凭据。
void main() {
  final directory = Platform.environment['ALARM_HAR_DIR'];
  final file = directory == null
      ? null
      : File('$directory${Platform.pathSeparator}jxfw.gdut.edu.cn.har');

  test('真实登录页能提取 salt 并组装完整表单', () {
    if (file == null || !file.existsSync()) {
      markTestSkipped('没有录制广工 HAR。');
      return;
    }
    final har = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final entries = ((har['log'] as Map)['entries'] as List).whereType<Map>();
    final page = entries.firstWhere((entry) {
      final request = entry['request'] as Map;
      final url = request['url'] as String;
      return url.contains('authserver.gdut.edu.cn/authserver/login') &&
          (entry['response'] as Map)['status'] == 200;
    }, orElse: () => const {});
    if (page.isEmpty) {
      markTestSkipped('HAR 里没有广工登录页。');
      return;
    }
    final content = (page['response'] as Map)['content'] as Map;
    final text = content['text'] as String? ?? '';
    final pageHtml = content['encoding'] == 'base64'
        ? utf8.decode(base64Decode(text))
        : text;

    final salt = extractGdutSalt(pageHtml);
    expect(salt, isNotNull, reason: '真实登录页必须带 pwdEncryptSalt');
    expect(salt!.length, 16, reason: 'salt 必须是 16 字节，AES-128 才能构造');

    final form = buildGdutSsoForm(pageHtml, '2024000001', 'Test1234', salt);
    expect(form['cllt'], 'userNameLogin');
    expect(form['dllt'], 'generalLogin');
    expect(form['_eventId'], 'submit');
    expect(form['username'], '2024000001');
    expect(form.containsKey('lt'), isTrue);
    expect(form['password'], isNotEmpty);
    // 页面带来的二维码登录标记必须被覆盖掉。
    expect(form['cllt'], isNot('qrLogin'));
    // hidden 字段应保留，包括 CAS 表单里 name 为空的那个。
    expect(form.length, greaterThan(5));
  }, skip: file == null || !file.existsSync());
}
