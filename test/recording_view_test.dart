import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/library_search.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/recording/description_sheet.dart';
import 'package:thoth/recording/recording_view.dart';
import 'package:thoth/recording/summary_tab.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Session session;
  late RecordingView view;

  const srt =
      '1\n00:00:01,000 --> 00:00:02,000\nred boat\n\n'
      '2\n00:00:03,000 --> 00:00:04,000\nblue boat\n';

  Recording make(
    String name, {
    String? lang,
    List<String> translations = const [],
  }) {
    final file = File(p.join(root.path, 'talks', '$name.mp3'))
      ..createSync(recursive: true)
      ..writeAsStringSync('audio');
    final library = session.library;
    library.sidecarFile(file, Sidecar.transcriptSrt)
      ..createSync(recursive: true)
      ..writeAsStringSync(srt);
    updateMeta(library, file, (m) => m.copyWith(lang: lang));
    for (final code in translations) {
      library.translationFile(file, code).writeAsStringSync(srt);
    }
    return library.describe(file);
  }

  setUp(() async {
    root = Directory.systemTemp.createTempSync('recording_view_test');
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    session = Session(
      Library(root),
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      FakeMediaTools(),
      player: FakePlayback(),
    );
    view = RecordingView(session, onOpenSettings: () {});
  });

  tearDown(() {
    view.dispose();
    root.deleteSync(recursive: true);
  });

  test('selecting ends when the last line is let go', () {
    view
      ..toggleLine((2, 0))
      ..toggleLine((0, 1))
      ..toggleLine((0, 0));
    expect(view.selectedLines, [(0, 0), (0, 1), (2, 0)]);
    view.toggleLine((0, 1));
    expect(view.selectedLines, [(0, 0), (2, 0)]);
    view
      ..toggleLine((0, 0))
      ..toggleLine((2, 0));
    expect(view.selection, isNull);
  });

  test('the search moves around its matches and starts over', () async {
    final recording = make('a');
    await session.open(recording);
    expect(view.matchesOn(recording, .transcript), isEmpty);
    view.search
      ..open()
      ..onSubmitted('boat', 0);
    expect(view.matchesOn(recording, .transcript), hasLength(2));
    expect(view.search.current(2), 0);
    view.search.onSubmitted('boat', 2);
    expect(view.search.current(2), 1);
    view.search.step(1, 2);
    expect(view.search.current(2), 0);
    view.search.step(-1, 2);
    expect(view.search.current(2), 1);
    view.search.onSubmitted('red', 2);
    expect(view.search.current(1), 0);
    view.search.close();
    expect(view.highlightOn(recording, .transcript), isNull);
  });

  test('a library hit opens its recording on the tab and match', () async {
    final recording = make('a', lang: 'fr', translations: ['en']);
    final hit = LibraryHit(
      relPath: recording.relPath,
      lang: 'en',
      source: .translation,
      time: 3,
      cue: 1,
      item: 0,
      noteId: null,
      text: 'blue boat',
      start: 5,
      end: 9,
    );
    expect((await view.openHit(hit, 'boat'))?.relPath, recording.relPath);
    expect(session.recording?.relPath, recording.relPath);
    expect(view.tab, RecordingTab.translation);
    expect(view.search.current(2), 1);
    expect(view.subtitles.lang, 'en');
  });

  test('a draft lasts until another recording opens', () {
    final a = make('a');
    final b = make('b');
    view.editDraft(a, (draft) => draft.instructions = 'keep names');
    expect(view.draftOf(a).instructions, 'keep names');
    expect(view.draftOf(b).instructions, '');
    expect(view.draftOf(a).instructions, '');
  });

  test('new translations skip the languages already there', () {
    final recording = make('a', lang: 'fr', translations: ['en']);
    expect(view.takenLangs(recording, .translation), {'fr', 'en'});
    expect(
      view.newLang(recording, .translation),
      isNot(anyOf('fr', 'en', isNull)),
    );
    expect(view.suggestsEnglish(recording, 'ja'), isFalse);
    expect(view.suggestsEnglish(make('b', lang: 'fr'), 'ja'), isTrue);
    expect(view.suggestsEnglish(make('c', lang: 'fr'), 'en'), isFalse);
  });

  testWidgets('the Summary strip copies the whole summary', (tester) async {
    final copied = <Object?>[];
    const channel = MethodChannel('thoth/clipboard');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      copied.add(call.arguments);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final recording = make('a', lang: 'en');
    const summary = '## Overview\n\n- one\n  - two';
    session.library
        .summaryFile(recording.file, 'en')
        .writeAsStringSync('$summary\n');
    final described = session.library.describe(recording.file);
    await tester.runAsync(() => session.open(described));
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: SummaryTab(view, described))),
    );
    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    expect(copied, [
      {'text': summary, 'secret': false},
    ]);
  });

  testWidgets('the description can be copied and deleted', (tester) async {
    final copied = <Object?>[];
    const channel = MethodChannel('thoth/clipboard');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      copied.add(call.arguments);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final library = session.library;
    final file = make('a').file;
    updateMeta(library, file, (m) => m.copyWith(originalTitle: 'a'));
    expect(library.describe(file).hasDescription, isFalse);
    updateMeta(library, file, (m) => m.copyWith(originalTitle: 'Reef day'));
    expect(library.describe(file).hasDescription, isTrue);
    updateMeta(
      library,
      file,
      (m) => m.copyWith(context: 'Note', description: 'One.\n\nTwo.'),
    );
    await tester.runAsync(() => session.open(library.describe(file)));
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showDescriptionSheet(context, session, session.recording!),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Reef day'), findsOneWidget);
    expect(find.text('One.\n\nTwo.'), findsOneWidget);
    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    expect(copied, [
      {'text': 'Reef day\n\nOne.\n\nTwo.', 'secret': false},
    ]);

    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Reef day'), findsNothing);
    expect(session.recording!.hasDescription, isFalse);
    final meta = readMeta(library, file);
    expect((meta.originalTitle, meta.description), (null, ''));
    expect(meta.context, 'Note');
  });
}
