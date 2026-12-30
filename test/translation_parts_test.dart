import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/ai/text_generator.dart';
import 'package:thoth/ai/text_jobs.dart';
import 'package:thoth/ai/text_provider.dart';
import 'package:thoth/ai/translation_parts.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/languages/languages.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/on_screen_text/screen_text.dart';
import 'package:thoth/subtitles/srt.dart';

/// [count] cues 2 seconds apart, each a second long. Those in [late] start
/// half a second later.
String _srt(int count, {String word = 'line', Set<int> late = const {}}) => [
  for (var i = 0; i < count; i++)
    '${i + 1}\n${srtTime(i * 2 + (late.contains(i) ? 0.5 : 0))} --> '
        '${srtTime(i * 2 + 1)}\nSpeaker 1: $word ${i + 1}\n',
].join('\n');

http.Response _reply(String text, {String reason = 'STOP'}) =>
    http.Response.bytes(
      utf8.encode(
        'data: ${jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': text},
                ],
              },
              'finishReason': reason,
            },
          ],
        })}\n\n',
      ),
      200,
    );

void main() {
  late Directory root;
  late Library library;
  late File video;
  late List<(String, String)> asked;

  setUp(() {
    root = Directory.systemTemp.createTempSync('translation_parts_test');
    library = Library(root);
    video = File(p.join(root.path, 'a.mp4'))..writeAsStringSync('');
    Directory(p.join(root.path, '.a')).createSync();
    asked = [];
  });

  tearDown(() => root.deleteSync(recursive: true));

  File sidecar(String name) => File(p.join(root.path, '.a', name));

  int cuesIn(String input) => parseSrt(input).length;

  /// Translates by changing "line" to "said" in what is asked.
  http.Response translated(String input) {
    final (srt, texts) = switch (input.split('--- ON-SCREEN TEXT ---')) {
      [final srt, final texts] => (srt, texts),
      _ => (input, null),
    };
    final answer = srt.replaceAll('line', 'said').trim();
    return _reply(
      texts == null
          ? answer
          : '$answer\n\n--- ON-SCREEN TEXT ---\n'
                '${texts.replaceAll('Tor', 'Gate')}',
    );
  }

  Future<TranslationJob> run(
    http.Response Function(String input) answer, {
    String to = 'en',
  }) async {
    final job = TranslationJob(
      library: library,
      recording: video,
      generator: const TextGenerator(
        provider: TextProvider.gemini,
        apiKey: 'key',
        model: 'model-x',
      ),
      languages: LanguageList(root),
      to: to,
      clientFactory: () => MockClient((req) async {
        final parts = (jsonDecode(req.body) as Map)['contents'][0]['parts'];
        asked.add((parts[0]['text'] as String, parts[1]['text'] as String));
        return answer(parts[1]['text'] as String);
      }),
    );
    await job.run();
    return job;
  }

  test('parts have about as many lines, cut at the longest pause near', () {
    expect(SrtBlocks(_srt(400)).partsFrom(0), [(0, 400)]);
    expect(SrtBlocks(_srt(900, late: {320, 610})).partsFrom(0), [
      (0, 320),
      (320, 610),
      (610, 900),
    ]);
    expect(SrtBlocks(_srt(900)).partsFrom(700), [(700, 900)]);
    expect(SrtBlocks(_srt(19)).halvesOf((0, 19)), isNull);
  });

  test('a long transcript is translated in parts', () async {
    sidecar('transcript.srt').writeAsStringSync(_srt(900));
    sidecar('metadata.json').writeAsStringSync('{"lang": "de"}');
    writeScreenTexts(library, video, const [
      ScreenText(id: 'a', start: 3, end: 9, text: 'Tor 1'),
      ScreenText(id: 'b', start: 1500, end: 1510, text: 'Tor 2'),
    ]);
    final job = await run(translated);

    expect(job.state, JobState.done, reason: job.error);
    expect(asked, hasLength(3));
    expect(asked[0].$1, contains('part 1 of 3'));
    expect(asked[0].$1, isNot(contains('The part before it ends')));
    expect(asked[1].$1, contains('part 2 of 3'));
    expect(asked[1].$1, contains('Speaker 1: line ${cuesIn(asked[0].$2)}\n'));
    expect(asked[1].$1, contains('Speaker 1: said ${cuesIn(asked[0].$2)}\n'));
    expect(
      [for (final (_, input) in asked) input.contains('Tor')],
      [true, false, true],
    );
    expect(
      sidecar('translation.srt').readAsStringSync().trim(),
      _srt(900, word: 'said').trim(),
    );
    expect(
      [for (final t in readScreenTexts(library, video)) t.translations['en']],
      ['Gate 1', 'Gate 2'],
    );
    expect(sidecar('.translation.en.parts.tmp.json').existsSync(), isFalse);
  });

  test('a failed run carries on after the finished parts', () async {
    sidecar('transcript.srt').writeAsStringSync(_srt(900));
    sidecar('metadata.json').writeAsStringSync('{"lang": "de"}');
    final failed = await run(
      (input) => asked.length == 3 ? _reply('sorry') : translated(input),
    );
    expect(failed.state, JobState.failed);
    expect(failed.error, startsWith('Part 3 of 3: '));
    expect(sidecar('translation.srt').existsSync(), isFalse);

    asked = [];
    final job = await run(translated);
    expect(job.state, JobState.done, reason: job.error);
    expect(asked.single.$1, contains('part 3 of 3'));
    expect(
      parseSrt(sidecar('translation.srt').readAsStringSync()),
      hasLength(900),
    );
  });

  test('a changed transcript starts over', () async {
    sidecar('transcript.srt').writeAsStringSync(_srt(900));
    sidecar('metadata.json').writeAsStringSync('{"lang": "de"}');
    await run(
      (input) => asked.length == 2 ? _reply('sorry') : translated(input),
    );
    sidecar('transcript.srt').writeAsStringSync(_srt(900, word: 'new line'));
    asked = [];
    await run(translated);
    expect(asked, hasLength(3));
  });

  test('a part that is cut off is halved', () async {
    sidecar('transcript.srt').writeAsStringSync(_srt(100));
    sidecar('metadata.json').writeAsStringSync('{"lang": "de"}');
    final job = await run(
      (input) => cuesIn(input) > 60
          ? _reply('1\n', reason: 'MAX_TOKENS')
          : translated(input),
    );
    expect(job.state, JobState.done, reason: job.error);
    expect(asked, hasLength(3));
    expect(asked[0].$1, isNot(contains('part 1 of')));
    expect(asked[2].$1, contains('part 2 of 2'));
    expect(
      parseSrt(sidecar('translation.srt').readAsStringSync()),
      hasLength(100),
    );

    final hopeless = await run((_) => _reply('1\n', reason: 'MAX_TOKENS'));
    expect(hopeless.state, JobState.failed);
    expect(hopeless.error, 'the response was cut off at the output limit');
  });

  test('a part from the English has the transcript of its time', () async {
    sidecar('transcript.srt').writeAsStringSync(_srt(900, word: 'zeile'));
    sidecar('translation.srt').writeAsStringSync(_srt(900));
    sidecar('metadata.json').writeAsStringSync('{"lang": "de"}');
    await run(to: 'dv', (input) {
      final [english, original] = input.split('--- ORIGINAL TRANSCRIPT ---');
      expect(cuesIn(original), cuesIn(english));
      expect(parseSrt(original).first.start, parseSrt(english).first.start);
      return translated(english);
    });
    expect(asked, hasLength(3));
  });
}
