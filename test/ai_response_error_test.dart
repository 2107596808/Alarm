import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/study.dart';

void main() {
  for (final (status, stream, body, expected) in [
    (
      401,
      false,
      '{"error":{"message":"invalid key secret-test"}}',
      'HTTP 401：invalid key [已隐藏]',
    ),
    (200, false, '{"error":{"message":"quota exhausted"}}', 'quota exhausted'),
    (200, true, '{"error":"model unavailable"}', 'model unavailable'),
    (
      200,
      true,
      'data: {"error":{"message":"upstream overload"}}\n\ndata: [DONE]\n',
      'upstream overload',
    ),
    (200, true, 'data: [DONE]\n', '未返回答案正文'),
    (200, false, '', '空响应'),
  ]) {
    test('AI 失败保留原因 $expected', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        await request.drain<void>();
        request.response.statusCode = status;
        request.response.write(body);
        await request.response.close();
      });
      const blank = Blank('1', '测试', '2+2', 1, 1);
      final result = await draftAnswers(
        AiSettings('http://127.0.0.1:${server.port}', 'test', 'secret-test'),
        Site.classviva,
        [blank],
        onThinking: stream ? (_) {} : null,
      );
      expect(result.answers, isEmpty);
      expect(result.skipped[blank], contains(expected));
      expect(result.skipped[blank], isNot(contains('secret-test')));
    });
  }
}
