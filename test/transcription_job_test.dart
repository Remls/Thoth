import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/ai/prompts.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/media/media_tools.dart';
import 'package:thoth/transcription/gemini_transcription.dart';
import 'package:thoth/transcription/transcription_job.dart';

import 'fake_media_tools.dart';
import 'languages_fixture.dart';

const _fileJson = {
  'name': 'files/abc',
  'uri': 'file-uri',
  'mimeType': 'audio/mpeg',
  'state': 'ACTIVE',
};

http.Response _json(Object body, [int status = 200]) {
  return http.Response(jsonEncode(body), status);
}

http.Response _sse(String text) {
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

void main() {
  late Directory root;
  late Library library;
  late Recording recording;
  late List<String> calls;
  late List<String> uploads;

  setUp(() {
    root = Directory.systemTemp.createTempSync('job_test');
    library = Library(root);
    final file = File(p.join(root.path, 'folder', 'talk.mp3'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    recording = library.describe(file);
    calls = [];
    uploads = [];
  });

  tearDown(() => root.deleteSync(recursive: true));

  TranscriptionJob job(
    FutureOr<http.Response> Function(http.Request) generate, {
    String lang = 'ja',
    FakeMediaTools? media,
  }) {
    return TranscriptionJob(
      library: library,
      recording: recording,
      language: shipped(lang),
      transcriber: GeminiTranscriber(
        apiKey: 'key',
        model: 'model-x',
        media: media ?? (FakeMediaTools()..bitratesByName['talk.mp3'] = 24000),
        pollInterval: Duration.zero,
        retryDelays: const [Duration.zero, Duration.zero],
      ),
      clientFactory: () => MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.path == '/upload/v1beta/files') {
          return http.Response(
            '{}',
            200,
            headers: {'x-goog-upload-url': 'https://gemini.test/session'},
          );
        }
        if (req.url.path == '/session') {
          uploads.add(utf8.decode(req.bodyBytes, allowMalformed: true));
          return _json({'file': _fileJson});
        }
        if (req.method == 'DELETE') return _json({});
        return generate(req);
      }),
    );
  }

  String sidecar(Sidecar key) {
    return library.sidecarFile(recording.file, key).readAsStringSync();
  }

  test('the model gets the note and what the uploader wrote', () async {
    updateMeta(
      library,
      recording.file,
      (m) => m.copyWith(
        context: 'A boat trip.',
        originalTitle: 'Reef day',
        description: 'With Ana.\n#reef',
      ),
    );
    late String prompt;
    final j = job((req) {
      prompt = (jsonDecode(req.body) as Map)['contents'][0]['parts'][0]['text'];
      return _sse('1\n00:00:01,000 --> 00:00:02,000\nhi\n');
    });
    await j.run();

    expect(j.state, JobState.done, reason: j.error);
    expect(
      prompt,
      withBackground(
        buildTranscriptionPrompt(shipped('ja')),
        title: 'talk',
        note: 'A boat trip.',
        originalTitle: 'Reef day',
        description: 'With Ana.\n#reef',
      ),
    );
  });

  test('writes the cleaned transcript, plain text and language', () async {
    late String prompt;
    final j = job((req) {
      prompt = (jsonDecode(req.body) as Map)['contents'][0]['parts'][0]['text'];
      return _sse(
        '```srt\n1\n00:05,000 --> 00:03,000\n'
        'Speaker 1: one Speaker 2: two\n```',
      );
    });
    await j.run();
    await pumpEventQueue();

    expect(j.state, JobState.done);
    expect(
      prompt,
      withBackground(buildTranscriptionPrompt(shipped('ja')), title: 'talk'),
    );
    expect(
      sidecar(Sidecar.transcriptSrt),
      '1\n00:00:05,000 --> 00:00:10,000\nSpeaker 1: one\nSpeaker 2: two\n',
    );
    expect(sidecar(Sidecar.transcriptTxt), 'Speaker 1: one\nSpeaker 2: two\n');
    expect(library.langOf(recording.file), 'ja');
    expect(calls.last, 'DELETE /v1beta/files/abc');
  });

  test(
    'readings go to their own file and the transcript stays plain',
    () async {
      final j = job(
        (req) => _sse(
          '1\n00:00:01,000 --> 00:00:03,000\nSpeaker 1: ｜東京《とうきょう》に行く\n',
        ),
      );
      await j.run();
      await pumpEventQueue();

      expect(j.state, JobState.done);
      expect(
        sidecar(Sidecar.transcriptSrt),
        '1\n00:00:01,000 --> 00:00:03,000\nSpeaker 1: 東京に行く\n',
      );
      expect(sidecar(Sidecar.transcriptTxt), 'Speaker 1: 東京に行く\n');
      expect(
        sidecar(Sidecar.furigana),
        '1\n00:00:01,000 --> 00:00:03,000\nSpeaker 1: ｜東京《とうきょう》に行く\n',
      );

      final plain = job(
        (req) => _sse('1\n00:00:01,000 --> 00:00:03,000\nplain\n'),
      );
      await plain.run();
      await pumpEventQueue();
      expect(
        File(library.sidecarFile(recording.file, Sidecar.furigana).path)
            .existsSync(),
        isFalse,
      );
    },
  );

  test('fails on an empty response and writes nothing', () async {
    final j = job((req) => _sse('  '));
    await j.run();

    expect(j.state, JobState.failed);
    expect(j.error, 'empty response from Gemini');
    expect(library.sidecarDir(recording.file).existsSync(), isFalse);
  });

  test('fails with the reply when it has no subtitles', () async {
    final j = job((req) => _sse("Sorry, I can't   transcribe this."));
    await j.run();

    expect(j.state, JobState.failed);
    expect(
      j.error,
      'the model replied without subtitles: "Sorry, I can\'t transcribe this."',
    );
    expect(library.sidecarDir(recording.file).existsSync(), isFalse);
  });

  test('reports an API failure', () async {
    final j = job(
      (req) => _json({
        'error': {'message': 'model not found'},
      }, 404),
    );
    await j.run();

    expect(j.state, JobState.failed);
    expect(j.error, 'model not found');
  });

  test('cancel ends the run without writing', () async {
    final generating = Completer<void>();
    final release = Completer<http.Response>();
    final j = job((req) {
      generating.complete();
      return release.future;
    });
    final run = j.run();
    await generating.future;
    j.cancel();
    release.completeError(http.ClientException('connection closed'));
    await run;

    expect(j.state, JobState.cancelled);
    expect(library.sidecarDir(recording.file).existsSync(), isFalse);
  });

  test('a busy or failing server is tried again', () async {
    var tries = 0;
    final j = job((req) {
      tries++;
      if (tries < 3) return http.Response('{}', tries == 1 ? 503 : 429);
      return _sse('1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: one\n');
    });
    await j.run();

    expect(j.state, JobState.done, reason: j.error);
    expect(tries, 3);
  });

  test('a request error is not tried again', () async {
    var tries = 0;
    final j = job((req) {
      tries++;
      return http.Response('{}', 400);
    });
    await j.run();

    expect(j.state, JobState.failed);
    expect(tries, 1);
  });

  group('audio preparation', () {
    String srtReply(http.Request req) =>
        '1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: one\n';

    Recording add(String name, String content) {
      final file = File(p.join(root.path, 'folder', name))
        ..writeAsStringSync(content);
      return library.describe(file);
    }

    test('prepares a high-bitrate file and keeps the copy', () async {
      recording = add('talk.mp3', 'sound');
      final media = FakeMediaTools();
      final j = job((req) => _sse(srtReply(req)), media: media);
      await j.run();
      await pumpEventQueue();

      expect(j.state, JobState.done, reason: j.error);
      expect(media.calls, [
        'bitrate talk.mp3',
        'streams talk.mp3',
        'duration talk.mp3',
        'prepare talk.mp3',
        'duration transcription.opus',
      ]);
      expect(uploads, ['prepared sound']);
      expect(
        library
            .sidecarFile(recording.file, Sidecar.transcriptionAudio)
            .readAsStringSync(),
        'prepared sound',
      );
    });

    test('uses the kept copy again while the recording is unchanged', () async {
      recording = add('talk.mp3', 'sound');
      final media = FakeMediaTools()
        ..silencesByName['talk.mp3'] = [(start: 1.0, end: 2.0)];
      await job((req) => _sse(srtReply(req)), media: media).run();
      media.calls.clear();
      uploads.clear();

      final again = job((req) => _sse(srtReply(req)), media: media);
      await again.run();

      expect(again.state, JobState.done, reason: again.error);
      expect(media.calls, ['duration transcription.opus']);
      expect(uploads, ['prepared sound']);
    });

    test('prepares again once the recording changes', () async {
      recording = add('talk.mp3', 'sound');
      final media = FakeMediaTools();
      await job((req) => _sse(srtReply(req)), media: media).run();
      recording.file
        ..writeAsStringSync('new sound')
        ..setLastModifiedSync(DateTime(2030));
      uploads.clear();

      await job((req) => _sse(srtReply(req)), media: media).run();

      expect(uploads, ['prepared new sound']);
    });

    test('uploads a low-bitrate file as it is', () async {
      recording = add('talk.opus', 'small');
      final media = FakeMediaTools()..bitratesByName['talk.opus'] = 24000;
      final j = job((req) => _sse(srtReply(req)), media: media);
      await j.run();
      await pumpEventQueue();

      expect(j.state, JobState.done, reason: j.error);
      expect(media.calls, ['bitrate talk.opus', 'duration talk.opus']);
      expect(uploads, ['small']);
    });

    test('prepares a file with no known bitrate', () async {
      recording = add('talk.m4a', 'sound');
      final media = FakeMediaTools()..bitratesByName['talk.m4a'] = null;
      final j = job((req) => _sse(srtReply(req)), media: media);
      await j.run();

      expect(media.calls, [
        'bitrate talk.m4a',
        'streams talk.m4a',
        'duration talk.m4a',
        'prepare talk.m4a',
        'duration transcription.opus',
      ]);
    });

    test('prepares a video without reading its bitrate', () async {
      recording = add('talk.mp4', 'film');
      final media = FakeMediaTools();
      final j = job((req) => _sse(srtReply(req)), media: media);
      await j.run();
      await pumpEventQueue();

      expect(j.state, JobState.done, reason: j.error);
      expect(media.calls, [
        'streams talk.mp4',
        'duration talk.mp4',
        'prepare talk.mp4',
        'duration transcription.opus',
      ]);
      expect(uploads, ['prepared film']);
    });

    test('fails clearly for a video with no sound', () async {
      recording = add('talk.mp4', 'film');
      final media = FakeMediaTools()
        ..streamsByName['talk.mp4'] = (
          format: 'mov,mp4,m4a,3gp,3g2,mj2',
          audio: null,
          video: 'h264',
        );
      final j = job((req) => _sse(srtReply(req)), media: media);
      await j.run();

      expect(j.state, JobState.failed);
      expect(j.error, 'this recording has no sound to transcribe');
      expect(media.calls, ['streams talk.mp4']);
    });

    test('a failed preparation uploads nothing and leaves no files', () async {
      recording = add('talk.mp4', 'film');
      final media = FakeMediaTools()..failOn = 'prepare';
      final j = job((req) => _sse(srtReply(req)), media: media);
      await j.run();

      expect(j.state, JobState.failed);
      expect(uploads, isEmpty);
      expect(library.sidecarDir(recording.file).existsSync(), isFalse);
    });
  });

  group('parts', () {
    test('parseSilences pairs starts with ends and drops an open one', () {
      expect(
        parseSilences(
          '[silencedetect @ 0x1] silence_start: -0.012\n'
          '[silencedetect @ 0x1] silence_end: 1.5 | silence_duration: 1.51\n'
          'size=N/A time=00:10:00.00\n'
          '[silencedetect @ 0x1] silence_start: 598.25\n'
          '[silencedetect @ 0x1] silence_end: 600.75 | silence_duration: 2.5\n'
          '[silencedetect @ 0x1] silence_start: 1490\n',
        ),
        [(start: 0.0, end: 1.5), (start: 598.25, end: 600.75)],
      );
    });

    test('parseSilences reads printed frame metadata', () {
      expect(
        parseSilences(
          'frame:5    pts:23040   pts_time:0.48\n'
          'lavfi.silence_start=0\n'
          'frame:333  pts:1534464 pts_time:31.968\n'
          'lavfi.silence_end=32.000021\n'
          'lavfi.silence_duration=32.000021\n',
        ),
        [(start: 0.0, end: 32.000021)],
      );
    });

    test('parseSilences ends an open silence at the given end', () {
      expect(
        parseSilences(
          'lavfi.silence_start=1\nlavfi.silence_end=2\nlavfi.silence_start=5\n',
          end: double.infinity,
        ),
        [(start: 1.0, end: 2.0), (start: 5.0, end: double.infinity)],
      );
    });

    test('mixFilter finds each input\'s silences before mixing', () {
      expect(
        mixFilter(['/t/0.txt', '/t/1.txt']),
        '[0:a]silencedetect=noise=-40dB:d=0.5,'
        'ametadata=mode=print:file=/t/0.txt[s0];'
        '[1:a]silencedetect=noise=-40dB:d=0.5,'
        'ametadata=mode=print:file=/t/1.txt[s1];'
        '[s0][s1]amix=inputs=2:duration=longest:normalize=0,'
        'alimiter=limit=0.95:level=0',
      );
    });

    test('mixFilter for speech cleans up the mix', () {
      expect(
        mixFilter(['/t/0.txt'], speech: true),
        '[0:a]silencedetect=noise=-40dB:d=0.5,'
        'ametadata=mode=print:file=/t/0.txt[s0];'
        '[s0]amix=inputs=1:duration=longest:normalize=0,'
        'alimiter=limit=0.95:level=0,highpass=f=80,dynaudnorm',
      );
    });

    test('audio up to 15 minutes is one part', () {
      expect(planParts(900, const []), [0]);
    });

    test('longer audio is cut every 10 minutes, the rest joining the last', () {
      expect(planParts(1500, const []), [0, 600, 1200]);
      expect(planParts(1450, const []), [0, 600]);
    });

    test('a cut moves to the longest silence within a minute', () {
      expect(
        planParts(1500, const [
          (start: 530, end: 538),
          (start: 590, end: 591),
          (start: 640, end: 644),
          (start: 1100, end: 1130),
        ]),
        [0, 642, 1200],
      );
    });

    test('a part prompt names the part and carries the lines before it', () {
      expect(
        forPart(
          'PROMPT',
          part: 2,
          parts: 3,
          previous: 'Speaker 1: hi\n',
          speakers: const {
            '1': ['hi'],
            '3': ['hello', 'bye'],
          },
        ),
        'This audio is part 2 of 3 of a longer recording. Start the '
        'timestamps from 00:00:00,000 at the start of this part.\n'
        'The transcript of the part before it ends with these lines:\n'
        '"""\n'
        'Speaker 1: hi\n'
        '"""\n'
        'These people have spoken so far, with some of what each said:\n'
        'Speaker 1: "hi"\n'
        'Speaker 3: "hello" "bye"\n'
        'Use the same speaker labels for the same people where you can tell '
        'who they are. Number anyone new from Speaker 4.\n'
        '\n'
        'PROMPT',
      );
      expect(
        forPart('PROMPT', part: 1, parts: 3),
        'This audio is part 1 of 3 of a longer recording. Start the '
        'timestamps from 00:00:00,000 at the start of this part.\n'
        '\n'
        'PROMPT',
      );
    });

    test('a part prompt asks for a label on every line', () {
      for (final code in ['dv', 'en', 'ja']) {
        final base = buildTranscriptionPrompt(shipped(code));
        expect(base, contains('If multiple speakers are present'));
        final part = forPart(base, part: 1, parts: 2);
        expect(part, isNot(contains('If multiple speakers are present')));
        expect(part, contains('even when only one person speaks in this part'));
      }
    });

    /// Transcribes a recording in three parts that come back as [replies].
    /// Returns the prompts.
    Future<List<String>> inParts(List<String> replies) async {
      final file = File(p.join(root.path, 'folder', 'talk.mp3'))
        ..writeAsStringSync('x' * 1500);
      recording = library.describe(file);
      final prompts = <String>[];
      final j = job(
        (req) {
          prompts.add(
            (jsonDecode(req.body) as Map)['contents'][0]['parts'][0]['text'],
          );
          return _sse(
            '1\n00:00:01,000 --> 00:00:02,000\n'
            '${replies[prompts.length - 1]}\n',
          );
        },
        media: FakeMediaTools()
          ..bitratesByName['talk.mp3'] = 24000
          ..silencesByName['talk.mp3'] = const [(start: 1190, end: 1194)],
      );
      await j.run();
      await pumpEventQueue();
      expect(j.state, JobState.done, reason: j.error);
      return prompts;
    }

    List<String> lines() =>
        sidecar(Sidecar.transcriptTxt).trim().split('\n').toList();

    test('a part without labels goes to the last speaker before it', () async {
      final prompts = await inParts([
        'one',
        'Speaker 1: two\nSpeaker 2: three',
        'four',
      ]);
      expect(lines(), [
        'Speaker 1: one',
        'Speaker 1: two',
        'Speaker 2: three',
        'Speaker 2: four',
      ]);
      expect(prompts[1], contains('Speaker 1: "one"'));
      expect(prompts[1], contains('Number anyone new from Speaker 2.'));
      expect(prompts[2], contains('Speaker 2: "three"'));
      expect(prompts[2], contains('Number anyone new from Speaker 3.'));
    });

    test('a recording with one speaker has no labels', () async {
      await inParts(['Speaker 1: one', 'two', 'Speaker 1: three']);
      expect(lines(), ['one', 'two', 'three']);
    });

    test(
      'a failed run in parts carries on from the part it stopped at',
      () async {
        final file = File(p.join(root.path, 'folder', 'talk.mp3'))
          ..writeAsStringSync('x' * 1500);
        recording = library.describe(file);
        FakeMediaTools media() => FakeMediaTools()
          ..bitratesByName['talk.mp3'] = 24000
          ..silencesByName['talk.mp3'] = const [(start: 1190, end: 1194)];
        var generated = 0;
        var failOn = 2;
        TranscriptionJob run() => job((req) {
          generated++;
          if (generated == failOn) return http.Response('{}', 400);
          return _sse(
            '1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: try $generated\n',
          );
        }, media: media());

        final first = run();
        await first.run();
        expect(first.state, JobState.failed);
        expect(generated, 2);

        failOn = 0;
        final second = run();
        await second.run();
        await pumpEventQueue();

        expect(second.state, JobState.done, reason: second.error);
        expect(generated, 4);
        expect(
          sidecar(Sidecar.transcriptSrt),
          '1\n00:00:01,000 --> 00:00:02,000\ntry 1\n\n'
          '2\n00:10:01,000 --> 00:10:02,000\ntry 3\n\n'
          '3\n00:19:53,000 --> 00:19:54,000\ntry 4\n',
        );
        expect(
          library
              .sidecarFile(recording.file, Sidecar.transcriptSrt)
              .parent
              .listSync()
              .map((e) => p.basename(e.path)),
          isNot(contains('.transcript.parts.tmp.json')),
        );
      },
    );

    test(
      'prepared long audio is cut at the silences found while preparing',
      () async {
        final file = File(p.join(root.path, 'folder', 'talk.m4a'))
          ..writeAsStringSync('x' * 1500);
        recording = library.describe(file);
        final media = FakeMediaTools()
          ..silencesByName['talk.m4a'] = const [(start: 1190, end: 1194)];
        final j = job(
          (req) => _sse('1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: hi\n'),
          media: media,
        );
        await j.run();

        expect(j.state, JobState.done, reason: j.error);
        expect(media.calls, isNot(contains('silences transcription.opus')));
        expect(media.calls.where((c) => c.startsWith('split')), [
          'split 0.0 600.0',
          'split 600.0 592.0',
          'split 1192.0 end',
        ]);
      },
    );

    test('a part without subtitles fails the job and names the part', () async {
      final file = File(p.join(root.path, 'folder', 'talk.mp3'))
        ..writeAsStringSync('x' * 1500);
      recording = library.describe(file);
      final media = FakeMediaTools()
        ..bitratesByName['talk.mp3'] = 24000
        ..silencesByName['talk.mp3'] = const [(start: 1190, end: 1194)];
      var count = 0;
      final j = job((req) {
        count++;
        return _sse(
          count == 2
              ? 'I cannot help with that.'
              : '1\n00:00:01,000 --> 00:00:02,000\nline\n',
        );
      }, media: media);
      await j.run();
      await pumpEventQueue();

      expect(j.state, JobState.failed);
      expect(
        j.error,
        'Part 2 of 3: the model replied without subtitles: '
        '"I cannot help with that."',
      );
      expect(count, 2);
    });

    test('long audio is transcribed in parts and joined', () async {
      final file = File(p.join(root.path, 'folder', 'talk.mp3'))
        ..writeAsStringSync('x' * 1500);
      recording = library.describe(file);
      final media = FakeMediaTools()
        ..bitratesByName['talk.mp3'] = 24000
        ..silencesByName['talk.mp3'] = const [(start: 1190, end: 1194)];
      final prompts = <String>[];
      final j = job((req) {
        prompts.add(
          (jsonDecode(req.body) as Map)['contents'][0]['parts'][0]['text'],
        );
        return _sse(
          '1\n00:00:01,000 --> 00:00:02,000\n'
          'Speaker 1: part ${prompts.length}\n',
        );
      }, media: media);
      await j.run();
      await pumpEventQueue();

      expect(j.state, JobState.done, reason: j.error);
      expect(media.calls, [
        'bitrate talk.mp3',
        'duration talk.mp3',
        'silences talk.mp3',
        'split 0.0 600.0',
        'split 600.0 592.0',
        'split 1192.0 end',
      ]);
      expect(uploads.map((u) => u.length), [600, 592, 308]);
      final base = buildTranscriptionPrompt(shipped('ja'));
      expect(prompts, [
        withBackground(forPart(base, part: 1, parts: 3), title: 'talk'),
        withBackground(
          forPart(
            base,
            part: 2,
            parts: 3,
            previous: 'Speaker 1: part 1',
            speakers: const {
              '1': ['part 1'],
            },
          ),
          title: 'talk',
        ),
        withBackground(
          forPart(
            base,
            part: 3,
            parts: 3,
            previous: 'Speaker 1: part 2',
            speakers: const {
              '1': ['part 1', 'part 2'],
            },
          ),
          title: 'talk',
        ),
      ]);
      expect(
        sidecar(Sidecar.transcriptSrt),
        '1\n00:00:01,000 --> 00:00:02,000\npart 1\n\n'
        '2\n00:10:01,000 --> 00:10:02,000\npart 2\n\n'
        '3\n00:19:53,000 --> 00:19:54,000\npart 3\n',
      );
      expect(
        library
            .sidecarDir(recording.file)
            .listSync()
            .map((e) => p.basename(e.path))
            .where((n) => n.contains('tmp')),
        isEmpty,
      );
    });

    test(
      'the parts done and the current part\'s upload are kept apart',
      () async {
        final file = File(p.join(root.path, 'folder', 'talk.mp3'))
          ..writeAsStringSync('x' * 1500);
        recording = library.describe(file);
        final media = FakeMediaTools()
          ..bitratesByName['talk.mp3'] = 24000
          ..silencesByName['talk.mp3'] = const [(start: 1190, end: 1194)];
        final j = job(
          (req) => _sse('1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: hi\n'),
          media: media,
        );
        final seen = <(String, int?, double?)>[];
        j.addListener(() {
          if (j.state != JobState.running) return;
          seen.add((j.status, j.partCount?.done, j.progress));
        });
        await j.run();

        expect(j.state, JobState.done, reason: j.error);
        expect(j.partCount?.total, 3);
        for (final (status, done, value) in seen) {
          if (!status.startsWith('Part ')) {
            expect(done, isNull);
            continue;
          }
          expect(status, startsWith('Part ${done! + 1} of 3'));
          if (status.contains('aiting')) expect(value, isNull);
        }
        expect({for (final (_, done, _) in seen) ?done}, {0, 1, 2});
        expect([for (final (_, _, value) in seen) ?value], contains(1));
      },
    );

    test('the bar follows the cues while the model writes', () async {
      final file = File(p.join(root.path, 'folder', 'talk.mp3'))
        ..writeAsStringSync('x' * 200);
      recording = library.describe(file);
      final media = FakeMediaTools()..bitratesByName['talk.mp3'] = 24000;
      final j = job(
        (req) => _sse('1\n00:00:01,000 --> 00:00:50,000\nSpeaker 1: hi\n'),
        media: media,
      );
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      expect(j.partCount, isNull);
      expect(j.progress, 0.25);
    });

    test('each status names the part, after the recording when set', () async {
      final file = File(p.join(root.path, 'folder', 'talk.mp3'))
        ..writeAsStringSync('x' * 1500);
      recording = library.describe(file);
      final media = FakeMediaTools()
        ..bitratesByName['talk.mp3'] = 24000
        ..silencesByName['talk.mp3'] = const [(start: 1190, end: 1194)];
      final mock = job(
        (req) => _sse('1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: hi\n'),
      ).clientFactory;
      final statuses = <String>[];
      final j = _Run(
        (j) =>
            GeminiTranscriber(
              apiKey: 'key',
              model: 'model-x',
              media: media,
              pollInterval: Duration.zero,
            ).transcribe(
              j,
              library: library,
              recording: recording.file,
              language: shipped('ja'),
              where: 'recording 2 of 5',
            ),
        mock,
      );
      j.addListener(() => statuses.add(j.status));
      await j.run();

      expect(j.state, JobState.done, reason: j.error);
      expect(statuses.toSet(), {
        'Recording 2 of 5: finding pauses to cut at',
        for (final (n, size) in [(1, 600), (2, 592), (3, 308)]) ...[
          'Recording 2 of 5, part $n of 3: cutting out the audio',
          'Recording 2 of 5, part $n of 3: uploading (0 of $size B)',
          'Recording 2 of 5, part $n of 3: uploading ($size of $size B)',
          'Recording 2 of 5, part $n of 3: waiting for Gemini to process the '
              'file',
          'Recording 2 of 5, part $n of 3: writing with model-x',
        ],
        'Done',
      });
    });
  });
}

class _Run extends Job {
  _Run(this._work, http.Client Function() client)
    : super(clientFactory: client);

  final Future<void> Function(Job job) _work;

  @override
  Future<void> perform() => _work(this);
}
