import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/question_images.dart';

void main() {
  const blank = Blank(
    'one',
    '第 1 空',
    '选择 [题图 1] 中的单词',
    1,
    1,
    images: [QuestionImage('word-bank', true)],
  );
  const source = 'https://p.ananas.chaoxing.com/word-bank.png';
  final original = raster.Image(width: 240, height: 120);
  raster.fill(original, color: raster.ColorRgb8(38, 139, 210));
  final bytes = raster.encodePng(original);
  final inline = 'data:image/png;base64,${base64Encode(bytes)}';

  test('已加载原图无需截图，保留受屏幕色彩转换影响的颜色', () async {
    final result = await readQuestionImages(
      [blank, blank],
      operate: (arguments) async {
        expect(arguments['preferResource'], isTrue);
        return {'source': source};
      },
      readResource: (url) async {
        expect(url, source);
        return bytes;
      },
      screenshot: () async => fail('原图可读时不应依赖屏幕截图'),
    );
    final image = raster.decodePng(
      base64Decode(result['word-bank']!.split(',').last),
    )!;
    final pixel = image.getPixel(120, 60);
    expect([image.width, image.height], [240, 120]);
    expect([pixel.r, pixel.g, pixel.b], [38, 139, 210]);
  });

  test('原图不可读时回退到现有页面读取，失败不冒充图片内容', () async {
    for (final unavailable in [false, true]) {
      final result = await readQuestionImages(
        [blank],
        operate: (arguments) async => arguments['preferResource'] == true
            ? {'source': source}
            : {'data': inline},
        readResource: (_) async {
          if (unavailable) throw StateError('resource unavailable');
          return utf8.encode('not an image');
        },
        screenshot: () async => fail('内联图片不需要截图'),
      );
      expect(result['word-bank'], inline);
    }
  });
}
