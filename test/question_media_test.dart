import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/answer.dart';
import 'package:study_alarm/materials.dart';
import 'package:study_alarm/question_media.dart';
import 'package:study_alarm/question_media_processing.dart';
import 'package:study_alarm/study.dart';

void main() {
  const clip = QuestionMedia(
    '音频',
    ['https://media.chaoxing.com/q.mp3'],
    [],
    'https://mooc1.chaoxing.com',
  );

  test('绑定的阅读原文可用，只有依赖音视频的小题因转写失败而跳过', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <Map>[];
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final body = payload['messages'][1]['content'] as String;
      requests.addAll((jsonDecode(body) as List).cast<Map>());
      request.response.write(
        '{"choices":[{"message":{"content":"[{\\"id\\":1,\\"answer\\":\\"island\\"}]"}}]}',
      );
      await request.response.close();
    });
    const reading = Blank(
      'reading',
      '第 1 题',
      'Where did she go in paragraph 1?\n题组配套材料：阅读材料：She visited the island.',
      1,
      1,
      boundReadingPassage: true,
      clips: [clip],
    );
    const listening = Blank(
      'listening',
      '第 2 题',
      'What did the woman say in the recording?\n题组配套材料：阅读材料：She visited the island.',
      1,
      1,
      boundReadingPassage: true,
      clips: [clip],
    );
    const watching = Blank(
      'watching',
      '第 3 题',
      'What happens in the video?\n题组配套材料：阅读材料：She visited the island.',
      1,
      1,
      boundReadingPassage: true,
      clips: [clip],
    );
    final result = await draftAnswers(
      AiSettings('http://127.0.0.1:${server.port}', 'test-model', ''),
      Site.chaoxing,
      [reading, listening, watching],
      mediaErrors: {clip.key: '录音转写未成功。'},
    );
    expect(result.answers.single.blank, reading);
    expect(result.answers.single.transcriptionIssue, '录音转写未成功。');
    expect(result.skipped, {listening: '录音转写未成功。', watching: '录音转写未成功。'});
    expect(requests.single['question'], contains('She visited the island.'));
    expect(requests.single.containsKey('needsSource'), isFalse);
  });

  test('同一视频的小题共享画面和转写，漏答时只重试缺项', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <List<dynamic>>[];
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final content = payload['messages'][1]['content'] as List;
      requests.add(content);
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode([
                  {'id': 1, 'answer': requests.length == 1 ? 'salt' : 'raised'},
                ]),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    const video = QuestionMedia(
      '视频',
      ['https://ucontent.cdn.unipus.cn/lesson.mp4'],
      [],
      'https://ucontent.unipus.cn',
    );
    const first = Blank('one', '第 1 题', 'What changed?', 1, 1, clips: [video]);
    const second = Blank(
      'two',
      '第 2 题',
      'How did they adapt?',
      1,
      1,
      clips: [video],
    );
    final result = await draftAnswers(
      AiSettings(
        'http://127.0.0.1:${server.port}',
        'test-model',
        '',
        vision: true,
      ),
      Site.unipus,
      [first, second],
      transcripts: {
        video.key: const MediaTranscript(
          'The town built raised roads.',
          fromCaptions: false,
        ),
      },
      videoFrames: {
        video.key: const [
          QuestionVideoFrame(
            Duration(seconds: 8),
            'data:image/png;base64,aW1hZ2U=',
          ),
        ],
      },
    );
    expect(requests, hasLength(2));
    expect(requests.map((request) => request.length), [2, 2]);
    final combined = jsonDecode(requests.first.first['text'] as String) as List;
    expect(combined, hasLength(2));
    expect(combined.first['transcripts'], hasLength(1));
    expect(combined.last['transcripts'], isNull);
    expect(combined.last['transcriptFromField'], 1);
    final retried = jsonDecode(requests.last.first['text'] as String) as List;
    expect(retried.single['question'], second.prompt);
    expect(retried.single['transcripts'], hasLength(1));
    expect(result.answers.map((answer) => answer.value), ['salt', 'raised']);
    expect(result.skipped, isEmpty);
  });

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
    final poster = Uri.https('p.cldisk.com', '/star3/80_80c/hash.png');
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
    expect(schoolMediaUri(poster, chapter), isTrue);
    expect(schoolMediaUri(poster), isFalse);
    expect(schoolMediaUri(poster, Uri.https('ucontent.unipus.cn')), isFalse);
    expect(schoolMediaUri(poster.replace(scheme: 'http'), chapter), isFalse);
    expect(schoolMediaUri(poster.replace(port: 8443), chapter), isFalse);
    expect(
      schoolMediaUri(poster.replace(host: 'p.cldisk.com.example'), chapter),
      isFalse,
    );
    expect(
      schoolMediaUri(Uri.https('cldisk.com', '/fixture.png'), chapter),
      isTrue,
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

  test('仅本地模式优先用字幕，否则使用解码的 PCM，不读取远程转写配置', () async {
    final audio = File('fixture.pcm');
    const spoken = MediaTranscript('Local dialogue', fromCaptions: false);
    var uses = 0;
    Future<MediaTranscript> process(QuestionMedia source) =>
        transcribeQuestionMedia(
          source,
          read: (_, _, _) async => fail('本地不能走远程音频上传路径'),
          settings: const TranscriptionSettings(
            '',
            mode: TranscriptionMode.local,
            localModel: LocalSpeechModel.base,
          ),
          prepareAudio: () async => audio,
          transcribeLocally: (model, prepare) async {
            uses++;
            expect(model, LocalSpeechModel.base);
            expect(await prepare(), same(audio));
            return spoken;
          },
        );
    final subtitles = await process(
      const QuestionMedia(
        '音频',
        ['https://media.chaoxing.com/q.mp3'],
        [],
        'https://mooc1.chaoxing.com',
        cueText: 'WEBVTT\n\n00:00:01.000 --> 00:00:03.000\nListen.\n',
      ),
    );
    expect(subtitles.fromCaptions, isTrue);
    expect(uses, 0);
    final transcript = await process(clip);
    expect(transcript.sourceLabel, '本地 Whisper base');
    expect(transcript.hasSpeakers, isFalse);
    expect(uses, 1);
  });

  test('服务限流才降级且保留原因，认证失败不被本地结果掩盖', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var status = HttpStatus.tooManyRequests;
    var calls = 0;
    server.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = status;
      await request.response.close();
    });
    Future<MediaTranscript> process() => transcribeQuestionMedia(
      clip,
      settings: TranscriptionSettings(
        'remote-test',
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        mode: TranscriptionMode.fallback,
      ),
      read: (_, _, _) async => (mimeType: 'audio/mpeg', bytes: [1, 2, 3]),
      transcribeLocally: (model, audio) async {
        calls++;
        return const MediaTranscript('Offline result', fromCaptions: false);
      },
    );
    final fallback = await process();
    expect(fallback.localModel, LocalSpeechModel.tiny);
    expect(fallback.fallbackReason, contains('HTTP 429'));
    status = HttpStatus.unauthorized;
    await expectLater(
      process(),
      throwsA(
        isA<TranscriptionProblem>().having(
          (error) => error.message,
          'message',
          contains('HTTP 401'),
        ),
      ),
    );
    expect(calls, 1);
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

  test('共享听力合批并只重试无效小题', () async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final requests = <List<dynamic>>[];
    var omitAnswer = false;
    api.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final questions = jsonDecode(
        (payload['messages'] as List).last['content'] as String,
      ) as List;
      requests.add(questions);
      final output = [
        for (final question in questions)
          for (final field in question['fields'] as List)
            if (!omitAnswer || questions.length == 1 || field['id'] != 2)
              {
                'id': field['id'],
                'optionIds': [1],
                'transcriptIds': [1],
              },
      ];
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
    final blanks = [
      for (var number = 1; number <= 3; number++)
        Blank(
          'choice-$number',
          '第 $number 题',
          'Question $number?',
          1,
          1,
          kind: 'single',
          options: [
            ChoiceOption('correct-$number', 'Right $number'),
            ChoiceOption('wrong-$number', 'Wrong $number'),
          ],
          clips: const [clip],
        ),
    ];
    const transcript = MediaTranscript(
      'Group dialogue.',
      fromCaptions: false,
      segments: [TranscriptSegment('Group dialogue.')],
    );
    Future<AnswerPreview> generate() => draftAnswers(
      AiSettings('http://127.0.0.1:${api.port}', 'chat', ''),
      Site.unipus,
      blanks,
      transcripts: {clip.key: transcript},
    );
    final first = await generate();
    expect(first.answers.map((draft) => draft.chosenOptions.single.key), [
      'correct-1',
      'correct-2',
      'correct-3',
    ]);
    expect(first.skipped, isEmpty);
    expect(requests.single.length, 3);
    expect(requests.single.first['transcripts'], hasLength(1));
    for (final question in requests.single.skip(1)) {
      expect(question['transcriptFromField'], 1);
      expect(question['transcripts'], isNull);
    }

    requests.clear();
    omitAnswer = true;
    final retried = await generate();
    expect(retried.answers.map((draft) => draft.blank), blanks);
    expect(retried.skipped, isEmpty);
    expect(requests, hasLength(2));
    expect(requests.last.single['question'], 'Question 2?');
    expect(requests.last.single['transcripts'], hasLength(1));
  });

  test('同一道听力题多个空漏答时重试缺失的空', () async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    var requests = 0;
    final batches = <List<dynamic>>[];
    api.listen((request) async {
      requests++;
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final questions = jsonDecode(
        (payload['messages'] as List).last['content'] as String,
      ) as List;
      final fields = questions.single['fields'] as List;
      batches.add(fields);
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode([
                  for (final field in fields)
                    if (requests > 1 || field['id'] != 2)
                      {'id': field['id'], 'answer': 'answer ${field['blank']}'},
                ]),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    const transcript = MediaTranscript(
      'One dialogue for all three blanks.',
      fromCaptions: false,
      segments: [TranscriptSegment('One dialogue for all three blanks.')],
    );
    final blanks = [
      for (var number = 1; number <= 3; number++)
        Blank(
          'blank-$number',
          '第 $number 空',
          'Complete all three blanks.',
          number,
          3,
          clips: const [clip],
        ),
    ];
    final result = await draftAnswers(
      AiSettings('http://127.0.0.1:${api.port}', 'chat', ''),
      Site.unipus,
      blanks,
      transcripts: {clip.key: transcript},
    );
    expect(requests, 2);
    expect(batches.first, hasLength(3));
    expect(batches.last, hasLength(1));
    expect(result.answers.map((draft) => draft.value), [
      'answer 1',
      'answer 2',
      'answer 3',
    ]);
    expect(result.skipped, isEmpty);
  });

  test('只复用身份一致的远程音频转写', () {
    final cache = AudioTranscriptCache();
    const settings = AiSettings(
      'https://test.example/',
      'chat',
      '',
      transcription: TranscriptionSettings('asr'),
    );
    const transcript = MediaTranscript('Dialogue', fromCaptions: false);
    const blob = QuestionMedia(
      '音频',
      [],
      [],
      'https://example.test/',
      blob: 'blob:https://example.test/audio',
    );
    cache.remember(clip, settings, transcript);
    cache.remember(blob, settings, transcript);
    expect(cache.read(clip, settings), same(transcript));
    expect(cache.read(blob, settings), isNull);
    expect(cache.read(clip, null), isNull);
    expect(
      cache.read(
        QuestionMedia(
          clip.kind,
          clip.sources,
          clip.captions,
          'https://another.example/',
        ),
        settings,
      ),
      isNull,
    );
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
