import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/import_plan.dart';
import 'package:thoth/import_sheet.dart';
import 'package:thoth/library.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  test('saved import settings read back, and junk reads as none', () {
    const plan = ImportPlan(
      transcribe: true,
      lang: 'ja',
      context: 'A talk',
      translate: true,
      translateInto: ['ko'],
      translateInstructions: 'Keep names',
      summarize: true,
      summarizeIn: ['en'],
      summaryInstructions: 'Short',
    );
    final saved = readSavedImport(savedImportJson(Directory('/l/set'), plan))!;
    expect(saved.folder, 'set');
    expect(saved.plan, plan);
    expect(readSavedImport(savedImportJson(null, plan))!.folder, isNull);
    for (final junk in [null, 'not json', '[]', '{"plan": 3}']) {
      expect(readSavedImport(junk), isNull, reason: junk);
    }
  });

  group('the import sheet', () {
    late Directory root;
    late Session session;
    late Settings settings;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('import_sheet_test');
      Directory(p.join(root.path, 'set')).createSync();
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      settings = await Settings.load(prefs, MemorySecretStore());
      session = Session(
        Library(root),
        prefs,
        settings,
        FakeMediaTools(),
        player: FakePlayback(),
      );
    });

    tearDown(() => root.deleteSync(recursive: true));

    Future<ImportChoice?> Function() open(WidgetTester tester) {
      ImportChoice? choice;
      return () async {
        tester.view.physicalSize = const Size(800, 3000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async => choice = await showImportSheet(
                  context,
                  session,
                  title: 'Import',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        return choice;
      };
    }

    testWidgets('hides the settings group at the defaults', (tester) async {
      await open(tester)();
      expect(find.text('No folder'), findsOneWidget);
      expect(find.text('Next time'), findsNothing);
    });

    testWidgets('starts from saved settings, and keeps saving them', (
      tester,
    ) async {
      await settings.setImportSettings(
        savedImportJson(
          Directory(p.join(root.path, 'set')),
          const ImportPlan(),
        ),
      );
      await open(tester)();
      expect(find.text('set'), findsOneWidget);
      expect(find.text('Next time'), findsOneWidget);
      final save = tester.widget<SwitchListTile>(
        find.ancestor(
          of: find.text('Save these settings'),
          matching: find.byType(SwitchListTile),
        ),
      );
      expect(save.value, isTrue);

      await tester.tap(find.text('Import only'));
      await tester.pumpAndSettle();
      expect(readSavedImport(settings.importSettings)?.folder, 'set');
    });

    testWidgets('reset returns to the defaults and clears what was saved', (
      tester,
    ) async {
      await settings.setImportSettings(
        savedImportJson(
          Directory(p.join(root.path, 'set')),
          const ImportPlan(),
        ),
      );
      await open(tester)();
      await tester.tap(find.text('Reset to defaults'));
      await tester.pumpAndSettle();
      expect(find.text('No folder'), findsOneWidget);
      expect(find.text('Next time'), findsNothing);

      await tester.tap(find.text('Import only'));
      await tester.pumpAndSettle();
      expect(settings.importSettings, isNull);
    });

    testWidgets('a saved folder that is gone reads as no folder', (
      tester,
    ) async {
      await settings.setImportSettings(
        savedImportJson(
          Directory(p.join(root.path, 'gone')),
          const ImportPlan(),
        ),
      );
      await open(tester)();
      expect(find.text('No folder'), findsOneWidget);
    });
  });
}
