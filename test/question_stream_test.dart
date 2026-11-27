import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/question_media.dart';
import 'package:study_alarm/question_stream.dart';

MediaResource _resource(String contents) =>
    (bytes: utf8.encode(contents), mimeType: null);

void main() {
  final root = Uri.parse('https://mooc1.chaoxing.com/media/manifest.m3u8');
  test('HLS 点播选择独立音轨和画面，并解析连续字节范围', () async {
    final visited = <String>[];
    final result = await readQuestionStream(
      root,
      _resource('''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="voice",NAME="Main",DEFAULT=YES,URI="audio.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=100000,AUDIO="voice"
picture.m3u8
'''),
      audio: true,
      frames: true,
      read: (uri, limit, _) async {
        expect(limit, streamManifestLimit);
        visited.add(uri.pathSegments.last);
        return _resource('''
#EXTM3U
#EXT-X-MAP:URI="fragment.mp4",BYTERANGE="100@0"
#EXTINF:6,
#EXT-X-BYTERANGE:25@100
fragment.mp4
#EXTINF:6,
#EXT-X-BYTERANGE:30
fragment.mp4
#EXT-X-ENDLIST
''');
      },
    );
    expect(visited, ['audio.m3u8', 'picture.m3u8']);
    expect(result.audio?.extension, 'mp4');
    expect(result.video?.parts.map((part) => part.range), [
      (start: 0, length: 100),
      (start: 100, length: 25),
      (start: 125, length: 30),
    ]);
  });

  test('DASH 点播解析继承模板、分段时间轴和编号', () async {
    final result = await readQuestionStream(
      root.resolve('manifest.mpd'),
      _resource(r'''
<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT6S">
  <Period>
    <AdaptationSet mimeType="audio/mp4">
      <SegmentTemplate initialization="$RepresentationID$-init.mp4" media="$RepresentationID$-$Time$-$Number%03d$.m4s" timescale="10">
        <SegmentTimeline><S t="0" d="20" r="-1" /></SegmentTimeline>
      </SegmentTemplate>
      <Representation id="mono" bandwidth="64000" />
    </AdaptationSet>
  </Period>
</MPD>
'''),
      audio: true,
      frames: false,
      read: (_, _, _) async => null,
    );
    expect(result.audio?.parts.map((part) => part.uri.pathSegments.last), [
      'mono-init.mp4',
      'mono-0-001.m4s',
      'mono-20-002.m4s',
      'mono-40-003.m4s',
    ]);
  });

  test('串流清单受保护或指向其他站点时保留材料错误', () async {
    for (final entry in [
      '#EXT-X-KEY:METHOD=AES-128,URI="key"\nx.ts',
      'https://example.test/outside.ts',
    ]) {
      await expectLater(
        readQuestionStream(
          root,
          _resource('#EXTM3U\n$entry\n#EXT-X-ENDLIST'),
          audio: true,
          frames: false,
          read: (_, _, _) async => null,
        ),
        throwsA(isA<TranscriptionProblem>()),
      );
    }
  });
}
