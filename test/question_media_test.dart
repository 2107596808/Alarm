import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/materials.dart';
import 'package:study_alarm/question_media.dart';
import 'package:study_alarm/study.dart';

void main() {
  const clip = QuestionMedia(
    '音频',
    ['https://media.chaoxing.com/q.mp3'],
    [],
    'https://mooc1.chaoxing.com',
  );

  test('字幕到达后会生成新的转写缓存键', () {
    final captioned = QuestionMedia(
      clip.kind,
      clip.sources,
      clip.captions,
      clip.referrer,
      cueText: '00:00:01.000 --> 00:00:02.000\nhello',
    );
    expect(captioned.key, isNot(clip.key));
    expect(
      QuestionMedia(
        clip.kind,
        clip.sources,
        clip.captions,
        clip.referrer,
        cueText: captioned.cueText,
      ).key,
      captioned.key,
    );
  });

  test('U校园音频支持完整 206，串流片段必须匹配请求范围', () {
    final audio = Uri.https('ucontent.cdn.unipus.cn', '/exercise.mp3');
    const segment = (start: 10, length: 20);
    expect(questionMediaRangeHeader(audio, null), 'bytes=0-');
    expect(questionMediaRangeHeader(audio, segment), 'bytes=10-29');
    expect(
      questionMediaRangeHeader(audio.replace(path: '/captions.vtt'), null),
      isNull,
    );
    expect(questionMediaResponseLength(200, null, null), -1);
    expect(
      questionMediaResponseLength(206, 'bytes 0-17500/17501', null),
      17501,
    );
    expect(questionMediaResponseLength(206, 'bytes 10-29/30', segment), 20);
    expect(questionMediaResponseLength(206, 'bytes 10-29/*', segment), 20);
    expect(questionMediaResponseLength(200, null, segment), isNull);
    expect(questionMediaResponseLength(206, 'bytes 10-28/30', segment), isNull);
    expect(questionMediaResponseLength(206, 'bytes 10-29/29', segment), isNull);
    for (final header in [
      null,
      'bytes 10-29/30',
      'bytes 0-28/30',
      'bytes 0-29/*',
    ]) {
      expect(questionMediaResponseLength(206, header, null), isNull);
    }
  });

  test('超星媒体 CDN 需要超星题页来源，原视频请求完整范围', () {
    final chapter = Uri.https('mooc1.chaoxing.com', '/mycourse/studentstudy');
    final video = Uri.https('s2.cldisk.com', '/fixture.mp4');
    final image = Uri.https('s3.cldisk.com', '/fixture.png');
    expect(schoolMediaUri(video, chapter), isTrue);
    expect(schoolMediaUri(image, chapter), isTrue);
    expect(schoolMediaUri(video), isFalse);
    expect(schoolMediaUri(video, Uri.https('ucontent.unipus.cn')), isFalse);
    expect(schoolMediaUri(video.replace(scheme: 'http'), chapter), isFalse);
    expect(schoolMediaUri(video.replace(port: 8443), chapter), isFalse);
    expect(
      schoolMediaUri(video.replace(host: 's2.cldisk.com.example'), chapter),
      isFalse,
    );
    expect(questionMediaRangeHeader(video, null), 'bytes=0-');
    expect(questionMediaRangeHeader(image, null), isNull);
  });

  test('首选原站字幕，保留已有说话人标记和无标签的字幕', () async {
    final transcript = await transcribeQuestionMedia(
      const QuestionMedia(
        '视频',
        ['https://media.chaoxing.com/q.mp4'],
        ['https://media.chaoxing.com/q.vtt'],
        'https://mooc1.chaoxing.com',
      ),
      read: (uri, _, _) async {
        expect(uri.path, '/q.vtt');
        return (
          mimeType: 'text/vtt',
          bytes: utf8.encode('''WEBVTT

00:00:01.020 --> 00:00:03.000
<v Lin>你认识她吗？</v>

00:00:03.000 --> 00:00:05.100
<v Qiu>我们在同一组。</v>

00:00:05.100 --> 00:00:06.000
音乐声
'''),
        );
      },
    );
    expect(transcript.fromCaptions, isTrue);
    expect(
      transcript.text,
      '[00:00:01] Lin： 你认识她吗？\n[00:00:03] Qiu： 我们在同一组。\n[00:00:05] 音乐声',
    );
  });

  test('分角色服务收到音频和分段参数，按首次出现顺序给说话人编号', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <(String, String?, String)>[];
    server.listen((request) async {
      requests.add((
        request.uri.path,
        request.headers.value('authorization'),
        await utf8.decoder.bind(request).join(),
      ));
      request.response.write(
        jsonEncode({
          'segments': [
            {'speaker': 'B', 'start': 0.2, 'text': 'Hi.'},
            {'speaker': 'A', 'start': 2, 'text': 'Hello.'},
            {'speaker': 'B', 'start': 64.9, 'text': 'Goodbye.'},
          ],
        }),
      );
      await request.response.close();
    });
    final text = await transcribeQuestionMedia(
      clip,
      settings: TranscriptionSettings(
        'local-diarize',
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        apiKey: 'audio-key',
        format: TranscriptionFormat.diarizedJson,
      ),
      baseUrl: 'https://chat.example.test/v1/chat/completions',
      apiKey: 'chat-key',
      read: (_, _, limit) async {
        expect(limit, questionMediaLimit);
        return (mimeType: 'audio/mpeg', bytes: ascii.encode('test-sound'));
      },
    );
    expect(text.fromCaptions, isFalse);
    expect(
      text.text,
      '[0:00] 说话人 1： Hi.\n[0:02] 说话人 2： Hello.\n[1:04] 说话人 1： Goodbye.',
    );
    final (path, authorization, body) = requests.single;
    expect(path, '/v1/audio/transcriptions');
    expect(authorization, 'Bearer audio-key');
    expect(
      body,
      allOf(
        contains('diarized_json'),
        contains('chunking_strategy'),
        contains('test-sound'),
        contains('question.mp3'),
      ),
    );
    expect(body, isNot(contains('chaoxing.com')));
    expect(parseSpeakerTranscript({'text': '未提供说话人标签。'})?.text, '未提供说话人标签。');
    expect(
      transcriptionEndpoint('https://api.example.test/v1/chat/completions')
          ?.path,
      '/v1/audio/transcriptions',
    );
  });

  test('兼容普通转写、纯文本和带时间的输出，测试上传不要求识别出静音', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final bodies = <String>[];
    final keys = <String?>[];
    var payload = '';
    server.listen((request) async {
      keys.add(request.headers.value('authorization'));
      bodies.add(
        latin1.decode(
          await request.fold(<int>[], (buffer, row) => buffer..addAll(row)),
        ),
      );
      expect(request.uri.path, '/provider/audio/transcriptions');
      request.response.write(payload);
      await request.response.close();
    });
    final endpoint =
        'http://127.0.0.1:${server.port}/provider/audio/transcriptions';
    for (final (format, reply, expected) in [
      (TranscriptionFormat.json, '{"text":"Plain words."}', 'Plain words.'),
      (TranscriptionFormat.text, 'Provider text.', 'Provider text.'),
      (
        TranscriptionFormat.verboseJson,
        '{"segments":[{"start":1,"end":2.5,"text":"Timed words."}]}',
        '[0:01] Timed words.',
      ),
    ]) {
      payload = reply;
      final text = await transcribeQuestionMedia(
        clip,
        read: (_, _, _) async => (mimeType: 'audio/mpeg', bytes: [1, 2, 3]),
        settings: TranscriptionSettings('provider-model', format: format),
        baseUrl: endpoint,
        apiKey: 'test-key',
      );
      expect(text.text, expected);
      expect(
        bodies.last,
        contains('name="response_format"\r\n\r\n${format.value}\r\n'),
      );
      expect(bodies.last, isNot(contains('chunking_strategy')));
      expect(keys.last, 'Bearer test-key');
    }
    payload = '{"text":""}';
    await testTranscriptionConnection(
      TranscriptionSettings('probe', baseUrl: endpoint, apiKey: 'probe-key'),
      baseUrl: 'https://other.example.test',
      apiKey: 'other-key',
    );
    expect(
      bodies.last,
      allOf(contains('RIFF'), contains('Content-Type: audio/wav')),
    );
    expect(keys.last, 'Bearer probe-key');
  });

  test('MiMo 使用独立 JSON 音频接口，读取文字并将超限音频切为 WAV', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final audio = <(String, List<int>)>[];
    var invalid = false;
    server.listen((request) async {
      expect(request.uri.path, '/speech/v1/chat/completions');
      expect(request.headers.value('authorization'), 'Bearer mimo-key');
      expect(request.headers.contentType?.mimeType, 'application/json');
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      expect(payload['model'], mimoAsrDefaultModel);
      expect(payload['asr_options'], {'language': 'en'});
      expect(payload['stream'], isFalse);
      expect(payload.containsKey('response_format'), isFalse);
      expect(payload.containsKey('chunking_strategy'), isFalse);
      final message = (payload['messages'] as List).single as Map;
      expect(message['role'], 'user');
      final part = (message['content'] as List).single as Map;
      expect(part['type'], 'input_audio');
      final data = (part['input_audio']['data'] as String).split(',');
      audio.add((data.first, base64Decode(data.last)));
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': invalid ? null : 'Words ${audio.length}.'},
            },
          ],
        }),
      );
      await request.response.close();
    });
    final settings = TranscriptionSettings(
      mimoAsrDefaultModel,
      baseUrl: 'http://127.0.0.1:${server.port}/speech/v1/',
      apiKey: 'mimo-key',
      provider: TranscriptionProvider.mimo,
      mimoLanguage: MimoAsrLanguage.en,
    );
    expect(
      transcriptionEndpoint('', provider: settings.provider).toString(),
      mimoAsrDefaultUrl,
    );
    expect(
      transcriptionEndpoint(
        '${settings.baseUrl}audio/transcriptions',
        provider: settings.provider,
      ),
      isNull,
    );
    await testTranscriptionConnection(
      settings,
      baseUrl: 'https://unused.example',
      apiKey: 'chat-key',
    );
    expect(audio.single.$1, 'data:audio/wav;base64');
    expect(ascii.decode(audio.single.$2.take(4).toList()), 'RIFF');
    expect(audio.single.$2, hasLength(44 + questionAudioSampleRate * 2));
    final direct = await transcribeQuestionMedia(
      clip,
      read: (_, _, _) async => (mimeType: 'audio/mpeg', bytes: [1, 2, 3]),
      settings: settings,
      apiKey: 'chat-key',
    );
    expect(direct.text, 'Words 2.');
    expect(direct.hasSpeakers, isFalse);
    expect(audio.last.$1, 'data:audio/mpeg;base64');
    expect(audio.last.$2, [1, 2, 3]);

    final temp = await Directory.systemTemp.createTemp('mimo-pcm-test-');
    final pcm = File('${temp.path}/audio.pcm');
    addTearDown(() async {
      await pcm.delete();
      await temp.delete();
    });
    final file = await pcm.open(mode: FileMode.write);
    await file.truncate(61 * questionAudioSampleRate * 2);
    await file.close();
    final segmented = await transcribeQuestionMedia(
      clip,
      read: (_, _, _) async =>
          (mimeType: 'audio/mpeg', bytes: Uint8List(7500001)),
      prepareAudio: () async => pcm,
      settings: settings,
    );
    expect(segmented.text, '[0:00] Words 3.\n[1:00] Words 4.');
    expect(audio.map((request) => request.$1).skip(2), [
      'data:audio/wav;base64',
      'data:audio/wav;base64',
    ]);
    invalid = true;
    await expectLater(
      testTranscriptionConnection(settings, baseUrl: '', apiKey: ''),
      throwsA(isA<TranscriptionProblem>()),
    );
  });

  test('长音轨分段只上传 WAV，片段时间换算到原视频', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var parts = 0;
    server.listen((request) async {
      final data = await request.fold(
        <int>[],
        (buffer, row) => buffer..addAll(row),
      );
      expect(latin1.decode(data.take(350).toList()), contains('RIFF'));
      parts++;
      request.response.write(
        '{"segments":[{"start":0.1,"end":0.8,"text":"Line $parts."}]}',
      );
      await request.response.close();
    });
    final directory = await Directory.systemTemp.createTemp('study-pcm-test-');
    final pcm = File('${directory.path}/audio.pcm');
    addTearDown(() async {
      await pcm.delete();
      await directory.delete();
    });
    final input = await pcm.open(mode: FileMode.write);
    await input.truncate(61 * questionAudioSampleRate * 2);
    await input.close();
    final result = await transcribeQuestionMedia(
      const QuestionMedia(
        '视频',
        ['https://mooc1.chaoxing.com/exercise.mp4'],
        [],
        'https://mooc1.chaoxing.com',
      ),
      read: (_, _, _) async => throw StateError('应该上传音轨'),
      prepareAudio: () async => pcm,
      settings: const TranscriptionSettings(
        'speech',
        format: TranscriptionFormat.verboseJson,
      ),
      baseUrl: 'http://127.0.0.1:${server.port}',
    );
    expect(parts, 2);
    expect(result.segments.map((part) => part.start), [0.1, 60.1]);
    expect(result.text, '[0:00] Line 1.\n[1:00] Line 2.');
  });

  test('选择题只使用原站选项和可核对的本题依据', () async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final requests = <List<dynamic>>[];
    List<Object> output = [];
    api.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      requests.add(
        jsonDecode((payload['messages'] as List).last['content'] as String)
            as List,
      );
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': jsonEncode(output)},
            },
          ],
        }),
      );
      await request.response.close();
    });
    final settings = AiSettings('http://127.0.0.1:${api.port}', 'chat', '');
    const options = [
      ChoiceOption('river', 'By the river', label: 'A'),
      ChoiceOption('school', 'By the school', label: 'B'),
    ];
    const choice = Blank(
      'radio',
      '位置',
      'Where is the library?',
      1,
      1,
      kind: 'single',
      options: options,
      clips: [clip],
      courseId: '11',
    );
    const transcript = MediaTranscript(
      '[0:04] 说话人 2： By the river.',
      fromCaptions: false,
      segments: [
        TranscriptSegment(
          'By the river.',
          time: '0:04',
          speaker: '说话人 2',
          start: 4.25,
          end: 5.25,
        ),
      ],
    );
    const material = CourseMaterial('a', 'Directions', '', [
      MaterialExcerpt('第 7 页', 'Read about the library. It is by the river.'),
    ]);
    Future<AnswerPreview> generate() => draftAnswers(
      settings,
      Site.chaoxing,
      [choice],
      transcripts: {clip.key: transcript},
      materials: {
        '11': [material],
      },
    );
    output = [
      {
        'id': 1,
        'optionIds': [2, 1],
        'transcriptIds': [1],
      },
    ];
    expect((await generate()).answers, isEmpty);
    output = [
      {
        'id': 1,
        'optionIds': [1],
        'transcriptIds': [99],
      },
    ];
    expect((await generate()).skipped[choice], 'AI 未指出支持选项的对白片段。');
    output = [
      {
        'id': 1,
        'optionIds': [1],
        'transcriptIds': [1, 99, 1],
        'sourceQuotes': [
          {'sourceId': 1, 'quote': 'It is on Mars.'},
          {'sourceId': 1, 'quote': 'It is by the river.'},
        ],
      },
    ];
    final draft = (await generate()).answers.single;
    expect(draft.chosenOptions.single.key, 'river');
    expect(draft.value, 'A. By the river');
    expect(draft.toJson()['optionSet'], ['river', 'school']);
    expect(draft.transcriptCitations.single.segment.start, 4.25);
    expect(draft.transcriptCitations.single.segment.end, 5.25);
    expect(draft.sourceQuotes.values.single, 'It is by the river.');
    expect(draft.sources.single.excerpt.location, '第 7 页');
    expect(requests.last.single['options'], [
      {'id': 1, 'text': 'A. By the river'},
      {'id': 2, 'text': 'B. By the school'},
    ]);
    expect(requests.last.single['transcriptSegments'], [
      {'id': 1, 'clip': 1, 'line': transcript.text},
    ]);
  });

  test('转写失败时只跳过依赖该媒体的题目，其他题照常填答', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final prompts = <String>[];
    server.listen((request) async {
      prompts.add(await utf8.decoder.bind(request).join());
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '[{"id":1,"answer":"答案"}]'},
            },
          ],
        }),
      );
      await request.response.close();
    });
    const media = Blank('1', '第 1 题', '听音频回答', 1, 1, clips: [clip]);
    const regular = Blank('2', '第 2 题', '一般填空', 1, 1);
    final settings = AiSettings('http://127.0.0.1:${server.port}', 'chat', '');
    final preview = await draftAnswers(
      settings,
      Site.chaoxing,
      [media, regular],
      mediaErrors: {clip.key: '媒体读取失败'},
    );
    expect(preview.answers.single.blank, regular);
    expect(preview.skipped[media], '媒体读取失败');
    expect(prompts.single, isNot(contains('听音频回答')));
    final spoken = await draftAnswers(
      settings,
      Site.chaoxing,
      [media],
      transcripts: {
        clip.key: const MediaTranscript('说话人 1：你好。', fromCaptions: false),
      },
    );
    expect(spoken.answers.single.transcripts.single.text, '说话人 1：你好。');
    expect(prompts.last, contains('说话人 1：你好。'));
  });
}
