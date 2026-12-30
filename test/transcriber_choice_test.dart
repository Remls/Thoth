import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/transcription/transcriber_choice.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  late Directory root;
  late Session session;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('transcriber_choice_test');
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    session = Session(
      Library(root),
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      FakeMediaTools(),
      player: FakePlayback(),
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<void> show(WidgetTester tester, String lang) {
    TranscriptionProvider? value;
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              crossAxisAlignment: .start,
              children: [
                TranscriberChoice(
                  session: session,
                  lang: lang,
                  value: value,
                  onChanged: (provider) => setState(() => value = provider),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('starts on what Settings says and explains the local model', (
    tester,
  ) async {
    await session.settings.setTranscriptionProvider(.gemini);
    await show(tester, 'ja');
    expect(find.textContaining('This will be transcribed'), findsNothing);
    await tester.tap(find.text('Local model'));
    await tester.pump();
    expect(
      find.textContaining('without speaker or furigana support. Downloads'),
      findsOneWidget,
    );
  });

  testWidgets('the choice stays in place when the note appears', (
    tester,
  ) async {
    await session.settings.setTranscriptionProvider(.gemini);
    await show(tester, 'ja');
    final before = tester.getRect(find.text('Gemini'));
    await tester.tap(find.text('Local model'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Gemini')), before);
  });

  testWidgets('a language without a local model has no choice', (tester) async {
    await session.settings.setKey(.gemini, 'key');
    await session.settings.setTranscriptionProvider(.gemini);
    await show(tester, 'dv');
    expect(find.text('Gemini'), findsNothing);
    await session.settings.setTranscriptionProvider(.local);
    await show(tester, 'dv');
    await tester.pump();
    expect(find.text('Local model'), findsNothing);
  });

  testWidgets('says that Gemini stands in for a missing local model', (
    tester,
  ) async {
    await session.settings.setKey(.gemini, 'key');
    await session.settings.setTranscriptionProvider(.local);
    await show(tester, 'dv');
    expect(
      find.text(
        'There is no local model for Dhivehi, so this will be transcribed '
        'with Gemini.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('asks for a Gemini key when nothing can transcribe a language', (
    tester,
  ) async {
    for (final provider in TranscriptionProvider.values) {
      await session.settings.setTranscriptionProvider(provider);
      await show(tester, 'dv');
      await tester.pump();
      expect(
        find.text(
          'There is no local model for Dhivehi. Add a Gemini API key in '
          'Settings to transcribe it.',
        ),
        findsOneWidget,
      );
    }
  });
}
