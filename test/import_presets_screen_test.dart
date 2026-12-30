import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/importing/import_plan.dart';
import 'package:thoth/importing/import_presets.dart';
import 'package:thoth/importing/import_presets_screen.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'fake_video_downloader.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  late Directory root;
  late ImportPresets presets;
  late Session session;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('import_presets_screen_test');
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await Settings.load(prefs, MemorySecretStore());
    await settings.setKey(.gemini, 'key');
    presets = ImportPresets(settings);
    session = Session(
      Library(root),
      prefs,
      settings,
      FakeMediaTools(),
      player: FakePlayback(),
      downloader: FakeVideoDownloader(),
    );
    for (final name in ['Talks', 'Lectures']) {
      await presets.put(ImportPreset(name: name, folder: 'New'));
    }
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: ImportPresetsScreen(session: session)),
    );
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder inRow(String name, String tooltip) => find.descendant(
    of: find.widgetWithText(ListTile, name),
    matching: find.byTooltip(tooltip),
  );

  testWidgets('built-in is first and cannot be edited or deleted', (
    tester,
  ) async {
    await open(tester);
    final names = [
      for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
        (tile.title! as Text).data,
    ];
    expect(names, ['Built-in', 'Lectures', 'Talks']);
    expect(inRow('Built-in', 'Delete'), findsNothing);
    await tap(tester, find.text('Built-in'));
    expect(find.text('Edit preset'), findsNothing);
  });

  testWidgets('one is starred, and deleting it stars built-in', (tester) async {
    await open(tester);
    await tap(tester, inRow('Talks', 'Make default'));
    expect(presets.starred.name, 'Talks');
    expect(find.byTooltip('Default preset'), findsOneWidget);

    await tap(tester, inRow('Talks', 'Delete'));
    await tap(tester, find.text('Cancel'));
    expect(presets.called('Talks'), isNotNull);
    await tap(tester, inRow('Talks', 'Delete'));
    await tap(tester, find.widgetWithText(FilledButton, 'Delete'));
    expect(presets.called('Talks'), isNull);
    expect(inRow('Built-in', 'Default preset'), findsOneWidget);
  });

  testWidgets('adding needs a free name', (tester) async {
    await open(tester);
    await tap(tester, find.text('Add preset'));
    await tap(tester, find.text('Save'));
    expect(find.text('Enter a name'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'talks');
    await tester.pump();
    expect(find.text('Another preset has that name'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Notes');
    await tap(tester, find.text('Save'));
    expect(presets.called('Notes')!.plan.lang, settingsLang);
    expect(find.text('Notes'), findsOneWidget);
  });

  testWidgets('editing changes the name and steps, not the folder', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, find.text('Lectures'));
    expect(find.text('New (new folder)'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Classes');
    await tap(tester, find.text('Transcribe'));
    await tap(tester, find.text('Save'));

    expect([for (final x in presets.all) x.name], ['Classes', 'Talks']);
    expect(presets.called('Classes')!.plan.transcribe, isTrue);
    expect(presets.called('Classes')!.folder, 'New');
    expect(root.listSync().whereType<Directory>(), isEmpty);
  });
}
