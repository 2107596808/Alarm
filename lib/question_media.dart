import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/parser.dart' as html;

import 'study.dart';

class QuestionMedia {
  const QuestionMedia(this.kind, this.sources, this.captions, this.referrer);

  final String kind;
  final List<String> sources;
  final List<String> captions;
  final String referrer;

  factory QuestionMedia.fromJson(Map row) => QuestionMedia(
    row['kind'] == 'audio' ? '音频' : '视频',
    _urls(row['sources']),
    _urls(row['captions']),
    row['referrer'] is String ? row['referrer'] as String : '',
  );

  static List<String> _urls(Object? values) => values is List
      ? values
            .whereType<String>()
            .where((url) => url.length <= 8192)
            .take(3)
            .toList()
      : const [];

  String get key => jsonEncode([kind, sources, captions, referrer]);
}

class MediaTranscript {
  const MediaTranscript(
    this.text, {
    required this.fromCaptions,
    this.hasSpeakers = false,
    this.segments = const [],
  });

  final String text;
  final bool fromCaptions;
  final bool hasSpeakers;
  final List<TranscriptSegment> segments;
}

class TranscriptSegment {
  const TranscriptSegment(
    this.text, {
    this.speaker,
    this.time,
    this.start,
    this.end,
  });

  final String text;
  final String? speaker;
  final String? time;
  final double? start;
  final double? end;

  String get line => [
    if (time != null) '[$time]',
    if (speaker?.isNotEmpty == true) '$speaker：',
    text,
  ].join(' ');
}

class TranscriptionProblem implements Exception {
  const TranscriptionProblem(this.message);
  final String message;
}

Uri? transcriptionEndpoint(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      uri.hasQuery ||
      !(uri.scheme == 'https' ||
          uri.scheme == 'http' &&
              const {'localhost', '127.0.0.1', '::1'}.contains(uri.host))) {
    return null;
  }
  final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  if (path.endsWith('/audio/transcriptions')) return uri.replace(path: path);
  final base = path.replaceFirst(RegExp(r'/chat/completions$'), '');
  return uri.replace(
    path: '${base.isEmpty ? '/v1' : base}/audio/transcriptions',
  );
}

const questionMediaLimit = 25000000;
const _captionLimit = 512000;
const _textLimit = 24000;
const _downloadTimeout = Duration(seconds: 30);

String? _stamp(double? seconds) {
  if (seconds == null || !seconds.isFinite || seconds < 0 || seconds > 86400) {
    return null;
  }
  final whole = seconds.floor();
  final rest = (whole % 60).toString().padLeft(2, '0');
  return '${whole ~/ 60}:$rest';
}

double? _seconds(Object? value) {
  final seconds = value is num ? value.toDouble() : null;
  return seconds != null && seconds.isFinite && seconds >= 0 && seconds <= 86400
      ? seconds
      : null;
}

double _captionTime(String label) => label
    .replaceAll(',', '.')
    .split(':')
    .fold<double>(0, (time, part) => time * 60 + double.parse(part));

MediaTranscript? _transcript(
  List<TranscriptSegment> segments, {
  required bool captions,
  bool hasSpeakers = false,
}) {
  if (segments.isEmpty) return null;
  final text = segments.map((segment) => segment.line).join('\n');
  if (text.length > _textLimit) {
    throw const TranscriptionProblem('转写内容过长，请使用较短的题目片段。');
  }
  return MediaTranscript(
    text,
    fromCaptions: captions,
    hasSpeakers: hasSpeakers,
    segments: List.unmodifiable(segments),
  );
}

final _cue = RegExp(
  r'^[ \t]*((?:\d+:)?\d{2}:\d{2}[.,]\d{3})[ \t]+-->[ \t]+((?:\d+:)?\d{2}:\d{2}[.,]\d{3}).*$',
  multiLine: true,
);
final _voice = RegExp(
  r'<v\s+([^>]+)>(.*?)(?:</v>|(?=<v\s)|$)',
  dotAll: true,
  caseSensitive: false,
);

String _captionText(String value) =>
    html.parseFragment(value).text?.trim() ?? '';

MediaTranscript? parseQuestionCaptions(String source) {
  final lines = <TranscriptSegment>[];
  var hasSpeakers = false;
  for (final block
      in source.replaceAll('\r\n', '\n').split(RegExp(r'\n[ \t]*\n'))) {
    final cue = _cue.firstMatch(block);
    if (cue == null) continue;
    final time = cue[1]!.split(RegExp(r'[.,]')).first;
    final start = _captionTime(cue[1]!);
    final end = _captionTime(cue[2]!);
    TranscriptSegment segment(String text, [String? speaker]) =>
        TranscriptSegment(
          text,
          time: time,
          speaker: speaker,
          start: _seconds(start),
          end: end > start ? _seconds(end) : null,
        );
    final raw = block.substring(cue.end).trim();
    final voices = _voice.allMatches(raw).toList();
    if (voices.isEmpty) {
      final text = _captionText(raw);
      if (text.isNotEmpty) lines.add(segment(text));
      continue;
    }
    // Preserve any unlabeled lead-in as well as each explicit WebVTT voice.
    final lead = _captionText(raw.substring(0, voices.first.start));
    if (lead.isNotEmpty) lines.add(segment(lead));
    for (final voice in voices) {
      final text = _captionText(voice[2]!);
      if (text.isNotEmpty) {
        final speaker = _captionText(voice[1]!);
        hasSpeakers = hasSpeakers || speaker.isNotEmpty;
        lines.add(segment(text, speaker));
      }
    }
  }
  return _transcript(lines, captions: true, hasSpeakers: hasSpeakers);
}

MediaTranscript? parseSpeakerTranscript(Object? result) {
  if (result is! Map) return null;
  final labels = <String, int>{};
  final lines = <TranscriptSegment>[];
  if (result['segments'] case final List segments) {
    for (final segment in segments.whereType<Map>()) {
      final text = segment['text'];
      if (text is! String || text.trim().isEmpty) continue;
      final speaker = segment['speaker']?.toString().trim();
      final label = speaker == null || speaker.isEmpty
          ? null
          : '说话人 ${labels.putIfAbsent(speaker, () => labels.length + 1)}';
      final start = _seconds(segment['start']);
      final end = _seconds(segment['end']);
      lines.add(
        TranscriptSegment(
          text.trim(),
          time: _stamp(start),
          speaker: label,
          start: start,
          end: start != null && end != null && end > start ? end : null,
        ),
      );
    }
  }
  if (lines.isEmpty && result['text'] is String) {
    final text = result['text'] as String;
    if (text.trim().isNotEmpty) lines.add(TranscriptSegment(text.trim()));
  }
  return _transcript(lines, captions: false, hasSpeakers: labels.isNotEmpty);
}

Site? _mediaSite(Uri uri) {
  if (Site.chaoxing.permits(uri)) return Site.chaoxing;
  if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.port != 443) {
    return null;
  }
  return const {
        'ucontent.unipus.cn',
        'ucontent.cdn.unipus.cn',
        'ucontent-obs.unipus.cn',
        'course.media.unipus.cn',
      }.contains(uri.host)
      ? Site.unipus
      : null;
}

bool _schoolMediaUri(Uri uri) => _mediaSite(uri) != null;

typedef MediaResource = ({List<int> bytes, String? mimeType});
typedef ReadMediaResource = Future<MediaResource?> Function(
  Uri uri,
  Uri? referrer,
  int limit,
);

Future<MediaResource?> readSchoolMedia(
  Uri uri,
  Uri? referrer,
  int limit, {
  required String userAgent,
  Future<List<Cookie>> Function(Uri)? cookies,
}) async {
  final site = _mediaSite(uri);
  if (site == null) return null;
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  Future<MediaResource?> fetch() async {
    for (var redirects = 0; redirects <= 4; redirects++) {
      final request = await http.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      if (referrer != null && _mediaSite(referrer) == site) {
        request.headers.set(HttpHeaders.refererHeader, '${referrer.origin}/');
      }
      if (cookies != null) request.cookies.addAll(await cookies(uri));
      final response = await request.close();
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null) return null;
        final target = uri.resolve(location);
        if (_mediaSite(target) != site) return null;
        await response.drain<void>();
        uri = target;
        continue;
      }
      if (response.statusCode != 200) return null;
      if (response.contentLength > limit) {
        throw const TranscriptionProblem('题目音视频超过 25 MB，请使用原站字幕或较短的片段。');
      }
      final bytes = await _readBytes(response, limit);
      return (bytes: bytes, mimeType: response.headers.contentType?.mimeType);
    }
    return null;
  }

  try {
    return await fetch().timeout(_downloadTimeout);
  } finally {
    http.close(force: true);
  }
}

Future<List<int>> _readBytes(Stream<List<int>> stream, int limit) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > limit) {
      throw const TranscriptionProblem('题目音视频超过 25 MB，请使用原站字幕或较短的片段。');
    }
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

const _mediaTypes = {
  'audio/mpeg': 'mp3',
  'audio/mp3': 'mp3',
  'audio/mp4': 'm4a',
  'audio/x-m4a': 'm4a',
  'audio/wav': 'wav',
  'audio/x-wav': 'wav',
  'audio/webm': 'webm',
  'audio/ogg': 'ogg',
  'audio/flac': 'flac',
  'video/mp4': 'mp4',
  'video/mpeg': 'mpeg',
  'video/webm': 'webm',
  'video/quicktime': 'mov',
};
const _formats = {
  'mp3',
  'mp4',
  'mpeg',
  'mpga',
  'm4a',
  'wav',
  'webm',
  'ogg',
  'flac',
  'mov',
};

Future<MediaTranscript> transcribeQuestionMedia(
  QuestionMedia clip, {
  required ReadMediaResource read,
  String baseUrl = '',
  String apiKey = '',
  TranscriptionSettings? settings,
  bool Function()? isCurrent,
}) async {
  final referrer = Uri.tryParse(clip.referrer);
  MediaTranscript? subtitles;
  for (final source in clip.captions) {
    if (isCurrent?.call() == false) break;
    final url = Uri.tryParse(source);
    if (url == null || !_schoolMediaUri(url)) continue;
    try {
      final resource = await read(url, referrer, _captionLimit);
      if (resource == null) continue;
      final captions = parseQuestionCaptions(utf8.decode(resource.bytes));
      if (captions?.hasSpeakers == true) return captions!;
      subtitles ??= captions;
    } catch (_) {
      // The next subtitle or the original clip can still provide the dialogue.
    }
  }
  if (subtitles != null && (settings == null || clip.sources.isEmpty)) {
    return subtitles;
  }
  if (clip.sources.isEmpty) {
    throw const TranscriptionProblem('未读到可转写的音视频，请等原站播放器加载后重试。');
  }
  if (settings == null) {
    throw const TranscriptionProblem('此题需要音视频内容，请在「AI 配置」中开启音视频转写。');
  }
  final service = transcriptionEndpoint(
    settings.baseUrl.isEmpty ? baseUrl : settings.baseUrl,
  );
  if (service == null) throw const TranscriptionProblem('音视频转写服务地址无效。');
  TranscriptionProblem? lastProblem;
  for (final source in clip.sources) {
    if (isCurrent?.call() == false) break;
    final url = Uri.tryParse(source);
    if (url == null || !_schoolMediaUri(url)) continue;
    if (url.path.toLowerCase().endsWith('.m3u8')) {
      lastProblem = const TranscriptionProblem(
        '此播放器提供分段串流。可使用题目字幕或可直接打开的音视频文件。',
      );
      continue;
    }
    try {
      final resource = await read(url, referrer, questionMediaLimit);
      if (resource == null || resource.bytes.isEmpty) continue;
      final mime = resource.mimeType?.toLowerCase();
      final suffix = url.path.split('.').last.toLowerCase();
      final extension =
          _mediaTypes[mime] ??
          ((mime == null || mime == 'application/octet-stream') &&
                  _formats.contains(suffix)
              ? suffix
              : null);
      if (extension == null || (mime?.contains('mpegurl') ?? false)) {
        lastProblem = const TranscriptionProblem('原站未返回可转写的音视频文件。');
        continue;
      }
      if (isCurrent?.call() == false) break;
      final spoken = await _transcribe(
        service,
        settings.model,
        settings.baseUrl.isEmpty ? apiKey : settings.apiKey,
        extension,
        resource.bytes,
      );
      return spoken.hasSpeakers ? spoken : subtitles ?? spoken;
    } on TranscriptionProblem catch (problem) {
      lastProblem = problem;
    } on TimeoutException {
      lastProblem = const TranscriptionProblem('等待音视频或转写服务超时。');
    } on IOException {
      lastProblem = const TranscriptionProblem('无法读取原站音视频或连接转写服务。');
    } on FormatException {
      lastProblem = const TranscriptionProblem('转写服务返回的分段格式无法读取。');
    }
  }
  if (subtitles != null) return subtitles;
  throw lastProblem ?? const TranscriptionProblem('未能读取原站音视频。请确认原站能够播放后重试。');
}

Future<MediaTranscript> _transcribe(
  Uri endpoint,
  String model,
  String key,
  String extension,
  List<int> bytes,
) async {
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  Future<MediaTranscript> upload() async {
    final request = await http.postUrl(endpoint);
    request.followRedirects = false;
    if (key.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    }
    final boundary = 'alarm-${DateTime.now().microsecondsSinceEpoch}';
    request.headers.contentType = ContentType(
      'multipart',
      'form-data',
      parameters: {'boundary': boundary},
    );
    final prelude = utf8.encode(
      [
        for (final (name, value) in [
          ('model', model),
          ('response_format', 'diarized_json'),
          ('chunking_strategy', 'auto'),
        ])
          '--$boundary\r\nContent-Disposition: form-data; name="$name"\r\n\r\n$value\r\n',
        '--$boundary\r\nContent-Disposition: form-data; name="file"; filename="question.$extension"\r\n'
            'Content-Type: application/octet-stream\r\n\r\n',
      ].join(),
    );
    final tail = ascii.encode('\r\n--$boundary--\r\n');
    request.contentLength = prelude.length + bytes.length + tail.length;
    request.add(prelude);
    request.add(bytes);
    request.add(tail);
    final response = await request.close();
    if (response.statusCode != 200) {
      throw TranscriptionProblem(
        '转写服务返回 HTTP ${response.statusCode}。请检查转写模型及服务配置。',
      );
    }
    final text = utf8.decode(await _readBytes(response, 1024000));
    final parsed = parseSpeakerTranscript(jsonDecode(text));
    if (parsed == null) throw const TranscriptionProblem('未转写出可用的语音。');
    return parsed;
  }

  try {
    return await upload().timeout(const Duration(minutes: 3));
  } finally {
    http.close(force: true);
  }
}
