import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/editing/trim.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/library_list.dart';
import 'package:thoth/library/library_screen.dart';
import 'package:thoth/playback/pip.dart';
import 'package:thoth/recording/recording_screen.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/settings/updates.dart';
import 'package:thoth/ui/notice.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

class _FakeWindow implements PipWindow {
  @override
  Future<void> setVideo({
    required bool active,
    required bool playing,
    required int width,
    required int height,
  }) async {}

  @override
  void listen({
    required void Function(bool inPip) onModeChanged,
    required void Function(PipAction action) onAction,
  }) {}
}

class _CountingLibrary extends Library {
  _CountingLibrary(super.root);

  int scans = 0;

  @override
  List<LibrarySection> scan() {
    scans++;
    return super.scan();
  }
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    appUpdates = UpdateWatcher(
      settings: await Settings.load(
        await SharedPreferences.getInstance(),
        MemorySecretStore(),
      ),
      installed: '1.0.0',
      fetch: () => throw UnimplementedError(),
    );
  });

  setUp(() {
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    for (final name in ['thoth/share', 'thoth/clipboard']) {
      final channel = MethodChannel(name);
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
  });

  testWidgets('rows show what a job made once it ends', (tester) async {
    final root = Directory.systemTemp.createTempSync('library_screen_test');
    addTearDown(() => root.deleteSync(recursive: true));
    final library = Library(root);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await Settings.load(prefs, MemorySecretStore());
    final session = Session(
      library,
      prefs,
      settings,
      FakeMediaTools(),
      player: FakePlayback(),
    );
    final file = File(p.join(root.path, 'a.mp3'))..writeAsStringSync('audio');

    await tester.pumpWidget(
      MaterialApp(
        home: LibraryScreen(
          session: session,
          pip: PipController(_FakeWindow()),
        ),
      ),
    );
    await tester.pump();
    Recording row() => tester
        .widget<LibraryList>(find.byType(LibraryList))
        .sections
        .first
        .recordings
        .firstWhere((r) => r.relPath == 'a.mp3');
    expect(row().hasTranscript, isFalse);

    await tester.runAsync(() async {
      final job = session.startTrim(row(), TrimRange(0, 1, 10), 'part');
      library.sidecarFile(file, Sidecar.transcriptSrt)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('1\n00:00:00,000 --> 00:00:01,000\nhi\n');
      while (job.state == JobState.running) {
        await pumpEventQueue();
      }
      await pumpEventQueue();
    });
    await tester.pump();
    expect(row().hasTranscript, isTrue);
  });

  testWidgets('each action scans the library once', (tester) async {
    final root = Directory.systemTemp.createTempSync('library_screen_test');
    addTearDown(() => root.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final library = _CountingLibrary(root);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await Settings.load(prefs, MemorySecretStore());
    final session = Session(
      library,
      prefs,
      settings,
      FakeMediaTools(),
      player: FakePlayback(),
    );
    void folder(String name) =>
        Directory(p.join(root.path, name)).createSync(recursive: true);
    folder('Calls');
    File(p.join(root.path, 'Calls', 'a.mp3')).writeAsStringSync('audio');

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [pipRouteObserver],
        builder: (context, child) =>
            NoticeHost(notices: appNotices, child: child!),
        home: LibraryScreen(
          session: session,
          pip: PipController(_FakeWindow()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    void expectScans(int count, String after) {
      expect(library.scans, count, reason: after);
      library.scans = 0;
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> goBack() async {
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
    }

    LibraryList list() => tester.widget(find.byType(LibraryList));
    LibrarySection section(String title) =>
        list().sections.firstWhere((s) => s.title == title);

    expectScans(1, 'launch');

    await tap(find.byTooltip('More options'));
    await tap(find.text('New folder'));
    await tester.enterText(find.byType(TextField), 'Notes');
    await tap(find.text('Create'));
    expect(find.text('Notes'), findsOneWidget);
    expectScans(1, 'new folder');

    await tap(find.byTooltip('More options'));
    await tap(find.text('Settings'));
    folder('Restored');
    await goBack();
    expect(find.text('Restored'), findsOneWidget);
    expectScans(1, 'settings');

    await tap(find.text('Calls'));
    list().onRecordingAction(
      section('Calls').recordings.single,
      RecordingAction.rename,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'b');
    await tap(find.text('Rename'));
    expect(find.text('b'), findsOneWidget);
    expectScans(1, 'rename a recording');

    list().onFolderAction(section('Calls'), FolderAction.rename);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Talks');
    await tap(find.text('Rename'));
    expect(find.text('Talks'), findsOneWidget);
    expectScans(1, 'rename a folder');

    list().onFolderAction(section('Talks'), FolderAction.trash);
    await tester.pumpAndSettle();
    expect(find.text('Talks'), findsNothing);
    expectScans(1, 'trash a folder');

    await tap(find.text('Undo'));
    expect(section('Talks').recordings.single.name, 'b');
    expectScans(1, 'undo');

    list().onSelect(section('Talks').recordings.single);
    await tester.pumpAndSettle();
    expect(find.byType(RecordingScreen), findsOneWidget);
    folder('Made meanwhile');
    await goBack();
    expect(find.text('Made meanwhile'), findsOneWidget);
    expectScans(1, 'open a recording and go back');
  });

  for (final (action, button, made) in [
    (RecordingAction.combine, 'Combine', 'talk'),
    (RecordingAction.split, 'Split', 'talk_1'),
  ]) {
    testWidgets('$button from the open recording opens the result', (
      tester,
    ) async {
      final root = Directory.systemTemp.createTempSync('library_screen_test');
      addTearDown(() => root.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final session = Session(
        Library(root),
        prefs,
        await Settings.load(prefs, MemorySecretStore()),
        FakeMediaTools(),
        player: FakePlayback(),
      );
      for (final name in ['talk_1', 'talk_2']) {
        File(p.join(root.path, '$name.mp3')).writeAsStringSync('a' * 700);
      }
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [pipRouteObserver],
          builder: (context, child) =>
              NoticeHost(notices: appNotices, child: child!),
          home: LibraryScreen(
            session: session,
            pip: PipController(_FakeWindow()),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(pumpEventQueue);
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await settle();
      final list = tester.widget<LibraryList>(find.byType(LibraryList));
      list.onSelect(list.sections.first.recordings.first);
      await settle();
      expect(session.recording?.name, 'talk_1');

      await tester.tap(find.byTooltip('More options').last);
      await settle();
      await tester.tap(
        find.text(switch (action) {
          .combine => 'Combine with others',
          _ => 'Split into chunks',
        }),
      );
      await settle();
      await tester.tap(find.widgetWithText(FilledButton, button));
      await settle();

      expect(session.recording?.name, made);
      expect(find.byType(RecordingScreen), findsOneWidget);

      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle();
      expect(find.byType(RecordingScreen), findsNothing);
      expect(find.byType(LibraryList), findsOneWidget);
    });
  }
}
