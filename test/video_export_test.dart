import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/export/video_export.dart';
import 'package:thoth/export/video_job.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/library_screen.dart';
import 'package:thoth/playback/pip.dart';
import 'package:thoth/recording/recording_screen.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/settings/updates.dart';
import 'package:thoth/ui/theme.dart';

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

void main() {
  late Session session;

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

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(pumpEventQueue);
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> showLibrary(WidgetTester tester) async {
    final root = Directory.systemTemp.createTempSync('video_export_test');
    addTearDown(() => root.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    session = Session(
      Library(root),
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      FakeMediaTools(),
      player: FakePlayback(),
    );
    for (final name in ['a', 'b']) {
      File(p.join(root.path, '$name.mp3')).writeAsStringSync('audio');
    }
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appNavigator,
        navigatorObservers: [pipRouteObserver],
        home: LibraryScreen(
          session: session,
          pip: PipController(_FakeWindow()),
        ),
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
  }

  /// Starts showing a video of [name] being made.
  Future<VideoJob> export(WidgetTester tester, String name) async {
    final file = session.library.recordingAt('$name.mp3')!;
    final recording = session.library.describe(file);
    final video = File(p.join(session.library.root.path, 'out', '$name.mp4'));
    final job = VideoJob(
      library: session.library,
      recording: recording,
      languages: session.languages,
      media: session.media,
      video: video,
      colors: darkVariant(appColorScheme(Brightness.dark)),
    )..setStatus('Making $name');
    showVideoExport(
      VideoExport(
        session: session,
        recording: recording,
        job: job,
        file: video,
      ),
    );
    await settle(tester);
    return job;
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await settle(tester);
  }

  /// Ends [job], whose dialog then shows [error].
  Future<void> end(WidgetTester tester, VideoJob job, String error) async {
    job
      ..state = JobState.failed
      ..error = error
      ..setStatus(error);
    await settle(tester);
  }

  Future<void> tapNotification(WidgetTester tester, String name) async {
    await openRecording!('$name.mp3');
    await settle(tester);
  }

  void leave(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  void comeBack(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  testWidgets('a tapped notification shows the video over its recording', (
    tester,
  ) async {
    await showLibrary(tester);
    final job = await export(tester, 'a');
    await tap(tester, 'Hide');
    leave(tester);
    await end(tester, job, 'a ended');
    comeBack(tester);
    await settle(tester);
    expect(find.text('a ended'), findsNothing);

    await tapNotification(tester, 'a');
    expect(find.byType(RecordingScreen), findsOneWidget);
    expect(find.text('a ended'), findsOneWidget);

    await tapNotification(tester, 'a');
    expect(find.text('a ended'), findsOneWidget);
    await tap(tester, 'Close');
    expect(find.text('a ended'), findsNothing);
    expect(find.byType(RecordingScreen), findsOneWidget);
  });

  testWidgets('opening another recording brings the dialog back', (
    tester,
  ) async {
    await showLibrary(tester);
    final job = await export(tester, 'a');
    await tapNotification(tester, 'b');
    expect(session.recording?.name, 'b');
    expect(find.byType(RecordingScreen), findsOneWidget);
    expect(find.text('Making a'), findsOneWidget);

    await end(tester, job, 'a ended');
    await tapNotification(tester, 'b');
    expect(find.text('a ended'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('a ended'), findsNothing);
    expect(find.byType(RecordingScreen), findsOneWidget);
  });

  testWidgets('the tapped video comes before one that ended earlier', (
    tester,
  ) async {
    await showLibrary(tester);
    final a = await export(tester, 'a');
    await tap(tester, 'Hide');
    final b = await export(tester, 'b');
    await tap(tester, 'Hide');
    leave(tester);
    await end(tester, a, 'a ended');
    await end(tester, b, 'b ended');
    comeBack(tester);

    await tapNotification(tester, 'b');
    expect(find.text('b ended'), findsOneWidget);
    expect(find.text('a ended'), findsNothing);
    await tap(tester, 'Close');
    expect(find.text('a ended'), findsOneWidget);
    expect(session.recording?.name, 'b');
    await tap(tester, 'Close');
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a finished video waits for the dialog that is open', (
    tester,
  ) async {
    await showLibrary(tester);
    final a = await export(tester, 'a');
    await tap(tester, 'Hide');
    final b = await export(tester, 'b');
    await end(tester, a, 'a ended');
    expect(find.text('Making b'), findsOneWidget);
    expect(find.text('a ended'), findsNothing);

    await tapNotification(tester, 'a');
    expect(find.text('a ended'), findsOneWidget);
    expect(find.text('Making b'), findsNothing);
    await tap(tester, 'Close');
    expect(find.text('Making b'), findsOneWidget);

    await tap(tester, 'Hide');
    expect(find.byType(AlertDialog), findsNothing);
    await end(tester, b, 'b ended');
    expect(find.text('b ended'), findsOneWidget);
    await tap(tester, 'Close');
    expect(find.byType(AlertDialog), findsNothing);
  });
}
