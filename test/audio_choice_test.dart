import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/temporary_files.dart';
import 'package:thoth/media/media_tools.dart';
import 'package:thoth/playback/playback.dart';
import 'package:thoth/playback/video_panel.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/voice_over/audio_sheet.dart';
import 'package:video_player/video_player.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  late Directory root;
  late Library library;
  late FakePlayback playback;
  late FakeMediaTools media;
  late Session session;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('audio_choice_test');
    library = Library(root);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    playback = FakePlayback();
    media = FakeMediaTools();
    session = Session(
      library,
      prefs,
      await Settings.load(prefs, MemorySecretStore()),
      media,
      player: playback,
    );
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<File> open(String name, {List<String> langs = const ['en']}) async {
    final file = File(p.join(root.path, name))..writeAsStringSync('sound');
    for (final lang in langs) {
      library.voiceOverFile(file, lang)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('voice $lang');
      library.translationFile(file, lang).writeAsStringSync('');
    }
    await session.open(library.describe(file));
    return file;
  }

  String loaded() => p.basename(playback.loaded!.path);

  List<String> copies(File recording) => [
    for (final f in library.sidecarDir(recording).listSync())
      if (p.basename(f.path).startsWith('.listen')) f.path,
  ];

  test('sound plays its voice-over from the same place', () async {
    await open('a.mp3', langs: ['en', 'ja']);
    await playback.seek(const Duration(seconds: 9));
    await playback.play();
    await session.audio.play('ja');
    expect(loaded(), 'voiceover.ja.m4a');
    expect(playback.position, const Duration(seconds: 9));
    expect(playback.playing, isTrue);
    expect(session.audio.lang, 'ja');
    expect(media.calls.where((c) => c.startsWith('addVoiceOver')), isEmpty);

    await session.audio.play(null);
    expect(loaded(), 'a.mp3');
    expect(session.audio.lang, isNull);
  });

  int made() => media.calls.where((c) => c.startsWith('addVoiceOver')).length;

  test('the original underneath needs a copy, made once', () async {
    final file = await open('a.mp3');
    await session.settings.setOriginalUnderneath(true);
    await session.audio.play('en');
    expect(media.calls, contains('addVoiceOver voiceover.m4a underneath'));
    expect(playback.loaded!.path, session.audio.copy!.path);
    expect(copies(file), [playback.loaded!.path]);
    final cache = Directory(p.join(root.path, 'cache'))..createSync();
    expect(findTemporaryFiles(root.path, cache.path).paths, copies(file));
    expect(
      findTemporaryFiles(
        root.path,
        cache.path,
        keep: {session.audio.copy!.path},
      ).paths,
      isEmpty,
    );

    await session.audio.play(null);
    await session.audio.play('en');
    await open('b.mp3');
    await session.open(library.describe(file));
    expect(session.audio.lang, isNull);
    await session.audio.play('en');
    expect(made(), 1);
    expect(copies(file), [playback.loaded!.path]);

    await session.audio.play(null);
    File(copies(file).single).deleteSync();
    await session.audio.play('en');
    expect(made(), 2);
  });

  test('a video keeps a copy with and without the original', () async {
    final file = await open('clip.mp4');
    await session.audio.play('en');
    await session.settings.setOriginalUnderneath(true);
    await session.audio.play('en');
    expect(copies(file), hasLength(2));
    await session.settings.setOriginalUnderneath(false);
    await session.audio.play('en');
    expect(made(), 2);
  });

  test('copies of a replaced or deleted voice-over are deleted', () async {
    final file = await open('clip.mp4', langs: ['en', 'ja']);
    await session.audio.play('en');
    final old = session.audio.copy!.path;
    await session.audio.play('ja');
    expect(copies(file), hasLength(2));

    library.voiceOverFile(file, 'en').writeAsStringSync('a new voice');
    await session.audio.play('en');
    expect(copies(file), hasLength(2));
    expect(copies(file), isNot(contains(old)));

    session.deleteOutput(JobKind.voiceOver, lang: 'ja');
    expect(copies(file), [session.audio.copy!.path]);
    session.deleteOutput(JobKind.voiceOver, lang: 'en');
    await pumpEventQueue();
    expect(copies(file), isEmpty);
  });

  test('a copy that cannot be played is not kept', () async {
    final file = await open('clip.mp4');
    await session.audio.play('en');
    playback.failFor = p.basename(session.audio.copy!.path);
    await session.audio.play(null);
    await expectLater(
      session.audio.play('en'),
      throwsA(isA<PlaybackException>()),
    );
    expect(loaded(), 'clip.mp4');
    expect(copies(file), isEmpty);
  });

  test('a video gets a copy in a container like its own', () async {
    await open('clip.mp4');
    await session.audio.play('en');
    expect(media.calls, contains('addVoiceOver voiceover.m4a picture'));
    expect(p.extension(loaded()), '.mp4');
    await open('clip.webm');
    await session.audio.play('en');
    expect(p.extension(loaded()), '.mkv');
  });

  test('the sound carries on while a voice-over is prepared', () async {
    final hold = media.voiceHold = Completer<void>();
    final file = await open('clip.mp4');
    final choosing = session.audio.play('en');
    await pumpEventQueue();
    expect(session.audio.preparing, isTrue);
    expect(session.audio.makingCopy, isTrue);
    expect(session.audio.chosen, 'en');
    expect(session.audio.lang, isNull);
    expect(loaded(), 'clip.mp4');

    await session.audio.play(null);
    expect(session.audio.preparing, isFalse);
    expect(session.audio.makingCopy, isFalse);
    hold.complete();
    await choosing;
    expect(loaded(), 'clip.mp4');
    expect(session.audio.lang, isNull);
    expect(copies(file), isEmpty);
  });

  test('a copy that cannot be made leaves the sound as it was', () async {
    final file = await open('clip.mp4');
    media.failOn = 'addVoiceOver';
    await expectLater(session.audio.play('en'), throwsA(isA<MediaException>()));
    expect(loaded(), 'clip.mp4');
    expect(session.audio.lang, isNull);
    expect(session.audio.preparing, isFalse);
    expect(copies(file), isEmpty);
  });

  test(
    'a voice-over that cannot be played goes back to the original',
    () async {
      await open('a.mp3');
      playback.failFor = 'voiceover.m4a';
      await expectLater(
        session.audio.play('en'),
        throwsA(isA<PlaybackException>()),
      );
      expect(loaded(), 'a.mp3');
      expect(session.audio.lang, isNull);
    },
  );

  test('deleting the voice-over playing goes back to the original', () async {
    await open('a.mp3');
    await session.audio.play('en');
    session.deleteOutput(JobKind.voiceOver, lang: 'en');
    await pumpEventQueue();
    expect(loaded(), 'a.mp3');
    expect(session.audio.lang, isNull);
  });

  testWidgets('the sheet offers the original and each voice-over', (
    tester,
  ) async {
    await tester.runAsync(() => open('a.mp3', langs: ['en', 'ja']));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AudioButton(session: session)),
      ),
    );
    await tester.tap(find.byTooltip('Audio'));
    await tester.pumpAndSettle();
    expect(find.text('Original'), findsOneWidget);
    expect(find.text('Original underneath'), findsNothing);
    await tester.tap(find.text('Japanese voice-over'));
    await tester.pumpAndSettle();
    expect(find.text('Original'), findsNothing);
    expect(session.audio.lang, 'ja');

    await tester.tap(find.byTooltip('Audio'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Original underneath'));
    await tester.pumpAndSettle();
    expect(session.settings.originalUnderneath, isTrue);
    expect(media.calls, contains('addVoiceOver voiceover.ja.m4a underneath'));
  });

  testWidgets('a recording without a voice-over has no Audio button', (
    tester,
  ) async {
    await tester.runAsync(() => open('a.mp3', langs: const []));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AudioButton(session: session)),
      ),
    );
    expect(find.byTooltip('Audio'), findsNothing);
  });

  test('a picture moves to the video that takes its place', () {
    final first = VideoPlayerController.file(File('a.mp4'));
    final second = VideoPlayerController.file(File('b.mp4'));
    final picture = VideoPicture(first);
    var told = 0;
    picture
      ..addListener(() => told++)
      ..controller = second;
    expect(picture.controller, second);
    expect(told, 1);
    second.value = second.value.copyWith(isInitialized: true);
    expect(told, 2);
    first.value = first.value.copyWith(isInitialized: true);
    expect(told, 2);
  });
}
