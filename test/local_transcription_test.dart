import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/ai/text_provider.dart';
import 'package:thoth/importing/import_plan.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/transcription/gemini_transcription.dart';
import 'package:thoth/transcription/local_models.dart';
import 'package:thoth/transcription/local_transcription.dart';
import 'package:thoth/transcription/spoken_words.dart';
import 'package:thoth/transcription/tiny_asr.dart';
import 'package:thoth/transcription/transcription_job.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'languages_fixture.dart';
import 'settings_test.dart' show MemorySecretStore;

class _FakeRecognizer implements SpeechRecognizer {
  /// What it hears, by the second it is done with.
  var heard = <double, List<SpokenWord>>{};

  /// Holds [recognize] until [stop] is called.
  var hold = false;
  final _stopped = Completer<void>();
  final started = Completer<void>();
  late ({String model, String finder, String language, String context}) asked;

  @override
  Future<void> recognize(
    File audio, {
    required File model,
    required File finder,
    required String language,
    required String context,
    required OnHeard onHeard,
  }) async {
    asked = (
      model: model.readAsStringSync(),
      finder: finder.readAsStringSync(),
      language: language,
      context: context,
    );
    started.complete();
    heard.forEach((seconds, words) => onHeard(words, seconds));
    if (hold) await _stopped.future;
  }

  @override
  void stop() => _stopped.complete();
}

void main() {
  late Directory root;
  late Directory models;
  late Library library;
  late File file;
  late FakeMediaTools media;
  late _FakeRecognizer recognizer;

  final modelGz = gzip.encode('model'.codeUnits);
  final finderGz = gzip.encode('finder'.codeUnits);
  final model = LocalModel(
    'ja',
    'Japanese',
    const {'ja'},
    bytes: modelGz.length,
    sha256: '${sha256.convert(modelGz)}',
  );
  final finder = ModelFile(
    'finder.onnx',
    bytes: finderGz.length,
    sha256: '${sha256.convert(finderGz)}',
  );

  setUp(() {
    root = Directory.systemTemp.createTempSync('local_transcription_test');
    models = Directory.systemTemp.createTempSync('models');
    library = Library(root);
    file = File(p.join(root.path, 'set', 'talk.mp3'))
      ..createSync(recursive: true);
    media = FakeMediaTools();
    recognizer = _FakeRecognizer()
      ..heard = {
        1: const [SpokenWord('one', 0, 0.5)],
        9: const [SpokenWord('two.', 0.5, 1), SpokenWord('three', 4, 6)],
      };
  });
  tearDown(() {
    root.deleteSync(recursive: true);
    models.deleteSync(recursive: true);
  });

  LocalModelStore store([http.Client Function()? client]) => LocalModelStore(
    dir: models,
    client:
        client ??
        () => MockClient(
          (request) async => http.Response.bytes(
            request.url.path.contains('finder') ? finderGz : modelGz,
            200,
          ),
        ),
    models: [model],
    finder: finder,
  );

  TranscriptionJob job(LocalModelStore store) => TranscriptionJob(
    library: library,
    recording: library.describe(file),
    language: shipped('ja'),
    transcriber: LocalTranscriber(
      store,
      model,
      media: media,
      recognizer: () => recognizer,
    ),
  );

  String sidecar(Sidecar key) =>
      library.sidecarFile(file, key).readAsStringSync();

  List<String> files() =>
      [for (final f in library.sidecarDir(file).listSync()) p.basename(f.path)]
        ..sort();

  test('downloads the model, then writes the transcript', () async {
    library.writeContext(file, 'Names');
    library.sidecarFile(file, Sidecar.furigana).writeAsStringSync('old');
    final statuses = <String>{};
    final j = job(store());
    j.addListener(() => statuses.add(j.status));
    await j.run();

    expect(j.state, JobState.done, reason: j.error);
    expect(
      sidecar(Sidecar.transcriptSrt),
      '1\n00:00:00,000 --> 00:00:01,000\none two.\n\n'
      '2\n00:00:04,000 --> 00:00:06,000\nthree\n',
    );
    expect(files(), ['metadata.json', 'transcript.srt', 'transcript.txt']);
    expect(readMeta(library, file).lang, 'ja');
    expect(j.output.toString(), 'one two. three');
    expect(recognizer.asked, (
      model: 'model',
      finder: 'finder',
      language: 'ja',
      context: 'Names',
    ));
    expect(statuses, contains(startsWith('Downloading the model (0 of')));
    expect(statuses, contains('Transcribing on this device (0:01 of 0:10)'));
  });

  test('a recording without speech fails and leaves nothing', () async {
    recognizer.heard = {};
    final j = job(store());
    await j.run();
    expect(j.error, 'no speech found');
    expect(library.sidecarDir(file).existsSync(), isFalse);
  });

  test(
    'cancelling stops the recognizer and keeps the old transcript',
    () async {
      library.sidecarDir(file).createSync(recursive: true);
      library.sidecarFile(file, Sidecar.transcriptSrt).writeAsStringSync('old');
      recognizer.hold = true;
      final j = job(store());
      final done = j.run();
      await recognizer.started.future;
      j.cancel();
      await done;
      expect(j.state, JobState.cancelled);
      expect(files(), ['transcript.srt']);
      expect(sidecar(Sidecar.transcriptSrt), 'old');
    },
  );

  test('cancelling leaves a download started elsewhere running', () async {
    final answer = Completer<http.Response>();
    final models = store(
      () => MockClient(
        (request) async => request.url.path.contains('finder')
            ? http.Response.bytes(finderGz, 200)
            : answer.future,
      ),
    );
    final download = models.download(model);
    final j = job(models);
    final done = j.run();
    await pumpEventQueue();
    j.cancel();
    await done;
    expect(j.state, JobState.cancelled);
    answer.complete(http.Response.bytes(modelGz, 200));
    expect(await download, isTrue);
  });

  group('a session', () {
    late Session session;
    late Settings settings;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      settings = await Settings.load(prefs, MemorySecretStore());
      session = Session(
        library,
        prefs,
        settings,
        media,
        player: FakePlayback(),
        localModels: store(),
      );
    });

    test('uses the local model only when chosen, where there is one', () async {
      await settings.setTranscriptionProvider(TranscriptionProvider.gemini);
      expect(session.transcriberFor('ja'), (null, TextProvider.gemini.noKey));
      await settings.setTranscriptionProvider(TranscriptionProvider.local);
      expect(session.transcriberFor('ja').$1, isA<LocalTranscriber>());
      expect(session.transcriberFor('dv'), (null, TextProvider.gemini.noKey));
      await settings.setKey(.gemini, 'key');
      expect(session.transcriberFor('dv').$1, isA<GeminiTranscriber>());
    });

    test('what is chosen for a transcription goes before Settings', () async {
      expect(
        session.transcriberFor('ja', TranscriptionProvider.local).$1,
        isA<LocalTranscriber>(),
      );
      await settings.setTranscriptionProvider(TranscriptionProvider.local);
      await settings.setKey(.gemini, 'key');
      expect(
        session.transcriberFor('ja', TranscriptionProvider.gemini).$1,
        isA<GeminiTranscriber>(),
      );
      const plan = ImportPlan(transcribe: true, lang: 'ja');
      await settings.setKey(.gemini, '');
      expect(
        session
            .settledPlan(
              plan.copyWith(transcribeWith: () => TranscriptionProvider.gemini),
            )
            .transcribe,
        isFalse,
      );
    });

    test('an import transcribes without a Gemini key where it can', () async {
      await settings.setTranscriptionProvider(TranscriptionProvider.local);
      const plan = ImportPlan(transcribe: true, lang: 'ja');
      expect(session.settledPlan(plan).transcribe, isTrue);
      expect(
        session.settledPlan(plan.copyWith(lang: 'dv')).transcribe,
        isFalse,
      );
    });
  });
}
