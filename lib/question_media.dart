import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/parser.dart' as html;

import 'study.dart';

class QuestionMedia {
  const QuestionMedia(
    this.kind,
    this.sources,
    this.captions,
    this.referrer, {
    this.cueText = '',
    this.blob = '',
  });

  final String kind;
  final List<String> sources;
  final List<String> captions;
  final String referrer;
  final String cueText;
  final String blob;

  bool get isVideo => kind == '视频';

  factory QuestionMedia.fromJson(Map row) => QuestionMedia(
    row['kind'] == 'audio' ? '音频' : '视频',
    _urls(row['sources']),
    _urls(row['captions']),
    row['referrer'] is String ? row['referrer'] as String : '',
    cueText: row['cueText'] is String
        ? (row['cueText'] as String).charactersWithin(24000)
        : '',
    blob: row['blob'] is String
        ? (row['blob'] as String).charactersWithin(1024)
        : '',
  );

  static List<String> _urls(Object? values) => values is List
      ? values
            .whereType<String>()
            .where((url) => url.length <= 8192)
            .take(3)
            .toList()
      : const [];

  String get key =>
      jsonEncode([kind, sources, captions, referrer, blob, cueText]);
}

extension on String {
  String charactersWithin(int limit) =>
      length <= limit ? this : substring(0, limit);
}

class MediaTranscript {
  const MediaTranscript(
    this.text, {
    required this.fromCaptions,
    this.hasSpeakers = false,
    this.segments = const [],
    this.localModel,
    this.fallbackReason,
  });

  final String text;
  final bool fromCaptions;
  final bool hasSpeakers;
  final List<TranscriptSegment> segments;
  final LocalSpeechModel? localModel;
  final String? fallbackReason;

  String get sourceLabel => fromCaptions
      ? '原站字幕'
      : localModel == null
      ? '远程语音转写'
      : '本地 Whisper ${localModel!.name}';
}

Object transcriptionCacheKey(AiSettings? settings) {
  final asr = settings?.transcription;
  if (asr == null) return const (false,);
  if (!asr.mode.usesRemote) return (asr.mode, asr.localModel);
  return (
    asr.baseUrl.isNotEmpty ? asr.baseUrl : settings?.baseUrl,
    asr.model,
    asr.provider,
    asr.format,
    asr.mimoLanguage,
    asr.autoChunking,
    asr.mode,
    asr.mode.usesLocal ? asr.localModel : null,
  );
}

class AudioTranscriptCache {
  static const _limit = 16;
  static const _lifetime = Duration(minutes: 30);
  final _entries = <Object, ({DateTime time, MediaTranscript transcript})>{};

  Object? _key(QuestionMedia clip, AiSettings? settings) {
    final source = Uri.tryParse(clip.sources.firstOrNull ?? '');
    if (clip.isVideo ||
        clip.blob.isNotEmpty ||
        source?.scheme != 'https' ||
        source?.host.isNotEmpty != true) {
      return null;
    }
    return (clip.key, transcriptionCacheKey(settings));
  }

  MediaTranscript? read(QuestionMedia clip, AiSettings? settings) {
    final key = _key(clip, settings);
    final entry = _entries.remove(key);
    if (key == null ||
        entry == null ||
        DateTime.now().difference(entry.time) >= _lifetime) {
      return null;
    }
    _entries[key] = entry;
    return entry.transcript;
  }

  void remember(
    QuestionMedia clip,
    AiSettings? settings,
    MediaTranscript transcript,
  ) {
    final key = _key(clip, settings);
    if (key == null ||
        transcript.text.length > 60000 ||
        transcript.fallbackReason != null) {
      return;
    }
    _entries.remove(key);
    _entries[key] = (time: DateTime.now(), transcript: transcript);
    if (_entries.length > _limit) _entries.remove(_entries.keys.first);
  }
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

class _RemoteUnavailable extends TranscriptionProblem {
  const _RemoteUnavailable(super.message);
}

const mimoAsrDefaultUrl = 'https://api.xiaomimimo.com/v1/chat/completions';
const mimoAsrDefaultModel = 'mimo-v2.5-asr';
const _mimoBase64Limit = 10000000;

Uri? transcriptionEndpoint(
  String value, {
  TranscriptionProvider provider = TranscriptionProvider.compatible,
}) {
  final address = value.trim();
  final mimo = provider == TranscriptionProvider.mimo;
  final uri = Uri.tryParse(
    mimo && address.isEmpty ? mimoAsrDefaultUrl : address,
  );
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
  if (mimo) {
    if (path.endsWith('/audio/transcriptions')) return null;
    return uri.replace(
      path: path.endsWith('/chat/completions')
          ? path
          : '${path.isEmpty ? '/v1' : path}/chat/completions',
    );
  }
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

const questionAudioSampleRate = 16000;

Uint8List questionAudioWav(
  Uint8List pcm, {
  int rate = questionAudioSampleRate,
}) {
  final header = ByteData(44);
  for (final (offset, tag) in [(0, 'RIFF'), (8, 'WAVEfmt '), (36, 'data')]) {
    for (final (index, value) in tag.codeUnits.indexed) {
      header.setUint8(offset + index, value);
    }
  }
  header
    ..setUint32(4, pcm.length + 36, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, pcm.length, Endian.little);
  return Uint8List(44 + pcm.length)
    ..setRange(0, 44, header.buffer.asUint8List())
    ..setRange(44, 44 + pcm.length, pcm);
}

Future<void> testTranscriptionConnection(
  TranscriptionSettings settings, {
  required String baseUrl,
  required String apiKey,
}) async {
  final (service, key) = _transcriptionService(settings, baseUrl, apiKey);
  try {
    await _transcribe(
      service,
      settings,
      key,
      'wav',
      questionAudioWav(Uint8List(questionAudioSampleRate * 2)),
      null,
      probe: true,
    );
  } on TimeoutException {
    throw const TranscriptionProblem('等待转写连接测试超时。');
  } on IOException {
    throw const TranscriptionProblem('无法连接转写服务。');
  } on FormatException {
    throw const TranscriptionProblem('服务返回格式与所选转写格式不匹配。');
  }
}

(Uri, String) _transcriptionService(
  TranscriptionSettings settings,
  String baseUrl,
  String apiKey,
) {
  final reuse =
      settings.provider == TranscriptionProvider.compatible &&
      settings.baseUrl.isEmpty;
  final service = transcriptionEndpoint(
    reuse ? baseUrl : settings.baseUrl,
    provider: settings.provider,
  );
  if (service == null) throw const TranscriptionProblem('音视频转写服务地址无效。');
  return (service, reuse ? apiKey : settings.apiKey);
}

bool _chaoxingMediaCdn(Uri uri) =>
    uri.scheme == 'https' &&
    uri.userInfo.isEmpty &&
    uri.port == 443 &&
    (uri.host == 'cldisk.com' || uri.host.endsWith('.cldisk.com'));

Site? _mediaSite(Uri uri) {
  if (Site.chaoxing.permits(uri)) return Site.chaoxing;
  if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.port != 443) {
    return null;
  }
  if (uri.host == 'classviva.hkust-gz.edu.cn') return Site.classviva;
  return const {
        'ucontent.unipus.cn',
        'ucontent.cdn.unipus.cn',
        'ucontent-obs.unipus.cn',
        'course.media.unipus.cn',
      }.contains(uri.host)
      ? Site.unipus
      : null;
}

bool schoolMediaUri(Uri uri, [Uri? referrer]) {
  if (_chaoxingMediaCdn(uri)) {
    return referrer != null && Site.chaoxing.permits(referrer);
  }
  final site = _mediaSite(uri);
  return site != null && (referrer == null || _mediaSite(referrer) == site);
}

typedef MediaResource = ({List<int> bytes, String? mimeType});
typedef ReadMediaResource = Future<MediaResource?> Function(
  Uri uri,
  Uri? referrer,
  int limit,
);
typedef MediaByteRange = ({int start, int length});

String? questionMediaRangeHeader(Uri uri, MediaByteRange? range) {
  if (range != null) {
    return 'bytes=${range.start}-${range.start + range.length - 1}';
  }
  if (_chaoxingMediaCdn(uri) && questionMediaExtension(uri, null) != null) {
    return 'bytes=0-';
  }
  return _mediaSite(uri) == Site.unipus &&
          questionMediaExtension(uri, null) != null
      ? 'bytes=0-'
      : null;
}

final _contentRange = RegExp(
  r'^bytes (\d+)-(\d+)/(\d+|\*)$',
  caseSensitive: false,
);

int? questionMediaResponseLength(
  int? status,
  String? contentRange,
  MediaByteRange? range,
) {
  if (range == null && status == HttpStatus.ok) return -1;
  if (status != HttpStatus.partialContent || contentRange == null) return null;
  final match = _contentRange.firstMatch(contentRange.trim());
  if (match == null) return null;
  final start = int.tryParse(match[1]!);
  final end = int.tryParse(match[2]!);
  final total = int.tryParse(match[3]!);
  if (start == null ||
      end == null ||
      end < start ||
      (total == null ? match[3] != '*' : end >= total)) {
    return null;
  }
  if (range == null) return start == 0 && total == end + 1 ? total : null;
  return start == range.start && end - start == range.length - 1
      ? range.length
      : null;
}

Future<MediaResource?> readSchoolMedia(
  Uri uri,
  Uri? referrer,
  int limit, {
  required String userAgent,
  Future<List<Cookie>> Function(Uri)? cookies,
  Future<void>? cancelled,
  MediaByteRange? range,
}) async {
  if (!schoolMediaUri(uri, referrer)) return null;
  final site = _mediaSite(referrer ?? uri);
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  unawaited(cancelled?.then((_) => http.close(force: true)));
  Future<MediaResource?> fetch() async {
    for (var redirects = 0; redirects <= 4; redirects++) {
      final request = await http.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      if (questionMediaRangeHeader(uri, range) case final header?) {
        request.headers.set(HttpHeaders.rangeHeader, header);
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      }
      if (referrer != null && _mediaSite(referrer) == site) {
        request.headers.set(HttpHeaders.refererHeader, '${referrer.origin}/');
      }
      if (cookies != null && !_chaoxingMediaCdn(uri)) {
        request.cookies.addAll(await cookies(uri));
      }
      final response = await request.close();
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null) return null;
        final target = uri.resolve(location);
        if (!schoolMediaUri(target, referrer) ||
            (_chaoxingMediaCdn(target) ? Site.chaoxing : _mediaSite(target)) !=
                site) {
          return null;
        }
        await response.drain<void>();
        uri = target;
        continue;
      }
      final expected = questionMediaResponseLength(
        response.statusCode,
        response.headers.value(HttpHeaders.contentRangeHeader),
        range,
      );
      if (expected == null) return null;
      if (expected > limit || response.contentLength > limit) {
        throw MediaSizeProblem(limit);
      }
      final bytes = await _readBytes(response, limit);
      if (expected >= 0 && bytes.length != expected) return null;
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

class MediaSizeProblem extends TranscriptionProblem {
  MediaSizeProblem(int limit)
    : super('原站材料超出单次读取上限（${(limit / 1000000).ceil()} MB）。');
}

Future<List<int>> _readBytes(Stream<List<int>> stream, int limit) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > limit) {
      throw MediaSizeProblem(limit);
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

String? questionMediaExtension(Uri uri, String? mimeType) {
  final mime = mimeType?.split(';').first.trim().toLowerCase();
  final suffix = uri.path.split('.').last.toLowerCase();
  return _mediaTypes[mime] ??
      ((mime == null || mime == 'application/octet-stream') &&
              _formats.contains(suffix)
          ? suffix
          : null);
}

bool isQuestionStream(String source) => RegExp(
  r'\.(?:m3u8|mpd)$',
  caseSensitive: false,
).hasMatch(Uri.tryParse(source)?.path ?? '');

Future<MediaTranscript> transcribeQuestionMedia(
  QuestionMedia clip, {
  required ReadMediaResource read,
  String baseUrl = '',
  String apiKey = '',
  TranscriptionSettings? settings,
  bool Function()? isCurrent,
  Future<void>? cancelled,
  Future<File?> Function()? prepareAudio,
  Future<MediaTranscript?> Function(LocalSpeechModel, Future<File?> Function())?
  transcribeLocally,
}) async {
  final referrer = Uri.tryParse(clip.referrer);
  MediaTranscript? subtitles = clip.cueText.isEmpty
      ? null
      : parseQuestionCaptions(clip.cueText);
  if (subtitles?.hasSpeakers == true) return subtitles!;
  for (final source in clip.captions) {
    if (isCurrent?.call() == false) break;
    final url = Uri.tryParse(source);
    if (url == null || !schoolMediaUri(url, referrer)) continue;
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
  if (subtitles != null &&
      (settings?.wantsSpeakers != true ||
          clip.sources.isEmpty && clip.blob.isEmpty)) {
    return subtitles;
  }
  if (clip.sources.isEmpty && clip.blob.isEmpty) {
    throw const TranscriptionProblem('未读到可转写的音视频，请等原站播放器加载后重试。');
  }
  if (settings == null) {
    throw const TranscriptionProblem('此题需要音视频内容，请在「AI 配置」中开启音视频转写。');
  }
  Future<File?>? prepared;
  Future<File?> audio() => prepared ??= prepareAudio?.call() ?? Future.value();
  Future<MediaTranscript> local({String? fallbackReason}) async {
    if (isCurrent?.call() == false) throw const TranscriptionProblem('已取消转写。');
    try {
      if (transcribeLocally == null) {
        throw const TranscriptionProblem('当前设备不支持本地转写。');
      }
      final result = await transcribeLocally(settings.localModel, audio);
      if (result == null) throw const TranscriptionProblem('本地模型未转写出可用语音。');
      if (result.text.length > _textLimit) {
        throw const TranscriptionProblem('转写内容过长，请使用较短的题目片段。');
      }
      return MediaTranscript(
        result.text,
        fromCaptions: false,
        segments: result.segments,
        localModel: settings.localModel,
        fallbackReason: fallbackReason,
      );
    } on TranscriptionProblem catch (problem) {
      if (fallbackReason == null) rethrow;
      throw TranscriptionProblem('$fallbackReason ${problem.message}');
    }
  }

  if (settings.mode == TranscriptionMode.local) return local();
  try {
    return await _transcribeRemote(
      clip,
      read: read,
      referrer: referrer,
      baseUrl: baseUrl,
      apiKey: apiKey,
      settings: settings,
      isCurrent: isCurrent,
      cancelled: cancelled,
      prepareAudio: prepareAudio == null ? null : audio,
      subtitles: subtitles,
    );
  } on _RemoteUnavailable catch (error) {
    if (settings.mode != TranscriptionMode.fallback) rethrow;
    if (subtitles != null) return subtitles;
    return local(fallbackReason: error.message);
  }
}

Future<MediaTranscript> _transcribeRemote(
  QuestionMedia clip, {
  required ReadMediaResource read,
  required Uri? referrer,
  required String baseUrl,
  required String apiKey,
  required TranscriptionSettings settings,
  required bool Function()? isCurrent,
  required Future<void>? cancelled,
  required Future<File?> Function()? prepareAudio,
  required MediaTranscript? subtitles,
}) async {
  final (service, key) = _transcriptionService(settings, baseUrl, apiKey);
  TranscriptionProblem? lastProblem;
  bool prepared = false;
  Future<MediaTranscript?> readPrepared() async {
    if (prepared || prepareAudio == null || isCurrent?.call() == false) {
      return null;
    }
    prepared = true;
    try {
      final pcm = await prepareAudio();
      if (pcm == null) return null;
      return await _transcribePcm(
        pcm,
        service,
        settings,
        key,
        isCurrent,
        cancelled,
      );
    } on _RemoteUnavailable catch (problem) {
      if (settings.mode == TranscriptionMode.fallback) rethrow;
      lastProblem = problem;
    } on TranscriptionProblem catch (problem) {
      lastProblem = problem;
    } on TimeoutException {
      lastProblem = const TranscriptionProblem('等待音轨处理或转写超时。');
    } on IOException {
      lastProblem = const TranscriptionProblem('无法处理音轨或连接转写服务。');
    } on FormatException {
      lastProblem = const TranscriptionProblem('服务返回格式与所选转写格式不匹配。');
    }
    return null;
  }

  MediaTranscript withCaptionFallback(MediaTranscript spoken) =>
      spoken.hasSpeakers ? spoken : subtitles ?? spoken;

  if ((clip.isVideo || clip.sources.every(isQuestionStream)) &&
      prepareAudio != null) {
    final spoken = await readPrepared();
    if (spoken != null) return withCaptionFallback(spoken);
  }
  for (final source in clip.sources) {
    if (isCurrent?.call() == false) break;
    final url = Uri.tryParse(source);
    if (url == null ||
        !schoolMediaUri(url, referrer) ||
        isQuestionStream(source)) {
      continue;
    }
    try {
      final resource = await read(url, referrer, questionMediaLimit);
      if (resource == null || resource.bytes.isEmpty) continue;
      final extension = questionMediaExtension(url, resource.mimeType);
      if (extension == null) {
        lastProblem = const TranscriptionProblem('原站未返回可转写的音视频文件。');
        continue;
      }
      if (prepareAudio != null &&
          (clip.isVideo && resource.mimeType?.startsWith('video/') == true ||
              const {'mp4', 'mov', 'mpeg'}.contains(extension))) {
        continue;
      }
      if (isCurrent?.call() == false) break;
      final spoken = await _transcribe(
        service,
        settings,
        key,
        extension,
        resource.bytes,
        cancelled,
      );
      if (spoken != null) return withCaptionFallback(spoken);
    } on _RemoteUnavailable catch (problem) {
      if (settings.mode == TranscriptionMode.fallback) rethrow;
      lastProblem = problem;
    } on TranscriptionProblem catch (problem) {
      lastProblem = problem;
    } on TimeoutException {
      lastProblem = const TranscriptionProblem('等待音视频或转写服务超时。');
    } on IOException {
      lastProblem = const TranscriptionProblem('无法读取原站音视频或连接转写服务。');
    } on FormatException {
      lastProblem = const TranscriptionProblem('服务返回格式与所选转写格式不匹配。');
    }
  }
  final spoken = await readPrepared();
  if (spoken != null) return withCaptionFallback(spoken);
  if (subtitles != null) return subtitles;
  throw lastProblem ?? const TranscriptionProblem('未能读取原站音轨。请确认原站能够播放后重试。');
}

Future<MediaTranscript?> _transcribePcm(
  File pcm,
  Uri service,
  TranscriptionSettings settings,
  String key,
  bool Function()? isCurrent,
  Future<void>? cancelled,
) async {
  const partLength = 60 * questionAudioSampleRate * 2;
  final input = await pcm.open();
  final segments = <TranscriptSegment>[];
  var hasSpeakers = false;
  try {
    final length = await input.length();
    final count = (length + partLength - 1) ~/ partLength;
    for (var index = 0; index < count; index++) {
      if (isCurrent?.call() == false) return null;
      final data = await input.read(partLength);
      if (data.isEmpty) break;
      final transcript = await _transcribe(
        service,
        settings,
        key,
        'wav',
        questionAudioWav(data),
        cancelled,
        allowSilence: true,
      );
      if (transcript == null) continue;
      hasSpeakers |= transcript.hasSpeakers;
      final offset = index * 60.0;
      for (final segment in transcript.segments) {
        final start = offset + (segment.start ?? 0);
        final speaker = segment.speaker;
        segments.add(
          TranscriptSegment(
            segment.text,
            start: start,
            end: segment.end == null ? null : offset + segment.end!,
            time: _stamp(start),
            speaker: speaker == null || count == 1
                ? speaker
                : '片段 ${index + 1} · $speaker',
          ),
        );
      }
    }
  } finally {
    await input.close();
  }
  return _transcript(segments, captions: false, hasSpeakers: hasSpeakers);
}

Future<MediaTranscript?> _transcribe(
  Uri endpoint,
  TranscriptionSettings settings,
  String key,
  String extension,
  List<int> bytes,
  Future<void>? cancelled, {
  bool probe = false,
  bool allowSilence = false,
}) async {
  final mimo = settings.provider == TranscriptionProvider.mimo;
  if (mimo && extension != 'mp3' && extension != 'mpga' && extension != 'wav') {
    throw const TranscriptionProblem('Xiaomi MiMo 需要 MP3 或 WAV，原音轨需要先转换。');
  }
  if (mimo && (bytes.length + 2) ~/ 3 * 4 > _mimoBase64Limit) {
    throw const TranscriptionProblem('音频超出 Xiaomi MiMo 的 Base64 上限，需要分段转写。');
  }
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  unawaited(cancelled?.then((_) => http.close(force: true)));
  Future<MediaTranscript?> upload() async {
    final request = await http.postUrl(endpoint);
    request.followRedirects = false;
    if (key.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    }
    if (mimo) {
      request.headers.contentType = ContentType.json;
      final mime = extension == 'wav' ? 'audio/wav' : 'audio/mpeg';
      final body = utf8.encode(
        jsonEncode({
          'model': settings.model,
          'messages': [
            {
              'role': 'user',
              'content': [
                {
                  'type': 'input_audio',
                  'input_audio': {
                    'data': 'data:$mime;base64,${base64Encode(bytes)}',
                  },
                },
              ],
            },
          ],
          'asr_options': {'language': settings.mimoLanguage.name},
          'stream': false,
        }),
      );
      request.contentLength = body.length;
      request.add(body);
    } else {
      _writeMultipartAudio(request, settings, extension, bytes);
    }
    final response = await request.close();
    if (response.statusCode != 200) {
      final status = response.statusCode;
      if (status == 408 || status == 429 || status >= 500 && status <= 599) {
        throw _RemoteUnavailable('远程转写暂不可用（HTTP $status）。');
      }
      throw TranscriptionProblem(
        '转写服务返回 HTTP ${response.statusCode}。请检查转写模型及服务配置。',
      );
    }
    final text = utf8.decode(await _readBytes(response, 1024000)).trim();
    final Object? data;
    if (mimo) {
      final decoded = jsonDecode(text);
      final choices = decoded is Map ? decoded['choices'] : null;
      final choice = choices is List
          ? choices.whereType<Map>().firstOrNull
          : null;
      final message = choice?['message'];
      data = message is Map ? {'text': message['content']} : null;
    } else {
      final isJson =
          settings.format != TranscriptionFormat.text ||
          response.headers.contentType?.mimeType == 'application/json' ||
          text.startsWith('{');
      data = isJson ? jsonDecode(text) : {'text': text};
    }
    if (data is! Map ||
        (data['text'] is! String && data['segments'] is! List)) {
      throw const FormatException('Invalid transcription response');
    }
    final parsed = parseSpeakerTranscript(data);
    if (parsed == null && !probe && !allowSilence) {
      throw const TranscriptionProblem('未转写出可用的语音。');
    }
    return parsed;
  }

  try {
    return await upload().timeout(
      probe
          ? const Duration(seconds: 25)
          : settings.mode == TranscriptionMode.fallback
          ? const Duration(seconds: 35)
          : const Duration(minutes: 3),
    );
  } on TimeoutException {
    throw const _RemoteUnavailable('远程转写超时。');
  } on IOException {
    throw const _RemoteUnavailable('无法连接远程转写服务。');
  } finally {
    http.close(force: true);
  }
}

void _writeMultipartAudio(
  HttpClientRequest request,
  TranscriptionSettings settings,
  String extension,
  List<int> bytes,
) {
  final boundary = 'alarm-${DateTime.now().microsecondsSinceEpoch}';
  request.headers.contentType = ContentType(
    'multipart',
    'form-data',
    parameters: {'boundary': boundary},
  );
  final prelude = utf8.encode(
    [
      for (final (name, value) in [
        ('model', settings.model),
        ('response_format', settings.format.value),
        if (settings.autoChunking) ('chunking_strategy', 'auto'),
      ])
        '--$boundary\r\nContent-Disposition: form-data; name="$name"\r\n\r\n$value\r\n',
      '--$boundary\r\nContent-Disposition: form-data; name="file"; filename="question.$extension"\r\n'
          'Content-Type: ${_uploadTypes[extension] ?? 'application/octet-stream'}\r\n\r\n',
    ].join(),
  );
  final tail = ascii.encode('\r\n--$boundary--\r\n');
  request.contentLength = prelude.length + bytes.length + tail.length;
  request.add(prelude);
  request.add(bytes);
  request.add(tail);
}

const _uploadTypes = {
  'mp3': 'audio/mpeg',
  'mpga': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'mp4': 'video/mp4',
  'mpeg': 'video/mpeg',
  'wav': 'audio/wav',
  'webm': 'audio/webm',
  'ogg': 'audio/ogg',
  'flac': 'audio/flac',
  'mov': 'video/quicktime',
};
