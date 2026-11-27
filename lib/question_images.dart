import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as raster;

import 'answer.dart';

Future<Map<String, String>> readQuestionImages(
  Iterable<QuestionImage> figures, {
  required Future<Object?> Function(Map<String, Object?>) operate,
  required Future<Uint8List?> Function() screenshot,
  Future<Uint8List?> Function(String source)? readResource,
  Future<Uint8List?> Function(String source)? readDocumentPage,
  bool Function()? isCurrent,
  bool allowScreenshot = true,
}) async {
  final images = <String, String>{};
  final candidates = {
    for (final image in figures)
      if (image.ready) image.key,
  };
  var consumed = 0;
  for (final key in candidates) {
    if (isCurrent?.call() == false) break;
    if (consumed >= 32 * 1024 * 1024) break;
    final marker = Random.secure().nextInt(1 << 24);
    try {
      final arguments = <String, Object?>{
        'operation': 'image',
        'imageKey': key,
        'marker': marker,
      };
      var image = await operate({
        ...arguments,
        if (readResource != null || !allowScreenshot) 'preferResource': true,
        if (!allowScreenshot) 'skipImageOverlay': true,
      });
      String? data;
      final isDocumentPage = image is Map && image['documentPage'] == true;
      final read = isDocumentPage ? readDocumentPage : readResource;
      if (image is Map && image['source'] is String && read != null) {
        if (isCurrent?.call() == false) break;
        try {
          final bytes = await read(image['source'] as String)
              .timeout(Duration(seconds: isDocumentPage ? 12 : 4));
          if (bytes != null) {
            data = await Isolate.run(() {
              final original = raster.decodeImage(bytes);
              return original == null ? null : _encode(original);
            });
          }
          if (data != null && data.length > 1600000) data = null;
        } catch (_) {
          data = null;
        }
        if (data == null && !isDocumentPage && allowScreenshot) {
          image = await operate(arguments);
        }
      }
      if (data != null) {
        images[key] = data;
        consumed += data.length;
        continue;
      }
      if (image is! Map) continue;
      if (image['data'] case final String inline) {
        data = inline;
      } else if (allowScreenshot &&
          image['outer'] is List &&
          image['inner'] is List) {
        final outer = (image['outer'] as List).whereType<num>().toList();
        final inner = (image['inner'] as List).whereType<num>().toList();
        try {
          for (final delay in [80, 180, 350, 650, 900]) {
            await Future<void>.delayed(Duration(milliseconds: delay));
            if (isCurrent?.call() == false) break;
            final bytes = await screenshot().timeout(
              const Duration(seconds: 2),
              onTimeout: () => null,
            );
            if (bytes != null) {
              data = await _cropInBackground(bytes, marker, outer, inner);
            }
            if (data != null) break;
          }
        } finally {
          await operate({'operation': 'closeImage', 'marker': marker});
        }
      }
      if (data != null &&
          data.length <= 1600000 &&
          (data.startsWith('data:image/png;base64,') ||
              data.startsWith('data:image/jpeg;base64,'))) {
        images[key] = data;
        consumed += data.length;
      }
    } catch (_) {
      continue;
    }
  }
  return images;
}

Future<String?> _cropInBackground(
  Uint8List bytes,
  int marker,
  List<num> outer,
  List<num> inner,
) => Isolate.run(() => _crop(bytes, marker, outer, inner));

String? _crop(Uint8List bytes, int marker, List<num> outer, List<num> inner) {
  final screenshot = raster.decodePng(bytes);
  if (screenshot == null) return null;
  final bounds =
      _positionedBounds(screenshot, marker, outer, inner) ??
      _figureBounds(screenshot, marker);
  if (bounds == null) return null;
  final crop = raster.copyCrop(
    screenshot,
    x: bounds.left,
    y: bounds.top,
    width: bounds.right - bounds.left,
    height: bounds.bottom - bounds.top,
  );
  if (_matches(
        crop.getPixel(crop.width ~/ 2, crop.height ~/ 2),
        marker ^ 0x82b54d,
      ) ||
      _matches(
        crop.getPixel(crop.width ~/ 2, crop.height ~/ 2),
        marker ^ 0x7d4ab2,
      )) {
    return null;
  }
  return _encode(crop);
}

String _encode(raster.Image original) {
  var image = original;
  final scale = 1800 / max(image.width, image.height);
  if (scale < 1) {
    image = raster.copyResize(
      image,
      width: max(1, (image.width * scale).floor()),
      height: max(1, (image.height * scale).floor()),
      interpolation: raster.Interpolation.average,
    );
  }
  final png = raster.encodePng(image, level: 4);
  return png.length < 1199950
      ? 'data:image/png;base64,${base64Encode(png)}'
      : 'data:image/jpeg;base64,${base64Encode(raster.encodeJpg(image, quality: 90))}';
}

bool _matches(raster.Pixel pixel, int color) =>
    (pixel.r - (color >> 16)).abs() <= 4 &&
    (pixel.g - ((color >> 8) & 255)).abs() <= 4 &&
    (pixel.b - (color & 255)).abs() <= 4;

typedef _Bounds = ({int left, int top, int right, int bottom});

_Bounds? _positionedBounds(
  raster.Image image,
  int marker,
  List<num> outer,
  List<num> inner,
) {
  _Bounds? bounds(List<num> values) {
    if (values.length != 4 ||
        values.any((value) => !value.isFinite || value < 0 || value > 1)) {
      return null;
    }
    return (
      left: (values[0] * image.width).ceil(),
      top: (values[1] * image.height).ceil(),
      right: (values[2] * image.width).floor(),
      bottom: (values[3] * image.height).floor(),
    );
  }

  final border = bounds(outer);
  final crop = bounds(inner);
  if (border == null ||
      crop == null ||
      crop.right - crop.left < 16 ||
      crop.bottom - crop.top < 16 ||
      border.left >= crop.left ||
      border.right <= crop.right ||
      border.top >= crop.top ||
      border.bottom <= crop.bottom) {
    return null;
  }
  final centerX = (crop.left + crop.right) ~/ 2;
  final centerY = (crop.top + crop.bottom) ~/ 2;
  for (final (x, y) in [
    (centerX, (border.top + crop.top) ~/ 2),
    (centerX, (border.bottom + crop.bottom) ~/ 2),
    ((border.left + crop.left) ~/ 2, centerY),
    ((border.right + crop.right) ~/ 2, centerY),
  ]) {
    if (!_matches(image.getPixel(x, y), marker)) return null;
  }
  return crop;
}

_Bounds? _figureBounds(raster.Image image, int marker) {
  final width = image.width;
  final height = image.height;
  final mask = marker ^ 0x82b54d;
  bool at(int column, int row, int color) =>
      _matches(image.getPixel(column, row), color);

  final middleX = width ~/ 2;
  final middleY = height ~/ 2;
  int? edge(int size, bool reverse, bool vertical) {
    var start = -1;
    for (var offset = 0; offset < size ~/ 2; offset++) {
      final position = reverse ? size - 1 - offset : offset;
      final colored = vertical
          ? at(middleX, position, marker)
          : at(position, middleY, marker);
      if (colored) {
        if (start < 0) start = offset;
      } else if (start >= 0) {
        if (offset - start >= 3) return reverse ? position - 1 : position + 1;
        start = -1;
      }
    }
    return null;
  }

  final left = edge(width, false, false);
  final top = edge(height, false, true);
  final right = edge(width, true, false);
  final bottom = edge(height, true, true);
  if (left == null ||
      top == null ||
      right == null ||
      bottom == null ||
      right - left < 16 ||
      bottom - top < 16 ||
      top < 5 ||
      !at(left - 2, middleY, marker) ||
      !at(right + 2, middleY, marker) ||
      !at(middleX, top - 2, marker) ||
      !at(middleX, bottom + 2, marker)) {
    return null;
  }
  final marginY = (top - 4) ~/ 2;
  if (!at(width ~/ 4, marginY, mask) ||
      !at(width * 3 ~/ 4, marginY, mask ^ 0xffffff)) {
    return null;
  }
  return (left: left, top: top, right: right, bottom: bottom);
}
