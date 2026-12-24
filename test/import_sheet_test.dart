import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/import_plan.dart';
import 'package:thoth/import_sheet.dart';
import 'package:thoth/library.dart';
import 'package:thoth/link_import.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings.dart';
import 'package:thoth/video_quality.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'fake_video_downloader.dart';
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
    expect(saved.quality, defaultQuality);
    const sound = (choice: QualityChoice.sound, limitMb: 50);
    expect(readSavedImport(savedImportJson(null, plan, sound))!.quality, sound);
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
        downloader: FakeVideoDownloader(),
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

    testWidgets('a link can be imported before its details are read', (
      tester,
    ) async {
      final downloader = session.downloader as FakeVideoDownloader
        ..hold = Completer<void>();
      ImportChoice? choice;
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
                title: 'Import link',
                askLink: true,
                linkText: 'https://example.com/v',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('From the video'), findsOneWidget);

      await tester.tap(find.text('Quality'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Limit for automatic'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('200 MB'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.text('1080p when it is under 200 MB, else 480p'),
        findsOneWidget,
      );
      await tester.tap(find.text('Sound only'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.text('Import only'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(choice?.name, '');
      expect((choice?.link as ReadingLink).quality, (
        choice: QualityChoice.sound,
        limitMb: 200,
      ));
      expect(downloader.calls, ['info https://example.com/v']);
      downloader.hold!.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('the quality list fills in sizes once the link is read', (
      tester,
    ) async {
      final downloader = session.downloader as FakeVideoDownloader
        ..hold = Completer<void>();
      downloader.details = (
        title: 'Clip',
        duration: const Duration(minutes: 1),
        ext: 'mp4',
        site: null,
        formats: const [VideoFormat(lines: 480, bytes: 5 * 1024 * 1024)],
        saved: null,
      );
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showImportSheet(
                context,
                session,
                title: 'Import link',
                askLink: true,
                linkText: 'https://example.com/v',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Quality'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('about 5.0 MB'), findsNothing);

      downloader.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Limit for automatic'), findsOneWidget);
      expect(find.text('about 5.0 MB'), findsOneWidget);
    });

    testWidgets('a link starts at the download quality in Settings', (
      tester,
    ) async {
      const chosen = (choice: QualityChoice.p480, limitMb: 100);
      await settings.setDownloadQuality(chosen);
      ImportChoice? choice;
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
                title: 'Import link',
                askLink: true,
                linkText: 'https://example.com/v',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('480p'), findsOneWidget);
      expect(find.text('Save these settings'), findsNothing);

      await tester.tap(find.text('Quality'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Highest'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import only'));
      await tester.pumpAndSettle();
      expect((choice!.link! as VideoLink).quality, chosen);
    });

    testWidgets('offers to save only away from the defaults', (tester) async {
      await open(tester)();
      expect(find.text('No folder'), findsOneWidget);
      expect(find.text('Save these settings'), findsNothing);
    });

    group('with keys', () {
      setUp(() => settings.setGeminiKey('key'));

      Finder toggle(String title) => find.descendant(
        of: find.widgetWithText(ListTile, title),
        matching: find.byType(Switch),
      );

      testWidgets('a step is turned on by its row, then edited by it', (
        tester,
      ) async {
        await open(tester)();
        expect(tester.widget<Switch>(toggle('Transcribe')).value, isTrue);
        expect(find.text('Dhivehi'), findsOneWidget);

        await tester.tap(find.text('Translate'));
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(toggle('Translate')).value, isTrue);
        expect(find.text('English'), findsOneWidget);
        expect(find.text('Instructions'), findsNothing);

        await tester.tap(find.text('Translate'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Instructions'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Keep names');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.text('Keep names'), findsOneWidget);

        await tester.tapAt(const Offset(400, 20));
        await tester.pumpAndSettle();
        expect(find.text('English, with a note'), findsOneWidget);

        await tester.tap(toggle('Translate'));
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(toggle('Translate')).value, isFalse);
      });

      testWidgets('the import button stays in view on a small screen', (
        tester,
      ) async {
        await open(tester)();
        tester.view.physicalSize = const Size(400, 420);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(FilledButton).hitTestable(), findsOneWidget);
      });
    });

    group('with saved settings', () {
      late String saved;

      setUp(() {
        saved = savedImportJson(
          Directory(p.join(root.path, 'set')),
          const ImportPlan(),
          (choice: QualityChoice.sound, limitMb: 50),
        );
        return settings.setImportSettings(saved);
      });

      testWidgets('starts from them, and leaves them as they were', (
        tester,
      ) async {
        await open(tester)();
        expect(find.text('set'), findsOneWidget);
        expect(tester.widget<Switch>(find.byType(Switch).last).value, isFalse);

        await tester.tap(find.text('set'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('No folder').last);
        await tester.pumpAndSettle();
        if (find.text('Choose').evaluate().isNotEmpty) {
          await tester.tap(find.text('Choose'));
          await tester.pumpAndSettle();
        }
        expect(find.text('set'), findsNothing);

        await tester.tap(find.text('Import only'));
        await tester.pumpAndSettle();
        expect(settings.importSettings, saved);
      });

      testWidgets('saves over them when asked', (tester) async {
        await settings.setImportSettings(
          savedImportJson(
            Directory(p.join(root.path, 'gone')),
            const ImportPlan(),
            (choice: QualityChoice.sound, limitMb: 50),
          ),
        );
        await open(tester)();
        await tester.tap(find.text('Save these settings'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Import only'));
        await tester.pumpAndSettle();
        final now = readSavedImport(settings.importSettings)!;
        expect(now.folder, isNull);
        expect(now.quality.choice, QualityChoice.sound);
      });

      testWidgets('reset returns to the defaults and forgets them', (
        tester,
      ) async {
        await open(tester)();
        await tester.tap(find.text('Reset'));
        await tester.pumpAndSettle();
        expect(find.text('No folder'), findsOneWidget);
        expect(find.text('Save these settings'), findsNothing);
        expect(settings.importSettings, isNull);
      });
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
