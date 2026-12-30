import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/fullscreen_video.dart';
import 'package:thoth/library.dart';
import 'package:thoth/pip.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings.dart';
import 'package:thoth/video_panel.dart';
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
  testWidgets('holding beside a narrow video plays it faster', (tester) async {
    final root = Directory.systemTemp.createTempSync('video_panel_test');
    addTearDown(() => root.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final player = FakePlayback();
    final session = Session(
      Library(root),
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      FakeMediaTools(),
      player: player,
    );
    final controller = VideoPlayerController.file(File('a.mp4'));
    controller.value = controller.value.copyWith(
      isInitialized: true,
      size: const Size(90, 160),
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
              ),
              const Expanded(child: SizedBox.expand()),
            ],
          ),
        ),
      ),
    );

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
}
