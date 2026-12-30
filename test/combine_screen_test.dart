import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/editing/combine_screen.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  late Directory root;
  late Session session;
  late Directory folder;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('combine_screen_test');
    folder = Directory(p.join(root.path, 'call'))..createSync();
    for (final name in ['1-a.flac', '2-b.flac']) {
      File(p.join(folder.path, name)).writeAsStringSync('x' * 30);
    }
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

  test('ticked recordings come first once there are two', () {
    final files = [for (final name in 'abcd'.split('')) File(name)];
    String order(Set<String> ticked) =>
        tickedFirst(files, ticked).map((f) => f.path).join();
    expect(order({'d', 'b'}), 'bdac');
    expect(order({'c'}), 'abcd');
    expect(order(const {}), 'abcd');
  });

  testWidgets('switching to mixed together changes what will happen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: CombineScreen(
          session: session,
          folder: folder,
          preselected: {for (final f in folder.listSync()) f.path},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Recordings, in order'), findsOneWidget);
    expect(find.byIcon(Symbols.drag_handle), findsNWidgets(2));
    expect(find.text('.flac'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Combine'), findsOneWidget);

    await tester.tap(find.text('Mixed together'));
    await tester.pumpAndSettle();

    expect(find.text('Recordings'), findsOneWidget);
    expect(find.byIcon(Symbols.drag_handle), findsNothing);
    expect(find.text('.m4a'), findsOneWidget);
    expect(
      find.textContaining('They all start at 0:00', findRichText: true),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Mix'), findsOneWidget);
  });

  testWidgets('the name follows the chosen recordings until it is edited', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    File(p.join(folder.path, '3-c.flac')).writeAsStringSync('x');
    await tester.pumpWidget(
      MaterialApp(
        home: CombineScreen(
          session: session,
          folder: folder,
          preselected: {
            for (final name in ['1-a', '2-b'])
              p.join(folder.path, '$name.flac'),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    String name() =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;
    expect(name(), '1-a (combined)');
    await tester.tap(find.text('3-c.flac'));
    await tester.tap(find.text('1-a.flac'));
    await tester.pumpAndSettle();
    expect(name(), '2-b (combined)');

    await tester.enterText(find.byType(TextField), 'Mine');
    await tester.tap(find.text('1-a.flac'));
    await tester.pumpAndSettle();
    expect(name(), 'Mine');
  });
}
