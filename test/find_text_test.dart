import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/ai/prompts.dart';
import 'package:thoth/ai/text_generator.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/languages/languages.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/on_screen_text/detect_text_job.dart';
import 'package:thoth/on_screen_text/detected_texts.dart';
import 'package:thoth/on_screen_text/found_text.dart';
import 'package:thoth/on_screen_text/ignored_area.dart';
import 'package:thoth/on_screen_text/read_text_job.dart';
import 'package:thoth/on_screen_text/read_texts.dart';
import 'package:thoth/on_screen_text/screen_text.dart';
import 'package:thoth/on_screen_text/text_block.dart';
import 'package:thoth/on_screen_text/text_finder.dart';
import 'package:thoth/on_screen_text/text_tracker.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/subtitles/srt.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

/// Finds [count] texts, each shown for a second, 4 seconds apart. Those in
/// [tall] take up much of the picture's height.
class _Finder implements TextFinder {
  _Finder(
    this.count, {
    this.moments = 1,
    this.shownFor = 5,
    this.tall = const {},
  });

  final int count;

  /// How many stills each text is shown for.
  final int shownFor;
  final int moments;
  final Set<int> tall;
  List<IgnoredArea> ignored = const [];

  @override
  Future<List<TextTrack>> find(
    File stills, {
    required int width,
    required int height,
    bool keepLong = false,
    List<IgnoredArea> ignored = const [],
    void Function(int done)? onStill,
    void Function()? onEnd,
  }) async {
    this.ignored = ignored;
    onStill?.call(6);
    onEnd?.call();
    return [
      for (var i = 0; i < count; i++)
        TextTrack(
          first: i * 20,
          last: i * 20 + shownFor - 1,
          block: TextBlock(
            x: width / 2,
            y: height / 2,
            width: width / 2,
            height: tall.contains(i) ? height * 0.6 : 20,
            angle: 0,
            rows: 1,
            lineHeight: 20,
            score: 0.99,
          ),
          moments: [for (var k = 0; k < moments; k++) i * 20 + k],
        ),
    ];
  }

  @override
  Future<List<TextTrack>> findAt(
    Uint8List frame,
    File stills, {
    required int before,
    required int width,
    required int height,
    ScreenBox? box,
    void Function(int done)? onStill,
  }) async {
    return [
      for (var i = 0; i < count; i++)
        TextTrack(
          first: before - 2,
          last: before + 7,
          block: box == null
              ? TextBlock(
                  x: width / 2,
                  y: height / 2,
                  width: width / 2,
                  height: 20,
                  angle: 0,
                  rows: 1,
                  lineHeight: 20,
                  score: 0.5,
                )
              : blockIn(box, width, height),
          moments: [before],
        ),
    ];
  }

  @override
  void stop() {}
}

ScreenText _text(double start, double end, String text) =>
    ScreenText(id: '$start', start: start, end: end, text: text);

http.Response _reply(String text) => http.Response.bytes(
  utf8.encode(
    'data: ${jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': text},
            ],
          },
        },
      ],
    })}\n\n',
  ),
  200,
);

String _pictures(Map<int, String> texts) => jsonEncode({
  'texts': [
    for (final MapEntry(:key, :value) in texts.entries)
      {'number': key, 'text': value},
  ],
});

int _picturesIn(http.Request request) =>
    'inline_data'.allMatches(request.body).length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Library library;
  late File video;

  setUp(() {
    root = Directory.systemTemp.createTempSync('find_text_test');
    library = Library(root);
    video = File(p.join(root.path, 'a.mp4'))..writeAsStringSync('x' * 200);
  });

  tearDown(() => root.deleteSync(recursive: true));

  FakeMediaTools media() =>
      FakeMediaTools()
        ..stills = (fps, width, height) =>
            Uint8List(fps == null ? width * height * 3 : 0);

  DetectTextJob detecting(
    int count, {
    int moments = 1,
    int stills = 5,
    Set<int> tall = const {},
    FakeMediaTools? tools,
  }) => DetectTextJob(
    library: library,
    recording: video,
    media: tools ?? media(),
    finder: _Finder(count, moments: moments, shownFor: stills, tall: tall),
  );

  /// Reads what was detected, or only [chosen].
  ReadTextJob reading(
    Future<http.Response> Function(http.Request) on, {
    Set<String>? chosen,
    String model = 'gemini-3-flash',
    FakeMediaTools? tools,
    double? at,
    ScreenBox? area,
  }) => ReadTextJob(
    library: library,
    recording: video,
    media: tools ?? media(),
    finder: _Finder(1),
    generator: TextGenerator(provider: .gemini, apiKey: 'key', model: model),
    translator: const TextGenerator(
      provider: .gemini,
      apiKey: 'key',
      model: 'translator-x',
    ),
    languages: LanguageList(root),
    chosen: chosen ?? DetectedTexts.load(library, video)?.chosen ?? const {},
    at: at,
    area: area,
    retryDelays: const [Duration.zero],
    clientFactory: () => MockClient(on),
  );

  /// Gives each picture letters of its own, by [seed] of its second.
  FakeMediaTools lettered([int Function(double at)? seed]) {
    final tools = media();
    tools.stills = (fps, width, height) {
      if (fps != null) return Uint8List(0);
      final at = double.parse(tools.calls.last.split(' at ').last);
      final letters = Random(seed == null ? at.round() : seed(at));
      final columns = [
        for (var x = 0; x <= width ~/ 4; x++) letters.nextInt(200),
      ];
      return Uint8List.fromList([
        for (var i = 0; i < width * height * 3; i++)
          columns[i ~/ 3 % width ~/ 4],
      ]);
    };
    return tools;
  }

  Future<DetectedTexts> detect(DetectTextJob job) async {
    await job.run();
    expect(job.state, JobState.done, reason: job.error);
    return DetectedTexts.load(library, video)!;
  }

  test('the prompt matches its fixture', () {
    expect(
      screenTextPrompt,
      File('test/fixtures/screen_text_prompt.txt').readAsStringSync(),
    );
  });

  test('stored text comes back in order, without what cannot be read', () {
    expect(readScreenTexts(library, video), isEmpty);
    const box = (left: 0.25, top: 0.5, width: 0.5, height: 0.125);
    writeScreenTexts(library, video, [
      _text(5, 6, 'Second'),
      const ScreenText(id: 'a', start: 1.234, end: 2, text: 'First', box: box),
    ]);
    final texts = readScreenTexts(library, video);
    expect([for (final t in texts) t.text], ['First', 'Second']);
    expect(texts.first.start, 1.23);
    expect(texts.first.box, box);
    expect(texts.last.box, isNull);

    final file = library.sidecarFile(video, Sidecar.screenText);
    file.writeAsStringSync(
      '{"texts": [{"id": "a", "start": 3, "end": 2, "text": "Back"}, 4, '
      '{"id": "b", "start": 1, "end": 2, "text": "Good", "box": [1]}]}',
    );
    expect(readScreenTexts(library, video).single.text, 'Good');
    file.writeAsStringSync('{');
    expect(readScreenTexts(library, video), isEmpty);
    writeScreenTexts(library, video, const []);
    expect(file.existsSync(), isFalse);
  });

  test('new text is translated into the languages there are', () async {
    library.translationFile(video, 'en')
      ..createSync(recursive: true)
      ..writeAsStringSync('');
    final prompts = <String>[];
    final models = <String>[];
    await detect(detecting(1));
    final j = reading((req) async {
      prompts.add(req.body);
      models.add(req.url.pathSegments.last.split(':').first);
      return prompts.length == 1
          ? _reply('{"texts": [{"number": 1, "text": "Tor"}]}')
          : _reply('{"texts": [{"number": 1, "text": "Gate"}]}');
    });
    await j.run();
    expect(j.state, JobState.done, reason: j.error);
    expect(models, ['gemini-3-flash', 'translator-x']);
    expect(readScreenTexts(library, video).single.translations, {'en': 'Gate'});
  });

  test('text that cannot be translated is still found', () async {
    library.translationFile(video, 'en')
      ..createSync(recursive: true)
      ..writeAsStringSync('');
    var asked = 0;
    await detect(detecting(1));
    final j = reading(
      (_) async => asked++ == 0
          ? _reply('{"texts": [{"number": 1, "text": "Tor"}]}')
          : http.Response('no', 400),
    );
    await j.run();
    expect(j.state, JobState.done, reason: j.error);
    expect(readScreenTexts(library, video).single.translations, isEmpty);
  });

  test('reads replies in code fences and drops numbers not asked for', () {
    expect(
      parseScreenTexts(
        '```json\n${_pictures({1: ' A ', 2: '', 9: 'B'})}\n```',
        2,
      ),
      {1: 'A', 2: ''},
    );
    expect(parseScreenTexts('I cannot read these.', 2), isNull);
    expect(parseScreenTexts('{"lines": []}', 2), isNull);
  });

  group('withoutLasting', () {
    List<String> left(List<ScreenText> texts, {double length = 1000}) => [
      for (final t in withoutLasting(texts, length)) t.text,
    ];

    test('adds up the times a text shows', () {
      final texts = [
        _text(0, 350, 'Follow us!'),
        _text(360, 380, 'Title'),
        _text(400, 700, 'Follow us'),
      ];
      expect(left(texts), ['Title']);
      expect(left(texts, length: 2000), hasLength(3));
      expect(left([_text(0, 50, 'Title')], length: 55), hasLength(1));
    });

    test('counts times that overlap once', () {
      expect(
        left([_text(0, 400, 'Banner'), _text(100, 450, 'Banner')]),
        hasLength(2),
      );
    });

    test('drops less of what keeps coming back, with letters covered', () {
      final texts = [
        for (var i = 0; i < 3; i++) _text(i * 100, i * 100 + 70, 'Radio show'),
        _text(300, 370, '…io show'),
        _text(400, 470, 'Rad…how'),
        _text(500, 570, 'Weather'),
      ];
      expect(left(texts), ['Weather']);
      expect(left(texts.take(4).toList()), hasLength(4));
    });

    test('keeps the other lines of a text, and their translations', () {
      final texts = withoutLasting([
        _text(0, 700, 'Radio show\nTown hall'),
        _text(
          700,
          710,
          'Question\nRadio show\nTown ha…\n…\nA',
        ).copyWith(translations: {'xx': 'q\nr\nt\n…\na'}),
        _text(
          710,
          720,
          'Quiz\nRadio show',
        ).copyWith(translations: {'xx': 'one line'}),
        _text(720, 730, 'Town meeting'),
      ], 1000);
      expect(
        [for (final t in texts) t.text],
        ['Question\nA', 'Quiz\nRadio show', 'Town meeting'],
      );
      expect(texts.first.translations, {'xx': 'q\na'});
    });
  });

  test('joins finds of the same text that follow each other', () {
    final texts = joinSameText([
      _text(0, 3, 'Chapter one'),
      _text(1, 2, 'Other'),
      _text(4, 6, 'CHAPTER ONE.'),
      _text(20, 22, 'Chapter one'),
    ]);
    expect(
      [for (final t in texts) (t.start, t.end, t.text)],
      [(0, 6, 'Chapter one'), (1, 2, 'Other'), (20, 22, 'Chapter one')],
    );
  });

  group('text that repeats the speech', () {
    final cues = parseSrt(
      '1\n00:00:00,000 --> 00:00:06,000\n'
      'Speaker 1: The harbour opens at nine, and the boats leave after that.\n\n'
      '2\n00:00:10,000 --> 00:00:14,000\nSpeaker 1: 今日は港の歴史についてお話しします。\n\n'
      '3\n00:00:20,000 --> 00:00:22,000\nSpeaker 2: Yes.\n',
    );
    List<String> left(List<ScreenText> texts) => [
      for (final t in withoutSpeech(texts, cues)) t.text,
    ];

    test('goes, with small differences and in any script', () {
      expect(
        left([
          _text(0, 3, 'The harbor opens at 9, and the boats'),
          _text(10, 14, '今日は港の歴史について\nお話します'),
          _text(20, 22, 'Yes'),
        ]),
        isEmpty,
      );
    });

    test('stays when it says something else or is far from the speech', () {
      const other = 'Tickets are sold at the north gate';
      const later = 'The harbour opens at nine';
      expect(left([_text(0, 3, other), _text(15, 18, later)]), [other, later]);
    });

    test('stays when it is short, unless the video has subtitles', () {
      expect(left([_text(0, 3, 'Harbour'), _text(20, 22, 'Yes')]), [
        'Harbour',
        'Yes',
      ]);
    });

    test('goes alone when it is a whole line', () {
      const line = '今日は港の歴史についてお話しします';
      const other = 'Tickets are sold at the north gate';
      expect(left([_text(10, 14, line), _text(0, 3, other)]), [other]);
      expect(left([_text(10, 30, line), _text(0, 3, other)]), [line, other]);
    });

    test('stays when it is a name said in a longer line', () {
      final introductions = parseSrt(
        '1\n00:00:00,000 --> 00:00:04,000\n'
        'Speaker 1: Hello, my name is Harbour Master Example and I am glad to '
        'be here today.\n\n'
        '2\n00:00:10,000 --> 00:00:14,000\n'
        'Speaker 2: And I am Captain Placeholder, who takes the boats out '
        'every morning.\n',
      );
      final names = [
        _text(0, 6, 'Harbour Master Example'),
        _text(10, 16, 'Captain Placeholder'),
      ];
      expect(withoutSpeech(names, introductions), names);
      expect(withoutSpeech([names.first], introductions), [names.first]);
    });

    test('stays without a transcript', () {
      expect(withoutSpeech([_text(0, 3, 'Harbour')], const []), hasLength(1));
    });
  });

  testWidgets('reads the pictures in batches and stores the text', (
    tester,
  ) async {
    final sizes = <int>[];
    await tester.runAsync(() async {
      await detect(detecting(23, tools: lettered()));
      final done = reading((request) async {
        final count = _picturesIn(request);
        sizes.add(count);
        return _reply(
          _pictures({
            for (var i = 1; i <= count; i++)
              if (count > 1 && i != count)
                i: i == 2 ? '' : 'Batch $count no $i',
            if (count == 1) 1: 'Asked again ${sizes.length}',
          }),
        );
      });
      await done.run();
      expect(done.state, JobState.done, reason: done.error);
    });
    expect(sizes, [20, 1, 3, 1]);
    final texts = readScreenTexts(library, video);
    expect(texts, hasLength(21));
    expect((texts.first.start, texts.first.end), (0, 1));
    expect(texts.first.text, 'Batch 20 no 1');
    expect(texts.first.box!.left, closeTo(0.25, 0.01));
    expect(texts.last.text, 'Asked again 4');
    expect({for (final t in texts) t.id}, hasLength(21));
  });

  testWidgets('asks for the lower resolution, except for large pictures', (
    tester,
  ) async {
    final asked = <(int, bool)>[];
    await tester.runAsync(() async {
      final tools = media()..size = (width: 1920, height: 1080);
      await detect(detecting(4, tall: {1}, tools: tools));
      final done = reading((request) async {
        final count = _picturesIn(request);
        final small = request.body.contains('MEDIA_RESOLUTION_LOW');
        asked.add((count, small));
        return _reply(
          _pictures({
            for (var i = 1; i <= count; i++) i: small ? 'Small $i' : 'Large',
          }),
        );
      });
      await done.run();
      expect(done.state, JobState.done, reason: done.error);
      expect(asked, [(3, true), (1, false)]);
      expect(
        [for (final text in done.found) text.text],
        ['Small 1', 'Large', 'Small 2', 'Small 3'],
      );
    });
  });

  testWidgets('sends the moments of a text together', (tester) async {
    final sizes = <int>[];
    await tester.runAsync(() async {
      await detect(detecting(8, moments: 3));
      final done = reading((request) async {
        sizes.add(_picturesIn(request));
        if (sizes.length == 1) {
          expect(request.body, contains('Text 6, picture 3 of 3:'));
        }
        return _reply(
          _pictures({
            for (var i = 1; i <= sizes.last ~/ 3; i++)
              i: 'Text ${sizes.length} $i',
          }),
        );
      });
      await done.run();
      expect(done.state, JobState.done, reason: done.error);
      expect(sizes, [18, 6]);
      expect(done.found, hasLength(8));
    });
  });

  testWidgets('tries again when the API is busy, but not when it refuses', (
    tester,
  ) async {
    var calls = 0;
    await tester.runAsync(() async {
      await detect(detecting(1));
      final refused = reading((_) async => _reply('I would rather not.'));
      await refused.run();
      expect(refused.state, JobState.failed);
      expect(refused.error, contains('I would rather not.'));
      expect(DetectedTexts.load(library, video)!.chosen, hasLength(1));

      final busy = reading((_) async {
        if (++calls == 1) return http.Response('{}', 503);
        return _reply(_pictures({1: 'Title'}));
      });
      await busy.run();
      expect(busy.state, JobState.done, reason: busy.error);
    });
    expect(calls, 2);
    expect(readScreenTexts(library, video).single.text, 'Title');
  });

  testWidgets('says which part it is at and counts what it does', (
    tester,
  ) async {
    video.writeAsStringSync('x' * 2400);
    final long = detecting(1, moments: 2);
    final seen = <(String, int?)>{};
    long.addListener(() => seen.add((long.status, long.partCount?.done)));
    await tester.runAsync(() => detect(long));
    expect(seen.where((s) => s.$1.startsWith('Part 2')).map((s) => s.$1), [
      'Part 2 of 4: detecting text (0:00 of 10:00)',
      'Part 2 of 4: detecting text (0:01 of 10:00)',
      'Part 2 of 4: working out when text shows',
      'Part 2 of 4: cutting out text (0 of 2)',
      'Part 2 of 4: cutting out text (1 of 2)',
    ]);
    expect(
      {
        for (final (status, done) in seen)
          if (status.startsWith('Part 2')) done,
      },
      {1},
    );
  });

  group('an unfinished run of a long video', () {
    late FakeMediaTools tools;

    /// Detects until the part that starts at [until].
    Future<void> stopAt(int until) async {
      tools = lettered();
      final inner = tools.stills!;
      tools.stills = (fps, width, height) {
        if (tools.calls.last.contains('$until.0')) {
          throw StateError('stopped');
        }
        return inner(fps, width, height);
      };
      final failed = detecting(1, tools: tools);
      await failed.run();
      expect(failed.state, JobState.failed);
      expect(hasDetected(library, video), isFalse);
      tools = lettered();
    }

    Iterable<String> scanned() => [
      for (final call in tools.calls)
        if (call.contains('fps')) call.split(' for ').last,
    ];

    setUp(() => video.writeAsStringSync('x' * 2400));

    testWidgets('carries on after the parts that are done', (tester) async {
      await tester.runAsync(() async {
        await stopAt(1200);
        final texts = await detect(detecting(1, tools: tools));
        expect(scanned(), ['600.0 from 1200.0', '600.0 from 1800.0']);
        expect(
          [for (final text in texts.texts) text.times.single.$1],
          [0, 600, 1200, 1800],
        );
        expect({for (final text in texts.texts) text.id}, hasLength(4));
        expect(unfinishedFolder(library, video).existsSync(), isFalse);
      });
    });

    testWidgets('starts over for other ignored areas or another video', (
      tester,
    ) async {
      const corner = (left: 0.0, top: 0.9, width: 0.2, height: 0.1);
      await tester.runAsync(() async {
        await stopAt(1200);
        updateMeta(
          library,
          video,
          (m) => m.copyWith(
            ignoredAreas: [
              const IgnoredArea(box: corner, span: (start: 1900, end: 2000)),
            ],
          ),
        );
        final job = detecting(1, tools: tools);
        await detect(job);
        expect(scanned(), hasLength(4));
        expect((job.finder as _Finder).ignored.single.span, (
          start: 100,
          end: 200,
        ));

        deleteDetected(library, video);
        await stopAt(1200);
        video.writeAsStringSync('x' * 2401);
        await detect(detecting(1, tools: tools));
        expect(scanned(), hasLength(4));
      });
    });
  });

  testWidgets('text that comes back shows once, with all its times', (
    tester,
  ) async {
    video.writeAsStringSync('x' * 2400);
    final sent = <int>[];
    await tester.runAsync(() async {
      // The first text of each part is a banner, and the second one differs.
      final tools = lettered((at) => at % 600 == 0 ? 0 : at.round());
      final texts = await detect(detecting(2, tools: tools));
      expect(
        [for (final text in texts.texts) text.times.length],
        [4, 1, 1, 1, 1],
      );
      final done = reading((request) async {
        sent.add(_picturesIn(request));
        return _reply(
          _pictures({1: 'Banner', for (var i = 2; i <= 5; i++) i: 'Title $i'}),
        );
      });
      await done.run();
      expect(sent, [5]);
      expect(
        [for (final t in done.found) (t.start, t.text)],
        [
          for (var part = 0; part < 4; part++) ...[
            (part * 600, 'Banner'),
            (part * 600 + 4, 'Title ${part + 2}'),
          ],
        ],
      );
    });
  });

  testWidgets('reads only what is chosen, and adds what is chosen later', (
    tester,
  ) async {
    writeScreenTexts(library, video, [_text(50, 51, 'Before')]);
    await tester.runAsync(() async {
      final texts = await detect(detecting(3, tools: lettered()));
      final [a, b, c] = [for (final text in texts.texts) text.id];
      var asked = 0;
      Future<List<String>> read(Set<String> chosen) async {
        final done = reading(
          chosen: chosen,
          (_) async => _reply(_pictures({1: 'Read ${++asked}'})),
        );
        await done.run();
        expect(done.state, JobState.done, reason: done.error);
        return [for (final t in readScreenTexts(library, video)) t.text];
      }

      expect(await read({b}), ['Read 1']);
      var choice = DetectedTexts.load(library, video)!;
      expect(choice.read, {b});
      expect(choice.chosen, {a, c});
      choice.choose({});
      expect(DetectedTexts.load(library, video)!.chosen, isEmpty);

      expect(await read({a, b}), ['Read 2', 'Read 1']);
      expect(asked, 2);
      writeScreenTexts(library, video, const []);
      expect(await read({a, b}), ['Read 2', 'Read 1']);
      expect(asked, 2);

      // Another run starts a new choice and sends only what looks new.
      choice = await detect(detecting(3, tools: lettered()));
      expect(choice.chosen, hasLength(3));
      expect(await read(choice.chosen), ['Read 2', 'Read 1', 'Read 3']);
      expect(asked, 3);
    });
  });

  testWidgets('what was read before a failure is not sent again', (
    tester,
  ) async {
    final sent = <int>[];
    await tester.runAsync(() async {
      await detect(detecting(23, tools: lettered()));
      Future<ReadTextJob> read({bool fails = false, String? model}) async {
        sent.clear();
        final job = reading(model: model ?? 'gemini-3-flash', (request) async {
          sent.add(_picturesIn(request));
          if (fails && sent.length == 2) return http.Response('no', 400);
          return _reply(
            _pictures({for (var i = 1; i <= sent.last; i++) i: 'Text $i'}),
          );
        });
        await job.run();
        return job;
      }

      expect((await read(fails: true)).state, JobState.failed);
      expect(sent, [20, 3]);
      expect(readScreenTexts(library, video), isEmpty);
      expect((await read()).state, JobState.done);
      expect(sent, [3]);
      await detect(detecting(23, tools: lettered()));
      await read(model: 'gemini-3-pro');
      expect(sent, [20, 3]);
      deleteReadings(library, video);
      expect(readingsFile(library, video).existsSync(), isFalse);
    });
  });

  testWidgets('text shown for much of the video is not chosen', (tester) async {
    video.writeAsStringSync('x' * 2400);
    await tester.runAsync(() async {
      final tools = lettered((at) => at % 600 == 0 ? 0 : at.round());
      final texts = await detect(detecting(2, stills: 2000, tools: tools));
      expect(texts.texts, hasLength(5));
      expect(texts.left, {texts.texts.first.id});
    });
  });

  testWidgets('a video without text has nothing to choose', (tester) async {
    await tester.runAsync(() async {
      final job = detecting(0);
      expect((await detect(job)).texts, isEmpty);
      expect(job.count, 0);
    });
  });

  testWidgets('adds the text shown at one second to what is stored', (
    tester,
  ) async {
    final stored = [_text(0, 0.5, 'Before'), _text(100, 101, 'Title')];
    writeScreenTexts(library, video, stored);
    Future<ReadTextJob> add(double at) async {
      final adding = reading(at: at, (request) async {
        expect(_picturesIn(request), 1);
        return _reply(_pictures({1: 'Title'}));
      });
      await tester.runAsync(adding.run);
      expect(adding.state, JobState.done, reason: adding.error);
      return adding;
    }

    final found = (await add(4.5)).found.single;
    expect((found.start, found.end), (4.1, 6.1));
    expect((await add(4.5)).found, isEmpty);
    expect(
      [for (final t in readScreenTexts(library, video)) (t.start, t.text)],
      [(0, 'Before'), (4.1, 'Title'), (100, 'Title')],
    );
  });

  testWidgets('reads a box of the picture as one text', (tester) async {
    const area = (left: 0.5, top: 0.25, width: 0.25, height: 0.1);
    final job = reading(at: 4.5, area: area, (request) async {
      expect(_picturesIn(request), 1);
      return _reply(_pictures({1: 'Sign'}));
    });
    await tester.runAsync(job.run);
    expect(job.state, JobState.done, reason: job.error);
    final box = job.found.single.box!;
    expect(box.left, closeTo(0.5, 0.001));
    expect(box.top, closeTo(0.25, 0.001));
    expect(box.width, closeTo(0.25, 0.001));
    expect(box.height, closeTo(0.1, 0.001));
  });

  testWidgets('a full run keeps the text the user added', (tester) async {
    writeScreenTexts(library, video, [
      _text(0, 1, 'Before'),
      _text(100, 101, 'Typed').copyWith(id: 'typed', added: true),
    ]);
    final adding = reading(
      at: 4.5,
      (_) async => _reply(_pictures({1: 'Title'})),
    );
    await tester.runAsync(adding.run);
    expect(adding.found.single.added, isTrue);

    await tester.runAsync(() => detect(detecting(1)));
    final all = reading((_) async => _reply(_pictures({1: 'After'})));
    await tester.runAsync(all.run);
    expect(all.state, JobState.done, reason: all.error);
    expect(
      {for (final t in readScreenTexts(library, video)) (t.text, t.added)},
      {('After', false), ('Title', true), ('Typed', true)},
    );
  });

  testWidgets('cancelling keeps what was stored', (tester) async {
    writeScreenTexts(library, video, [_text(0, 1, 'Before')]);
    await tester.runAsync(() => detect(detecting(1)));
    late final ReadTextJob stopped;
    stopped = reading((_) async {
      stopped.cancel();
      return _reply(_pictures({1: 'After'}));
    });
    await tester.runAsync(stopped.run);
    expect(readScreenTexts(library, video).single.text, 'Before');
    expect(stopped.state, JobState.cancelled);
  });

  testWidgets('the session starts it with the model for it in Settings', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await Settings.load(prefs, MemorySecretStore());
    final session = Session(
      library,
      prefs,
      settings,
      media(),
      player: FakePlayback(),
      textFinder: () => _Finder(1),
      httpClient: () =>
          MockClient((_) async => _reply(_pictures({1: 'Title'}))),
    );
    final recording = library.describe(video);
    Future<Job> finished(JobKind kind) async {
      final job = session.jobFor(kind, 'a.mp4')!;
      while (job.state == JobState.running) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(job.state, JobState.done, reason: job.error);
      return job;
    }

    await tester.runAsync(() async {
      expect(session.startDetectText(recording), isNull);
      await finished(JobKind.screenText);
      final chosen = DetectedTexts.load(library, video)!.chosen;
      expect(session.startReadText(recording, chosen: chosen), isNotNull);
      await settings.setKey(.gemini, 'key');
      await settings.setModel(.gemini, 'model-x');
      await settings.setKey(.anthropic, 'key');
      await settings.setModel(.anthropic, 'claude-x');
      await settings.setScreenTextProvider(.gemini);
      await settings.setTextProvider(.anthropic);
      expect(session.startReadText(recording, chosen: chosen), isNull);
      expect(session.startDetectText(recording), Session.busyMessage);
      final job = await finished(JobKind.readText) as ReadTextJob;
      expect(job.generator.model, 'model-x');
      expect(job.translator!.model, 'claude-x');
    });
    expect(readScreenTexts(library, video).single.text, 'Title');
  });
}
