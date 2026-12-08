import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/library.dart';
import 'package:thoth/line_actions.dart';
import 'package:thoth/recording_meta.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  late Directory root;
  late Library library;
  late Session session;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('speakers_sheet_test');
    library = Library(root);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    session = Session(
      library,
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      FakeMediaTools(),
      player: FakePlayback(),
    );
    final file = File(p.join(root.path, 'call.m4a'))..writeAsStringSync('x');
    library.sidecarFile(file, Sidecar.transcriptSrt)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '1\n00:00:00,000 --> 00:00:10,000\nSpeaker 1: hi\n\n'
        '2\n00:00:10,000 --> 00:00:20,000\nSpeaker 2: hello\n',
      );
    updateMeta(
      library,
      file,
      (m) => m.copyWith(
        speakerNames: {'2': 'Host'},
        tracks: const [
          Track(name: '1-alice', speech: [(start: 0, end: 10)]),
          Track(name: '2-bob', speech: [(start: 10, end: 20)]),
        ],
      ),
    );
    await session.open(library.describe(file));
  });

  tearDown(() => root.deleteSync(recursive: true));

  testWidgets('the Speakers sheet suggests track names and uses them', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showSpeakersSheet(context, session),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('1 line, sounds like alice'), findsOneWidget);
    expect(find.text('1 line'), findsOneWidget);

    await tester.tap(find.text('Use track names'));
    await tester.pumpAndSettle();

    expect(session.speakerNames, {'1': 'alice', '2': 'Host'});
    expect(find.text('Use track names'), findsNothing);
  });

  testWidgets('the rename dialog fills in the suggested name', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => renameSpeaker(context, session, '1'),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, 'alice'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(session.speakerNames['1'], 'alice');
  });
}
