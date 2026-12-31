import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/on_screen_text/screen_text.dart';
import 'package:thoth/playback/fullscreen_video.dart';
import 'package:thoth/playback/pip.dart';
import 'package:thoth/playback/video_panel.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:video_player/video_player.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

class _FakeWindow extends Fake implements PipWindow {
  @override
  void listen({
    required void Function(bool inPip) onModeChanged,
    required void Function(PipAction action) onAction,
  }) {}
}

void main() {
  late FakePlayback player;
  late Session session;
  late List<SubtitleMode> chosen;

  Future<void> show(
    WidgetTester tester, {
    List<ScreenText> texts = const [],
    bool translations = true,
    Size size = const Size(90, 160),
  }) async {
    final root = Directory.systemTemp.createTempSync('video_panel_test');
    addTearDown(() => root.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    player = FakePlayback();
    session = Session(
      Library(root),
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      FakeMediaTools(),
      player: player,
    );
    chosen = [];
    final file = File(p.join(root.path, 'a.mp4'))..writeAsStringSync('video');
    const srt = '1\n00:00:01,000 --> 00:00:02,000\nred boat\n';
    session.library.sidecarFile(file, Sidecar.transcriptSrt)
      ..createSync(recursive: true)
      ..writeAsStringSync(srt);
    session.library.translationFile(file, 'en').writeAsStringSync(srt);
    writeScreenTexts(session.library, file, texts);
    await tester.runAsync(() => session.open(session.library.describe(file)));
    final controller = VideoPlayerController.file(File('a.mp4'));
    controller.value = controller.value.copyWith(
      isInitialized: true,
      size: size,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              VideoPanel(
                session: session,
                picture: VideoPicture(controller),
                pip: PipController(_FakeWindow()),
                subtitles: () => SubtitleMode.transcript,
                onSwipe: (_) {},
                onSubtitles: chosen.add,
                translations: translations,
              ),
              const Expanded(child: SizedBox.expand()),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('holding beside a narrow video plays it faster', (tester) async {
    await show(tester);
    final video = tester.getRect(find.byType(VideoPlayer));
    expect(video.left, greaterThan(100));
    for (final x in [10.0, tester.getSize(find.byType(Scaffold)).width - 10]) {
      final hold = await tester.startGesture(Offset(x, video.center.dy));
      await tester.pump(const Duration(seconds: 1));
      expect(player.speed, 2);
      await hold.up();
      await tester.pump();
      expect(player.speed, 1);
    }
  });

  testWidgets('a second drag leaves none of the first behind', (tester) async {
    await show(tester);
    final centre = tester.getCenter(find.byType(VideoPlayer));
    for (var i = 0; i < 2; i++) {
      final drag = await tester.startGesture(centre);
      for (var step = 0; step < 4; step++) {
        await drag.moveBy(const Offset(0, -25));
      }
      await tester.pump();
      expect(find.byType(FullscreenFrame), findsOneWidget);
      await drag.up();
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byType(FullscreenFrame), findsNothing);
  });

  testWidgets('subtitles swiped to in fullscreen are passed on', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.byTooltip('Fullscreen'));
    await tester.pumpAndSettle();
    expect(find.byType(FullscreenVideo), findsOneWidget);
    await tester.flingFrom(const Offset(400, 150), const Offset(-300, 0), 1000);
    await tester.pump(const Duration(seconds: 2));
    expect(chosen, [SubtitleMode.translation]);
  });

  const sign = ScreenText(
    id: 'a',
    start: 0,
    end: 9,
    text: 'Hafentor',
    box: (left: 0.1, top: 0, width: 0.8, height: 0.2),
    translations: {'en': 'Harbour gate'},
  );
  const same = ScreenText(
    id: 'b',
    start: 0,
    end: 9,
    text: 'EXIT',
    translations: {'en': 'Exit'},
  );

  testWidgets('translated text shows over the video, clear of the original', (
    tester,
  ) async {
    await show(tester, texts: [sign, same]);
    final video = tester.getRect(find.byType(VideoPlayer));
    final place = tester.getRect(find.text('Harbour gate'));
    expect(place.top, greaterThan(video.top + video.height * 0.2));
    expect(place.bottom, lessThan(video.bottom));
    expect(find.text('Exit'), findsNothing);
    session.seconds.value = 3.9;
    await tester.pump();
    expect(find.text('Harbour gate'), findsOneWidget);
    session.seconds.value = 4;
    await tester.pump();
    expect(find.text('Harbour gate'), findsNothing);
    session
      ..landedAt = 6
      ..seconds.value = 6;
    await tester.pump();
    expect(find.text('Harbour gate'), findsOneWidget);
    session.seconds.value = 9;
    await tester.pump();
    expect(find.text('Harbour gate'), findsNothing);
  });

  testWidgets('the panel can leave translated text out', (tester) async {
    await show(tester, texts: [sign], translations: false);
    expect(find.text('Harbour gate'), findsNothing);
  });

  testWidgets('translated text shows with a translation, until switched off', (
    tester,
  ) async {
    await show(tester, texts: [sign]);
    await tester.tap(find.byTooltip('Fullscreen'));
    await tester.pumpAndSettle();
    final shown = find.descendant(
      of: find.byType(FullscreenVideo),
      matching: find.text('Harbour gate'),
    );
    expect(shown, findsNothing);
    await tester.tap(find.byTooltip('Subtitles'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Hide on-screen text'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'English'));
    await tester.pumpAndSettle();
    expect(shown, findsOneWidget);
    await tester.tap(find.byTooltip('Subtitles'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Hide on-screen text'));
    await tester.pumpAndSettle();
    expect(session.settings.screenTranslations, isFalse);
    expect(find.byTooltip('Show on-screen text'), findsOneWidget);
    expect(shown, findsNothing);

    await tester.tap(find.byTooltip('Keep long lines whole'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Split long lines'), findsOneWidget);
    await tester.tap(find.byTooltip('Split long lines'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Keep long lines whole'), findsOneWidget);
  });

  testWidgets('only a wide video turns the screen', (tester) async {
    final calls = <String>[];
    const channel = MethodChannel('thoth/screen');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    for (final (size, turns) in const [
      (Size(90, 160), <String>[]),
      (Size(160, 90), ['landscape']),
    ]) {
      await show(tester, size: size);
      await tester.tap(find.byTooltip('Fullscreen'));
      await tester.pumpAndSettle();
      expect(calls, turns);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }
  });

  testWidgets('without translated text there is no button for it', (
    tester,
  ) async {
    await show(tester, texts: [sign.copyWith(translations: {})]);
    await tester.tap(find.byTooltip('Fullscreen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Subtitles'));
    await tester.pumpAndSettle();
    expect(find.text('Off'), findsOneWidget);
    expect(find.byTooltip('Hide on-screen text'), findsNothing);
  });
}
