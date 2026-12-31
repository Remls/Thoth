import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/ai/prompts.dart';
import 'package:thoth/ai/text_generator.dart';
import 'package:thoth/ai/text_jobs.dart';
import 'package:thoth/ai/text_provider.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/languages/languages.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/on_screen_text/screen_text.dart';
import 'package:thoth/transcription/transcription_job.dart';

import 'languages_fixture.dart';

const _gemini = TextGenerator(
  provider: TextProvider.gemini,
  apiKey: 'key',
  model: 'model-x',
);

const _srt =
    '1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: one\n\n'
    '2\n00:00:03,000 --> 00:00:04,000\nSpeaker 2: two\nplain\n';

http.Response _geminiText(String text) {
  final event = {
    'candidates': [
      {
        'content': {
          'parts': [
            {'text': text},
          ],
        },
      },
    ],
  };
  return http.Response.bytes(
    utf8.encode('data: ${jsonEncode(event)}\n\n'),
    200,
  );
}

/// The prompt and input text of a Gemini generate request.
(String, String?) _parts(http.Request req) {
  final parts = (jsonDecode(req.body) as Map)['contents'][0]['parts'] as List;
  return (
    parts[0]['text'] as String,
    parts.length > 1 ? parts[1]['text'] as String? : null,
  );
}

class _Fails implements Transcriber {
  _Fails(this.failure);

  final JobFailure failure;

  @override
  Future<void> transcribe(
    Job job, {
    required Library library,
    required File recording,
    required Language language,
    String? where,
  }) async => throw failure;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _translated = '1\n00:00:01,000 --> 00:00:02,000\ntranslated';

void main() {
  late Directory root;
  late Library library;

  File touch(String rel, [String content = '']) {
    return File(p.joinAll([root.path, ...rel.split('/')]))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  String read(String rel) {
    return File(p.joinAll([root.path, ...rel.split('/')])).readAsStringSync();
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('text_jobs_test');
    library = Library(root);
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('prompts match the fixtures', () {
    String fixture(String name) =>
        File('test/fixtures/$name.txt').readAsStringSync();
    for (final lang in ['dv', 'ja']) {
      expect(
        buildTranslationPrompt(shipped(lang), shipped('en')),
        fixture('translation_prompt_$lang'),
        reason: lang,
      );
    }
    expect(
      buildTranslationPrompt(shipped('en'), shipped('ja')),
      fixture('translation_prompt_en_ja'),
    );
    expect(
      buildTranslationPrompt(shipped('ja'), shipped('dv')),
      fixture('translation_prompt_ja_dv'),
    );
    expect(
      buildTranslationPrompt(
        shipped('en'),
        shipped('ja'),
        original: shipped('dv'),
      ),
      fixture('translation_prompt_en_ja_from_dv'),
    );
    expect(
      withBackground(
        '<prompt>\n',
        title: 'Title',
        note: ' Line one.\nLine two. ',
      ),
      fixture('background_prompt'),
    );
    expect(
      withInstructions('<prompt>\n', ' Line one.\nLine two. '),
      fixture('instructions_prompt'),
    );
    expect(
      withInstructions('<prompt>\n', ' Line one.\nLine two. ', summary: true),
      fixture('summary_instructions_prompt'),
    );
    expect(withInstructions('<prompt>\n', ' \n '), '<prompt>\n');
    expect(
      withBackground('<prompt>\n', title: 'Title', note: '  '),
      fixture('background_prompt_no_note'),
    );
    expect(
      withBackground(
        '<prompt>\n',
        title: 'Title',
        note: 'Note.',
        originalTitle: 'Original title',
        description: ' Line one.\n\n"""\nLine two. ',
      ),
      fixture('background_prompt_video'),
    );
    expect(
      withBackground('<prompt>\n', title: 'Title', originalTitle: 'Title'),
      withBackground('<prompt>\n', title: 'Title'),
    );
    final long = withBackground(
      '',
      title: 'Title',
      description: '😀' * (descriptionLimit + 1),
    );
    expect('😀'.allMatches(long), hasLength(descriptionLimit));
    expect(long, contains('😀…\n'));
    expect(summaryPrompt, fixture('summary_prompt'));
    expect(buildSummaryPrompt(shipped('en')), summaryPrompt);
    expect(buildSummaryPrompt(shipped('dv')), fixture('summary_prompt_dv'));
    expect(
      buildTranslationPrompt(shipped('ja'), shipped('en'), screenTexts: true),
      fixture('translation_prompt_screen_texts'),
    );
    expect(
      buildScreenTranslationPrompt(shipped('ja')),
      fixture('screen_translation_prompt_ja'),
    );
    expect(
      summaryPromptFor(notes: false, screenTexts: true),
      fixture('summary_prompt_screen_texts'),
    );
    expect(
      screenSummaryPromptFor(language: shipped('en'), notes: false),
      fixture('screen_summary_prompt'),
    );
    expect(
      forTranslationPart(
        '<prompt>\n',
        part: 2,
        parts: 3,
        previous: 'Speaker 1: eins\n',
        translated: 'Speaker 1: one\n',
      ),
      fixture('translation_part'),
    );
    expect(folderFlatPrompt, fixture('folder_flat_prompt'));
    expect(folderHierPrompt, fixture('folder_hier_prompt'));
  });

  group('translatedTranscriptText', () {
    test('applies overrides and names to the translation', () {
      final rec = touch('a.mp3');
      touch('.a/translation.srt', _srt);
      touch(
        '.a/metadata.json',
        '{"speakerNames": {"3": "Host"}, "speakerOverrides": {"0:0": "3"}}',
      );
      expect(
        translatedTranscriptText(library, rec),
        'Host: one\nSpeaker 2: two\nplain',
      );
    });

    test('reads the transcript itself for an English recording', () {
      final rec = touch('a.mp3');
      touch('.a/transcript.srt', _srt);
      expect(translatedTranscriptText(library, rec), isNull);
      touch('.a/metadata.json', '{"lang": "en"}');
      expect(
        translatedTranscriptText(library, rec),
        'Speaker 1: one\nSpeaker 2: two\nplain',
      );
    });
  });

  test('translation sends the transcript and stores the result', () async {
    final rec = touch('a.mp3');
    touch('.a/transcript.srt', _srt);
    touch('.a/metadata.json', '{"lang": "ja"}');
    late (String, String?) sent;
    final job = TranslationJob(
      library: library,
      recording: rec,
      generator: _gemini,
      languages: LanguageList(root),
      clientFactory: () => MockClient((req) async {
        sent = _parts(req);
        return _geminiText(
          '```srt\n1\n00:00:01,000 --> 00:00:02,000\ntranslated\n```',
        );
      }),
    );
    await job.run();

    expect(job.state, JobState.done);
    expect(sent, (
      withBackground(
        buildTranslationPrompt(shipped('ja'), shipped('en')),
        title: 'a',
      ),
      _srt,
    ));
    expect(
      read('.a/translation.srt'),
      '1\n00:00:01,000 --> 00:00:02,000\ntranslated\n',
    );
  });

  test('a translation without subtitles fails and keeps the old one', () async {
    final rec = touch('a.mp3');
    touch('.a/transcript.srt', _srt);
    touch('.a/metadata.json', '{"lang": "ja"}');
    touch('.a/translation.srt', 'old\n');
    final job = TranslationJob(
      library: library,
      recording: rec,
      generator: _gemini,
      languages: LanguageList(root),
      clientFactory: () =>
          MockClient((req) async => _geminiText('I will not translate this.')),
    );
    await job.run();

    expect(job.state, JobState.failed);
    expect(
      job.error,
      'the model replied without subtitles: "I will not translate this."',
    );
    expect(read('.a/translation.srt'), 'old\n');
  });

  test('a Japanese translation keeps its readings apart', () async {
    final rec = touch('a.mp3');
    touch('.a/transcript.srt', _srt);
    touch('.a/metadata.json', '{"lang": "en"}');
    late (String, String?) sent;
    final job = TranslationJob(
      library: library,
      recording: rec,
      generator: _gemini,
      languages: LanguageList(root),
      to: 'ja',
      clientFactory: () => MockClient((req) async {
        sent = _parts(req);
        return _geminiText(
          '```srt\n1\n00:00:01,000 --> 00:00:02,000\n｜東京《とうきょう》へ\n```',
        );
      }),
    );
    await job.run();

    expect(job.state, JobState.done, reason: job.error);
    expect(
      sent.$1,
      withBackground(
        buildTranslationPrompt(shipped('en'), shipped('ja')),
        title: 'a',
      ),
    );
    expect(
      read('.a/translation.ja.srt'),
      '1\n00:00:01,000 --> 00:00:02,000\n東京へ\n',
    );
    expect(
      read('.a/furigana.ja.srt'),
      '1\n00:00:01,000 --> 00:00:02,000\n｜東京《とうきょう》へ\n',
    );
    expect(
      File(p.join(root.path, '.a', 'translation.srt')).existsSync(),
      isFalse,
    );
  });

  test('translation sends the saved context note', () async {
    final rec = touch('a.mp3');
    touch('.a/transcript.srt', _srt);
    touch('.a/metadata.json', '{"lang": "ja"}');
    library.writeContext(rec, 'Two speakers.');
    late (String, String?) sent;
    final job = TranslationJob(
      library: library,
      recording: rec,
      generator: _gemini,
      languages: LanguageList(root),
      clientFactory: () => MockClient((req) async {
        sent = _parts(req);
        return _geminiText(_translated);
      }),
    );
    await job.run();

    expect(
      sent.$1,
      withBackground(
        buildTranslationPrompt(shipped('ja'), shipped('en')),
        title: 'a',
        note: 'Two speakers.',
      ),
    );
  });

  test('translation reads the English translation when there is one', () async {
    const english = '1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: hello\n';
    final rec = touch('a.mp3');
    touch('.a/transcript.srt', _srt);
    touch('.a/translation.srt', english);
    touch('.a/metadata.json', '{"lang": "ja"}');
    late (String, String?) sent;
    final job = TranslationJob(
      library: library,
      recording: rec,
      generator: _gemini,
      languages: LanguageList(root),
      to: 'dv',
      clientFactory: () => MockClient((req) async {
        sent = _parts(req);
        return _geminiText(_translated);
      }),
    );
    await job.run();

    expect(job.state, JobState.done, reason: job.error);
    expect(sent, (
      withBackground(
        buildTranslationPrompt(
          shipped('en'),
          shipped('dv'),
          original: shipped('ja'),
        ),
        title: 'a',
      ),
      withOriginal(english, _srt),
    ));
    expect(
      sent.$2,
      '1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: hello\n\n'
      '--- ORIGINAL TRANSCRIPT ---\n\n${_srt.trimRight()}\n',
    );
  });

  test('translating via English writes English first', () async {
    const english = '1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: hello\n';
    final rec = touch('a.mp3');
    touch('.a/transcript.srt', _srt);
    touch('.a/metadata.json', '{"lang": "ja"}');
    final sent = <(String, String?)>[];
    final job = TranslationJob(
      library: library,
      recording: rec,
      generator: _gemini,
      languages: LanguageList(root),
      to: 'dv',
      viaEnglish: true,
      clientFactory: () => MockClient((req) async {
        sent.add(_parts(req));
        return _geminiText(sent.length == 1 ? english : _translated);
      }),
    );
    await job.run();

    expect(job.state, JobState.done, reason: job.error);
    expect(sent, [
      (
        withBackground(
          buildTranslationPrompt(shipped('ja'), shipped('en')),
          title: 'a',
        ),
        _srt,
      ),
      (
        withBackground(
          buildTranslationPrompt(
            shipped('en'),
            shipped('dv'),
            original: shipped('ja'),
          ),
          title: 'a',
        ),
        withOriginal(english, _srt),
      ),
    ]);
    expect(read('.a/translation.srt'), english);
    expect(read('.a/translation.dv.srt'), '$_translated\n');
  });

  test('instructions go with each pass of a translation', () async {
    final rec = touch('a.mp3');
    touch('.a/transcript.srt', _srt);
    touch('.a/metadata.json', '{"lang": "ja"}');
    final sent = <String>[];
    final job = TranslationJob(
      library: library,
      recording: rec,
      generator: _gemini,
      languages: LanguageList(root),
      to: 'dv',
      viaEnglish: true,
      instructions: 'Keep the term as is.',
      clientFactory: () => MockClient((req) async {
        sent.add(_parts(req).$1);
        return _geminiText('1\n00:00:01,000 --> 00:00:02,000\nx\n');
      }),
    );
    await job.run();

    expect(job.state, JobState.done, reason: job.error);
    expect(sent, [
      withBackground(
        withInstructions(
          buildTranslationPrompt(shipped('ja'), shipped('en')),
          'Keep the term as is.',
        ),
        title: 'a',
      ),
      withBackground(
        withInstructions(
          buildTranslationPrompt(
            shipped('en'),
            shipped('dv'),
            original: shipped('ja'),
          ),
          'Keep the term as is.',
        ),
        title: 'a',
      ),
    ]);
  });

  test('an English recording translates from its transcript', () async {
    final rec = touch('a.mp3');
    touch('.a/transcript.srt', _srt);
    touch('.a/translation.srt', 'stale');
    touch('.a/metadata.json', '{"lang": "en"}');
    late (String, String?) sent;
    final job = TranslationJob(
      library: library,
      recording: rec,
      generator: _gemini,
      languages: LanguageList(root),
      to: 'dv',
      clientFactory: () => MockClient((req) async {
        sent = _parts(req);
        return _geminiText(_translated);
      }),
    );
    await job.run();

    expect(sent, (
      withBackground(
        buildTranslationPrompt(shipped('en'), shipped('dv')),
        title: 'a',
      ),
      _srt,
    ));
  });

  test('a summary in a new language translates first', () async {
    final rec = touch('a.mp3');
    touch('.a/transcript.srt', _srt);
    touch('.a/metadata.json', '{"lang": "ja"}');
    final prompts = <String>[];
    final job = SummaryJob(
      library: library,
      recording: rec,
      generator: _gemini,
      languages: LanguageList(root),
      lang: 'dv',
      clientFactory: () => MockClient((req) async {
        prompts.add(_parts(req).$1);
        return _geminiText(prompts.length == 1 ? _srt : '- ނުކުތާ');
      }),
    );
    await job.run();

    expect(job.state, JobState.done, reason: job.error);
    expect(prompts, [
      withBackground(
        buildTranslationPrompt(shipped('ja'), shipped('dv')),
        title: 'a',
      ),
      withBackground(buildSummaryPrompt(shipped('dv')), title: 'a'),
    ]);
    expect(read('.a/translation.dv.srt'), isNotEmpty);
    expect(read('.a/summary.dv.md'), '- ނުކުތާ\n');
  });

  test(
    'a summary in the recording\'s own language reads the transcript',
    () async {
      final rec = touch('a.mp3');
      touch('.a/transcript.srt', _srt);
      touch('.a/metadata.json', '{"lang": "ja"}');
      late (String, String?) sent;
      final job = SummaryJob(
        library: library,
        recording: rec,
        generator: _gemini,
        languages: LanguageList(root),
        lang: 'ja',
        clientFactory: () => MockClient((req) async {
          sent = _parts(req);
          return _geminiText('- 要点');
        }),
      );
      await job.run();

      expect(job.state, JobState.done, reason: job.error);
      expect(sent, (
        withBackground(buildSummaryPrompt(shipped('ja')), title: 'a'),
        '[0:01] Speaker 1: one\n[0:03] Speaker 2: two\n[0:03] plain',
      ));
      expect(read('.a/summary.ja.md'), '- 要点\n');
      expect(
        File(p.join(root.path, '.a', 'translation.ja.srt')).existsSync(),
        isFalse,
      );
    },
  );

  test('summary sends the named transcript and stores markdown', () async {
    final rec = touch('a.mp3');
    touch('.a/translation.srt', _srt);
    late (String, String?) sent;
    final job = SummaryJob(
      library: library,
      recording: rec,
      generator: _gemini,
      languages: LanguageList(root),
      clientFactory: () => MockClient((req) async {
        sent = _parts(req);
        return _geminiText('  - a point\n');
      }),
    );
    await job.run();

    expect(job.state, JobState.done);
    expect(sent, (
      withBackground(summaryPrompt, title: 'a'),
      '[0:01] Speaker 1: one\n[0:03] Speaker 2: two\n[0:03] plain',
    ));
    expect(read('.a/summary.md'), '- a point\n');
  });

  test('a Claude generator calls the Anthropic API', () async {
    final rec = touch('a.mp3');
    touch('.a/translation.srt', _srt);
    final urls = <String>[];
    final job = SummaryJob(
      library: library,
      recording: rec,
      generator: const TextGenerator(
        provider: TextProvider.anthropic,
        apiKey: 'key',
        model: 'claude-x',
      ),
      languages: LanguageList(root),
      clientFactory: () => MockClient((req) async {
        urls.add('${req.url.host}${req.url.path}');
        if (req.method == 'GET') {
          return http.Response('{"max_tokens": 9000}', 200);
        }
        final event = {
          'type': 'content_block_delta',
          'delta': {'type': 'text_delta', 'text': 'from claude'},
        };
        return http.Response('data: ${jsonEncode(event)}\n\n', 200);
      }),
    );
    await job.run();

    expect(job.state, JobState.done);
    expect(urls, [
      'api.anthropic.com/v1/models/claude-x',
      'api.anthropic.com/v1/messages',
    ]);
    expect(read('.a/summary.md'), 'from claude\n');
  });

  test('the bar follows the cues while a translation is written', () async {
    final rec = touch('a.mp3');
    touch('.a/transcript.srt', _srt);
    final job = TranslationJob(
      library: library,
      recording: rec,
      generator: _gemini,
      languages: LanguageList(root),
      clientFactory: () =>
          MockClient((req) async => _geminiText('$_translated\n')),
    );
    await job.run();

    expect(job.state, JobState.done, reason: job.error);
    expect(job.progress, 0.5);
  });

  group('on-screen text', () {
    const gate = ScreenText(id: 'a', start: 3, end: 5, text: 'Tor\nzwei');
    const part = ScreenText(id: 'b', start: 20, end: 22, text: 'Teil 2');
    const marker = '--- ON-SCREEN TEXT ---';
    late File video;
    late List<(String, String?)> asked;

    String texts(List<(int, String)> entries) => jsonEncode({
      'texts': [
        for (final (number, text) in entries) {'number': number, 'text': text},
      ],
    });

    http.Client Function() replies(List<String> replies) =>
        () => MockClient((req) async {
          asked.add(_parts(req));
          return _geminiText(replies[asked.length - 1]);
        });

    TranslationJob translation(
      List<String> answers, {
      String to = 'en',
      bool newTextsOnly = false,
    }) => TranslationJob(
      library: library,
      recording: video,
      generator: _gemini,
      languages: LanguageList(root),
      to: to,
      newTextsOnly: newTextsOnly,
      clientFactory: replies(answers),
    );

    List<String?> stored(String lang) => [
      for (final text in readScreenTexts(library, video))
        text.translations[lang],
    ];

    setUp(() {
      asked = [];
      video = touch('a.mp4');
      writeScreenTexts(library, video, [gate, part]);
    });

    test('is translated in the same request as the transcript', () async {
      touch('.a/transcript.srt', _srt);
      final job = translation([
        '```srt\n$_translated\n\n$marker\n\n'
            '${texts([(1, 'Gate\ntwo'), (2, 'Part 2')])}\n```',
      ]);
      await job.run();

      expect(job.state, JobState.done, reason: job.error);
      expect(asked.single.$1, contains('On-screen text:'));
      expect(asked.single.$2, startsWith(_srt));
      expect(
        asked.single.$2,
        endsWith(
          '$marker\n\n{"texts":[{"number":1,"time":"0:03","text":'
          '"Tor\\nzwei"},{"number":2,"time":"0:20","text":"Teil 2"}]}\n',
        ),
      );
      expect(read('.a/translation.srt'), '$_translated\n');
      expect(stored('en'), ['Gate\ntwo', 'Part 2']);
    });

    test('is asked for again when the model leaves some out', () async {
      touch('.a/transcript.srt', _srt);
      final job = translation([
        '$_translated\n\n$marker\n${texts([(2, 'Part 2')])}',
        texts([(1, 'Gate two')]),
      ]);
      await job.run();

      expect(job.state, JobState.done, reason: job.error);
      expect(asked.last.$1, contains('text shown in a video'));
      expect(asked.last.$2, isNot(contains('Teil 2')));
      expect(stored('en'), ['Gate two', 'Part 2']);
    });

    test('that fails leaves the finished subtitles', () async {
      touch('.a/transcript.srt', _srt);
      final job = translation([_translated, 'sorry']);
      await job.run();

      expect(job.state, JobState.done, reason: job.error);
      expect(read('.a/translation.srt'), '$_translated\n');
      expect(stored('en'), [null, null]);
    });

    test('is translated alone without a transcript', () async {
      final job = translation(to: 'ja', [
        texts([(1, '｜門《もん》'), (2, 'その2')]),
      ]);
      await job.run();

      expect(job.state, JobState.done, reason: job.error);
      expect(stored('ja'), ['門', 'その2']);
      final recording = library.describe(video);
      expect(recording.translations, isEmpty);
      expect(recording.translatedInto, ['ja']);
    });

    test('that is new is translated without the rest', () async {
      touch('.a/transcript.srt', _srt);
      touch('.a/translation.srt', _translated);
      writeScreenTexts(library, video, [
        gate.copyWith(translations: {'en': 'My own words'}),
        part,
      ]);
      final job = translation(newTextsOnly: true, [
        texts([(1, 'Part 2')]),
      ]);
      await job.run();

      expect(job.state, JobState.done, reason: job.error);
      expect(asked.single.$2, isNot(contains('zwei')));
      expect(stored('en'), ['My own words', 'Part 2']);
      expect(read('.a/translation.srt'), _translated);
    });

    test('changed in the meantime keeps no translation', () {
      saveTextTranslations(
        library,
        video,
        'en',
        [gate.copyWith(text: 'Tor drei'), part],
        {'a': 'Gate three', 'b': 'Part 2'},
      );
      expect(stored('en'), [null, 'Part 2']);
      deleteTextTranslations(library, video, 'en');
      expect(library.describe(video).translatedInto, isEmpty);
    });

    SummaryJob summary(List<String> answers) => SummaryJob(
      library: library,
      recording: video,
      generator: _gemini,
      languages: LanguageList(root),
      clientFactory: replies(answers),
    );

    test('goes into the summary at its time', () async {
      touch('.a/transcript.srt', _srt);
      touch('.a/translation.srt', _srt);
      writeScreenTexts(library, video, [
        gate.copyWith(translations: {'en': 'Gate\ntwo'}),
        part,
      ]);
      await summary(['- a']).run();

      expect(asked.single.$1, contains('"On screen at"'));
      expect(
        asked.single.$2,
        '[0:01] Speaker 1: one\n[0:03] Speaker 2: two\n[0:03] plain\n'
        '[On screen at 0:03: Gate / two]\n[On screen at 0:20: Teil 2]',
      );
    });

    test('is summarized alone without a transcript', () async {
      final job = summary(['- a']);
      await job.run();

      expect(job.state, JobState.done, reason: job.error);
      expect(asked.single.$1, contains('from the text shown in it'));
      expect(
        asked.single.$2,
        '[On screen at 0:03: Tor / zwei]\n[On screen at 0:20: Teil 2]',
      );
      expect(read('.a/summary.md'), '- a\n');
    });

    test('stands in for speech in a folder summary', () async {
      final silent = touch('set/b.mp4');
      writeScreenTexts(library, silent, [part]);
      for (final transcriber in [
        null,
        _Fails(const NoSpeechFailure('no speech found')),
        _Fails(const JobFailure('no connection')),
      ]) {
        asked = [];
        final job = FolderSummaryJob(
          library: library,
          folder: silent.parent,
          mode: FolderSummaryMode.flat,
          language: shipped('dv'),
          languages: LanguageList(root),
          generator: _gemini,
          transcriber: transcriber,
          clientFactory: replies(['- a']),
        );
        await job.run();
        if (transcriber?.failure.message == 'no connection') {
          expect(job.state, JobState.failed);
          continue;
        }
        expect(job.state, JobState.done, reason: job.error);
        expect(asked.single.$2, '## b\n\n[On screen at 0:20: Teil 2]');
      }
    });
  });

  group('folder summary', () {
    late Directory folder;
    late List<String> prompts;
    late List<String?> inputs;

    FolderSummaryJob job(FolderSummaryMode mode) {
      return FolderSummaryJob(
        library: library,
        folder: folder,
        mode: mode,
        language: shipped('dv'),
        languages: LanguageList(root),
        generator: _gemini,
        transcriber: null,
        clientFactory: () => MockClient((req) async {
          final (prompt, input) = _parts(req);
          prompts.add(prompt);
          inputs.add(input);
          if (prompt.contains('You are translating')) {
            return _geminiText(_srt.replaceAll('one', 'uno'));
          }
          return _geminiText('output ${prompts.length}');
        }),
      );
    }

    setUp(() {
      touch('set/a.mp3');
      touch('set/.a/transcript.srt', _srt);
      touch('set/b.mp3');
      touch('set/.b/transcript.srt', _srt);
      touch('set/.b/metadata.json', '{"lang": "en"}');
      folder = Directory(p.join(root.path, 'set'));
      prompts = [];
      inputs = [];
    });

    test('translates up to three recordings at once', () async {
      for (final name in ['c', 'd', 'e', 'f', 'g']) {
        touch('set/$name.mp3');
        touch('set/.$name/transcript.srt', _srt);
      }
      var running = 0;
      var most = 0;
      final j = FolderSummaryJob(
        library: library,
        folder: folder,
        mode: FolderSummaryMode.flat,
        language: shipped('dv'),
        languages: LanguageList(root),
        generator: _gemini,
        transcriber: null,
        clientFactory: () => MockClient((req) async {
          final (prompt, _) = _parts(req);
          if (!prompt.contains('You are translating')) {
            return _geminiText('summary');
          }
          running++;
          most = most < running ? running : most;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          running--;
          return _geminiText(_srt.replaceAll('one', 'uno'));
        }),
      );
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      expect(most, 3);
      for (final name in ['a', 'c', 'd', 'e', 'f', 'g']) {
        expect(read('set/.$name/translation.srt'), contains('uno'));
      }
    });

    test('counts the recordings of each phase', () async {
      for (final name in ['c', 'd']) {
        touch('set/$name.mp3');
        touch('set/.$name/transcript.srt', _srt);
      }
      final j = job(FolderSummaryMode.hierarchical);
      final seen = <(String, int?)>[];
      j.addListener(() => seen.add((j.status, j.partCount?.done)));
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      expect(
        seen,
        containsAllInOrder([
          for (var i = 0; i <= 3; i++) ('Translating recordings ($i of 3)', i),
          for (var i = 0; i <= 4; i++) ('Summarizing recordings ($i of 4)', i),
          ('Writing the folder summary with ${_gemini.model}', null),
        ]),
      );
    });

    test('flat mode translates, then summarizes the transcripts', () async {
      final j = job(FolderSummaryMode.flat);
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      expect(prompts, [
        withBackground(
          buildTranslationPrompt(shipped('dv'), shipped('en')),
          title: 'a',
        ),
        folderFlatPrompt,
      ]);
      expect(read('set/.a/translation.srt'), _srt.replaceAll('one', 'uno'));
      expect(
        inputs.last,
        '## a\n\nSpeaker 1: uno\nSpeaker 2: two\nplain\n\n'
        '## b\n\nSpeaker 1: one\nSpeaker 2: two\nplain',
      );
      expect(read('set/.summary-flat.md'), 'output 2\n');
      expect(
        File(p.join(folder.path, '.b', 'translation.srt')).existsSync(),
        isFalse,
      );
    });

    test('hierarchical mode summarizes each recording first', () async {
      touch('set/.a/translation.srt', _srt);
      touch('set/.a/summary.md', 'existing summary [0:01]\n');
      final j = job(FolderSummaryMode.hierarchical);
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      expect(prompts, [
        withBackground(summaryPrompt, title: 'b'),
        folderHierPrompt,
      ]);
      expect(read('set/.b/summary.md'), 'output 1\n');
      expect(inputs.last, '## a\n\nexisting summary\n\n## b\n\noutput 1');
      expect(read('set/.summary-hier.md'), 'output 2\n');
    });

    test('an untranscribed recording needs Gemini settings', () async {
      touch('set/c.mp3');
      final j = job(FolderSummaryMode.flat);
      await j.run();

      expect(j.state, JobState.failed);
      expect(j.error, contains('Gemini API key'));
      expect(prompts, isEmpty);
    });

    test('an empty folder fails', () async {
      folder = Directory(p.join(root.path, 'empty'))..createSync();
      final j = job(FolderSummaryMode.flat);
      await j.run();

      expect(j.error, 'no audio in folder');
    });
  });
}
