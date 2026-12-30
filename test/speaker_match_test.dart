import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/speakers/speaker_match.dart';
import 'package:thoth/subtitles/srt.dart';

Cue cue(double start, double end, List<String?> speakers) =>
    Cue(start, end, [for (final s in speakers) CueItem(s, 'x')]);

void main() {
  const tracks = [
    Track(name: '1-a', speech: [(start: 0, end: 10), (start: 30, end: 40)]),
    Track(name: '2-b', speech: [(start: 10, end: 30)]),
  ];

  test('pairs each speaker with the track they talk over', () {
    final cues = [
      cue(0, 10, ['1']),
      cue(10, 30, ['2']),
      cue(30, 40, ['1']),
    ];
    expect(suggestSpeakerNames(cues, const {}, tracks), {
      '1': '1-a',
      '2': '2-b',
    });
  });

  test('gives each track to the speaker with the most overlap', () {
    final cues = [
      cue(0, 10, ['1']),
      cue(30, 36, ['2']),
      cue(10, 30, ['3']),
    ];
    expect(suggestSpeakerNames(cues, const {}, tracks), {
      '1': '1-a',
      '3': '2-b',
    });
  });

  test('shares a cue among its lines', () {
    final cues = [
      cue(0, 8, ['1', '2']),
      cue(10, 30, ['2']),
    ];
    expect(suggestSpeakerNames(cues, const {}, tracks), {'2': '2-b'});
  });

  test('suggests nothing for too little overlap', () {
    final cues = [
      cue(0, 4, ['1']),
    ];
    expect(suggestSpeakerNames(cues, const {}, tracks), isEmpty);
  });

  test('suggests nothing when no track holds half the overlap', () {
    const three = [
      Track(name: '1-a', speech: [(start: 0, end: 10)]),
      Track(name: '2-b', speech: [(start: 10, end: 20)]),
      Track(name: '3-c', speech: [(start: 20, end: 30)]),
    ];
    expect(
      suggestSpeakerNames(
        [
          cue(0, 30, ['1']),
        ],
        const {},
        three,
      ),
      isEmpty,
    );
  });

  test('follows lines moved to another speaker', () {
    final cues = [
      cue(0, 10, ['1']),
      cue(10, 30, ['1']),
    ];
    expect(suggestSpeakerNames(cues, {'0:0': '2'}, tracks), {
      '1': '2-b',
      '2': '1-a',
    });
  });

  test('skips lines without a speaker and recordings without tracks', () {
    final cues = [
      cue(0, 10, [null]),
    ];
    expect(suggestSpeakerNames(cues, const {}, tracks), isEmpty);
    expect(
      suggestSpeakerNames(
        [
          cue(0, 10, ['1']),
        ],
        const {},
        const [],
      ),
      isEmpty,
    );
  });

  test('trackDisplayName drops a leading track number', () {
    expect(trackDisplayName('1-alice'), 'alice');
    expect(trackDisplayName('12-a-b'), 'a-b');
    expect(trackDisplayName('alice'), 'alice');
    expect(trackDisplayName('3-'), '3-');
  });
}
