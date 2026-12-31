import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/editing/save_trim_screen.dart';
import 'package:thoth/editing/trim.dart';
import 'package:thoth/editing/trim_job.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/on_screen_text/ignored_area.dart';
import 'package:thoth/on_screen_text/screen_text.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/subtitles/srt.dart';
import 'package:thoth/ui/notice.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  late Directory root;
  late Library library;
  late FakeMediaTools media;

  File touch(String rel, [String content = 'x']) =>
      File(p.joinAll([root.path, ...rel.split('/')]))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);

  Set<String> names() => {
    for (final e in Directory(p.join(root.path, 'set')).listSync())
      p.basename(e.path),
  };

  setUp(() {
    root = Directory.systemTemp.createTempSync('trim_job_test');
    library = Library(root);
    media = FakeMediaTools();
  });

  tearDown(() => root.deleteSync(recursive: true));

  Recording talk({String name = 'talk.mp3'}) {
    final file = touch('set/$name', '0123456789abcdefghij');
    const srt =
        '1\n00:00:01,000 --> 00:00:03,000\nSpeaker 1: before\n\n'
        '2\n00:00:04,000 --> 00:00:08,000\nSpeaker 1: across\n\n'
        '3\n00:00:09,000 --> 00:00:11,000\nSpeaker 2: inside\n\n'
        '4\n00:00:14,000 --> 00:00:18,000\nSpeaker 2: end\n';
    touch('set/.talk/transcript.srt', srt);
    touch('set/.talk/furigana.srt', srt);
    touch('set/.talk/translation.srt', srt);
    touch('set/.talk/translation.ko.srt', srt);
    touch('set/.talk/summary.md', 'old');
    touch('set/.talk/notes/in.jpg', 'picture');
    touch(
      'set/.talk/metadata.json',
      '{"lang": "ja", "context": "about", "speakerNames": {"2": "Guest"}, '
          '"notes": [{"id": "a", "time": 2, "text": "early"}, '
          '{"id": "b", "time": 10, "text": "kept", "image": "in.jpg"}], '
          '"tracks": [{"name": "one", "speech": [[0, 6], [12, 20]]}], '
          '"importedAt": "2025-03-01T05:00:00Z", '
          '"importedFrom": "https://example.com/v", '
          '"originalTitle": "Harbour talk", "description": "One.\\nTwo."}',
    );
    return library.describe(file);
  }

  final range = TrimRange(5000, 15000, 20000);

  TrimJob job(Recording recording, String name) => TrimJob(
    library: library,
    recording: recording,
    range: range,
    outputStem: name,
    media: media,
  );

  test('saves the part with what it carries and leaves the original', () async {
    final recording = talk();
    final j = job(recording, 'part');
    await j.run();

    expect(j.state, JobState.done, reason: j.error);
    expect(names(), {'talk.mp3', '.talk', 'part.mp3', '.part'});
    expect(recording.file.readAsStringSync(), '0123456789abcdefghij');
    final result = j.result!;
    expect(result.readAsStringSync(), '56789abcde');

    for (final file in [
      library.sidecarFile(result, Sidecar.transcriptSrt),
      library.sidecarFile(result, Sidecar.furigana),
      library.translationFile(result, 'en'),
      library.translationFile(result, 'ko'),
    ]) {
      final cues = parseSrt(file.readAsStringSync());
      expect(cues.map((c) => (c.start, c.end)), [(0, 3), (4, 6), (9, 10)]);
      expect(cues.map((c) => c.items.single.text), ['across', 'inside', 'end']);
    }
    expect(library.summaryLangs(result), isEmpty);
    final meta = readMeta(library, result);
    expect(meta.lang, 'ja');
    expect(meta.context, 'about');
    expect(meta.speakerNames, {'2': 'Guest'});
    expect(meta.notes.map((n) => (n.text, n.time)), [('kept', 5)]);
    expect(meta.tracks.single.speech, [
      (start: 0.0, end: 1.0),
      (start: 7.0, end: 10.0),
    ]);
    expect(meta.importedAt, DateTime.utc(2025, 3, 1, 5));
    expect(meta.importedFrom, 'https://example.com/v');
    expect(meta.originalTitle, 'Harbour talk');
    expect(meta.description, 'One.\nTwo.');
    for (final name in ['.talk', '.part']) {
      final image = File(p.join(root.path, 'set', name, 'notes', 'in.jpg'));
      expect(image.readAsStringSync(), 'picture');
    }
  });

  test('a video is saved as MP4 with its picture', () async {
    final j = job(talk(name: 'talk.mkv'), 'part');
    await j.run();
    expect(p.basename(j.result!.path), 'part.mp4');
    expect(media.calls.last, 'trim talk.mkv 5.0 10.0 picture');
  });

  test('a taken name fails and changes nothing', () async {
    final j = job(talk(), 'talk');
    await j.run();
    expect(j.state, JobState.failed);
    expect(names(), {'talk.mp3', '.talk'});
  });

  testWidgets('the page names the part, describes it and saves it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final recording = talk();
    touch('set/taken.mp3');
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final session = Session(
      library,
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      media,
      player: FakePlayback(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SaveTrimScreen(
          session: session,
          recording: recording,
          range: range,
          onChanged: () {},
        ),
      ),
    );

    expect(find.text('0:05.0 to 0:15.0 (0:10.0)'), findsOneWidget);
    expect(find.text('talk (trimmed)'), findsOneWidget);
    for (final text in [
      'Saves 0:10.0 of "talk"',
      'and your 1 note are cut to match.',
      'The summary is not carried over.',
      'The original stays as it is.',
    ]) {
      expect(find.textContaining(text, findRichText: true), findsOneWidget);
    }

    await tester.tap(find.text('Move original to trash'));
    await tester.pump();
    expect(
      find.textContaining(
        'The original moves to the trash',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('The original stays', findRichText: true),
      findsNothing,
    );

    FilledButton button() => tester.widget(find.byType(FilledButton));
    expect(button().onPressed, isNotNull);
    await tester.enterText(find.byType(TextField), 'taken');
    await tester.pump();
    expect(button().onPressed, isNull);

    await tester.pumpWidget(
      MaterialApp(
        home: SaveTrimScreen(
          key: UniqueKey(),
          session: session,
          recording: recording,
          range: TrimRange.whole(20),
          onChanged: () {},
        ),
      ),
    );
    expect(find.textContaining('Pick a part shorter'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('the switch opens the part, trashes the original and undoes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(appNotices.dismiss);
    final recording = talk();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final session = Session(
      library,
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      media,
      player: FakePlayback(),
    );
    await session.open(recording);
    final popped = <File?>[];
    var changes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => popped.add(
              await Navigator.push<File>(
                context,
                MaterialPageRoute(
                  builder: (_) => SaveTrimScreen(
                    session: session,
                    recording: recording,
                    range: range,
                    onChanged: () => changes++,
                  ),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move original to trash'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Trim'));
    await tester.pumpAndSettle();

    expect(p.basename(popped.single!.path), 'talk (trimmed).mp3');
    expect(session.recording?.relPath, 'set/talk (trimmed).mp3');
    expect(names(), {'talk (trimmed).mp3', '.talk (trimmed)'});
    expect(appNotices.current!.text, 'Moved talk to trash');

    appNotices.current!.action!.onPressed();
    expect(names(), containsAll(['talk.mp3', '.talk']));
    expect(changes, 1);
  });

  test('on-screen text is cut and moved with its translations', () async {
    final recording = talk(name: 'talk.mp4');
    writeScreenTexts(library, recording.file, const [
      ScreenText(id: 'a', start: 1, end: 4, text: 'gone'),
      ScreenText(
        id: 'b',
        start: 3,
        end: 7,
        text: 'cut',
        box: (left: 0.1, top: 0.2, width: 0.3, height: 0.1),
        translations: {'en': 'cut in English'},
      ),
      ScreenText(id: 'c', start: 14, end: 30, text: 'late'),
    ]);
    final j = job(recording, 'part');
    await j.run();
    expect(j.state, JobState.done, reason: j.error);
    final texts = readScreenTexts(library, j.result!);
    expect(texts.map((t) => (t.text, t.start, t.end)), [
      ('cut', 0, 2),
      ('late', 9, 10),
    ]);
    expect(texts.first.translations, {'en': 'cut in English'});
    expect(texts.first.box, isNotNull);
  });

  test('ignored areas are cut and moved', () async {
    final recording = talk(name: 'talk.mp4');
    const right = (left: 0.75, top: 0.0, width: 0.25, height: 1.0);
    const corner = (left: 0.0, top: 0.9, width: 0.2, height: 0.1);
    updateMeta(
      library,
      recording.file,
      (m) => m.copyWith(
        ignoredAreas: const [
          IgnoredArea(box: right),
          IgnoredArea(box: corner, span: (start: 3, end: 7)),
        ],
      ),
    );
    final j = job(recording, 'part');
    await j.run();
    expect(j.state, JobState.done, reason: j.error);
    expect(
      [
        for (final area in readMeta(library, j.result!).ignoredAreas)
          (area.box, area.span),
      ],
      [(right, null), (corner, (start: 0, end: 2))],
    );
  });
}
