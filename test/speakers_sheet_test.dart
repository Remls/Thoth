import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/speakers/speakers_sheet.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  late Directory root;
  late Library library;
  late Session session;
  late FakePlayback player;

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
      player: player = FakePlayback(),
    );
    final file = File(p.join(root.path, 'call.m4a'))..writeAsStringSync('x');
    library.sidecarFile(file, Sidecar.transcriptSrt)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '1\n00:00:00,000 --> 00:00:10,000\nSpeaker 1: hi\n\n'
        '2\n00:00:10,000 --> 00:00:20,000\nSpeaker 2: hello\n\n'
        '3\n00:01:15,000 --> 00:01:20,000\nSpeaker 2: again\n',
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

  Set<(int, int)>? selected;

  Future<void> openSheet(WidgetTester tester) async {
    selected = null;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showSpeakersSheet(
              context,
              session,
              onSelect: (lines) => selected = lines,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('each speaker shows their count and first line', (tester) async {
    await openSheet(tester);

    expect(find.text('Speaker 1'), findsOneWidget);
    expect(find.text('1 line'), findsOneWidget);
    expect(find.text('hi'), findsOneWidget);
    expect(find.text('Host'), findsOneWidget);
    expect(find.text('2 lines'), findsOneWidget);
    expect(find.text('0:10'), findsOneWidget);
    expect(find.text('hello'), findsOneWidget);
    expect(find.text('again'), findsNothing);
  });

  testWidgets('tapping a speaker plays from their first line', (tester) async {
    await openSheet(tester);
    await tester.tap(find.text('hello'));
    await tester.pumpAndSettle();

    expect(player.position, const Duration(seconds: 10));
    expect(player.playing, isTrue);
    expect(find.text('Speakers'), findsNothing);
  });

  testWidgets('the menu selects all of a speaker\'s lines', (tester) async {
    await openSheet(tester);
    await tester.tap(find.byTooltip('Speaker actions').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all 2 lines'));
    await tester.pumpAndSettle();

    expect(selected, {(1, 0), (2, 0)});
    expect(find.text('Speakers'), findsNothing);
  });

  testWidgets('the menu renames a speaker', (tester) async {
    await openSheet(tester);
    await tester.tap(find.byTooltip('Speaker actions').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();

    expect(find.text('Rename Speaker 1'), findsOneWidget);
  });

  testWidgets('the Speakers sheet uses track names', (tester) async {
    await openSheet(tester);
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
