import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/subtitles/srt.dart';
import 'package:thoth/transcription/spoken_words.dart';

/// [text] as words, each half a second long and right after the last.
List<SpokenWord> _words(String text, {double from = 0}) => [
  for (final (i, word) in text.split(' ').indexed)
    SpokenWord(word, from + i / 2, from + (i + 1) / 2),
];

/// [text] as joined characters, a tenth of a second each.
List<SpokenWord> _characters(String text, {double from = 0}) => [
  for (final (i, c) in text.split('').indexed)
    SpokenWord(c, from + i / 10, from + (i + 1) / 10, joined: i > 0),
];

List<(double, double, String)> _shown(List<Cue> cues) => [
  for (final c in cues) (c.start, c.end, c.items.single.text),
];

void main() {
  test('joins words with spaces except where they are joined', () {
    expect(
      textOf(const [
        SpokenWord('a', 0, 1),
        SpokenWord('b', 1, 2),
        SpokenWord('c', 2, 3, joined: true),
      ]),
      'a bc',
    );
  });

  test('makes no subtitles without words', () {
    expect(cuesOf(const [], maxChars: 80), isEmpty);
  });

  test('gives each sentence a subtitle', () {
    expect(
      _shown(cuesOf(_words('The boat left. It came back late.'), maxChars: 40)),
      [(0.0, 1.5, 'The boat left.'), (1.5, 3.5, 'It came back late.')],
    );
  });

  test('keeps a very short sentence with the one right after it', () {
    expect(_shown(cuesOf(_words('Dr. Lee is here.'), maxChars: 40)), [
      (0.0, 2.0, 'Dr. Lee is here.'),
    ]);
  });

  test('sets a very short sentence apart when a pause follows it', () {
    final words = [..._words('Yes.'), ..._words('We can go.', from: 1.2)];
    expect(_shown(cuesOf(words, maxChars: 40)), [
      (0.0, 1.0, 'Yes.'),
      (1.2, 2.7, 'We can go.'),
    ]);
  });

  test('ends a subtitle at a long pause', () {
    final words = [..._words('and then we'), ..._words('went home', from: 3)];
    expect(_shown(cuesOf(words, maxChars: 80)), [
      (0.0, 1.5, 'and then we'),
      (3.0, 4.0, 'went home'),
    ]);
  });

  test('cuts a long sentence at a comma, timed by its words', () {
    expect(
      _shown(
        cuesOf(
          _words('one two three four, five six seven eight'),
          maxChars: 24,
        ),
      ),
      [(0.0, 2.0, 'one two three four,'), (2.0, 4.0, 'five six seven eight')],
    );
  });

  test('cuts text without spaces', () {
    final cues = _shown(cuesOf(_characters('あいうえお、かきくけこ。'), maxChars: 8));
    expect(cues.map((c) => c.$3), ['あいうえお、', 'かきくけこ。']);
    expect(cues.last.$1, closeTo(0.6, 1e-9));
    expect(cues.last.$2, closeTo(1.6, 1e-9));
  });

  test('leaves out a mark on its own after a sentence', () {
    const words = [
      SpokenWord('はい。', 0, 2),
      SpokenWord('.', 2, 2.1),
      SpokenWord('いいえ', 3, 5),
      SpokenWord('。', 5, 5.1),
    ];
    expect(_shown(cuesOf(words, maxChars: 30)), [
      (0.0, 2.0, 'はい。'),
      (3.0, 5.1, 'いいえ。'),
    ]);
  });

  test('ends sentences at marks of other scripts', () {
    for (final mark in ['。', '؟', '۔', '।', '።', '။']) {
      final words = _words('aaaa bbbb cccc$mark dddd eeee');
      expect(cuesOf(words, maxChars: 40), hasLength(2), reason: mark);
    }
  });
}
