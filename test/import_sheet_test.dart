import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/ai/text_provider.dart';
import 'package:thoth/importing/import_presets.dart';
import 'package:thoth/importing/import_sheet.dart';
import 'package:thoth/importing/link_import.dart';
import 'package:thoth/importing/video_quality.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'fake_video_downloader.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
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

    testWidgets('without a Gemini key a local model can be chosen', (
      tester,
    ) async {
      await settings.setTranscriptionProvider(TranscriptionProvider.gemini);
      await settings.setTranscribeLang('en');
      await open(tester)();
      expect(find.text(TextProvider.gemini.noKey), findsWidgets);
      await tester.tap(find.text('Transcribe'));
      await tester.pumpAndSettle();
      expect(find.text('Gemini (default)'), findsOneWidget);
      await tester.tap(find.text('Transcribe with'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Local model'));
      await tester.pumpAndSettle();
      expect(find.text('Local model'), findsOneWidget);
      expect(find.text('English (default), local model'), findsOneWidget);
    });

    testWidgets('a language without a local model offers no choice', (
      tester,
    ) async {
      await open(tester)();
      await tester.tap(find.text('Transcribe'));
      await tester.pumpAndSettle();
      expect(find.text('Context'), findsOneWidget);
      expect(find.text('Transcribe with'), findsNothing);
    });

    testWidgets('a language with a local model needs no Gemini key', (
      tester,
    ) async {
      await settings.setTranscribeLang('en');
      await open(tester)();
      expect(find.text('English (default), local model'), findsOneWidget);
    });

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
        description: null,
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

    testWidgets('the part of a video is typed as in the trim screen', (
      tester,
    ) async {
      (session.downloader as FakeVideoDownloader).details = (
        title: 'Clip',
        description: null,
        duration: const Duration(hours: 2),
        ext: 'mp4',
        site: null,
        formats: const [],
        saved: null,
      );
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      ImportChoice? choice;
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
      await tester.tap(find.text('Part'));
      await tester.pumpAndSettle();
      final start = find.widgetWithText(TextField, 'Start');
      final end = find.widgetWithText(TextField, 'End');
      expect(find.text('2:00:00.000'), findsOneWidget);
      await tester.enterText(start, '14200000');
      await tester.enterText(end, '17500000');
      await tester.pump();
      expect(find.text('1:42:00.000'), findsOneWidget);
      expect(find.text('Minutes over 59'), findsOneWidget);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(end, findsOneWidget);
      await tester.enterText(end, '14600000');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Roughly 1:42:00 to 1:46:00'), findsOneWidget);
      await tester.tap(find.text('Import only'));
      await tester.pumpAndSettle();
      expect((choice?.link as VideoLink).part, (
        start: const Duration(hours: 1, minutes: 42),
        end: const Duration(hours: 1, minutes: 46),
      ));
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
      expect(find.text('480p (default)'), findsOneWidget);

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

    testWidgets('choosing a folder suggests a name that is free in it', (
      tester,
    ) async {
      File(p.join(root.path, 'set', 'Clip.mp4')).writeAsStringSync('x');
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
      for (final text in ['open', 'No folder', 'set', 'Choose']) {
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }
      expect(find.text('Clip (2)'), findsOneWidget);
    });

    group('with keys', () {
      setUp(() => settings.setKey(.gemini, 'key'));

      Finder toggle(String title) => find.descendant(
        of: find.widgetWithText(ListTile, title),
        matching: find.byType(Switch),
      );

      testWidgets('a step is turned on by its row, then edited by it', (
        tester,
      ) async {
        await open(tester)();
        expect(tester.widget<Switch>(toggle('Transcribe')).value, isTrue);
        expect(find.text('Dhivehi (default)'), findsOneWidget);

        await tester.tap(find.text('Translate'));
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(toggle('Translate')).value, isTrue);
        expect(find.text('English (default)'), findsOneWidget);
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
        expect(find.text('English (default), with a note'), findsOneWidget);

        await tester.tap(toggle('Translate'));
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(toggle('Translate')).value, isFalse);
      });

      testWidgets('a voice-over needs Translate on', (tester) async {
        await open(tester)();
        Switch voice() => tester.widget<Switch>(toggle('Voice-over'));
        expect(voice().onChanged, isNull);
        expect(find.text('Turn on Translate first'), findsOneWidget);

        await tester.ensureVisible(find.text('Translate'));
        await tester.tap(find.text('Translate'));
        await tester.pumpAndSettle();
        expect(voice().value, isFalse);
        await tester.ensureVisible(find.text('Voice-over'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Voice-over'));
        await tester.pumpAndSettle();
        expect(voice().value, isTrue);
        expect(find.text('Import and run 3 steps'), findsOneWidget);
      });

      testWidgets('the sheet fits above a keyboard in landscape', (
        tester,
      ) async {
        await open(tester)();
        tester.view.physicalSize = const Size(871, 396);
        tester.view.viewInsets = const FakeViewPadding(bottom: 220);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('the import button stays in view on a small screen', (
        tester,
      ) async {
        await open(tester)();
        tester.view.physicalSize = const Size(400, 420);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find
              .widgetWithText(FilledButton, 'Import and transcribe')
              .hitTestable(),
          findsOneWidget,
        );
      });
    });

    group('with a preset', () {
      late ImportPresets presets;
      const podcasts = ImportPreset(
        name: 'Podcasts',
        folder: 'Podcasts',
        quality: (choice: QualityChoice.sound, limitMb: 50),
      );

      setUp(() {
        presets = ImportPresets(settings);
        return presets.put(podcasts);
      });

      Future<void> tap(WidgetTester tester, Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      testWidgets('loading shows its missing folder without making it', (
        tester,
      ) async {
        await open(tester)();
        expect(find.text('No folder'), findsOneWidget);
        await tap(tester, find.text('Load preset'));
        expect(find.text('Built-in'), findsOneWidget);
        await tap(tester, find.text('Podcasts'));
        expect(find.text('Podcasts (new folder)'), findsOneWidget);

        await tap(tester, find.text('Reset'));
        expect(find.text('No folder'), findsOneWidget);
        expect(Directory(p.join(root.path, 'Podcasts')).existsSync(), isFalse);
      });

      testWidgets('a new folder is made by the import, not the sheet', (
        tester,
      ) async {
        await open(tester)();
        await tap(tester, find.text('No folder'));
        await tap(tester, find.text('New folder'));
        await tester.enterText(find.byType(TextField), 'Talks');
        await tap(tester, find.text('Choose'));
        expect(find.text('Talks (new folder)'), findsOneWidget);
        expect(Directory(p.join(root.path, 'Talks')).existsSync(), isFalse);
      });

      testWidgets('saving asks for a name and before replacing', (
        tester,
      ) async {
        await open(tester)();
        await tap(tester, find.text('No folder'));
        await tap(tester, find.text('set'));
        await tap(tester, find.text('Choose'));

        await tap(tester, find.text('Save preset'));
        await tester.enterText(find.byType(TextField), 'podcasts');
        await tap(tester, find.text('Save'));
        expect(find.text('Replace Podcasts?'), findsOneWidget);
        await tap(tester, find.text('Cancel'));
        expect(presets.all.single.folder, 'Podcasts');

        await tap(tester, find.text('Save preset'));
        await tester.enterText(find.byType(TextField), 'Talks');
        await tap(tester, find.text('Save'));
        expect([for (final x in presets.all) x.name], ['Podcasts', 'Talks']);
        expect(presets.called('Talks')!.folder, 'set');
        expect(presets.called('Talks')!.quality, isNull);
        expect(presets.starred, same(builtInPreset));
      });

      testWidgets('the starred one is what the sheet opens with', (
        tester,
      ) async {
        await settings.setImportPresets(
          jsonEncode({
            'starred': 'Podcasts',
            'presets': [podcasts.toJson()],
          }),
        );
        await open(tester)();
        expect(find.text('Podcasts (new folder)'), findsOneWidget);
        await tap(tester, find.text('Load preset'));
        expect(find.text('Built-in'), findsNothing);
      });
    });
  });
}
