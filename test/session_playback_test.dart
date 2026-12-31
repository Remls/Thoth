import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/ai/text_jobs.dart';
import 'package:thoth/ai/text_provider.dart';
import 'package:thoth/editing/trim.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  late Directory root;
  late Library library;
  late FakePlayback playback;
  late FakeMediaTools media;
  late Session session;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('session_playback_test');
    library = Library(root);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    playback = FakePlayback();
    media = FakeMediaTools();
    session = Session(
      library,
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      media,
      player: playback,
    );
  });

  tearDown(() => root.deleteSync(recursive: true));

  Recording recording(String rel) => library.describe(
    File(p.join(root.path, rel))
      ..createSync(recursive: true)
      ..writeAsStringSync('audio'),
  );

  test('opening a recording loads it with its name and folder', () async {
    await session.setSpeed(1.5);
    await session.open(
      recording('talks/intro.mp3'),
      position: const Duration(seconds: 7),
    );
    expect(playback.loaded!.path, endsWith('talks/intro.mp3'));
    expect(playback.label, (
      id: 'talks/intro.mp3',
      title: 'intro',
      album: 'talks',
    ));
    expect(playback.position, const Duration(seconds: 7));
    expect(playback.speed, 1.5);

    await session.open(recording('loose.mp3'));
    expect(playback.label!.album, isNull);
  });

  test('skipping stays within the recording', () async {
    await session.open(
      recording('a.mp3'),
      position: const Duration(seconds: 5),
    );
    Duration after(int seconds, {int? length}) {
      playback.position = const Duration(seconds: 5);
      playback.duration = length == null ? null : Duration(seconds: length);
      session.seekBy(Duration(seconds: seconds));
      return playback.position;
    }

    expect(after(10, length: 60), const Duration(seconds: 15));
    expect(after(10, length: 12), const Duration(seconds: 12));
    expect(after(-10, length: 60), Duration.zero);
    expect(after(10), const Duration(seconds: 15));
  });

  test('knows where playback last jumped to', () async {
    await session.open(recording('a.mp3'));
    Future<double> landedAfter(int ms) async {
      playback.seek(Duration(milliseconds: ms));
      await pumpEventQueue();
      return session.landedAt;
    }

    expect(await landedAfter(5000), 5);
    expect(await landedAfter(5600), 5);
    expect(await landedAfter(5500), 5);
    expect(await landedAfter(9000), 9);
    expect(await landedAfter(8000), 8);
  });

  test('a recording left before it fails to load reports nothing', () async {
    final hold = playback.loadHold = Completer<void>();
    playback.failFor = 'a.mp3';
    final first = session.open(recording('a.mp3'));
    await pumpEventQueue();
    playback.loadHold = null;
    await session.open(recording('b.mp3'));
    hold.complete();
    await first;
    expect(session.recording!.name, 'b');
    expect(session.loadError, isNull);
  });

  group('a recording that needs converting', () {
    late Completer<void> hold;

    setUp(() {
      hold = media.convertHold = Completer<void>();
      media.streamsByName['old.wma'] = (
        format: 'asf',
        audio: 'wmav2',
        video: null,
      );
    });

    test('opens before it is converted, with the last one unloaded', () async {
      await session.open(recording('a.mp3'));
      await playback.play();
      await session.open(recording('old.wma'));

      expect(session.recording!.relPath, 'old.wma');
      expect(session.preparing, isTrue);
      expect(session.playable, isFalse);
      expect(playback.loaded, isNull);
      expect(playback.playing, isFalse);

      hold.complete();
      await pumpEventQueue();
      expect(session.playable, isTrue);
      expect(playback.label!.id, 'old.wma');
    });

    test('starts where it was moved to meanwhile, without playing', () async {
      await session.open(
        recording('old.wma'),
        position: const Duration(seconds: 3),
      );
      expect(session.position, const Duration(seconds: 3));
      session.seekAndPlay(9);
      expect(session.position, const Duration(seconds: 9));

      hold.complete();
      await pumpEventQueue();
      expect(playback.position, const Duration(seconds: 9));
      expect(playback.playing, isFalse);
    });

    test('does not load over a recording opened meanwhile', () async {
      await session.open(recording('old.wma'));
      await session.open(recording('a.mp3'));
      expect(session.playable, isTrue);

      hold.complete();
      await pumpEventQueue();
      expect(playback.label!.id, 'a.mp3');
    });

    test('is converted once when opened again meanwhile', () async {
      final old = recording('old.wma');
      await session.open(old);
      await session.open(recording('a.mp3'));
      await session.open(old);
      expect(session.preparing, isTrue);

      hold.complete();
      await pumpEventQueue();
      expect(playback.label!.id, 'old.wma');
      expect(media.calls.where((c) => c.startsWith('convert')), hasLength(1));
    });
  });

  test(
    'the subtitle split choice holds for its language and recording',
    () async {
      final ja = session.languages['ja']!;
      final en = session.languages['en']!;
      await session.open(recording('a.mp3'));
      expect(session.subtitleSplitAt(ja), 30);

      session.subtitleSplit = (lang: 'ja', split: false);
      expect(session.subtitleSplitAt(ja), isNull);
      expect(session.subtitleSplitAt(en), 80);

      session.subtitleSplit = (lang: 'en', split: false);
      expect(session.subtitleSplitAt(ja), 30);

      await session.open(recording('b.mp3'));
      expect(session.subtitleSplit, isNull);
      session.subtitleSplit = (lang: 'ja', split: false);
      await session.close();
      expect(session.subtitleSplit, isNull);
    },
  );

  test('suggests track names for unnamed speakers', () async {
    final rec = recording('call.m4a');
    library.sidecarFile(rec.file, Sidecar.transcriptSrt)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '1\n00:00:00,000 --> 00:00:10,000\nSpeaker 1: hi\n\n'
        '2\n00:00:10,000 --> 00:00:20,000\nSpeaker 2: hello\n',
      );
    updateMeta(
      library,
      rec.file,
      (m) => m.copyWith(
        tracks: const [
          Track(name: '1-alice', speech: [(start: 0, end: 10)]),
          Track(name: '2-bob', speech: [(start: 10, end: 20)]),
        ],
      ),
    );
    await session.open(rec);
    expect(session.suggestedNames, {'1': 'alice', '2': 'bob'});

    session.edit((e) => e.setSpeakerName('2', 'Host'));
    expect(session.suggestedNames, {'1': 'alice'});
    session.edit((e) => e.setSpeakerNames(session.suggestedNames));
    expect(session.speakerNames, {'1': 'alice', '2': 'Host'});
    expect(session.suggestedNames, isEmpty);
  });

  test('a file that cannot be played sets the load error', () async {
    playback.failWith = 'Unsupported file';
    await session.open(recording('bad.mp3'));
    expect(session.loadError, 'Unsupported file');
  });

  test('reaching the end pauses at the start', () async {
    await session.open(recording('a.mp3'));
    await playback.play();
    playback.position = const Duration(seconds: 30);
    playback.finish();
    await pumpEventQueue();
    expect(playback.playing, isFalse);
    expect(playback.position, Duration.zero);
  });

  test('skipping stays within the recording', () async {
    await session.open(recording('a.mp3'));
    playback.duration = const Duration(seconds: 20);
    playback.position = const Duration(seconds: 15);
    session.seekBy(const Duration(seconds: 10));
    expect(playback.position, const Duration(seconds: 20));
    session.seekBy(const Duration(seconds: -30));
    expect(playback.position, Duration.zero);
  });

  test('a running translation is shown again and not started twice', () async {
    await session.settings.setKey(.gemini, 'key');
    await session.settings.setModel(.gemini, 'model');
    final r = recording('a.mp3');
    library.sidecarFile(r.file, Sidecar.transcriptSrt)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('1\n00:00:00,000 --> 00:00:01,000\nhi\n');
    await http.runWithClient(() async {
      expect(session.startTranslation(r, 'ja'), isNull);
      final job = session.jobFor(JobKind.translate, r.relPath, lang: 'ja')!;
      expect(job.state, JobState.running);
      expect(session.startTranslation(r, 'ja'), isNull);
      expect(
        session.jobFor(JobKind.translate, r.relPath, lang: 'ja'),
        same(job),
      );
      await session.open(library.describe(r.file));
      expect(session.translationLang, 'ja');
      expect(session.runningLangs(JobKind.translate, r.relPath), {'ja'});
      job.cancel();
    }, () => MockClient((_) => Completer<http.Response>().future));
  });

  group('text written while the library is open', () {
    const srt = '1\n00:00:00,000 --> 00:00:01,000\nhi\n';

    void write(File file) => file
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(srt);

    /// Runs a job on the open recording, calling [during] while it runs.
    Future<void> runJob(void Function() during) async {
      final job = session.startTrim(
        session.recording!,
        TrimRange(0, 1, 10),
        'part',
      );
      during();
      while (job.state == JobState.running) {
        await pumpEventQueue();
      }
      await pumpEventQueue();
    }

    test('shows when a recording scanned before it is opened', () async {
      final scanned = recording('a.mp3');
      write(library.sidecarFile(scanned.file, Sidecar.transcriptSrt));
      write(library.translationFile(scanned.file, 'en'));
      write(library.summaryFile(scanned.file, 'en'));
      await session.open(scanned);
      expect(session.recording!.hasTranscript, isTrue);
      expect(session.recording!.translations, ['en']);
      expect(session.recording!.summaries, ['en']);
    });

    test('is shown in its language when the one shown has none', () async {
      final r = recording('a.mp3');
      await session.open(r);
      expect(session.translationLang, 'en');
      await runJob(() {
        write(library.translationFile(r.file, 'ja'));
        write(library.summaryFile(r.file, 'ja'));
      });
      expect(session.translationLang, 'ja');
      expect(session.translatedCues, hasLength(1));
      expect(session.summaryLang, 'ja');
      expect(session.summary, isNotNull);
    });

    test('leaves the language shown when it has text', () async {
      final r = recording('a.mp3');
      write(library.translationFile(r.file, 'en'));
      write(library.summaryFile(r.file, 'en'));
      await session.open(r);
      await runJob(() {
        write(library.translationFile(r.file, 'ja'));
        write(library.summaryFile(r.file, 'ja'));
      });
      expect(session.translationLang, 'en');
      expect(session.summaryLang, 'en');
    });

    test('leaves a language chosen when a job adds nothing', () async {
      final r = recording('a.mp3');
      write(library.translationFile(r.file, 'en'));
      await session.open(r);
      session.showTranslation('ja');
      await runJob(() {});
      expect(session.translationLang, 'ja');
    });
  });

  test('a folder summary that cannot transcribe does not start', () async {
    final settings = session.settings;
    await settings.setKey(.anthropic, 'key');
    await settings.setModel(.anthropic, 'model');
    await settings.setTextProvider(TextProvider.anthropic);
    final r = recording('talks/a.mp3');
    final folder = r.file.parent;
    String? start(String lang, [TranscriptionProvider? provider]) =>
        session.startFolderSummary(
          folder,
          FolderSummaryMode.flat,
          lang,
          provider: provider,
        );
    await http.runWithClient(() async {
      expect(start('dv'), session.untranscribable('dv'));
      expect(start('dv'), contains('no local model for Dhivehi'));
      expect(
        start('en', TranscriptionProvider.gemini),
        TextProvider.gemini.noKey,
      );
      expect(session.folderBusy(folder), isFalse);
      library.sidecarFile(r.file, Sidecar.transcriptSrt)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('');
      expect(start('dv'), isNull);
      session
          .jobFor(folderJobKind(FolderSummaryMode.flat), folder.path)
          ?.cancel();
    }, () => MockClient((_) => Completer<http.Response>().future));
  });

  test('jobs that overlap a running folder summary are refused', () async {
    await session.settings.setKey(.gemini, 'key');
    await session.settings.setModel(.gemini, 'model');
    final r = recording('talks/a.mp3');
    final folder = r.file.parent;
    await http.runWithClient(() async {
      expect(
        session.startFolderSummary(folder, FolderSummaryMode.flat, 'en'),
        isNull,
      );
      expect(
        session.startFolderSummary(
          folder,
          FolderSummaryMode.hierarchical,
          'en',
        ),
        Session.busyMessage,
      );
      expect(session.startTranscription(r, 'en'), Session.busyMessage);
      expect(session.startTranslation(r, 'ja'), Session.busyMessage);
      for (final mode in FolderSummaryMode.values) {
        session.jobFor(folderJobKind(mode), folder.path)?.cancel();
      }
    }, () => MockClient((_) => Completer<http.Response>().future));
  });

  test(
    'deleting a transcript, translation or summary removes its files',
    () async {
      final r = recording('talk.mp3');
      final dir = library.sidecarDir(r.file)..createSync();
      const srt = '1\n00:00:01,000 --> 00:00:02,000\nhello\n';
      for (final name in [
        'transcript.srt',
        'transcript.txt',
        'furigana.srt',
        'translation.srt',
        'translation.ja.srt',
        'furigana.ja.srt',
        'summary.ja.md',
      ]) {
        File(p.join(dir.path, name)).writeAsStringSync(srt);
      }
      File(p.join(dir.path, 'metadata.json')).writeAsStringSync(
        '{"lang": "ja", "speakerNames": {"1": "Host"}, '
        '"speakerOverrides": {"0:0": "2"}, '
        '"nameSuggestions": {"2": {"name": "Guest"}}, "nameHintHidden": true}',
      );
      await session.open(library.describe(r.file));
      session.showTranslation('ja');

      session.deleteOutput(JobKind.translate, lang: 'ja');
      expect(session.recording!.translations, ['en']);
      expect(session.translatedCues, isEmpty);
      expect(File(p.join(dir.path, 'furigana.ja.srt')).existsSync(), isFalse);

      session.deleteOutput(JobKind.summary, lang: 'ja');
      expect(session.recording!.summaries, isEmpty);

      session.deleteOutput(JobKind.transcribe);
      expect(session.recording!.hasTranscript, isFalse);
      expect(session.cues, isEmpty);
      expect([for (final f in dir.listSync()) p.basename(f.path)]..sort(), [
        'metadata.json',
        'translation.srt',
      ]);
      expect(readMeta(library, r.file).speakerNames, {'1': 'Host'});
      expect(readMeta(library, r.file).speakerOverrides, isEmpty);
      expect(readMeta(library, r.file).nameSuggestions, isEmpty);
      expect(readMeta(library, r.file).nameHintHidden, isTrue);
      expect(session.recording!.lang, 'ja');
    },
  );
}
