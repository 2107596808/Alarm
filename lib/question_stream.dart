import 'dart:convert';
import 'dart:math';

import 'package:xml/xml.dart';

import 'question_media.dart';

typedef ReadStreamPart = Future<MediaResource?> Function(
  Uri uri,
  int limit,
  MediaByteRange? range,
);
typedef StreamPart = ({Uri uri, MediaByteRange? range});
typedef StreamTrack = ({
  String extension,
  List<StreamPart> parts,
  int? durationMs,
});
typedef QuestionStream = ({StreamTrack? audio, StreamTrack? video});

const streamManifestLimit = 2 * 1024 * 1024;
const _segmentLimit = 1200;
const _unsupported = TranscriptionProblem('原站串流清单的格式暂无法读取。');

bool isStreamManifest(MediaResource resource) {
  final mime = resource.mimeType?.toLowerCase() ?? '';
  if (mime.contains('mpegurl') || mime.contains('dash+xml')) return true;
  final signature = ascii.decode(
    resource.bytes.take(256).toList(),
    allowInvalid: true,
  );
  return signature.contains('#EXTM3U') ||
      (signature.trimLeft().startsWith('<') && signature.contains('<MPD'));
}

Future<QuestionStream> readQuestionStream(
  Uri uri,
  MediaResource manifest, {
  required ReadStreamPart read,
  required bool audio,
  required bool frames,
}) async {
  if (manifest.bytes.length > streamManifestLimit) throw _unsupported;
  final text = utf8.decode(manifest.bytes).trim().replaceFirst('\ufeff', '');
  if (text.startsWith('#EXTM3U')) {
    return _hls(uri, text, read, audio: audio, frames: frames);
  }
  try {
    return _dash(uri, XmlDocument.parse(text).rootElement, audio, frames);
  } on XmlException {
    throw _unsupported;
  }
}

Uri _resolve(Uri base, String source) {
  final uri = base.resolve(source.trim());
  if (!schoolMediaUri(uri, base)) throw _unsupported;
  return uri;
}

final _attribute = RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)');
Map<String, String> _attributes(String line) => {
  for (final field in _attribute.allMatches(
    line.substring(line.indexOf(':') + 1),
  ))
    field[1]!: field[2]!.replaceAll('"', ''),
};

Future<QuestionStream> _hls(
  Uri uri,
  String text,
  ReadStreamPart read, {
  required bool audio,
  required bool frames,
  int depth = 0,
}) async {
  if (depth > 3) throw _unsupported;
  final lines = text
      .split(RegExp(r'\r?\n'))
      .map((line) => line.trim())
      .toList();
  final variants = <({int bandwidth, String? group, String path})>[];
  final renditions = <Map<String, String>>[];
  for (final (index, line) in lines.indexed) {
    if (line.startsWith('#EXT-X-MEDIA:')) renditions.add(_attributes(line));
    if (!line.startsWith('#EXT-X-STREAM-INF:') || index + 1 >= lines.length) {
      continue;
    }
    final path = lines[index + 1];
    if (path.isEmpty || path.startsWith('#')) continue;
    final fields = _attributes(line);
    variants.add((
      bandwidth: int.tryParse(fields['BANDWIDTH'] ?? '') ?? 0,
      group: fields['AUDIO'],
      path: path,
    ));
  }
  if (variants.isNotEmpty) {
    variants.sort((left, right) => left.bandwidth.compareTo(right.bandwidth));
    final variant = variants.first;
    final choices = renditions
        .where(
          (row) => row['TYPE'] == 'AUDIO' && row['GROUP-ID'] == variant.group,
        )
        .toList();
    final alternate =
        choices.where((row) => row['DEFAULT'] == 'YES').firstOrNull ??
        choices.firstOrNull;
    Future<QuestionStream> follow(
      String path,
      bool sound,
      bool pictures,
    ) async {
      final url = _resolve(uri, path);
      final response = await read(url, streamManifestLimit, null);
      if (response == null) throw _unsupported;
      return _hls(
        url,
        utf8.decode(response.bytes),
        read,
        audio: sound,
        frames: pictures,
        depth: depth + 1,
      );
    }

    final path = alternate?['URI'];
    if (audio && path != null) {
      final soundtrack = await follow(path, true, false);
      final picture = frames ? await follow(variant.path, false, true) : null;
      return (audio: soundtrack.audio, video: picture?.video);
    }
    return follow(variant.path, audio, frames);
  }
  if (!lines.contains('#EXT-X-ENDLIST') ||
      lines.any((line) => line.startsWith('#EXT-X-SKIP:'))) {
    throw const TranscriptionProblem('原站只提供直播或未结束的串流，暂无法分析完整材料。');
  }
  final parts = <StreamPart>[];
  StreamPart? init;
  StreamPart? lastRange;
  String? pendingRange;
  var duration = 0.0;
  for (final line in lines) {
    if (line.startsWith('#EXT-X-KEY:') &&
        _attributes(line)['METHOD'] != 'NONE') {
      throw const TranscriptionProblem('当前串流受加密保护，无法读取材料。');
    }
    if (line.startsWith('#EXTINF:')) {
      final seconds = double.tryParse(line.substring(8).split(',').first);
      if (seconds != null && seconds.isFinite && seconds > 0) {
        duration += seconds;
      }
    } else if (line.startsWith('#EXT-X-MAP:')) {
      final fields = _attributes(line);
      final source = fields['URI'];
      if (source == null) throw _unsupported;
      final layout = fields['BYTERANGE'];
      final map = (
        uri: _resolve(uri, source),
        range: layout == null ? null : _hlsRange(layout, 0),
      );
      if (init == null) {
        init = map;
        parts.add(map);
      } else if (init != map) {
        throw _unsupported;
      }
    } else if (line.startsWith('#EXT-X-BYTERANGE:')) {
      pendingRange = line.substring('#EXT-X-BYTERANGE:'.length);
    } else if (line.isNotEmpty && !line.startsWith('#')) {
      final source = _resolve(uri, line);
      final previous = lastRange?.uri == source ? lastRange?.range : null;
      final part = (
        uri: source,
        range: pendingRange == null
            ? null
            : _hlsRange(
                pendingRange,
                previous == null ? null : previous.start + previous.length,
              ),
      );
      parts.add(part);
      pendingRange = null;
      lastRange = part;
    }
    if (parts.length > _segmentLimit) throw _unsupported;
  }
  if (parts.isEmpty || parts.length == 1 && init != null) throw _unsupported;
  final suffix = parts.first.uri.path.split('.').last.toLowerCase();
  final track = (
    extension: init != null
        ? 'mp4'
        : const {'mp3', 'aac'}.contains(suffix)
        ? suffix
        : 'ts',
    parts: parts,
    durationMs: _durationMs(duration),
  );
  return (audio: audio ? track : null, video: frames ? track : null);
}

int? _durationMs(double? seconds) =>
    seconds != null && seconds.isFinite && seconds > 0 && seconds <= 86400
    ? (seconds * 1000).round()
    : null;

MediaByteRange _hlsRange(String layout, int? implicitStart) {
  final values = layout.split('@');
  final start = values.length == 2 ? int.tryParse(values.last) : implicitStart;
  final length = int.tryParse(values.first);
  if (start == null || start < 0 || length == null || length <= 0) {
    throw _unsupported;
  }
  return (start: start, length: length);
}

MediaByteRange? _dashRange(String? value) {
  if (value == null) return null;
  final matches = RegExp(r'^(\d+)-(\d+)$').firstMatch(value);
  if (matches == null) throw _unsupported;
  final start = int.parse(matches[1]!);
  final end = int.parse(matches[2]!);
  if (end < start) throw _unsupported;
  return (start: start, length: end - start + 1);
}

Iterable<XmlElement> _children(XmlElement element, String name) =>
    element.childElements.where((child) => child.name.local == name);

double? _dashDuration(String? value) {
  final result = RegExp(r'^PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?$')
      .firstMatch(value ?? '');
  if (result == null) return null;
  return (double.tryParse(result[1] ?? '') ?? 0) * 3600 +
      (double.tryParse(result[2] ?? '') ?? 0) * 60 +
      (double.tryParse(result[3] ?? '') ?? 0);
}

QuestionStream _dash(Uri uri, XmlElement root, bool audio, bool frames) {
  if (root.name.local != 'MPD' || root.getAttribute('type') == 'dynamic') {
    throw _unsupported;
  }
  final period = _children(root, 'Period').singleOrNull;
  if (period == null) throw _unsupported;
  final duration = _dashDuration(
    period.getAttribute('duration') ??
        root.getAttribute('mediaPresentationDuration'),
  );
  StreamTrack? pick(String kind) {
    final matches = <({int bandwidth, XmlElement set, XmlElement track})>[];
    for (final set in _children(period, 'AdaptationSet')) {
      for (final track in _children(set, 'Representation')) {
        final type =
            track.getAttribute('mimeType') ?? set.getAttribute('mimeType');
        final mediaKind =
            set.getAttribute('contentType') ?? type?.split('/').first;
        if (mediaKind == kind && (type == null || type.endsWith('/mp4'))) {
          matches.add((
            bandwidth: int.tryParse(track.getAttribute('bandwidth') ?? '') ?? 0,
            set: set,
            track: track,
          ));
        }
      }
    }
    matches.sort((left, right) => left.bandwidth.compareTo(right.bandwidth));
    for (final match in matches) {
      final hierarchy = [root, period, match.set, match.track];
      if (hierarchy.any(
        (node) => _children(node, 'ContentProtection').isNotEmpty,
      )) {
        continue;
      }
      try {
        return _dashTrack(uri, hierarchy, duration);
      } on TranscriptionProblem {
        continue;
      }
    }
    if (matches.isNotEmpty) throw _unsupported;
    return null;
  }

  return (
    audio: audio ? pick('audio') : null,
    video: frames ? pick('video') : null,
  );
}

StreamTrack _dashTrack(Uri root, List<XmlElement> hierarchy, double? duration) {
  var uri = root;
  for (final node in hierarchy) {
    if (_children(node, 'BaseURL').firstOrNull case final XmlElement base) {
      uri = _resolve(uri, base.innerText);
    }
  }
  final parts = <StreamPart>[];
  void add(String url, [MediaByteRange? range]) {
    if (parts.length >= _segmentLimit) throw _unsupported;
    parts.add((uri: _resolve(uri, url), range: range));
  }

  final segmentList = hierarchy.reversed
      .expand((node) => _children(node, 'SegmentList'))
      .firstOrNull;
  final templates = hierarchy
      .expand((node) => _children(node, 'SegmentTemplate'))
      .toList();
  if (segmentList != null) {
    if (_children(segmentList, 'Initialization').firstOrNull
        case final XmlElement init) {
      add(
        init.getAttribute('sourceURL') ?? '',
        _dashRange(init.getAttribute('range')),
      );
    }
    for (final segment in _children(segmentList, 'SegmentURL')) {
      add(
        segment.getAttribute('media') ?? '',
        _dashRange(segment.getAttribute('mediaRange')),
      );
    }
  } else if (templates.isNotEmpty) {
    String? setting(String key) => templates.reversed
        .map((node) => node.getAttribute(key))
        .whereType<String>()
        .firstOrNull;
    final media = setting('media');
    final init = setting('initialization');
    final rate = int.tryParse(setting('timescale') ?? '1') ?? 0;
    if (media == null || init == null || rate <= 0) throw _unsupported;
    var number = int.tryParse(setting('startNumber') ?? '') ?? 1;
    final firstTime =
        int.tryParse(setting('presentationTimeOffset') ?? '') ?? 0;
    var time = firstTime;
    final end = duration == null ? null : firstTime + (duration * rate).ceil();
    String expand(String pattern) => pattern.replaceAllMapped(
      RegExp(
        r'\$\$|\$(RepresentationID|Bandwidth|Number|Time)(?:%0([1-9]\d?)d)?\$',
      ),
      (field) {
        if (field[0] == r'$$') return r'$';
        final value = switch (field[1]) {
          'RepresentationID' => hierarchy.last.getAttribute('id') ?? '',
          'Bandwidth' => hierarchy.last.getAttribute('bandwidth') ?? '',
          'Number' => '$number',
          _ => '$time',
        };
        return value.padLeft(min(20, int.tryParse(field[2] ?? '') ?? 0), '0');
      },
    );
    add(expand(init));
    void repeat(int length, int count) {
      if (length <= 0 || count <= 0 || count + parts.length > _segmentLimit) {
        throw _unsupported;
      }
      for (var index = 0; index < count; index++) {
        add(expand(media));
        number++;
        time += length;
      }
    }

    final timeline = templates.reversed
        .expand((node) => _children(node, 'SegmentTimeline'))
        .firstOrNull;
    if (timeline == null) {
      final size = int.tryParse(setting('duration') ?? '') ?? 0;
      if (size <= 0 || end == null || end <= time) throw _unsupported;
      repeat(size, (end - time + size - 1) ~/ size);
    } else {
      final spans = _children(timeline, 'S').toList();
      time = 0;
      for (final (index, span) in spans.indexed) {
        time = int.tryParse(span.getAttribute('t') ?? '') ?? time;
        final size = int.tryParse(span.getAttribute('d') ?? '') ?? 0;
        final repetitions = int.tryParse(span.getAttribute('r') ?? '') ?? 0;
        if (size <= 0 || repetitions < -1 || time < 0) throw _unsupported;
        final until = index + 1 == spans.length
            ? end
            : int.tryParse(spans[index + 1].getAttribute('t') ?? '');
        repeat(
          size,
          repetitions >= 0
              ? repetitions + 1
              : until == null
              ? 0
              : (until - time + size - 1) ~/ size,
        );
      }
    }
  } else if (uri != root) {
    add('');
  }
  if (parts.isEmpty) throw _unsupported;
  return (extension: 'mp4', parts: parts, durationMs: _durationMs(duration));
}
