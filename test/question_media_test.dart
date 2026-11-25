import 'dart:convert';
import 'dart:io';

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
