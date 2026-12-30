import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/recording/line_selection.dart';
import 'package:thoth/subtitles/srt.dart';

void main() {
  final cues = [
    Cue(0, 2, const [CueItem('1', 'a')]),
    Cue(2, 4, const [CueItem('2', 'b'), CueItem('1', 'c')]),
    Cue(4, 6, const [CueItem('2', 'd')]),
  ];

  test('every line in reading order', () {
    expect(allLines(cues), [(0, 0), (1, 0), (1, 1), (2, 0)]);
  });

  test('inverting picks the lines left out', () {
    expect(invertedLines(cues, {(0, 0), (1, 1)}), {(1, 0), (2, 0)});
  });

  test('first lines follow overrides', () {
    expect(firstSpeakerLines(cues, const {}), {'1': (0, 0), '2': (1, 0)});
    expect(firstSpeakerLines(cues, const {'0:0': '2'}), {
      '2': (0, 0),
      '1': (1, 1),
    });
  });

  test('same speaker follows overrides', () {
    expect(sameSpeakerLines(cues, const {}, {(1, 0)}), {(1, 0), (2, 0)});
    expect(sameSpeakerLines(cues, const {'2:0': '1'}, {(0, 0)}), {
      (0, 0),
      (1, 1),
      (2, 0),
    });
  });

  test('filling picks every line from the first to the last', () {
    expect(filledLines(cues, {(0, 0), (2, 0)}), {
      (0, 0),
      (1, 0),
      (1, 1),
      (2, 0),
    });
    expect(filledLines(cues, {}), isEmpty);
  });

  test('consecutive lines run without a gap', () {
    expect(linesAreConsecutive(cues, {(1, 1), (2, 0)}), isTrue);
    expect(linesAreConsecutive(cues, {(0, 0), (1, 1)}), isFalse);
    expect(linesAreConsecutive(cues, {}), isFalse);
  });
}
