import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/subtitles/srt.dart';
import 'package:thoth/voice_over/speech.dart';
import 'package:thoth/voice_over/voices.dart';

/// Sound of [parts] in seconds: positive is speech, negative is silence.
Int16List sound(List<double> parts) => Int16List.fromList([
  for (final part in parts)
    ...List.filled((part.abs() * speechRate).round(), part > 0 ? 5000 : 0),
]);

double seconds(Int16List piece) => piece.length / speechRate;

Cue cue(double start, double end, String text, [String? speaker]) =>
    Cue(start, end, [CueItem(speaker, text)]);

Passage passage(double start, double end, {String voice = 'Kore'}) => Passage(
  start: start,
  end: end,
  speaker: '1',
  text: 'Some words.',
  voice: voice,
);

void main() {
  test('nearby lines by one speaker are joined up to a sentence end', () {
    final passages = passagesOf([
      cue(0, 2, 'One moment', '1'),
      cue(2, 5, 'and then this.', '1'),
      cue(5, 6, 'A new sentence', '1'),
      cue(6, 7, 'Another speaker', '2'),
      cue(10, 11, 'After a gap', '2'),
    ]);
    expect(
      [for (final p in passages) (p.start, p.end, p.speaker, p.text)],
      [
        (0, 5, '1', 'One moment and then this.'),
        (5, 6, '1', 'A new sentence'),
        (6, 7, '2', 'Another speaker'),
        (10, 11, '2', 'After a gap'),
      ],
    );
  });

  test('moved lines, sounds in brackets and turns within a cue', () {
    final passages = passagesOf(
      [
        Cue(0, 4, const [CueItem('1', 'aaaa'), CueItem('2', 'bbbb')]),
        cue(4, 6, '[music]', '1'),
        cue(6, 8, '<b>Hello</b> [laughs] there', '1'),
      ],
      overrides: {'2:0': '2'},
    );
    expect(
      [for (final p in passages) (p.start, p.end, p.speaker, p.text)],
      [(0, 2, '1', 'aaaa'), (2, 4, '2', 'bbbb'), (6, 8, '2', 'Hello there')],
    );
  });

  test('speakers get different voices unless one was chosen', () {
    expect(voicesFor(['10', '2', '1', '2'], {'2': 'Leda'}), {
      '1': 'Kore',
      '2': 'Leda',
      '10': 'Charon',
    });
  });

  test('silence around speech is trimmed', () {
    final speech = trimSilence(sound([-0.5, 1, -0.6, 1, -2]))!;
    expect(seconds(speech), closeTo(2.68, 0.02));
    expect(trimSilence(sound([-1])), isNull);
  });

  test('voices are grouped by gender and sorted by name', () {
    final groups = byGender(
      const [
        ('b', 'Male'),
        ('d', ''),
        ('C', 'Female'),
        ('a', 'Female'),
        ('A', 'Male'),
      ],
      genderOf: (voice) => voice.$2,
      nameOf: (voice) => voice.$1,
    );
    expect(
      [
        for (final MapEntry(:key, :value) in groups.entries)
          '$key ${[for (final voice in value) voice.$1].join(' ')}',
      ],
      ['Female a C', 'Male A b', 'Other d'],
    );
  });

  test('the voice library is narrowed to a language', () {
    LibraryVoice voice(String id, String language) =>
        (id: id, name: id, gender: '', about: '', language: language);
    final found = voicesIn([
      voice('Kore', 'en-US'),
      voice('A', 'en-US'),
      voice('B', 'en'),
      voice('C', 'ja-JP'),
      voice('D', ''),
    ], 'en');
    expect([for (final v in found) v.id], ['A', 'B']);
  });

  test('speech starts with its subtitles and is sped up when too long', () {
    final placed = placementsOf(
      [passage(1, 3), passage(5, 7), passage(9, 10), passage(11, 12)],
      [3, 4.5, 4, 1],
      20,
    );
    expect(placed[0], (at: 1.0, speed: 1.0));
    expect(placed[1].at, 5);
    expect(placed[1].speed, closeTo(4.5 / 3.9, 0.001));
    expect(placed[2].at, 9);
    expect(placed[2].speed, closeTo(4 / 2.9, 0.001));
    expect(placed[3].at, closeTo(12, 0.001));
    expect(placed[3].speed, 1);
  });

  test('a crowded stretch is sped up evenly from its start', () {
    final placed = placementsOf(
      [for (var i = 0; i < 5; i++) passage(i * 4.0, i * 4.0 + 3)],
      [4.5, 5, 6, 6, 2],
      30,
    );
    final speeds = [for (final p in placed) p.speed];
    expect(speeds[0], greaterThan(1.1));
    for (final (i, p) in placed.indexed) {
      expect(p.at - i * 4, lessThanOrEqualTo(latestStart + 0.001));
      expect(p.speed, lessThan(1.45));
    }
    expect(speeds.last, 1);
  });

  test('speech is never faster than the limit', () {
    final placed = placementsOf([passage(0, 2), passage(2, 4)], [10, 1], 10);
    expect(placed[0].speed, maxSpeechSpeed);
    expect(placed[1].at, closeTo(10 / maxSpeechSpeed + 0.1, 0.001));
  });

  test('the last passage ends with the recording', () {
    final placed = placementsOf([passage(0, 4), passage(4, 6)], [4, 3], 6);
    final last = placed.last;
    expect(last.at + 3 / last.speed, lessThanOrEqualTo(6));
  });

  test('speech already sped up stays within the limit', () {
    final placed = placementsOf(
      [passage(0, 1), passage(1, 2)],
      [3, 1],
      10,
      speeds: [1.25, 1],
    );
    expect(placed[0].speed, closeTo(maxSpeechSpeed / 1.25, 0.001));
  });
}
