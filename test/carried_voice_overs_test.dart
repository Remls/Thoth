import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/editing/combine.dart';
import 'package:thoth/editing/rechunk.dart';
import 'package:thoth/editing/trim.dart';
import 'package:thoth/editing/trim_job.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/subtitles/srt.dart';
import 'package:thoth/subtitles/transcript_edits.dart';
import 'package:thoth/voice_over/speech.dart';
import 'package:thoth/voice_over/voice_over.dart';

import 'fake_media_tools.dart';

void main() {
  late Directory root;
  late Library library;
  late FakeMediaTools media;

  setUp(() {
    root = Directory.systemTemp.createTempSync('carried_voice_overs_test');
    library = Library(root);
    media = FakeMediaTools();
  });

  tearDown(() => root.deleteSync(recursive: true));

  /// A recording of 20 seconds whose voice-over sounds as [base] plus the
  /// second it is in.
  File talk(String name, {int base = 1000, bool voiced = true}) {
    final file = File(p.join(root.path, 'set', name))
      ..createSync(recursive: true)
      ..writeAsStringSync('0123456789abcdefghij');
    final srt = formatSrt([
      Cue(0, 2, const [CueItem('1', 'a')]),
      Cue(2, 4, const [CueItem('2', 'b')]),
      Cue(4, 6, const [CueItem('2', 'c')]),
      Cue(6, 8, const [CueItem('2', 'd')]),
      Cue(8, 10, const [CueItem('2', 'e')]),
      Cue(10, 12, const [CueItem('2', 'f')]),
      Cue(14, 16, const [CueItem('3', 'g')]),
    ]);
    library.sidecarFile(file, Sidecar.transcriptSrt)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(srt);
    library.translationFile(file, 'en').writeAsStringSync(srt);
    if (!voiced) return file;
    library
        .voiceOverFile(file, 'en')
        .writeAsBytesSync(
          Uint8List.sublistView(
            Int16List.fromList([
              for (var i = 0; i < 20 * speechRate; i++) base + i ~/ speechRate,
            ]),
          ),
        );
    writeVoiceOverInfo(
      library,
      file,
      'en',
      model: 'm-tts',
      passages: [
        for (final passage in voiceOverPassages(library, file, 'en'))
          SpokenPassage(
            start: passage.start,
            at: passage.start,
            length: passage.end - passage.start,
            speed: 1,
            voice: passage.voice,
            text: passage.text,
          ),
      ],
    );
    return file;
  }

  List<int> seconds(File file) {
    final samples = Int16List.sublistView(
      library.voiceOverFile(file, 'en').readAsBytesSync(),
    );
    expect(samples.length % speechRate, 0);
    return [for (var i = 0; i < samples.length; i += speechRate) samples[i]];
  }

  List<(String, double, double, bool)> says(File file) => [
    for (final s in readVoiceOver(library, file, 'en')!)
      (s.text, s.at, s.length, s.cut),
  ];

  bool isOld(File file) => voiceOverIsOld(
    voiceOverPassages(library, file, 'en'),
    readVoiceOver(library, file, 'en'),
  );

  void expectNoLeftovers() => expect([
    for (final e in Directory(p.join(root.path, 'set')).listSync())
      if (p.basename(e.path).contains('.tmp')) p.basename(e.path),
  ], isEmpty);

  test('a passage is spoken in one piece up to eight seconds', () {
    expect(says(talk('talk.mp3')), [
      ('a', 0, 2, false),
      ('b c d e', 2, 8, false),
      ('f', 10, 2, false),
      ('g', 14, 2, false),
    ]);
  });

  test('trim cuts the voice-over and keeps its passages and voices', () async {
    final file = talk('talk.mp3');
    final before = {
      for (final s in readVoiceOver(library, file, 'en')!) s.text: s.voice,
    };
    final job = TrimJob(
      library: library,
      recording: library.describe(file),
      range: TrimRange(4000, 15000, 20000),
      outputStem: 'part',
      media: media,
    );
    await job.run();

    expect(job.error, isNull);
    final part = job.result!;
    expect(seconds(part), [for (var s = 4; s < 15; s++) 1000 + s]);
    expect(says(part), [
      ('c d e', 0, 6, true),
      ('f', 6, 2, false),
      ('g', 10, 1, true),
    ]);
    expect(isOld(part), isFalse);
    expect(readVoiceOver(library, part, 'en')!.last.voice, before['g']);
    expect(voiceOverModel(library, part, 'en'), 'm-tts');
    expect(seconds(file), hasLength(20));
    expectNoLeftovers();
  });

  test('split gives each chunk its part', () async {
    final job = RechunkJob(
      library: library,
      recording: talk('talk.mp3'),
      targetSeconds: 8,
      maxSeconds: 13,
      media: media,
    );
    await job.run();

    expect(job.error, isNull);
    final [first, second] = job.chunks;
    expect(seconds(first), [for (var s = 0; s < 8; s++) 1000 + s]);
    expect(seconds(second), [for (var s = 8; s < 20; s++) 1000 + s]);
    expect(says(first), [('a', 0, 2, false), ('b c d', 2, 6, true)]);
    expect(says(second), [
      ('e', 0, 2, true),
      ('f', 2, 2, false),
      ('g', 6, 2, false),
    ]);
    expect(job.chunks.any(isOld), isFalse);
    expectNoLeftovers();
  });

  CombineJob combine(List<File> files) {
    final parts = [for (final f in files) CombinePart.load(library, f, 20)];
    return CombineJob(
      library: library,
      parts: parts,
      mapping: defaultSpeakerMapping(parts),
      outputStem: 'all',
      media: media,
    );
  }

  test('combine joins the voice-overs', () async {
    final second = talk('b.mp3', base: 2000);
    // A second short of the recording.
    final voice = library.voiceOverFile(second, 'en');
    voice.writeAsBytesSync(
      voice.readAsBytesSync().sublist(0, 19 * speechRate * 2),
    );
    final job = combine([talk('a.mp3'), second]);
    await job.run();

    expect(job.error, isNull);
    final all = job.result!;
    expect(seconds(all), [
      for (var s = 0; s < 20; s++) 1000 + s,
      for (var s = 0; s < 19; s++) 2000 + s,
      0,
    ]);
    expect(says(all).map((s) => (s.$1, s.$2)).skip(4), [
      ('a', 20),
      ('b c d e', 22),
      ('f', 30),
      ('g', 34),
    ]);
    expect(isOld(all), isFalse);
    expectNoLeftovers();
  });

  test('combine leaves out a voice-over one recording lacks', () async {
    final job = combine([talk('a.mp3'), talk('b.mp3', voiced: false)]);
    expect(
      describeCombination(
        job.parts,
        job.mapping,
        'all',
        languageName: (_) => 'English',
      ),
      contains(
        'The English voice-over is left out, because b has none. '
        'Make a new one afterwards.',
      ),
    );
    await job.run();
    expect(job.error, isNull);
    expect(library.voiceOverLangs(job.result!), isEmpty);
    expect(library.translationLangs(job.result!), ['en']);
  });

  test('a voice-over that no longer matches stays that way', () async {
    final file = talk('a.mp3');
    updateMeta(library, file, (m) => m.copyWith(voices: {'3': 'Zephyr'}));
    expect(isOld(file), isTrue);
    final job = combine([file, talk('b.mp3')]);
    await job.run();
    expect(isOld(job.result!), isTrue);
  });

  test('a voice-over without its list is cut without one', () async {
    final file = talk('talk.mp3');
    library.voiceOverInfoFile(file, 'en').writeAsStringSync('junk');
    final job = TrimJob(
      library: library,
      recording: library.describe(file),
      range: TrimRange(4000, 15000, 20000),
      outputStem: 'part',
      media: media,
    );
    await job.run();
    expect(job.error, isNull);
    expect(seconds(job.result!), hasLength(11));
    expect(library.voiceOverInfoFile(job.result!, 'en').existsSync(), isFalse);
  });

  test('a failure before the trash leaves the originals', () async {
    final file = talk('a.mp3');
    final other = talk('b.mp3');
    library.voiceOverFile(other, 'en').deleteSync();
    Directory(library.voiceOverFile(other, 'en').path).createSync();
    final parts = [
      CombinePart.load(library, file, 20),
      CombinePart.load(library, other, 20),
    ];
    final job = CombineJob(
      library: library,
      parts: [
        parts.first,
        CombinePart(
          file: other,
          duration: 20,
          lang: parts.last.lang,
          transcript: parts.last.transcript,
          translations: parts.last.translations,
          voiceOvers: const ['en'],
          names: const {},
          overrides: const {},
          hasSummary: false,
        ),
      ],
      mapping: defaultSpeakerMapping(parts),
      outputStem: 'all',
      media: media,
    );
    await job.run();
    expect(job.state, JobState.failed);
    expect(file.existsSync() && other.existsSync(), isTrue);
    expectNoLeftovers();
  });

  test('the cut mark is kept in the file', () {
    const s = SpokenPassage(
      start: 0,
      at: 0,
      length: 1,
      speed: 1,
      voice: 'Kore',
      text: 'a',
      cut: true,
    );
    final json = jsonDecode(jsonEncode(s.toJson())) as Map;
    expect(SpokenPassage.tryParse(json)!.cut, isTrue);
    expect(SpokenPassage.tryParse(json..remove('cut'))!.cut, isFalse);
  });
}
