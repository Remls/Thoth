import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/ai/gemini.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/library/temporary_files.dart';
import 'package:thoth/voice_over/speech.dart';
import 'package:thoth/voice_over/voice_over.dart';

import 'fake_media_tools.dart';

Uint8List _wav(List<int> samples, {List<int> after = const []}) {
  final pcm = Uint8List.sublistView(Int16List.fromList(samples));
  List<int> size(int n) =>
      Uint8List.sublistView(Uint32List.fromList([n])).toList();
  return Uint8List.fromList([
    ...ascii.encode('RIFF'),
    ...size(0),
    ...ascii.encode('WAVE'),
    ...ascii.encode('fmt '),
    ...size(2),
    1,
    0,
    ...ascii.encode('data'),
    ...size(pcm.length),
    ...pcm,
    ...after,
  ]);
}

http.Response _reply(List<int> samples) => http.Response(
  jsonEncode({
    'status': 'completed',
    'steps': [
      {
        'type': 'model_output',
        'content': [
          {'type': 'audio', 'data': base64Encode(_wav(samples))},
        ],
      },
    ],
  }),
  200,
);

/// The API's answer when the daily request limit is reached.
const _daily =
    'Rate limit exceeded for model m-tts (limit: 100 requests per day on '
    'Tier 1). Please retry in 23h21m50s or upgrade your tier.';

http.Response get _dailyReply => http.Response(
  jsonEncode({
    'error': {'message': _daily},
  }),
  429,
);

final _second = List.filled(speechRate, 5000);

void main() {
  late Directory root;
  late Library library;
  late File recording;
  late FakeMediaTools media;
  late List<(String, String)> asked;
  late http.Response? Function(String text) answer;

  void translation(List<String> lines) {
    String at(int i) => '00:00:${(i * 4).toString().padLeft(2, '0')},000';
    library.translationFile(recording, 'en')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        [
          for (final (i, line) in lines.indexed)
            '${i + 1}\n${at(i)} --> 00:00:'
                '${(i * 4 + 2).toString().padLeft(2, '0')},000\n$line\n',
        ].join('\n'),
      );
  }

  VoiceOverJob job({
    bool keepUnchanged = false,
    String model = 'm-tts',
    int? dailyLimit,
    void Function(int?)? onDailyLimit,
  }) => VoiceOverJob(
    library: library,
    recording: recording,
    lang: 'en',
    apiKey: 'key',
    model: model,
    media: media,
    keepUnchanged: keepUnchanged,
    dailyLimit: dailyLimit,
    onDailyLimit: onDailyLimit,
    retryDelays: const [Duration.zero],
    clientFactory: () => MockClient((req) async {
      final body = jsonDecode(req.body) as Map;
      final text = body['input'][0]['content'][0]['text'] as String;
      asked.add((
        body['generation_config']['speech_config'][0]['voice'] as String,
        text,
      ));
      expect(body['store'], isFalse);
      return answer(text) ?? _reply(_second);
    }),
  );

  List<String> leftovers() => [
    for (final f in library.sidecarDir(recording).listSync())
      if (p.basename(f.path).contains('.tmp')) p.basename(f.path),
  ]..sort();

  setUp(() {
    root = Directory.systemTemp.createTempSync('voice_over_test');
    library = Library(root);
    recording = File(p.join(root.path, 'talk.mp3'))
      ..writeAsStringSync('x' * 30);
    media = FakeMediaTools();
    asked = [];
    answer = (_) => null;
    translation(['Speaker 1: One', 'Speaker 2: Two', 'Speaker 1: Three']);
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('each passage is asked for and lined up with its lines', () async {
    final j = job();
    await j.run();

    expect(j.error, isNull);
    expect(asked, [('Kore', 'One'), ('Puck', 'Two'), ('Kore', 'Three')]);
    final spoken = readVoiceOver(library, recording, 'en')!;
    expect(
      [for (final s in spoken) (s.at, s.voice, s.text)],
      [(0, 'Kore', 'One'), (4, 'Puck', 'Two'), (8, 'Kore', 'Three')],
    );
    final track = library.voiceOverFile(recording, 'en').readAsBytesSync();
    expect(track.length, 30 * speechRate * 2);
    final samples = Int16List.sublistView(track);
    expect(samples[(4.5 * speechRate).round()], 5000);
    expect(samples[(2.5 * speechRate).round()], 0);
    expect(leftovers(), isEmpty);
    expect(library.voiceOverLangs(recording), ['en']);
  });

  test('a passage the model does not speak is left out', () async {
    answer = (text) =>
        text == 'Two' ? http.Response('{"status": "completed"}', 200) : null;
    final j = job();
    await j.run();

    expect(j.state, JobState.done);
    final spoken = readVoiceOver(library, recording, 'en');
    expect([for (final s in spoken!) s.text], ['One', 'Three']);
    expect(
      voiceOverIsOld(voiceOverPassages(library, recording, 'en'), spoken),
      isTrue,
    );
  });

  test('a failed run keeps its speech for the next one', () async {
    answer = (text) => text == 'Two'
        ? http.Response('{"error": {"message": "bad key"}}', 400)
        : null;
    final failed = job();
    await failed.run();

    expect(failed.error, 'bad key');
    expect(library.voiceOverLangs(recording), isEmpty);
    expect(leftovers(), [
      '.voiceover.en.parts.tmp.json',
      '.voiceover.en.parts.tmp.pcm',
    ]);
    final cache = Directory(p.join(root.path, 'cache'))..createSync();
    expect(findTemporaryFiles(root.path, cache.path).paths, isEmpty);

    asked.clear();
    answer = (_) => null;
    await job().run();
    expect(asked, [('Puck', 'Two')]);
    expect(leftovers(), isEmpty);

    asked.clear();
    await job(model: 'other').run();
    expect(asked, hasLength(3));
  });

  test('an update asks only for the lines that changed', () async {
    await job().run();
    translation(['Speaker 1: One', 'Speaker 2: Changed', 'Speaker 1: Three']);
    final before = voiceOverPassages(library, recording, 'en');
    expect(
      voiceOverIsOld(before, readVoiceOver(library, recording, 'en')),
      isTrue,
    );

    asked.clear();
    await job(keepUnchanged: true).run();
    expect(asked, [('Puck', 'Changed')]);
    final spoken = readVoiceOver(library, recording, 'en');
    expect(voiceOverIsOld(before, spoken), isFalse);
    final track = Int16List.sublistView(
      library.voiceOverFile(recording, 'en').readAsBytesSync(),
    );
    expect(track[(8.5 * speechRate).round()], 5000);

    updateMeta(library, recording, (m) => m.copyWith(voices: {'1': 'Leda'}));
    asked.clear();
    await job(keepUnchanged: true).run();
    expect(asked, [('Leda', 'One'), ('Leda', 'Three')]);
  });

  test('a voice-over that runs late is moved without requests', () async {
    answer = (text) =>
        text == 'One' ? _reply(List.filled(speechRate * 5, 5000)) : null;
    await job().run();
    final info = library.voiceOverInfoFile(recording, 'en');
    final json = jsonDecode(info.readAsStringSync()) as Map;
    final passages = json['passages'] as List;
    expect(voiceOverIsLate(readVoiceOver(library, recording, 'en')!), isFalse);

    library
        .voiceOverFile(recording, 'en')
        .writeAsBytesSync(
          Int16List.fromList(List.filled(speechRate * 30, 5000)).buffer
              .asUint8List(),
        );
    (passages[0] as Map)
      ..['length'] = 6.0
      ..['speed'] = 1.0;
    (passages[1] as Map)['at'] = 6.1;
    info.writeAsStringSync(jsonEncode(json));
    expect(voiceOverIsLate(readVoiceOver(library, recording, 'en')!), isTrue);

    asked.clear();
    await job(keepUnchanged: true).run();
    expect(asked, isEmpty);
    final moved = readVoiceOver(library, recording, 'en')!;
    expect(voiceOverIsLate(moved), isFalse);
    expect(moved[0].speed, greaterThan(1.2));
    expect(moved[1].at - moved[1].start, lessThan(1.1));
  });

  test('the request limit is waited out', () async {
    var limited = false;
    answer = (text) {
      if (limited || text != 'Two') return null;
      limited = true;
      return http.Response(
        '{"error": {"message": "Please retry in 0.2s or upgrade"}}',
        429,
      );
    };
    final j = job();
    final statuses = <String>{};
    j.addListener(() {
      statuses.add(j.status);
      expect(j.isLimited, j.status.startsWith('Waiting for the request limit'));
    });
    await j.run();

    expect(j.state, JobState.done);
    expect(statuses, contains('Waiting for the request limit (0:00 of 0:06)'));
  });

  test('the wait is the one the API asks for', () {
    Duration wait(String asked) => limitWait('Quota reached. $asked');
    expect(wait('Please retry in 7s.'), const Duration(seconds: 8));
    expect(wait('Please retry in 12.4s.'), const Duration(seconds: 14));
    expect(wait('Please retry in 500ms.'), const Duration(seconds: 2));
    expect(
      wait('Please retry in 23h1m2s.'),
      const Duration(hours: 23, minutes: 1, seconds: 3),
    );
    expect(wait(''), const Duration(seconds: 15));
  });

  test('the daily limit is known from the API answer', () {
    expect(dailyLimitIn(_daily), 100);
    expect(dailyLimitIn('(limit: 10,000 requests per day)'), 10000);
    expect(dailyLimitIn('(limit: 10 requests per minute)'), isNull);
    expect(dailyLimitIn('Quota reached'), isNull);
  });

  test('the daily limit stops the job and says what is saved', () async {
    var limited = true;
    answer = (text) => limited && text == 'Three' ? _dailyReply : null;
    final j = job();
    await j.run();

    expect(j.state, JobState.failed);
    expect(
      j.error,
      matches(
        r'^Daily limit of 100 requests reached\. 2 of 3 passages are saved\. '
        r'Continue after \d\d:\d\d on \d+ \w{3}( \d{4})?\.$',
      ),
    );
    final passages = voiceOverPassages(library, recording, 'en');
    final saved = savedSpeech(library, recording, 'en', passages)!;
    expect(saved.model, 'm-tts');
    expect(saved.said, {('Kore', 'One'), ('Puck', 'Two')});
    expect(savedSpeech(library, recording, 'en', [passages.last]), isNull);

    limited = false;
    asked.clear();
    final next = job();
    await next.run();
    expect(next.state, JobState.done);
    expect(asked, [('Kore', 'Three')]);
    expect(savedSpeech(library, recording, 'en', passages), isNull);
  });

  test('the daily limit is reported when reached and when passed', () async {
    final limits = <int?>[];
    answer = (text) => text == 'Three' ? _dailyReply : null;
    await job(onDailyLimit: limits.add).run();
    expect(limits, [100]);

    limits.clear();
    answer = (_) => null;
    deleteVoiceOver(library, recording, 'en');
    await job(dailyLimit: 3, onDailyLimit: limits.add).run();
    expect(limits, isEmpty);
    await job(dailyLimit: 2, onDailyLimit: limits.add).run();
    expect(limits, [null]);
  });

  test('a passage said twice is asked for once', () {
    translation(['Speaker 1: One', 'Speaker 2: Two', 'Speaker 1: One']);
    final passages = voiceOverPassages(library, recording, 'en');
    expect(passages, hasLength(3));
    expect(passagesToSpeak(passages, {}), hasLength(2));
    expect(passagesToSpeak(passages, {('Kore', 'One')}), hasLength(1));
  });

  test('the cost has days only above the known limit', () {
    expect(requestsText(1, null), '1 request.');
    expect(requestsText(140, null), '140 requests.');
    expect(requestsText(100, 100), '100 requests.');
    expect(
      requestsText(201, 100),
      '201 requests. Your limit was 100 a day, so this may take 3 days.',
    );
  });

  test('a daily limit with nothing saved says when to try again', () async {
    answer = (_) => _dailyReply;
    final j = job();
    await j.run();
    expect(
      j.error,
      startsWith('Daily limit of 100 requests reached. Try again after '),
    );
  });

  test('cancelling stops the wait for the request limit', () async {
    answer = (_) =>
        http.Response('{"error": {"message": "Please retry in 60s"}}', 429);
    final j = job();
    final done = j.run();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    j
      ..cancel()
      ..cancel();
    await done.timeout(const Duration(seconds: 5));

    expect(j.state, JobState.cancelled);
    expect(library.voiceOverLangs(recording), isEmpty);
  });

  test('data after the sound in a WAV file is not sound', () {
    expect(wavSamples(_wav([1, -2, 3], after: List.filled(40, 77))), [
      1,
      -2,
      3,
    ]);
    expect(wavSamples(Uint8List.fromList([1, 0, 2, 0])), [1, 2]);
  });

  test('deleting a voice-over removes its files', () async {
    await job().run();
    deleteVoiceOver(library, recording, 'en');
    expect(
      [
        for (final f in library.sidecarDir(recording).listSync())
          p.basename(f.path),
      ],
      ['translation.srt'],
    );
  });
}
