import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/job.dart';
import 'package:thoth/library.dart';
import 'package:thoth/library_list.dart';
import 'package:thoth/library_screen.dart';
import 'package:thoth/pip.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings.dart';
import 'package:thoth/trim.dart';
import 'package:thoth/updates.dart';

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
  testWidgets('rows show what a job made once it ends', (tester) async {
    final root = Directory.systemTemp.createTempSync('library_screen_test');
    addTearDown(() => root.deleteSync(recursive: true));
    for (final name in ['thoth/share', 'thoth/clipboard']) {
      final channel = MethodChannel(name);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
    }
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
    appUpdates = UpdateWatcher(
      settings: settings,
      installed: '1.0.0',
      fetch: () => throw UnimplementedError(),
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
}
