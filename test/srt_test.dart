import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/subtitles/srt.dart';

void main() {
  group('parseSrt', () {
    test('reads timestamps, speakers and unlabelled lines', () {
      final cues = parseSrt(
        '1\r\n00:00:01,500 --> 00:00:04,000\r\nSpeaker 1: hello\r\n'
        'Speaker 2: hi\r\n\r\n'
        '2\n00:01:00,000 --> 00:01:02,250\nplain line\n',
      );
      expect(cues, hasLength(2));
      expect(cues[0].start, 1.5);
      expect(cues[0].end, 4.0);
      expect(cues[0].items.map((i) => i.speaker), ['1', '2']);
      expect(cues[0].items.map((i) => i.text), ['hello', 'hi']);
      expect(cues[1].start, 60.0);
      expect(cues[1].items.single.speaker, isNull);
      expect(cues[1].items.single.text, 'plain line');
    });

    test('skips blocks without a timestamp line', () {
      expect(parseSrt('just some text\n\nmore text'), isEmpty);
    });

    test('clamps a backward end to the next cue start', () {
      final cues = parseSrt(
        '1\n00:00:10,000 --> 00:00:08,000\na\n\n'
        '2\n00:00:12,000 --> 00:00:14,000\nb\n',
      );
      expect(cues[0].end, 12.0);
    });

    test('clamps a backward end to start plus five seconds', () {
      final cues = parseSrt(
        '1\n00:00:10,000 --> 00:00:08,000\na\n\n'
        '2\n00:00:30,000 --> 00:00:31,000\nb\n',
      );
      expect(cues[0].end, 15.0);
      expect(parseSrt('1\n00:00:10,000 --> 00:00:10,000\na\n')[0].end, 15.0);
    });
  });

  group('activeCueIndex', () {
    final cues = [
      Cue(0, 60, const []),
      Cue(5, 8, const []),
      Cue(8, 12, const []),
    ];

    test('prefers the shortest cue containing the time', () {
      expect(activeCueIndex(cues, 6), 1);
      expect(activeCueIndex(cues, 8), 2);
      expect(activeCueIndex(cues, 20), 0);
    });

    test('returns -1 outside every cue', () {
      expect(activeCueIndex(cues, 60), -1);
      expect(activeCueIndex(const [], 1), -1);
    });
  });

  test('formatClock', () {
    expect(formatClock(0), '0:00');
    expect(formatClock(75.9), '1:15');
    expect(formatClock(3725), '1:02:05');
    expect(formatClock(double.nan), '');
  });

  test('stripCodeFence', () {
    expect(stripCodeFence('```srt\n1\nfoo\n```\n'), '1\nfoo');
    expect(stripCodeFence('  1\nfoo  '), '1\nfoo');
    expect(stripCodeFence('```\nunterminated'), 'unterminated');
  });

  test('normalizeSrtTimestamps adds missing hours and fixes the separator', () {
    expect(
      normalizeSrtTimestamps(
        '1\n01:42,560 --> 01:48:210\nfoo\n\n'
        '2\n00:02:00,000 --> 00:02:01,000\nbar',
      ),
      '1\n00:01:42,560 --> 00:01:48,210\nfoo\n\n'
      '2\n00:02:00,000 --> 00:02:01,000\nbar',
    );
  });

  group('fixBackwardTimestamps', () {
    test('rewrites only the broken cues', () {
      expect(
        fixBackwardTimestamps(
          '1\n00:00:10,000 --> 00:00:08,000\na\n\n'
          '2\n00:00:12,000 --> 00:00:14,000\nb\n\n'
          '3\n00:00:20,000 --> 00:00:20,000\nc\n',
        ),
        '1\n00:00:10,000 --> 00:00:12,000\na\n\n'
        '2\n00:00:12,000 --> 00:00:14,000\nb\n\n'
        '3\n00:00:20,000 --> 00:00:25,000\nc\n',
      );
    });

    test('leaves text without cues untouched', () {
      expect(fixBackwardTimestamps('nothing here'), 'nothing here');
    });
  });

  test('splitInlineSpeakers puts each speaker turn on its own line', () {
    expect(
      splitInlineSpeakers(
        '1\n00:00:01,000 --> 00:00:04,000\n'
        'intro Speaker 1: foo Speaker 2: bar\n\n'
        '2\n00:00:05,000 --> 00:00:06,000\nSpeaker 1: solo',
      ),
      '1\n00:00:01,000 --> 00:00:04,000\n'
      'intro\nSpeaker 1: foo\nSpeaker 2: bar\n\n'
      '2\n00:00:05,000 --> 00:00:06,000\nSpeaker 1: solo',
    );
  });

  test('srtToPlaintext drops numbers and timestamps', () {
    expect(
      srtToPlaintext(
        '1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: a\n\n2\n'
        '00:00:03,000 --> 00:00:04,000\nb\n',
      ),
      'Speaker 1: a\nb\n',
    );
  });

  test('cleanModelSrt applies every write-path fix', () {
    expect(
      cleanModelSrt(
        '```\n1\n00:05,000 --> 00:03,000\nSpeaker 1: a Speaker 2: b\n```',
      ),
      '1\n00:00:05,000 --> 00:00:10,000\nSpeaker 1: a\nSpeaker 2: b',
    );
  });

  String cues(List<String> texts) => [
    for (final (i, text) in texts.indexed)
      '${i + 1}\n00:00:0$i,000 --> 00:00:0${i + 1},000\n$text',
  ].join('\n\n');

  test('labelledPart labels a part that has no speakers', () {
    expect(
      labelledPart(cues(['one\ntwo', '[music]', '3']), const []),
      cues(['Speaker 1: one\nSpeaker 1: two', '[music]', 'Speaker 1: 3']),
    );
    expect(
      labelledPart(cues(['three']), [
        cues(['Speaker 1: one', 'Speaker 2: two']),
        cues(['[music]']),
      ]),
      cues(['Speaker 2: three']),
    );
    final mixed = cues(['one', 'Speaker 2: two']);
    expect(labelledPart(mixed, const []), mixed);
    expect(labelledPart('', const []), '');
  });

  test('withoutLoneSpeaker drops the labels of a single speaker', () {
    expect(
      withoutLoneSpeaker(
        cues(['Speaker 1: one', '[music]', 'Speaker 1:\ntwo']),
      ),
      cues(['one', '[music]', 'two']),
    );
    for (final kept in [
      cues(['Speaker 1: one', 'Speaker 2: two']),
      cues(['Speaker 1: one', 'two']),
      cues(['one', 'two']),
    ]) {
      expect(withoutLoneSpeaker(kept), kept);
    }
  });

  test('speakerSamples has the longest lines of each speaker in order', () {
    expect(
      speakerSamples([
        cues(['Speaker 10: ten', 'Speaker 2: a long line', 'Speaker 2: no']),
        cues(['none', 'Speaker 2: a longer line']),
      ]),
      {
        '2': ['a long line', 'a longer line'],
        '10': ['ten'],
      },
    );
    expect(
      speakerSamples([
        cues(['Speaker 1: abcdef']),
      ], length: 3),
      {
        '1': ['abc…'],
      },
    );
  });

  test('joinSrtParts shifts each part and numbers the cues from 1', () {
    expect(
      joinSrtParts(
        [
          '1\n00:00:01,000 --> 00:00:02,500\nSpeaker 1: a\n\n'
              '2\n00:00:03,000 --> 00:00:04,000\nSpeaker 2: b',
          '',
          '7\n00:00:00,500 --> 00:00:01,000\nc\nd',
        ],
        [0, 600, 1200.25],
      ),
      '1\n00:00:01,000 --> 00:00:02,500\nSpeaker 1: a\n\n'
      '2\n00:00:03,000 --> 00:00:04,000\nSpeaker 2: b\n\n'
      '3\n00:20:00,750 --> 00:20:01,250\nc\nd',
    );
  });

  group('splitLongCues', () {
    test('leaves short cues alone', () {
      final cues = [
        Cue(0, 2, [const CueItem('1', 'Short line.')]),
      ];
      expect(splitLongCues(cues, maxChars: 80).single, same(cues.single));
    });

    test('cuts at the sentence end nearest the middle', () {
      final out = splitLongCues([
        Cue(10, 20, [
          const CueItem(
            '1',
            'This is the first part. And this is the rest, ok',
          ),
        ]),
      ], maxChars: 30);
      expect(out.map((c) => c.items.single.text), [
        'This is the first part.',
        'And this is the rest, ok',
      ]);
      expect(out.map((c) => c.items.single.speaker), ['1', '1']);
      expect(out.first.start, 10);
      expect(out.first.end, closeTo(10 + 10 * 23 / 47, 1e-9));
      expect(out.last.start, out.first.end);
      expect(out.last.end, 20);
    });

    test('prefers a clause break to a space, and a space to the middle', () {
      String cut(String text, int max) => splitLongCues([
        Cue(0, 1, [CueItem(null, text)]),
      ], maxChars: max).map((c) => c.items.single.text).join('|');

      expect(
        cut('one two three, four five six', 20),
        'one two three,|four five six',
      );
      expect(
        cut('one two three four five six', 20),
        'one two three|four five six',
      );
      expect(cut('あいうえおかきくけこ', 6), 'あいうえお|かきくけこ');
      expect(
        cut('ތިޔަ ވާހަކަ، އަހަރެން ބަލާނަން', 10),
        'ތިޔަ ވާހަކަ،|އަހަރެން ބަލާނަން',
      );
    });

    test('keeps cutting until every piece fits', () {
      final out = splitLongCues([
        Cue(0, 8, [const CueItem(null, 'aa bb cc dd ee ff gg hh')]),
      ], maxChars: 6);
      expect(out.map((c) => c.items.single.text), [
        'aa bb',
        'cc dd',
        'ee ff',
        'gg hh',
      ]);
      expect(out.map((c) => c.start), [0, 2, 4, 6]);
    });

    test('puts each speaker turn of a long cue on its own', () {
      final short = Cue(0, 4, [
        const CueItem('1', 'Hi'),
        const CueItem('2', 'Hello'),
      ]);
      expect(splitLongCues([short], maxChars: 7).single, same(short));
      final out = splitLongCues([short], maxChars: 6);
      expect(out.map((c) => c.items.single.speaker), ['1', '2']);
      expect(out.first.end, closeTo(4 * 2 / 7, 1e-9));
    });
    test('keeps readings and kanji runs whole', () {
      String cut(String text, int max) => splitLongCues([
        Cue(0, 1, [CueItem(null, text)]),
      ], maxChars: max).map((c) => c.items.single.text).join('|');

      expect(cut('東京《とうきょう》へ行きました', 5), '｜東京《とうきょう》へ行|きました');
      expect(cut('今日は東京都庁', 5), '今日は|東京都庁');
    });

    test('does not count combining marks or cut before one', () {
      String cut(String text, int max) => splitLongCues([
        Cue(0, 1, [CueItem(null, text)]),
      ], maxChars: max).map((c) => c.items.single.text).join('|');

      expect(cut('ތިޔަވާހަކަ', 5), 'ތިޔަވާހަކަ');
      expect(cut('ތިޔަވާހަކަ', 3), 'ތިޔަ|ވާހަކަ');
    });

    test('does not cut inside a number or an abbreviation', () {
      String cut(String text, int max) => splitLongCues([
        Cue(0, 1, [CueItem(null, text)]),
      ], maxChars: max).map((c) => c.items.single.text).join('|');

      expect(
        cut('It cost about 3.75 dollars in all', 20),
        'It cost about|3.75 dollars in all',
      );
      expect(
        cut('They hold 852,500 coins in total', 20),
        'They hold 852,500|coins in total',
      );
      expect(
        cut('We met at 10:30 in the morning', 20),
        'We met at 10:30|in the morning',
      );
      expect(
        cut('He moved to the U.S. last year', 20),
        'He moved to the U.S.|last year',
      );
      expect(cut('費用は12345円でした', 6), '費用は|12345|円でした');
      expect(cut('これはペンです。あれはほんです', 8), 'これはペンです。|あれはほんです');
    });
  });
}
