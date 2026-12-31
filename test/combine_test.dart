import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/editing/combine.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/notes.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/library/trash.dart';
import 'package:thoth/on_screen_text/ignored_area.dart';
import 'package:thoth/on_screen_text/screen_text.dart';

import 'fake_media_tools.dart';

String _srt(List<String> lines, {int step = 2}) {
  final out = StringBuffer();
  for (final (i, line) in lines.indexed) {
    String ts(int s) => '00:00:${s.toString().padLeft(2, '0')},000';
    if (i > 0) out.writeln();
    out.writeln(i + 1);
    out.writeln('${ts(i * step)} --> ${ts(i * step + step)}');
    out.writeln(line);
  }
  return out.toString();
}

void main() {
  late Directory root;
  late Library library;
  late FakeMediaTools media;

  String at(String rel) => p.joinAll([root.path, ...rel.split('/')]);

  File touch(String rel, [String content = 'x']) {
    return File(at(rel))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  String? read(String rel) =>
      File(at(rel)).existsSync() ? File(at(rel)).readAsStringSync() : null;

  /// A part whose audio is [seconds] characters long.
  CombinePart part(
    String rel,
    int seconds, {
    List<String>? transcript,
    List<String>? translation,
    List<String>? furigana,
    String? lang,
    String? names,
    String? overrides,
    bool summary = false,
  }) {
    final file = touch(rel, p.basenameWithoutExtension(rel)[0] * seconds);
    final dir = p.posix.join(
      p.posix.dirname(rel),
      '.${p.basenameWithoutExtension(rel)}',
    );
    if (transcript != null) touch('$dir/transcript.srt', _srt(transcript));
    if (translation != null) touch('$dir/translation.srt', _srt(translation));
    if (furigana != null) touch('$dir/furigana.srt', _srt(furigana));
    final meta = {
      'lang': ?lang,
      if (names != null) 'speakerNames': jsonDecode(names),
      if (overrides != null) 'speakerOverrides': jsonDecode(overrides),
    };
    if (meta.isNotEmpty) touch('$dir/metadata.json', jsonEncode(meta));
    if (summary) touch('$dir/summary.md', 'summary');
    return CombinePart.load(library, file, seconds.toDouble());
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('combine_test');
    library = Library(root);
    media = FakeMediaTools();
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('compareForCombining orders family pieces by number', () {
    final files = [
      for (final n in ['b.mp3', 'a_10.mp3', 'a_2.mp3', 'a.mp3', 'a_1.mp3'])
        File(n),
    ]..sort(compareForCombining);
    expect(files.map((f) => f.path), [
      'a.mp3',
      'a_1.mp3',
      'a_2.mp3',
      'a_10.mp3',
      'b.mp3',
    ]);
  });

  group('combineProblems', () {
    test('needs two recordings of one format', () {
      final a = part('a.mp3', 4);
      expect(combineProblems([a]).single, contains('at least two'));
      expect(
        combineProblems([a, part('b.m4a', 4)]).single,
        contains('different formats'),
      );
      expect(combineProblems([a, part('c.mp3', 4)]), isEmpty);
    });

    test('needs transcripts on all parts or none', () {
      final a = part('a.mp3', 4, transcript: ['x']);
      final b = part('b.mp3', 4);
      final problem = combineProblems([a, b]).single;
      expect(problem, contains('no transcript: b'));
    });

    test('needs one language', () {
      final a = part('a.mp3', 4, transcript: ['x'], lang: 'ja');
      final b = part('b.mp3', 4, transcript: ['x']);
      expect(combineProblems([a, b]).single, contains('different languages'));
    });
  });

  group('combineProblems when mixing', () {
    const mix = CombineMode.mix;

    test('takes different formats and partial transcripts', () {
      expect(
        combineProblems([
          part('a.flac', 4, transcript: ['x'], lang: 'ja'),
          part('b.mp3', 6),
          part('c.m4a', 5, transcript: ['y'], lang: 'en'),
        ], mode: mix),
        isEmpty,
      );
    });

    test('needs two recordings and refuses videos', () {
      final a = part('a.flac', 4);
      expect(combineProblems([a], mode: mix).single, contains('at least two'));
      expect(
        combineProblems([a, part('b.mp4', 4)], mode: mix).single,
        'Mixing works with sound-only recordings.',
      );
    });
  });

  test('the mixed recording is an m4a', () {
    final parts = [part('a.flac', 4), part('b.flac', 4)];
    expect(combinedExtension(parts, CombineMode.mix), '.m4a');
    expect(combinedExtension(parts, CombineMode.append), '.flac');
  });

  test('describeCombination states what mixing does', () {
    final parts = [
      part('1-a.flac', 70, transcript: ['x']),
      part('2-b.flac', 95),
    ];
    expect(
      describeCombination(
        parts,
        const [],
        'call',
        languageName: _name,
        mode: CombineMode.mix,
      ),
      [
        'Mixes 2 recordings into "call.m4a", 1:35 long. They all start at '
            '0:00 and play at the same time.',
        'Transcripts, translations and summaries are not carried over. '
            'Transcribe the mixed recording afterwards.',
        'The 2 originals move to the trash with everything attached to them. '
            'You can restore them from there.',
      ],
    );
  });

  test('defaultCombinedName uses the family base when there is one', () {
    expect(
      defaultCombinedName([part('talk_1.mp3', 1), part('talk_2.mp3', 1)]),
      'talk',
    );
    expect(
      defaultCombinedName([part('one.mp3', 1), part('two.mp3', 1)]),
      'one (combined)',
    );
  });

  group('defaultSpeakerMapping', () {
    test('keeps numbers when nothing is named', () {
      final parts = [
        part('a.mp3', 4, transcript: ['Speaker 1: x', 'Speaker 2: y']),
        part('b.mp3', 4, transcript: ['Speaker 2: x', 'Speaker 3: y']),
      ];
      expect(defaultSpeakerMapping(parts), [
        {'1': '1', '2': '2'},
        {'2': '2', '3': '3'},
      ]);
    });

    test('matches the same name across different numbers', () {
      final parts = [
        part(
          'a.mp3',
          4,
          transcript: ['Speaker 1: x', 'Speaker 2: y'],
          names: '{"1": "Host", "2": "Guest"}',
        ),
        part(
          'b.mp3',
          4,
          transcript: ['Speaker 1: x', 'Speaker 2: y'],
          names: '{"1": "guest ", "2": "Host"}',
        ),
      ];
      final mapping = defaultSpeakerMapping(parts);
      expect(mapping[1], {'1': '2', '2': '1'});
      expect(combinedSpeakerNames(parts, mapping), {'1': 'Host', '2': 'Guest'});
    });

    test('two speakers of one part never share a combined speaker', () {
      final parts = [
        part(
          'a.mp3',
          4,
          transcript: ['Speaker 1: x', 'Speaker 2: y'],
          names: '{"1": "Host"}',
        ),
        part(
          'b.mp3',
          4,
          transcript: ['Speaker 1: x', 'Speaker 2: y'],
          names: '{"2": "Host"}',
        ),
        part(
          'c.mp3',
          4,
          transcript: ['Speaker 1: x', 'Speaker 2: y', 'Speaker 3: z'],
          names: '{"3": "Host"}',
        ),
      ];
      final mapping = defaultSpeakerMapping(parts);
      expect(mapping[1], {'1': '2', '2': '1'});
      expect(mapping[2], {'1': '2', '2': '3', '3': '1'});
      for (final map in mapping) {
        expect(map.values.toSet().length, map.length);
      }
    });

    test('a different name on a taken number becomes a new speaker', () {
      final parts = [
        part('a.mp3', 4, transcript: ['Speaker 1: x'], names: '{"1": "Host"}'),
        part('b.mp3', 4, transcript: ['Speaker 1: x'], names: '{"1": "Other"}'),
        part('c.mp3', 4, transcript: ['Speaker 1: x', 'Speaker 2: y']),
      ];
      final mapping = defaultSpeakerMapping(parts);
      expect(mapping[1], {'1': '2'});
      expect(mapping[2], {'1': '1', '2': '2'});
      expect(combinedSpeakerNames(parts, mapping), {'1': 'Host', '2': 'Other'});
    });

    test('uses manual speaker changes when listing a part\'s speakers', () {
      final parts = [
        part('a.mp3', 4, transcript: ['Speaker 1: x']),
        part(
          'b.mp3',
          4,
          transcript: ['Speaker 1: x', 'Speaker 1: y'],
          overrides: '{"1:0": "5"}',
        ),
      ];
      expect(defaultSpeakerMapping(parts)[1], {'1': '1', '5': '5'});
      expect(parts[1].sampleLine('5'), 'y');
    });
  });

  test('mergeCues shifts timestamps and renumbers speakers', () {
    final parts = [
      part('a.mp3', 10, transcript: ['Speaker 1: a1', 'plain']),
      part(
        'b.mp3',
        7,
        transcript: ['Speaker 1: b1', 'Speaker 2: b2'],
        overrides: '{"1:0": "1"}',
      ),
      part('c.mp3', 5, transcript: ['Speaker 3: c1']),
    ];
    final merged = mergeCues(parts, [
      {'1': '1'},
      {'1': '2', '2': '9'},
      {'3': '1'},
    ]);
    expect(merged.map((c) => c.start), [0, 2, 10, 12, 17]);
    expect(merged.map((c) => c.end), [2, 4, 12, 14, 19]);
    expect(merged.map((c) => c.items.single.speaker), [
      '1',
      null,
      '2',
      '2',
      '1',
    ]);
    expect(partOffsets(parts), [0, 10, 17]);
  });

  test('readings are merged only when every piece has them', () {
    final parts = [
      part('a.mp3', 10, transcript: ['x'], furigana: ['｜一《いち》']),
      part('b.mp3', 5, transcript: ['y'], furigana: ['｜二《に》']),
    ];
    expect(mergesFurigana(parts), isTrue);
    final merged = mergeCues(parts, [{}, {}], from: (p) => p.furigana);
    expect(merged.map((c) => c.items.single.text), ['｜一《いち》', '｜二《に》']);
    expect(merged.map((c) => c.start), [0, 10]);

    expect(
      mergesFurigana([
        ...parts,
        part('c.mp3', 3, transcript: ['z']),
      ]),
      isFalse,
    );
  });

  test('describeCombination states what happens to each piece', () {
    final parts = [
      part(
        'talk_1.mp3',
        75,
        transcript: ['Speaker 1: a'],
        translation: ['Speaker 1: a'],
        names: '{"1": "Host"}',
        summary: true,
      ),
      part(
        'talk_2.mp3',
        30,
        transcript: ['Speaker 2: b'],
        names: '{"2": "Host"}',
        overrides: '{"0:0": "2"}',
      ),
    ];
    final lines = describeCombination(
      parts,
      defaultSpeakerMapping(parts),
      'talk',
      languageName: _name,
    );
    expect(lines, [
      'Joins 2 recordings into "talk.mp3", 1:45 long, in this order: '
          'talk_1 (starts at 0:00), talk_2 (starts at 1:15).',
      "The transcripts are merged into one, with each part's timestamps "
          'shifted to where it starts.',
      'The English translation is left out, because talk_2 has none. '
          'Translate the combined recording afterwards.',
      'Host is Host in talk_1, Host in talk_2.',
      'Manual speaker changes are kept.',
      'Summaries are not carried over (1 of the recordings has one). '
          'Generate a new one afterwards.',
      'The 2 originals move to the trash with everything attached to them. '
          'You can restore them from there.',
    ]);

    final bare = [part('x.mp3', 5), part('y.mp3', 5)];
    expect(
      describeCombination(
        bare,
        defaultSpeakerMapping(bare),
        'xy',
        languageName: _name,
      ),
      [
        'Joins 2 recordings into "xy.mp3", 0:10 long, in this order: '
            'x (starts at 0:00), y (starts at 0:05).',
        'None of the recordings has a transcript, so only the audio is joined.',
        'The 2 originals move to the trash with everything attached to them. '
            'You can restore them from there.',
      ],
    );
  });

  group('tracks', () {
    test('speechAround is what lies between the silences', () {
      expect(
        speechAround(const [
          (start: 0, end: 2),
          (start: 5, end: 7),
          (start: 9, end: double.infinity),
        ], 12),
        [(start: 2.0, end: 5.0), (start: 7.0, end: 9.0)],
      );
      expect(speechAround(const [(start: 3, end: 4)], 6), [
        (start: 0.0, end: 3.0),
        (start: 4.0, end: 6.0),
      ]);
      expect(speechAround(const [], 5), [(start: 0.0, end: 5.0)]);
      expect(speechAround(const [(start: 1, end: 5.005)], 5.01), [
        (start: 0.0, end: 1.0),
      ]);
    });

    test('joinSpans joins spans that touch or overlap', () {
      expect(
        joinSpans(const [
          (start: 6, end: 8),
          (start: 0, end: 2),
          (start: 2, end: 3),
          (start: 7, end: 9),
        ]),
        [(start: 0.0, end: 3.0), (start: 6.0, end: 9.0)],
      );
    });

    test('mixedTracks keeps tracks a part already has', () {
      final a = part('1-a.flac', 10);
      final b = CombinePart(
        file: File(at('b.m4a')),
        duration: 10,
        lang: 'dv',
        transcript: null,
        names: const {},
        overrides: const {},
        hasSummary: false,
        tracks: const [
          Track(name: '2-x', speech: [(start: 1, end: 2)]),
          Track(name: '3-y'),
        ],
      );
      final tracks = mixedTracks(
        [a, b],
        [
          const [(start: 4, end: double.infinity)],
          const [],
        ],
      );
      expect(
        {for (final t in tracks) t.name: t.speech},
        {
          '1-a': [(start: 0.0, end: 4.0)],
          '2-x': [(start: 1.0, end: 2.0)],
          '3-y': <Span>[],
        },
      );
    });
  });

  group('CombineJob', () {
    CombineJob job(List<CombinePart> parts, String name) {
      return CombineJob(
        library: library,
        parts: parts,
        mapping: defaultSpeakerMapping(parts),
        outputStem: name,
        media: media,
      );
    }

    test(
      'joins the audio and merges transcript, translation and names',
      () async {
        final parts = [
          part(
            'set/talk_1.mp3',
            6,
            transcript: ['Speaker 1: one', 'Speaker 2: two'],
            translation: ['Speaker 1: uno', 'Speaker 2: dos'],
            lang: 'ja',
            names: '{"1": "Host"}',
            summary: true,
          ),
          part(
            'set/talk_2.mp3',
            4,
            transcript: ['Speaker 2: three'],
            translation: ['Speaker 2: tres'],
            lang: 'ja',
            names: '{"2": "Host"}',
          ),
        ];
        touch('set/other.mp3');
        markImported(
          library,
          parts[0].file,
          at: DateTime.utc(2025, 3, 2),
          source: (link: 'https://example.com/a', title: null, description: ''),
        );
        markImported(
          library,
          parts[1].file,
          at: DateTime.utc(2025, 3, 1),
          source: (link: 'https://example.com/b', title: null, description: ''),
        );
        final j = job(parts, 'talk');
        await j.run();

        expect(j.state, JobState.done, reason: j.error);
        expect(j.result!.path, at('set/talk.mp3'));
        expect(read('set/talk.mp3'), 'tttttttttt');
        expect(
          read('set/.talk/transcript.srt'),
          '1\n00:00:00,000 --> 00:00:02,000\nSpeaker 1: one\n\n'
          '2\n00:00:02,000 --> 00:00:04,000\nSpeaker 2: two\n\n'
          '3\n00:00:06,000 --> 00:00:08,000\nSpeaker 1: three\n',
        );
        expect(
          read('set/.talk/transcript.txt'),
          'Speaker 1: one\nSpeaker 2: two\nSpeaker 1: three\n',
        );
        expect(read('set/.talk/translation.srt'), contains('Speaker 1: tres'));
        final meta = readMeta(library, j.result!);
        expect(meta.lang, 'ja');
        expect(meta.speakerNames, {'1': 'Host'});
        expect(meta.speakerOverrides, isEmpty);
        expect(meta.importedAt, DateTime.utc(2025, 3, 1));
        expect(meta.importedFrom, isNull);
        expect(read('set/.talk/summary.md'), isNull);

        expect(
          Directory(at('set'))
              .listSync()
              .map((e) => p.basename(e.path))
              .toSet(),
          {'talk.mp3', '.talk', 'other.mp3'},
        );
        expect(Trash(library).items().map((i) => i.name).toSet(), {
          'talk_1',
          'talk_2',
        });
      },
    );

    test('notes move to their times in the combined recording', () async {
      final a = part('a.mp3', 10, transcript: ['x']);
      final b = part('b.mp3', 5, transcript: ['y']);
      writeNotes(library, a.file, const [Note(id: 'n1', time: 4, text: 'one')]);
      writeNotes(library, b.file, const [
        Note(id: 'n2', time: 1.5, text: 'two'),
      ]);
      final parts = [
        CombinePart.load(library, a.file, 10),
        CombinePart.load(library, b.file, 5),
      ];
      expect(
        describeCombination(
          parts,
          defaultSpeakerMapping(parts),
          'ab',
          languageName: _name,
        ),
        contains('Your 2 notes are kept, moved to their new times.'),
      );
      final j = job(parts, 'ab');
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      final notes = readNotes(library, j.result!);
      expect(notes.map((n) => (n.id, n.time, n.text)), [
        ('n1', 4.0, 'one'),
        ('n2', 11.5, 'two'),
      ]);
    });

    test('notes keep their pictures', () async {
      final a = part('a.mp3', 10);
      final b = part('b.mp3', 5);
      final picture = touch('pic.jpg', 'PIXELS');
      writeNotes(library, b.file, [
        const Note(
          id: 'n2',
          time: 1,
          text: '',
        ).withImage(storeNoteImage(library, b.file, picture, 'n2')),
      ]);
      final parts = [
        CombinePart.load(library, a.file, 10),
        CombinePart.load(library, b.file, 5),
      ];
      final j = job(parts, 'a');
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      final note = readNotes(library, j.result!).single;
      expect(note.time, 11);
      expect(noteImage(library, j.result!, note)!.readAsStringSync(), 'PIXELS');
      expect(
        root
            .listSync()
            .map((e) => p.basename(e.path))
            .where((n) => n.contains('tmp')),
        isEmpty,
      );
    });

    test('merges every shared translation and joins the context', () async {
      final parts = [
        part('a.mp3', 4, transcript: ['x'], translation: ['x']),
        part('b.mp3', 4, transcript: ['y'], translation: ['y']),
      ];
      touch('.a/translation.ja.srt', _srt(['エックス']));
      touch('.b/translation.ja.srt', _srt(['ワイ']));
      touch('.a/translation.ko.srt', _srt(['엑스']));
      library.writeContext(parts[0].file, 'First.');
      library.writeContext(parts[1].file, 'Second.');
      final loaded = [
        CombinePart.load(library, parts[0].file, 4),
        CombinePart.load(library, parts[1].file, 4),
      ];
      expect(
        describeCombination(
          loaded,
          defaultSpeakerMapping(loaded),
          'ab',
          languageName: _name,
        ),
        containsAll([
          'The English and Japanese translations are merged the same way.',
          'The ko translation is left out, because b has none. Translate the '
              'combined recording afterwards.',
          'The context you wrote for the recordings is joined into one.',
        ]),
      );
      final j = job(loaded, 'ab');
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      expect(read('.ab/translation.srt'), contains('y'));
      expect(read('.ab/translation.ja.srt'), contains('ワイ'));
      expect(read('.ab/translation.ko.srt'), isNull);
      expect(library.contextOf(j.result!), 'First.\n\nSecond.');
    });

    test('leaves out the translation when a part lacks one', () async {
      final parts = [
        part('a.mp3', 4, transcript: ['x'], translation: ['x']),
        part('b.mp3', 4, transcript: ['y']),
      ];
      expect(partsMissingTranslations(parts), {
        'en': ['b'],
      });
      final j = job(parts, 'ab');
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      expect(read('.ab/transcript.srt'), isNotNull);
      expect(read('.ab/translation.srt'), isNull);
    });

    test(
      'on-screen text moves, and one cut by a split is whole again',
      () async {
        final a = part('a.mp4', 3);
        final b = part('b.mp4', 2);
        writeScreenTexts(library, a.file, const [
          ScreenText(id: 'x', start: 1, end: 3, text: 'sign'),
          ScreenText(id: 'y', start: 0, end: 1, text: 'one'),
        ]);
        writeScreenTexts(library, b.file, const [
          ScreenText(id: 'x', start: 0, end: 1, text: 'sign'),
          ScreenText(id: 'y', start: 1, end: 2, text: 'two'),
        ]);
        final j = job([
          CombinePart.load(library, a.file, 3),
          CombinePart.load(library, b.file, 2),
        ], 'ab');
        await j.run();
        expect(j.state, JobState.done, reason: j.error);
        final texts = readScreenTexts(library, j.result!);
        expect(texts.map((t) => (t.id, t.text, t.start, t.end)), [
          ('y', 'one', 0, 1),
          ('x', 'sign', 1, 4),
          ('y-2', 'two', 4, 5),
        ]);
      },
    );

    test('ignored areas move to their part', () async {
      const right = (left: 0.75, top: 0.0, width: 0.25, height: 1.0);
      final a = part('a.mp4', 3);
      final b = part('b.mp4', 2);
      updateMeta(
        library,
        b.file,
        (m) => m.copyWith(ignoredAreas: const [IgnoredArea(box: right)]),
      );
      final j = job([
        CombinePart.load(library, a.file, 3),
        CombinePart.load(library, b.file, 2),
      ], 'ab');
      await j.run();
      expect(j.state, JobState.done, reason: j.error);
      final area = readMeta(library, j.result!).ignoredAreas.single;
      expect((area.box, area.span), (right, (start: 3, end: 5)));
    });

    test('joins recordings that have no transcripts', () async {
      final j = job([part('a.mp3', 3), part('b.mp3', 2)], 'ab');
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      expect(read('ab.mp3'), 'aaabb');
      expect(Directory(at('.ab')).listSync().map((e) => p.basename(e.path)), [
        'metadata.json',
      ]);
    });

    test('mixes the sound and keeps notes and context only', () async {
      final a = part(
        'set/1-a.flac',
        8,
        transcript: ['Speaker 1: one'],
        translation: ['Speaker 1: uno'],
        lang: 'ja',
        names: '{"1": "Host"}',
        summary: true,
      );
      final b = part('set/2-b.flac', 12);
      writeNotes(library, a.file, const [Note(id: 'n1', time: 4, text: 'one')]);
      writeNotes(library, b.file, const [Note(id: 'n2', time: 2, text: 'two')]);
      library.writeContext(a.file, 'A call.');
      media.silencesByName['1-a.flac'] = [(start: 2, end: 6)];
      media.silencesByName['2-b.flac'] = [(start: 10, end: double.infinity)];
      final parts = [
        CombinePart.load(library, a.file, 8),
        CombinePart.load(library, b.file, 12),
      ];
      final j = CombineJob(
        library: library,
        parts: parts,
        mapping: const [],
        outputStem: 'call',
        media: media,
        mode: CombineMode.mix,
      );
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      expect(media.calls, contains('mix 1-a.flac+2-b.flac'));
      expect(j.result!.path, at('set/call.m4a'));
      expect(read('set/call.m4a'), '2' * 12);
      expect(
        [
          for (final f in library.sidecarDir(j.result!).listSync())
            p.basename(f.path),
        ],
        ['metadata.json'],
      );
      final meta = readMeta(library, j.result!);
      expect(meta.lang, isNull);
      expect(meta.speakerNames, isEmpty);
      expect(meta.context, 'A call.');
      expect(meta.notes.map((n) => (n.id, n.time)), [('n2', 2.0), ('n1', 4.0)]);
      expect(
        {for (final t in meta.tracks) t.name: t.speech},
        {
          '1-a': [(start: 0.0, end: 2.0), (start: 6.0, end: 8.0)],
          '2-b': [(start: 0.0, end: 10.0)],
        },
      );
      expect(read('set/1-a.flac'), isNull);
      expect(read('set/2-b.flac'), isNull);
      expect(Trash(library).items(), hasLength(2));
    });

    test('joining moves each part\'s tracks to where it starts', () async {
      final a = part('a.m4a', 10);
      final b = part('b.m4a', 5);
      updateMeta(
        library,
        a.file,
        (m) => m.copyWith(
          tracks: const [
            Track(name: '1-x', speech: [(start: 8, end: 10)]),
            Track(name: '2-y', speech: [(start: 1, end: 2)]),
          ],
        ),
      );
      updateMeta(
        library,
        b.file,
        (m) => m.copyWith(
          tracks: const [
            Track(name: '1-x', speech: [(start: 0, end: 3)]),
          ],
        ),
      );
      final j = job([
        CombinePart.load(library, a.file, 10),
        CombinePart.load(library, b.file, 5),
      ], 'ab');
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      final tracks = readMeta(library, j.result!).tracks;
      expect(
        {for (final t in tracks) t.name: t.speech},
        {
          '1-x': [(start: 8.0, end: 13.0)],
          '2-y': [(start: 1.0, end: 2.0)],
        },
      );
    });

    test('mixing refuses a video', () async {
      final j = CombineJob(
        library: library,
        parts: [part('set/a.flac', 4), part('set/b.mp4', 4)],
        mapping: const [],
        outputStem: 'call',
        media: media,
        mode: CombineMode.mix,
      );
      await j.run();
      expect(j.state, JobState.failed);
      expect(j.error, 'Mixing works with sound-only recordings.');
      expect(read('set/a.flac'), isNotNull);
    });

    test('refuses a name another recording has', () async {
      touch('taken.mp3');
      final j = job([part('a.mp3', 3), part('b.mp3', 2)], 'taken');
      await j.run();

      expect(j.state, JobState.failed);
      expect(j.error, contains('already exists'));
      expect(read('a.mp3'), 'aaa');
      expect(Trash(library).items(), isEmpty);
    });

    test('a failed join leaves everything in place', () async {
      media.failOn = 'concat';
      final j = job([part('a.mp3', 3), part('b.mp3', 2)], 'ab');
      await j.run();

      expect(j.state, JobState.failed);
      expect(root.listSync().map((e) => p.basename(e.path)).toSet(), {
        'a.mp3',
        'b.mp3',
      });
    });
  });
}

String _name(String code) =>
    const {'en': 'English', 'ja': 'Japanese'}[code] ?? code;
