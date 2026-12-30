import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/voice_over/voice_over_sheet.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  late Directory root;
  late Library library;
  late Session session;
  late File file;
  late int listed;
  late FutureOr<http.Response> Function(http.Request) respond;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('voice_over_sheet_test');
    library = Library(root);
    listed = 0;
    respond = (req) {
      listed++;
      final next = req.url.queryParameters['page_token'] == null;
      return http.Response(
        jsonEncode({
          'voices': [
            if (next)
              {
                'id': 'Harbor',
                'display_name': 'Harbor',
                'language_code': 'en-GB',
                'gender': 'female',
                'accent': 'British',
                'description': 'Calm and low',
              }
            else ...[
              {'id': 'Meadow', 'language_code': 'en-US', 'gender': 'male'},
              {'id': 'Sora', 'language_code': 'ja-JP'},
            ],
          ],
          if (next) 'next_page_token': 'two',
        }),
        200,
      );
    };
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    session = Session(
      library,
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      FakeMediaTools(),
      player: FakePlayback(),
      httpClient: () => MockClient((req) async => respond(req)),
    );
    file = File(p.join(root.path, 'call.m4a'))..writeAsStringSync('x');
    library.translationFile(file, 'en')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '1\n00:00:00,000 --> 00:00:02,000\nSpeaker 1: hi\n\n'
        '2\n00:00:02,000 --> 00:00:04,000\nSpeaker 2: hello\n',
      );
    updateMeta(library, file, (m) => m.copyWith(speakerNames: {'2': 'Host'}));
    await session.open(library.describe(file));
  });

  tearDown(() => root.deleteSync(recursive: true));

  void made(String text) {
    library.voiceOverFile(file, 'en').writeAsStringSync('sound');
    library
        .voiceOverInfoFile(file, 'en')
        .writeAsStringSync(
          '{"version": 1, "passages": ['
          '{"start": 0, "at": 0, "length": 1, "speed": 1, '
          '"voice": "Kore", "text": "$text"}, '
          '{"start": 2, "at": 2, "length": 1, "speed": 1, '
          '"voice": "Puck", "text": "hello"}]}',
        );
    session.recording = library.describe(file);
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showVoiceOverSheet(context, session, 'en', onSettings: () {}),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('each speaker has a voice that can be changed', (tester) async {
    await openSheet(tester);
    expect(find.text('English voice-over'), findsOneWidget);
    expect(find.text('Speaker 1'), findsOneWidget);
    expect(find.text('Host'), findsOneWidget);
    expect(find.text('Make voice-over'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);

    await tester.tap(find.text('Puck'));
    await tester.pumpAndSettle();
    expect(find.text('Achernar'), findsOneWidget);
    await tester.tap(find.text('Female'));
    await tester.pumpAndSettle();
    expect(find.text('Achernar'), findsNothing);
    expect(find.text('Achird'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Charon'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Charon'));
    await tester.pumpAndSettle();
    expect(find.text('Charon'), findsOneWidget);
    expect(readMeta(library, file).voices, {'2': 'Charon'});
  });

  testWidgets('more voices come from the library, once an hour', (
    tester,
  ) async {
    await session.settings.setKey(.gemini, 'key');
    await openSheet(tester);
    Future<void> openLibrary(String current) async {
      await tester.tap(find.text(current));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('More voices…'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('More voices…'));
      await tester.pumpAndSettle();
    }

    await openLibrary('Puck');
    expect(find.text('English voices'), findsOneWidget);
    expect(find.text('British, Calm and low'), findsOneWidget);
    expect(find.text('Meadow'), findsOneWidget);
    expect(find.text('Sora'), findsNothing);
    await tester.tap(find.text('Female'));
    await tester.pumpAndSettle();
    expect(find.text('Harbor'), findsNothing);
    await tester.enterText(find.byType(TextField), 'male');
    await tester.pumpAndSettle();
    expect(find.text('Meadow'), findsOneWidget);
    expect(find.text('Harbor'), findsNothing);
    await tester.enterText(find.byType(TextField), 'brit');
    await tester.pumpAndSettle();
    expect(find.text('Meadow'), findsNothing);
    await tester.tap(find.text('Harbor'));
    await tester.pumpAndSettle();
    expect(readMeta(library, file).voices, {'2': 'Harbor'});

    await openLibrary('Harbor');
    expect(find.text('Meadow'), findsOneWidget);
    expect(listed, 2);
  });

  testWidgets('a library that cannot be read can be tried again', (
    tester,
  ) async {
    await session.settings.setKey(.gemini, 'key');
    final works = respond;
    respond = (_) => http.Response('{"error": {"message": "Bad key"}}', 400);
    await openSheet(tester);
    await tester.tap(find.text('Kore'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('More voices…'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('More voices…'));
    await tester.pumpAndSettle();
    expect(find.text('Bad key'), findsOneWidget);
    respond = works;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Harbor'), findsOneWidget);
  });

  testWidgets('the sheet closes when a voice-over starts', (tester) async {
    await session.settings.setKey(.gemini, 'key');
    final hold = Completer<http.Response>();
    respond = (_) => hold.future;
    await openSheet(tester);
    await tester.tap(find.text('Make voice-over'));
    await tester.pumpAndSettle();
    expect(find.text('English voice-over'), findsNothing);
    final job = session.jobFor(
      JobKind.voiceOver,
      session.recording!.relPath,
      lang: 'en',
    )!;
    expect(job.state, JobState.running);
    job.cancel();
    hold.complete(http.Response('', 500));
    await tester.pumpAndSettle();
  });

  testWidgets('one that matches can be redone or deleted', (tester) async {
    made('hi');
    await openSheet(tester);
    expect(find.text('Make voice-over'), findsNothing);
    expect(find.text('Update voice-over'), findsNothing);
    expect(find.text('Regenerate'), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(library.voiceOverLangs(file), isEmpty);
    expect(library.translationLangs(file), ['en']);
    expect(find.text('English voice-over'), findsNothing);
  });

  testWidgets('one that no longer matches can be updated', (tester) async {
    made('older text');
    await openSheet(tester);
    expect(find.text('Update voice-over'), findsOneWidget);
    expect(
      find.text('The translation or the voices have changed.'),
      findsOneWidget,
    );
  });

  /// Saves speech for [passages] as a run that stopped would.
  void stopped(List<(String, String)> passages, {String? model}) {
    final dir = library.sidecarDir(file).path;
    File(p.join(dir, '.voiceover.en.parts.tmp.pcm')).writeAsStringSync('xx');
    File(p.join(dir, '.voiceover.en.parts.tmp.json')).writeAsStringSync(
      jsonEncode({
        'model': model ?? session.settings.voiceModel,
        'parts': [
          for (final (voice, text) in passages)
            {'voice': voice, 'text': text, 'from': 0, 'length': 1},
        ],
      }),
    );
  }

  testWidgets('an unfinished one can be continued', (tester) async {
    stopped([('Kore', 'hi')]);
    await openSheet(tester);
    expect(find.text('1 of 2 passages is saved.'), findsOneWidget);
    expect(find.text('1 request.'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    expect(find.text('Make voice-over'), findsNothing);
  });

  /// The models asked for speech by the job that tapping [buttons] starts.
  Future<List<String>> modelsAsked(
    WidgetTester tester,
    List<Finder> buttons,
  ) async {
    await session.settings.setKey(.gemini, 'key');
    final asked = <String>[];
    respond = (req) {
      asked.add((jsonDecode(req.body) as Map)['model'] as String);
      return http.Response('{"error": {"message": "Bad key"}}', 400);
    };
    await openSheet(tester);
    for (final button in buttons) {
      await tester.tap(button);
      await tester.pumpAndSettle();
    }
    for (var i = 0; i < 20 && asked.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    return asked;
  }

  testWidgets('one that began with another model carries on with it', (
    tester,
  ) async {
    stopped([('Kore', 'hi')], model: 'gemini-9-tts');
    await session.settings.setVoiceLimit('gemini-9-tts', 1);
    expect(
      await modelsAsked(tester, [
        find.byWidgetPredicate(
          (w) => w is Text && w.data == 'Continues with Gemini 9 TTS.',
        ),
        find.text('Continue'),
      ]),
      ['gemini-9-tts'],
    );
  });

  testWidgets('starting over uses the chosen model for everything', (
    tester,
  ) async {
    stopped([('Kore', 'hi')], model: 'gemini-9-tts');
    final asked = await modelsAsked(tester, [
      find.text('Start over'),
      find.widgetWithText(FilledButton, 'Start over'),
    ]);
    expect(asked, isNotEmpty);
    expect(asked.toSet(), {session.settings.voiceModel});
    expect(
      File(
        p.join(library.sidecarDir(file).path, '.voiceover.en.parts.tmp.json'),
      ).existsSync(),
      isFalse,
    );
  });

  testWidgets('starting over without a key keeps the saved speech', (
    tester,
  ) async {
    stopped([('Kore', 'hi')]);
    expect(
      session.startVoiceOver(session.recording!, 'en', startOver: true),
      isNotNull,
    );
    await openSheet(tester);
    expect(find.text('Continue'), findsOneWidget);
    expect(find.textContaining('Continues with'), findsNothing);
  });

  testWidgets('the cost is shown before a voice-over starts', (tester) async {
    final settings = session.settings;
    await settings.setVoiceLimit(settings.voiceModel, 1);
    await openSheet(tester);
    expect(
      find.text('2 requests. Your limit was 1 a day, so this may take 2 days.'),
      findsOneWidget,
    );
  });

  testWidgets('the cost is shown before regenerating', (tester) async {
    made('hi');
    await openSheet(tester);
    expect(find.text('2 requests.'), findsNothing);
    await tester.tap(find.text('Regenerate'));
    await tester.pumpAndSettle();
    expect(find.text('2 requests.'), findsOneWidget);
  });

  testWidgets('a limit that is reached is remembered', (tester) async {
    final settings = session.settings;
    await settings.setKey(.gemini, 'key');
    respond = (_) => http.Response(
      '{"error": {"message": "(limit: 100 requests per day on Tier 1). '
      'Please retry in 3h"}}',
      429,
    );
    await tester.runAsync(() async {
      session.startVoiceOver(session.recording!, 'en');
      final job = session.jobFor(
        JobKind.voiceOver,
        session.recording!.relPath,
        lang: 'en',
      )!;
      while (job.state == JobState.running) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(settings.voiceLimit(settings.voiceModel), 100);
  });

  testWidgets('saved speech that no longer fits is not continued', (
    tester,
  ) async {
    stopped([('Kore', 'older text')]);
    await openSheet(tester);
    expect(find.text('Make voice-over'), findsOneWidget);
    expect(find.textContaining('saved'), findsNothing);
  });

  testWidgets('an unfinished update counts what it keeps', (tester) async {
    made('older text');
    stopped([('Kore', 'hi')]);
    await openSheet(tester);
    expect(find.text('2 of 2 passages are saved.'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    expect(find.text('Regenerate'), findsNothing);
    expect(find.text('Start over'), findsOneWidget);
  });

  testWidgets('an unfinished regeneration can be continued', (tester) async {
    made('hi');
    stopped([('Kore', 'hi')]);
    await openSheet(tester);
    expect(find.text('1 of 2 passages is saved.'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    expect(find.text('Regenerate'), findsNothing);
    expect(find.text('Delete'), findsOneWidget);
  });

  testWidgets('one that runs late can be updated for free', (tester) async {
    made('hi');
    final info = library.voiceOverInfoFile(file, 'en');
    info.writeAsStringSync(
      info.readAsStringSync().replaceFirst('"at": 2', '"at": 3.5'),
    );
    await openSheet(tester);
    expect(
      find.text('The speech can follow the subtitles more closely.'),
      findsOneWidget,
    );
    expect(find.text('0 requests.'), findsOneWidget);
    expect(find.text('Update voice-over'), findsOneWidget);
  });

  test('deleting a translation deletes its voice-over', () {
    made('hi');
    session.deleteOutput(JobKind.translate, lang: 'en');
    expect(library.voiceOverLangs(file), isEmpty);
    expect(library.voiceOverInfoFile(file, 'en').existsSync(), isFalse);
  });

  test('a voice-over needs a Gemini key', () {
    expect(
      session.startVoiceOver(session.recording!, 'en'),
      'Add a Gemini API key in Settings',
    );
  });
}
