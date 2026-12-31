import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/importing/import_plan.dart';
import 'package:thoth/importing/import_steps_sheet.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/media/media_tools.dart';
import 'package:thoth/on_screen_text/ignored_area.dart';
import 'package:thoth/on_screen_text/text_finder.dart';
import 'package:thoth/on_screen_text/text_tracker.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

/// Holds transcriptions until [hold] completes.
class _Media extends FakeMediaTools {
  final hold = Completer<void>();

  @override
  Future<List<Silence>> prepareForTranscription(
    File input,
    File output, {
    void Function(double seconds)? onTime,
  }) async {
    onTime?.call(100);
    await hold.future;
    return super.prepareForTranscription(input, output);
  }
}

/// Looks until it is stopped.
class _Finder implements TextFinder {
  final _stopped = Completer<List<TextTrack>>();

  @override
  Future<List<TextTrack>> find(
    File stills, {
    required int width,
    required int height,
    bool keepLong = false,
    List<IgnoredArea> ignored = const [],
    void Function(int done)? onStill,
    void Function()? onEnd,
  }) {
    onStill?.call(60 * stillsPerSecond);
    return _stopped.future;
  }

  @override
  void stop() {
    if (!_stopped.isCompleted) _stopped.complete([]);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

void main() {
  testWidgets('the steps sheet names what each step waits for', (tester) async {
    final root = Directory.systemTemp.createTempSync('import_steps_sheet_test');
    addTearDown(() => root.deleteSync(recursive: true));
    for (final name in ['Reef survey', 'Harbour tour']) {
      File('${root.path}/$name.mp4').writeAsStringSync('x' * 200);
    }
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await Settings.load(prefs, MemorySecretStore());
    await settings.setKey(.gemini, 'key');
    await settings.setModel(.gemini, 'model-x');
    final media = _Media()..stills = (_, _, _) => Uint8List(0);
    final session = Session(
      Library(root),
      prefs,
      settings,
      media,
      player: FakePlayback(),
      textFinder: _Finder.new,
    );
    const plan = ImportPlan(
      transcribe: true,
      lang: 'en',
      transcribeWith: .gemini,
      screenText: true,
      translate: true,
      translateInto: ['dv'],
    );
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold();
          },
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(pumpEventQueue);
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.runAsync(() async {
      session.imports
        ..add('Reef survey.mp4', plan)
        ..add('Harbour tour.mp4', plan);
    });
    unawaited(
      showImportSteps(
        context,
        session,
        relPath: 'Reef survey.mp4',
        name: 'Reef survey',
      ),
    );
    await settle();
    expect(find.text('Detecting on-screen text'), findsOneWidget);
    expect(find.text('Detecting text (1:00 of 3:20)'), findsOneWidget);
    expect(find.text('Transcribing in English'), findsOneWidget);
    expect(find.text('Cancel'), findsNWidgets(2));
    expect(find.text('Stop after these steps'), findsOneWidget);
    expect(find.byIcon(Symbols.schedule), findsNothing);
    await tester.tap(find.text('Hide'));
    await settle();

    unawaited(
      showImportSteps(
        context,
        session,
        relPath: 'Harbour tour.mp4',
        name: 'Harbour tour',
      ),
    );
    await settle();
    expect(find.text('Waiting for Reef survey'), findsNWidgets(2));
    expect(find.byIcon(Symbols.schedule), findsNWidgets(2));
    expect(find.text('Translate into Dhivehi'), findsOneWidget);
    expect(find.byIcon(Symbols.radio_button_unchecked), findsOneWidget);

    final first = session.imports.of('Reef survey.mp4')!;
    session.imports.jobOf(first, 0)!.cancel();
    await settle();
    expect(find.text('Waiting for Reef survey'), findsOneWidget);
    expect(find.text('Stop after this step'), findsOneWidget);
    await tester.tap(find.text('Stop after this step'));
    await settle();
    expect(find.text('Skipped'), findsNWidgets(2));
    expect(find.textContaining('Stop'), findsNothing);

    for (final path in ['Harbour tour.mp4', 'Reef survey.mp4']) {
      for (final (:job, kind: _, language: _) in session.runningOn(path)) {
        job.cancel();
      }
    }
    media.hold.complete();
    await settle();
    expect(find.text('Hide'), findsNothing);
    expect(session.imports.all, isEmpty);
    expect(session.recordingBusy('Reef survey.mp4'), isFalse);
  });
}
