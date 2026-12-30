import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/ai/prompts.dart';
import 'package:thoth/ai/text_generator.dart';
import 'package:thoth/ai/text_provider.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/speakers/speaker_names.dart';
import 'package:thoth/subtitles/srt.dart';

const _srt =
    '1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: Morning, Sam.\n\n'
    '2\n00:00:04,500 --> 00:00:06,000\nSpeaker 2: Hi.\nplain\n\n'
    '3\n00:01:05,000 --> 00:01:07,000\nSpeaker 3: Budget first.\n';

const _gemini = TextGenerator(
  provider: TextProvider.gemini,
  apiKey: 'key',
  model: 'model-x',
);

http.Response _geminiText(String text) => http.Response.bytes(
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

void main() {
  late Directory root;
  late Library library;
  late File recording;

  setUp(() {
    root = Directory.systemTemp.createTempSync('speaker_names_test');
    library = Library(root);
    recording = File(p.join(root.path, 'a.mp3'))..writeAsStringSync('x');
    library.sidecarFile(recording, Sidecar.transcriptSrt)
      ..createSync(recursive: true)
      ..writeAsStringSync(_srt);
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('the prompt matches its fixture', () {
    expect(
      speakerNamesPrompt,
      File('test/fixtures/speaker_names_prompt.txt').readAsStringSync(),
    );
  });

  test('named speakers and moved lines are applied to the input', () {
    final meta = RecordingMeta(
      speakerNames: const {'1': 'Ana'},
      speakerOverrides: const {'2:0': '2'},
    );
    final cues = parseSrt(_srt);
    final names = namesWanted(cues, meta);
    expect(names, ['2']);
    expect(
      speakerNamesInput(cues, meta, names),
      'Speakers to name: Speaker 2\n'
      'Names already known:\n'
      '- Speaker 1: Ana\n'
      '\n'
      'Transcript:\n'
      '[0:01] Speaker 1: Morning, Sam.\n'
      '[0:04] Speaker 2: Hi.\n'
      '[0:04] plain\n'
      '[1:05] Speaker 2: Budget first.',
    );
  });

  test('a reply is read for the speakers asked about only', () {
    const reply = '''```json
{"speakers": [
  {"speaker": "Speaker 2", "name": "Sam", "confidence": "likely",
   "reason": "Greeted by name.", "time": "0:04"},
  {"speaker": 3, "name": "Lead", "confidence": "guess", "time": "1:02:05"},
  {"speaker": "1", "name": "Ana"},
  {"speaker": "4", "name": ""}
]}
```''';
    final names = parseSpeakerNames(reply, ['2', '3', '4'])!;
    expect(names.keys, ['2', '3']);
    expect(names['2']!.name, 'Sam');
    expect(names['2']!.confidence, Confidence.likely);
    expect(names['2']!.reason, 'Greeted by name.');
    expect(names['2']!.time, 4);
    expect(names['3']!.time, 3725);
    expect(parseSpeakerNames('{"speakers": []}', ['2']), isEmpty);
    expect(parseSpeakerNames('I cannot tell.', ['2']), isNull);
    expect(parseSpeakerNames('{"names": {}}', ['2']), isNull);
  });

  test('the job stores what the model suggests', () async {
    updateMeta(
      library,
      recording,
      (m) => m.copyWith(
        context: 'A weekly meeting',
        nameSuggestions: {
          '2': const NameSuggestion(name: 'Old'),
          '9': const NameSuggestion(name: 'Kept'),
        },
      ),
    );
    late String prompt;
    late String input;
    final job = SpeakerNamesJob(
      library: library,
      recording: recording,
      generator: _gemini,
      clientFactory: () => MockClient((req) async {
        final parts =
            (jsonDecode(req.body) as Map)['contents'][0]['parts'] as List;
        prompt = parts[0]['text'] as String;
        input = parts[1]['text'] as String;
        return _geminiText(
          '{"speakers": [{"speaker": "1", "name": "Ana", '
          '"confidence": "sure", "reason": "r", "time": "0:01"}]}',
        );
      }),
    );
    await job.run();

    expect(job.state, JobState.done);
    expect(prompt, contains('File name: "a"'));
    expect(prompt, contains('A weekly meeting'));
    expect(prompt, endsWith(speakerNamesPrompt));
    expect(
      input,
      startsWith('Speakers to name: Speaker 1, Speaker 2, Speaker 3'),
    );
    expect(job.found.keys, ['1']);
    final stored = readMeta(library, recording).nameSuggestions;
    expect(stored.keys, unorderedEquals(['1', '9']));
    expect(stored['1']!.time, 1);
  });

  test('a reply without names fails the job and stores nothing', () async {
    final job = SpeakerNamesJob(
      library: library,
      recording: recording,
      generator: _gemini,
      clientFactory: () =>
          MockClient((_) async => _geminiText('Nobody is named.')),
    );
    await job.run();

    expect(job.state, JobState.failed);
    expect(job.error, contains('without names: "Nobody is named."'));
    expect(readMeta(library, recording).nameSuggestions, isEmpty);
  });

  test('the job fails when every speaker has a name', () async {
    updateMeta(
      library,
      recording,
      (m) => m.copyWith(speakerNames: {'1': 'A', '2': 'B', '3': 'C'}),
    );
    var asked = false;
    final job = SpeakerNamesJob(
      library: library,
      recording: recording,
      generator: _gemini,
      clientFactory: () => MockClient((_) async {
        asked = true;
        return _geminiText('{}');
      }),
    );
    await job.run();

    expect(job.state, JobState.failed);
    expect(asked, isFalse);
  });
}
