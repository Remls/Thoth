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
import 'package:thoth/speakers/name_suggestions.dart';
import 'package:thoth/speakers/speakers_sheet.dart';
import 'package:thoth/ui/notice.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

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
  late Session session;
  late File file;
  var reply = '{"speakers": []}';

  setUp(() async {
    root = Directory.systemTemp.createTempSync('name_suggestions_test');
    library = Library(root);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await Settings.load(prefs, MemorySecretStore());
    await settings.setKey(.gemini, 'key');
    await settings.setModel(.gemini, 'model-x');
    session = Session(
      library,
      prefs,
      settings,
      FakeMediaTools(),
      player: FakePlayback(),
      httpClient: () => MockClient((_) async => _geminiText(reply)),
    );
    file = File(p.join(root.path, 'call.m4a'))..writeAsStringSync('x');
    library.sidecarFile(file, Sidecar.transcriptSrt)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '1\n00:00:00,000 --> 00:00:10,000\nSpeaker 1: Morning, Sam.\n\n'
        '2\n00:00:10,000 --> 00:00:20,000\nSpeaker 2: Hi.\n\n'
        '3\n00:00:20,000 --> 00:00:30,000\nSpeaker 3: Budget first.\n',
      );
    await session.open(library.describe(file));
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<void> pumpApp(
    WidgetTester tester,
    void Function(BuildContext context) onTap,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => onTap(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  test('speakers with a name or a track name are not asked about', () async {
    expect(session.speakersToName, ['1', '2', '3']);
    updateMeta(
      library,
      file,
      (m) => m.copyWith(
        speakerNames: {'1': 'Ana'},
        tracks: const [
          Track(name: '1-bob', speech: [(start: 10, end: 20)]),
        ],
      ),
    );
    await session.open(library.describe(file));
    expect(session.speakersToName, ['3']);
  });

  test('asking stores the suggestions and hides the offer', () async {
    reply =
        '{"speakers": [{"speaker": "2", "name": "Sam", '
        '"confidence": "likely", "reason": "Greeted.", "time": "0:00"}]}';
    expect(session.startNameSuggestions(), isNull);
    expect(session.nameHintHidden, isTrue);
    final job = session.jobFor(JobKind.speakerNames, 'call.m4a')!;
    while (job.state == JobState.running) {
      await pumpEventQueue();
    }

    expect(session.nameSuggestions.keys, ['2']);
    expect(session.nameSuggestions['2']!.name, 'Sam');
  });

  testWidgets('No hides the offer and says where to ask later', (tester) async {
    await pumpApp(tester, (context) => declineNameHint(context, session));

    expect(session.nameHintHidden, isTrue);
    expect(readMeta(library, file).nameHintHidden, isTrue);
    expect(appNotices.current?.text, contains('Speakers section'));
    appNotices.dismiss();
  });

  testWidgets('the review sheet uses the ticked names', (tester) async {
    updateMeta(
      library,
      file,
      (m) => m.copyWith(
        nameSuggestions: {
          '1': const NameSuggestion(
            name: 'Ana',
            confidence: Confidence.sure,
            reason: 'Says her name.',
            time: 0,
          ),
          '2': const NameSuggestion(name: 'Sam', confidence: Confidence.likely),
          '3': const NameSuggestion(name: 'Lead'),
        },
      ),
    );
    await session.open(library.describe(file));
    await pumpApp(tester, (context) => reviewNameSuggestions(context, session));

    expect(find.text('Says her name. At 0:00.'), findsOneWidget);
    expect(find.text('Guess'), findsOneWidget);
    expect(find.text('Use 2 names'), findsOneWidget);
    await tester.tap(find.text('Sam'));
    await tester.pump();
    await tester.tap(find.text('Use 1 name'));
    await tester.pumpAndSettle();

    expect(session.speakerNames, {'1': 'Ana'});
    expect(session.nameSuggestions, isEmpty);
    expect(readMeta(library, file).nameSuggestions, isEmpty);
  });

  testWidgets('Dismiss drops the suggestions', (tester) async {
    updateMeta(
      library,
      file,
      (m) =>
          m.copyWith(nameSuggestions: {'3': const NameSuggestion(name: 'X')}),
    );
    await session.open(library.describe(file));
    await pumpApp(tester, (context) => reviewNameSuggestions(context, session));
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();

    expect(session.nameSuggestions, isEmpty);
    expect(session.speakerNames, isEmpty);
  });

  testWidgets('the rename dialog offers the suggested name', (tester) async {
    updateMeta(
      library,
      file,
      (m) => m.copyWith(
        nameSuggestions: {
          '2': const NameSuggestion(name: 'Sam', confidence: Confidence.likely),
        },
      ),
    );
    await session.open(library.describe(file));
    await pumpApp(tester, (context) => renameSpeaker(context, session, '2'));
    await tester.tap(find.text('Sam, likely'));
    await tester.pump();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Sam',
    );
  });
}
