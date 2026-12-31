import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/library_search.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/on_screen_text/read_texts.dart';
import 'package:thoth/on_screen_text/area_picker.dart';
import 'package:thoth/on_screen_text/find_text_job.dart';
import 'package:thoth/on_screen_text/on_screen_text_icon.dart';
import 'package:thoth/on_screen_text/on_screen_text_sheet.dart';
import 'package:thoth/on_screen_text/ignored_area.dart';
import 'package:thoth/on_screen_text/screen_text.dart';
import 'package:thoth/on_screen_text/text_block.dart';
import 'package:thoth/on_screen_text/text_finder.dart';
import 'package:thoth/on_screen_text/text_tracker.dart';
import 'package:thoth/recording/recording_view.dart';
import 'package:thoth/recording/transcript_tab.dart';
import 'package:thoth/recording/translation_tab.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/ui/notice.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

/// Finds one text from 0 to 1 s, or none when not [any].
class _Finder implements TextFinder {
  bool any = true;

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
    onStill?.call(6);
    return [
      if (any)
        TextTrack(
          first: 0,
          last: 4,
          block: TextBlock(
            x: width / 2,
            y: height / 2,
            width: width / 2,
            height: 20,
            angle: 0,
            rows: 1,
            lineHeight: 20,
            score: 0.99,
          ),
          moments: const [0],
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
      for (var i = 0; i < (any ? 1 : 0); i++)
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

void main() {
  late Directory root;
  late Library library;
  late File video;
  late Session session;
  late RecordingView view;
  late _Finder finder;
  late FakeMediaTools media;
  late FakePlayback player;

  const sign = ScreenText(id: 'a', start: 3, end: 5, text: 'Harbour gate');
  const title = ScreenText(id: 'b', start: 20, end: 22, text: 'Part two');

  setUp(() async {
    root = Directory.systemTemp.createTempSync('on_screen_text_tab_test');
    library = Library(root);
    video = File(p.join(root.path, 'a.mp4'))..writeAsStringSync('x' * 200);
    finder = _Finder();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await Settings.load(prefs, MemorySecretStore());
    await settings.setKey(.gemini, 'key');
    await settings.setModel(.gemini, 'model-x');
    session = Session(
      library,
      prefs,
      settings,
      media = FakeMediaTools()
        ..stills = (fps, width, height) =>
            Uint8List(fps == null ? width * height * 3 : 0),
      player: player = FakePlayback(),
      textFinder: () => finder,
      httpClient: () => MockClient(
        (_) async => http.Response(
          'data: ${jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': '{"texts": [{"number": 1, "text": "Found"}]}'},
                  ],
                },
              },
            ],
          })}\n\n',
          200,
        ),
      ),
    );
    view = RecordingView(session, onOpenSettings: () {});
  });

  tearDown(() {
    appNotices.dismiss();
    view.dispose();
    root.deleteSync(recursive: true);
  });

  void transcribe() => library.sidecarFile(video, Sidecar.transcriptSrt)
    ..createSync(recursive: true)
    ..writeAsStringSync('1\n00:00:01,000 --> 00:00:08,000\nred boat\n');

  Future<void> show(WidgetTester tester, {bool translation = false}) async {
    await tester.runAsync(() => session.open(library.describe(video)));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: Listenable.merge([session, view]),
            builder: (_, _) => translation
                ? TranslationTab(view, session.recording!)
                : TranscriptTab(view, session.recording!),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> finish(
    WidgetTester tester, [
    JobKind kind = JobKind.screenText,
    String? lang,
  ]) async {
    final job = session.jobFor(kind, 'a.mp4', lang: lang)!;
    for (var i = 0; i < 400 && job.state == JobState.running; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(job.state, JobState.done, reason: job.error);
    await tester.pumpAndSettle();
  }

  testWidgets('a video without a transcript offers to find its text', (
    tester,
  ) async {
    await show(tester);
    await tester.runAsync(() async {
      await tester.tap(find.text('Auto-detect on-screen text'));
    });
    await finish(tester);
    expect(find.text('Found'), findsOneWidget);
    expect(find.text('On screen at 0:00'), findsOneWidget);
    expect(find.text('No transcript yet'), findsOneWidget);
    expect(find.byTooltip('Speakers'), findsNothing);
    expect(find.byTooltip('Delete'), findsNothing);
  });

  testWidgets('a sound recording has no button for it', (tester) async {
    video = File(p.join(root.path, 'a.mp3'))..writeAsStringSync('x');
    transcribe();
    await show(tester);
    expect(find.text('red boat'), findsOneWidget);
    expect(find.byType(OnScreenTextIcon), findsNothing);
  });

  testWidgets('the sheet finds, and then adds and deletes', (tester) async {
    transcribe();
    await show(tester);
    await tester.tap(find.byTooltip('On-screen text'));
    await tester.pumpAndSettle();
    expect(find.text('Rerun'), findsNothing);
    await tester.tap(find.text('Auto-detect'));
    await tester.pump(const Duration(seconds: 1));
    await finish(tester);
    expect(find.text('Found'), findsOneWidget);

    await tester.tap(find.byTooltip('On-screen text'));
    await tester.pumpAndSettle();
    expect(find.text('Auto-detect'), findsNothing);
    expect(find.text('Add from this frame'), findsOneWidget);
    await tester.tap(find.text('Delete all'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Found'), findsNothing);
    expect(find.text('red boat'), findsOneWidget);
    expect(readScreenTexts(library, video), isEmpty);
  });

  testWidgets('the sheet finds missing text or all of it again', (
    tester,
  ) async {
    transcribe();
    await show(tester);
    final readings = readingsFile(library, video);
    Future<void> open() async {
      await tester.tap(find.byTooltip('On-screen text'));
      await tester.pumpAndSettle();
    }

    Future<void> run({required bool fromScratch}) async {
      await tester.pump(const Duration(seconds: 1));
      final job = session.jobFor(JobKind.screenText, 'a.mp4')! as FindTextJob;
      expect(job.fromScratch, fromScratch);
      await finish(tester);
    }

    const replaced =
        'Text you added stays. Other edits and translations are replaced when '
        'it finishes.';

    // An unfinished first run.
    readings.writeAsStringSync('{}');
    await open();
    expect(find.text('Auto-detect'), findsNothing);
    expect(find.text('Rerun'), findsOneWidget);
    await tester.tap(find.text('Find missing text'));
    await run(fromScratch: false);

    readings.writeAsStringSync('{}');
    await open();
    await tester.tap(find.text('Find missing text'));
    await tester.pumpAndSettle();
    expect(find.textContaining(replaced), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Find'));
    await run(fromScratch: false);

    if (readings.existsSync()) readings.deleteSync();
    await open();
    expect(find.text('Find missing text'), findsNothing);
    await tester.tap(find.text('Rerun'));
    await tester.pumpAndSettle();
    expect(find.textContaining(replaced), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Rerun'));
    await run(fromScratch: true);

    readings.writeAsStringSync('{}');
    await open();
    await tester.tap(find.text('Delete all'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(readings.existsSync(), isFalse);
  });

  testWidgets('the sheet removes text that stays on screen', (tester) async {
    writeScreenTexts(library, video, const [
      sign,
      ScreenText(id: 'c', start: 0, end: 70, text: 'Banner'),
      ScreenText(id: 'd', start: 80, end: 140, text: 'Banner'),
    ]);
    transcribe();
    await show(tester);
    Future<void> open() async {
      await tester.tap(find.byTooltip('On-screen text'));
      await tester.pumpAndSettle();
    }

    const option = 'Remove text that stays on screen';
    await open();
    expect(find.text(option), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    player.duration = const Duration(seconds: 200);
    await open();
    await tester.tap(find.text(option));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(readScreenTexts(library, video).single.text, 'Harbour gate');
    await open();
    expect(find.text(option), findsNothing);
  });

  testWidgets('adds the frame shown, or a box drawn on it', (tester) async {
    transcribe();
    await show(tester);
    media.stills = (fps, width, height) => Uint8List(width * height * 3);
    await tester.runAsync(() => player.seek(const Duration(seconds: 7)));
    Future<void> open() async {
      await tester.tap(find.byTooltip('On-screen text'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add from this frame'));
      await tester.pump();
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(pumpEventQueue);
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(AreaPicker), findsOneWidget);
      expect(find.text('0:07'), findsOneWidget);
    }

    Future<FindTextJob> read(String button) async {
      await tester.tap(find.text(button));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final job = session.jobFor(JobKind.screenText, 'a.mp4')! as FindTextJob;
      expect(job.at, 7);
      await finish(tester);
      return job;
    }

    await open();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(session.jobFor(JobKind.screenText, 'a.mp4'), isNull);

    await open();
    expect((await read('Read whole frame')).area, isNull);
    expect(readScreenTexts(library, video).single.added, isTrue);

    await open();
    await tester.drag(find.byType(AreaPicker), const Offset(60, 40));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove box'));
    await tester.pumpAndSettle();
    expect(find.text('Read whole frame'), findsOneWidget);
    await tester.drag(find.byType(AreaPicker), const Offset(60, 40));
    await tester.pumpAndSettle();
    expect((await read('Read box')).area, isNotNull);
  });

  testWidgets('ignored areas can be added, changed and removed', (
    tester,
  ) async {
    transcribe();
    await show(tester);
    player.duration = const Duration(seconds: 90);
    media.stills = (fps, width, height) => Uint8List(width * height * 3);
    await tester.runAsync(() => player.seek(const Duration(seconds: 7)));
    Future<void> settle() async {
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(pumpEventQueue);
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    List<IgnoredArea> stored() => readMeta(library, video).ignoredAreas;

    await tester.tap(find.byTooltip('On-screen text'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ignored areas'));
    await settle();
    await tester.tap(find.text('Add area'));
    await settle();
    expect(find.text('Area 1'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(AreaPicker), findsOneWidget);
    await tester.drag(find.byType(AreaPicker), const Offset(60, 40));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Whole video'), findsOneWidget);
    expect(stored().single.span, isNull);

    await tester.tap(find.text('Area 1'));
    await settle();
    expect(player.position, const Duration(seconds: 7));
    Finder field(String name) => find.widgetWithText(TextField, name);
    await tester.enterText(field('Start'), '9000');
    await tester.enterText(field('End'), '30000');
    await tester.tap(find.text('Save'));
    await settle();
    expect(find.text('0:09 to 0:30'), findsOneWidget);
    expect(stored().single.span, (start: 9, end: 30));
    expect(player.playing, isFalse);
    expect(player.position, const Duration(seconds: 7));

    await tester.tap(find.text('Area 1'));
    await settle();
    await tester.tap(find.byTooltip('Whole video'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await settle();
    expect(find.text('Whole video'), findsOneWidget);
    expect(stored().single.span, isNull);

    await tester.tap(find.text('Area 1'));
    await settle();
    await tester.enterText(field('Start'), '7000');
    await tester.enterText(field('End'), '30000');
    await tester.tap(find.text('Save'));
    await settle();
    expect(find.text('0:07 to 0:30'), findsOneWidget);
    expect(stored().single.span, (start: 7, end: 30));

    await tester.tap(find.byTooltip('Remove'));
    await tester.pump();
    expect(stored(), isEmpty);
    appNotices.current!.action!.onPressed();
    await tester.pumpAndSettle();
    expect(stored(), hasLength(1));

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('On-screen text'));
    await tester.pumpAndSettle();
    expect(find.text('1 area'), findsOneWidget);
  });

  testWidgets('text the app cannot find in a frame can be typed', (
    tester,
  ) async {
    finder.any = false;
    transcribe();
    await show(tester);
    await tester.runAsync(() async {
      findOnScreenText(
        session,
        session.recording!,
        at: 7,
        navigator: Navigator.of(tester.element(find.byType(TranscriptTab))),
        onSettings: () {},
      );
    });
    await finish(tester);
    final notice = appNotices.current!;
    expect(notice.text, 'No new text detected in this frame');
    notice.action!.onPressed();
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Text'), 'Typed');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final text = readScreenTexts(library, video).single;
    expect((text.start, text.end, text.text), (7, 11, 'Typed'));
    expect(find.text('On screen at 0:07'), findsOneWidget);
  });

  testWidgets('a row opens its text and times to edit or delete', (
    tester,
  ) async {
    transcribe();
    writeScreenTexts(library, video, [sign, title]);
    await show(tester);
    await tester.tap(find.text('Harbour gate'));
    await tester.pumpAndSettle();
    FilledButton save() => tester.widget(find.byType(FilledButton));
    await tester.enterText(find.widgetWithText(TextField, 'To'), '2000');
    await tester.pump();
    expect(find.text('Ends too early'), findsOneWidget);
    expect(save().onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'To'), '6500');
    await tester.enterText(find.widgetWithText(TextField, 'Text'), 'East gate');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final edited = readScreenTexts(library, video).first;
    expect((edited.id, edited.end, edited.text), ('a', 6.5, 'East gate'));

    await tester.tap(find.text('East gate'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('East gate'), findsNothing);
    expect(readScreenTexts(library, video).single.id, 'b');
  });

  testWidgets('the Translation tab offers to translate new text', (
    tester,
  ) async {
    transcribe();
    library
        .translationFile(video, 'en')
        .writeAsStringSync('1\n00:00:01,000 --> 00:00:08,000\nblue boat\n');
    writeScreenTexts(library, video, [
      sign.copyWith(translations: {'en': 'The gate'}),
      title,
    ]);
    await show(tester, translation: true);
    expect(find.text('The gate'), findsOneWidget);
    expect(find.text('Part two'), findsNothing);
    expect(find.text('1 on-screen text is not translated'), findsOneWidget);
    await tester.runAsync(() async => tester.tap(find.text('Translate')));
    await finish(tester, .translate, 'en');
    expect(find.text('Found'), findsOneWidget);
    expect(find.text('The gate'), findsOneWidget);
    expect(find.text('blue boat'), findsOneWidget);
    expect(find.text('Translate'), findsNothing);
  });

  testWidgets('a row on the Translation tab edits its translation', (
    tester,
  ) async {
    writeScreenTexts(library, video, [
      sign.copyWith(translations: {'en': 'The gate'}),
    ]);
    await show(tester, translation: true);
    expect(find.byTooltip('Voice-over'), findsNothing);
    await tester.tap(find.text('The gate'));
    await tester.pumpAndSettle();
    expect(find.text('Harbour gate'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Harbor gate');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Harbor gate'), findsOneWidget);
    final text = readScreenTexts(library, video).single;
    expect(
      (text.text, text.translations['en']),
      ('Harbour gate', 'Harbor gate'),
    );
  });

  testWidgets('on-screen text alone can be translated', (tester) async {
    writeScreenTexts(library, video, [sign]);
    await show(tester, translation: true);
    expect(find.text('Transcribe this recording first'), findsNothing);
    expect(view.takenLangs(session.recording!, .translation), isEmpty);
    await tester.runAsync(
      () async => tester.tap(find.widgetWithText(FilledButton, 'Translate')),
    );
    await finish(tester, .translate, 'en');
    expect(find.text('Found'), findsOneWidget);
    expect(view.summaryNote(session.recording!, 'en'), isNull);

    transcribe();
    await show(tester, translation: true);
    expect(find.text('The transcript is not translated yet'), findsOneWidget);
    session.deleteOutput(JobKind.translate, lang: 'en');
    expect(readScreenTexts(library, video).single.translations, isEmpty);
  });

  testWidgets('on-screen text can be translated into the spoken language', (
    tester,
  ) async {
    transcribe();
    updateMeta(library, video, (m) => m.copyWith(lang: 'en'));
    writeScreenTexts(library, video, [sign]);
    await show(tester, translation: true);
    session.showTranslation('en');
    await tester.pumpAndSettle();
    expect(find.text(RecordingView.textsOnlyNote), findsOneWidget);
    await tester.runAsync(
      () async => tester.tap(find.widgetWithText(FilledButton, 'Translate')),
    );
    await finish(tester, .translate, 'en');
    expect(find.text('Found'), findsOneWidget);
    expect(find.text('red boat'), findsNothing);
    expect(find.text('The transcript is not translated yet'), findsNothing);
    expect(session.recording!.translations, isEmpty);
    expect(session.overlayLang(withTranscript: true), 'en');
    updateMeta(library, video, (m) => m.copyWith(lang: 'ja'));
    await tester.runAsync(() => session.open(library.describe(video)));
    expect(session.overlayLang(withTranscript: true), isNull);
    expect(session.overlayLang(), 'en');
  });

  testWidgets('changing the text drops its translations', (tester) async {
    writeScreenTexts(library, video, [
      sign.copyWith(translations: {'en': 'The gate'}),
    ]);
    await show(tester);
    for (final (text, kept) in [('Harbour gate', 1), ('East gate', 0)]) {
      await tester.tap(find.text('Harbour gate'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Text'), text);
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final stored = readScreenTexts(library, video).single;
      expect(stored.translations, hasLength(kept));
    }
  });

  testWidgets('a library hit in a translated text opens its translation', (
    tester,
  ) async {
    transcribe();
    writeScreenTexts(library, video, [
      sign.copyWith(translations: {'ja': 'minato'}),
      title,
    ]);
    await show(tester);
    final hit = searchLibrary(root.path, 'minato').hits.single;
    await tester.runAsync(() => view.openHit(hit, 'minato'));
    expect(view.tab, RecordingTab.translation);
    expect(session.translationLang, 'ja');
    expect(view.matchesOn(session.recording!, .translation), hasLength(1));
  });

  testWidgets('search finds on-screen text, also from the library', (
    tester,
  ) async {
    transcribe();
    writeScreenTexts(library, video, [sign, title]);
    await show(tester);
    view.search
      ..open()
      ..onSubmitted('gate', 0);
    expect(view.matchesOn(session.recording!, .transcript), hasLength(1));
    final hit = searchLibrary(root.path, 'part').hits.single;
    await tester.runAsync(() => view.openHit(hit, 'part'));
    expect(view.tab, RecordingTab.transcript);
    expect(view.search.current(1), 0);
  });

  testWidgets('one tap also finds the text of a video without sound', (
    tester,
  ) async {
    media.streamsByName['a.mp4'] = (format: 'mov', audio: null, video: 'h264');
    await show(tester);
    await tester.ensureVisible(find.text('On-screen text'));
    await tester.tap(find.text('On-screen text'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Transcribe'));
    await tester.runAsync(
      () async => tester.tap(find.widgetWithText(FilledButton, 'Transcribe')),
    );
    for (var i = 0; i < 200 && readScreenTexts(library, video).isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(readScreenTexts(library, video).single.text, 'Found');
    await tester.pumpAndSettle();
  });
}
