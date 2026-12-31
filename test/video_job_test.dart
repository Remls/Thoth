import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Brightness, Size;
import 'package:path/path.dart' as p;
import 'package:thoth/editing/trim.dart';
import 'package:thoth/export/branding.dart';
import 'package:thoth/export/export_recording.dart';
import 'package:thoth/export/exported_texts.dart';
import 'package:thoth/export/pen_strokes.dart';
import 'package:thoth/export/share_options.dart';
import 'package:thoth/export/video_job.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/languages/languages.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';
import 'package:thoth/media/media_tools.dart';
import 'package:thoth/on_screen_text/screen_text.dart';
import 'package:thoth/subtitles/srt.dart';
import 'package:thoth/subtitles/subtitle_painter.dart';
import 'package:thoth/subtitles/subtitle_tracks.dart';
import 'package:thoth/ui/progress_text.dart';
import 'package:thoth/ui/theme.dart';

import 'fake_media_tools.dart';

void main() {
  late Directory root;
  late Library library;

  File touch(String rel, [String content = '']) {
    return File(p.joinAll([root.path, ...rel.split('/')]))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('video_job_test');
    library = Library(root);
  });

  tearDown(() => root.deleteSync(recursive: true));

  Uint8List pcm(List<int> samples) {
    final data = ByteData(samples.length * 2);
    for (var i = 0; i < samples.length; i++) {
      data.setInt16(i * 2, samples[i], Endian.little);
    }
    return data.buffer.asUint8List();
  }

  test('levels map loudness to 0 to 1, one value per frame', () {
    final silent = List.filled(4, 0);
    final quiet = List.filled(4, 33);
    final loud = [32767, -32767, 32767, -32767];
    final levels = levelsFromPcm(
      pcm([...silent, ...quiet, ...loud]),
      sampleRate: 8,
      fps: 2,
    );
    expect(levels, hasLength(3));
    expect(levels[0], 0);
    expect(levels[1], 0);
    expect(levels[2], 1);
  });

  test('a reading wider than its word does not run into the next', () {
    final lines = subtitleReadings(
      '｜湖《みずうみ》｜畔《はん》で｜休《やす》む',
      const Size(1920, 1080),
      null,
    );
    expect(lines, hasLength(1));
    final readings = lines.single;
    expect(readings.map((r) => r.$1), ['みずうみ', 'はん', 'やす']);
    for (var k = 1; k < readings.length; k++) {
      expect(
        readings[k].$2.left,
        greaterThanOrEqualTo(readings[k - 1].$2.right - 0.01),
      );
    }
  });

  test('levels keep time when the rate does not divide evenly', () {
    final levels = levelsFromPcm(
      pcm(List.filled(8000 * 60, 1000)),
      sampleRate: 8000,
      fps: 24,
    );
    expect(levels, hasLength(24 * 60));
  });

  test('subtitles are sized from the shorter side of the frame', () {
    const text = 'A line of subtitles';
    final wide = subtitleReach(text, const Size(1920, 1080), null);
    final tall = subtitleReach(text, const Size(1080, 1920), null);
    expect(tall, closeTo(wide, 1));
  });

  test('larger subtitle sizes reach further up the frame', () {
    const text = 'A line of subtitles';
    const frame = Size(1920, 1080);
    final reaches = [
      for (final size in SubtitleSize.values)
        subtitleReach(text, frame, null, scale: size.scale),
    ];
    expect(reaches[0], lessThan(reaches[1]));
    expect(reaches[1], lessThan(reaches[2]));
    expect(SubtitleSize.named('large'), SubtitleSize.large);
    expect(SubtitleSize.named(null), SubtitleSize.medium);
  });

  test('smoothed levels rise quickly and fall slowly', () {
    final smooth = smoothLevels([1, 0, 0]);
    expect(smooth[0], closeTo(0.6, 1e-9));
    expect(smooth[1], closeTo(0.51, 1e-9));
    expect(smooth[2], lessThan(smooth[1]));
  });

  test('subtitle tracks list the transcript, then translations', () {
    final rec = touch('a.mp3');
    final languages = LanguageList(root);
    expect(subtitleTracks(library, rec, languages), isEmpty);
    touch('.a/transcript.srt', '1\n00:00:01,000 --> 00:00:02,000\nhi\n');
    for (final name in ['ko', 'ar', 'dv']) {
      touch(
        '.a/translation.$name.srt',
        '1\n00:00:01,000 --> 00:00:02,000\nx\n',
      );
    }
    touch('.a/translation.srt', '1\n00:00:01,000 --> 00:00:02,000\nx\n');
    expect(subtitleTracks(library, rec, languages), const [
      SubtitleTrack.transcript(),
      SubtitleTrack.translation('ar'),
      SubtitleTrack.translation('dv'),
      SubtitleTrack.translation('en'),
      SubtitleTrack.translation('ko'),
    ]);
  });

  test('an export starts on the wanted track when there is one', () {
    const tracks = [
      SubtitleTrack.transcript(),
      SubtitleTrack.translation('en'),
      SubtitleTrack.translation('ja'),
    ];
    expect(
      startingTrack(tracks, const SubtitleTrack.translation('ja')),
      const SubtitleTrack.translation('ja'),
    );
    expect(
      startingTrack(tracks, const SubtitleTrack.translation('ko')),
      const SubtitleTrack.transcript(),
    );
    expect(startingTrack(tracks, null), const SubtitleTrack.transcript());
    expect(startingTrack(const [], const SubtitleTrack.transcript()), isNull);
  });

  test(
    'subtitles drop readings, mark speaker changes, and show within a cue',
    () {
      final rec = touch('a.mp3');
      touch(
        '.a/translation.ja.srt',
        '1\n00:00:01,000 --> 00:00:02,000\n'
            'Speaker 1: ｜東京《とうきょう》へ\nSpeaker 2: はい\n',
      );
      final cues = subtitleCues(
        library,
        rec,
        const SubtitleTrack.translation('ja'),
        splitAt: 80,
      );
      expect(subtitleAt(cues, 0.5), isNull);
      expect(subtitleAt(cues, 1.5), '– 東京へ\n– はい');
      expect(subtitleAt(cues, 2.5), isNull);
    },
  );

  test('subtitles mark speakers as the user moved their lines', () {
    final rec = touch('a.mp3');
    const srt =
        '1\n00:00:01,000 --> 00:00:02,000\nSpeaker 1: One\nSpeaker 2: Two\n';
    touch('.a/transcript.srt', srt);
    touch('.a/translation.srt', srt);
    touch('.a/metadata.json', '{"speakerOverrides": {"0:1": "1"}}');
    for (final track in const [
      SubtitleTrack.transcript(),
      SubtitleTrack.translation('en'),
    ]) {
      expect(
        subtitleAt(subtitleCues(library, rec, track, splitAt: 80), 1.5),
        'One\nTwo',
      );
    }
  });

  test('the shortest of overlapping subtitles is shown', () {
    final cues = [
      Cue(0, 10, [CueItem(null, 'long')]),
      Cue(2, 4, [CueItem(null, 'short')]),
    ];
    expect(
      [
        for (final at in [1.0, 3.0, 5.0]) subtitleAt(cues, at),
      ],
      ['long', 'short', 'long'],
    );
  });

  testWidgets('a video with overlapping subtitles shows each in turn', (
    tester,
  ) async {
    final rec = touch('a.mp4', 'abc');
    touch(
      '.a/transcript.srt',
      '1\n00:00:00,000 --> 00:00:03,000\nlong line of text\n\n'
          '2\n00:00:01,000 --> 00:00:02,000\ni\n',
    );
    final media = FakeMediaTools()..size = (width: 640, height: 360);
    final job = VideoJob(
      library: library,
      recording: library.describe(rec),
      languages: LanguageList(root),
      media: media,
      video: File(p.join(root.path, 'out.mp4')),
      colors: darkVariant(appColorScheme(Brightness.dark)),
      options: const RecordingShareOptions(
        subtitles: SubtitleTrack.transcript(),
        watermark: Watermark.none,
      ),
    );
    await tester.runAsync(job.run);
    expect(job.state, JobState.done, reason: job.error);
    final frames = media.burnedFrames;
    expect(frames[25], frames[5]);
    expect(listEquals(frames[15], frames[5]), isFalse);
  });

  test('subtitles keep furigana only when asked and it exists', () {
    final rec = touch('a.mp3');
    const track = SubtitleTrack.translation('ja');
    touch('.a/translation.ja.srt', '1\n00:00:01,000 --> 00:00:02,000\n東京へ\n');
    expect(
      subtitleAt(
        subtitleCues(library, rec, track, readings: true, splitAt: 80),
        1.5,
      ),
      '東京へ',
    );
    touch(
      '.a/furigana.ja.srt',
      '1\n00:00:01,000 --> 00:00:02,000\n｜東京《とうきょう》へ\n',
    );
    expect(
      subtitleAt(
        subtitleCues(library, rec, track, readings: true, splitAt: 80),
        1.5,
      ),
      '｜東京《とうきょう》へ',
    );
    expect(
      subtitleAt(subtitleCues(library, rec, track, splitAt: 80), 1.5),
      '東京へ',
    );
  });

  test('the nib eases at the edges and lifts partway between close lines', () {
    final cues = [
      Cue(1, 2, [const CueItem(null, 'a')]),
      Cue(2, 3, [const CueItem(null, 'b')]),
      Cue(5, 6, [const CueItem(null, 'c')]),
    ];
    final spans = penSpans(cues);
    expect(spans, [
      (start: 1.0, end: 2.0),
      (start: 2.0, end: 3.0),
      (start: 5.0, end: 6.0),
    ]);
    expect(penAt(spans, 0.5), 0);
    expect(penAt(spans, 1.125), closeTo(0.5, 1e-9));
    expect(penAt(spans, 1.5), 1);
    expect(penAt(spans, 2.125), closeTo(0.5, 1e-9));
    expect(penAt(spans, 2.5), 1);
    expect(penAt(spans, 3.125), closeTo(0.5, 1e-9));
    expect(penAt(spans, 4), 0);
    expect(penAt(spans, 5.5), 1);
  });

  test('strokes show from the nib touching until they fade', () {
    const spans = <Span>[(start: 1, end: 3)];
    expect(strokesShow(spans, 1.2), isFalse);
    expect(strokesShow(spans, 1.3), isTrue);
    expect(strokesShow(spans, 4.4), isTrue);
    expect(strokesShow(spans, 4.6), isFalse);
  });

  test('the moon trails the nib, overshoots and settles', () {
    const spans = <Span>[(start: 1, end: 3)];
    expect(moonAt(spans, 0.5), closeTo(0, 1e-9));
    expect(moonAt(spans, 1.125), lessThan(penAt(spans, 1.125)));
    final after = [for (var t = 1.2; t < 1.8; t += 0.01) moonAt(spans, t)];
    expect(after.reduce((a, b) => a > b ? a : b), greaterThan(1));
    expect(moonAt(spans, 2.5), closeTo(1, 0.01));
  });

  testWidgets('an audio recording becomes one frame per tick of video', (
    tester,
  ) async {
    final rec = touch('a.mp3', 'abc');
    touch('.a/transcript.srt', '1\n00:00:01,000 --> 00:00:02,000\nhi\n');
    final media = FakeMediaTools();
    final video = File(p.join(root.path, 'out.mp4'));
    final job = VideoJob(
      library: library,
      recording: library.describe(rec),
      languages: LanguageList(root),
      media: media,
      video: video,
      colors: darkVariant(appColorScheme(Brightness.dark)),
      options: const RecordingShareOptions(
        subtitles: SubtitleTrack.transcript(),
      ),
    );
    await tester.runAsync(job.run);

    expect(job.state, JobState.done, reason: job.error);
    expect(media.calls, [
      'duration a.mp3',
      'levels a.mp3 0.0 3.0',
      'encode a.mp3 720 $videoFps 3.0s circle 392 band 86 10',
    ]);
    expect(media.backgroundSize, 720 * 720 * 4);
    expect(media.frameSizes, hasLength(3 * videoFps));
    expect(media.frameSizes.toSet(), {392 * 392 * 4});
    expect(media.bandSizes, hasLength(30));
    expect(media.bandSizes.toSet(), {720 * 86 * 4});
    expect(video.readAsStringSync(), 'video ${3 * videoFps}');
  });

  testWidgets('a video gets a subtitle band for each tenth of a second', (
    tester,
  ) async {
    final rec = touch('a.mp4', 'abc');
    touch('.a/transcript.srt', '1\n00:00:01,000 --> 00:00:02,000\nhi\n');
    final media = FakeMediaTools();
    final video = File(p.join(root.path, 'out.mp4'));
    final job = VideoJob(
      library: library,
      recording: library.describe(rec),
      languages: LanguageList(root),
      media: media,
      video: video,
      colors: darkVariant(appColorScheme(Brightness.dark)),
      options: const RecordingShareOptions(
        subtitles: SubtitleTrack.transcript(),
      ),
    );
    await tester.runAsync(job.run);

    expect(job.state, JobState.done, reason: job.error);
    expect(media.calls, [
      'size a.mp4',
      'duration a.mp4',
      'streams a.mp4',
      'burn a.mp4 64x36 3.0s sound band 8 10 card 90x${64 * 36 * 4} 30 '
          'jingle ${File('assets/audio/end_card.opus').lengthSync()} '
          'corner 2 0 30',
    ]);
    expect(media.frameSizes, hasLength(30));
    expect(media.frameSizes.toSet(), {64 * 8 * 4});
    expect(video.readAsStringSync(), 'video 30');
  });

  testWidgets('a larger subtitle size makes a taller band', (tester) async {
    final rec = touch('a.mp4', 'abc');
    touch('.a/transcript.srt', '1\n00:00:01,000 --> 00:00:02,000\nhi\n');
    final media = FakeMediaTools();
    media.size = (width: 640, height: 360);
    final job = VideoJob(
      library: library,
      recording: library.describe(rec),
      languages: LanguageList(root),
      media: media,
      video: File(p.join(root.path, 'out.mp4')),
      colors: darkVariant(appColorScheme(Brightness.dark)),
      options: const RecordingShareOptions(
        subtitles: SubtitleTrack.transcript(),
        watermark: Watermark.none,
        subtitleSize: SubtitleSize.large,
      ),
    );
    await tester.runAsync(job.run);

    expect(job.state, JobState.done, reason: job.error);
    final band = int.parse(media.calls.last.split(' ')[6]);
    final medium = subtitleReach('hi', const Size(640, 360), null).ceil();
    expect(band, greaterThan(medium + 3));
  });

  for (final (watermark, extra) in [
    (Watermark.none, ''),
    (Watermark.icon, ' corner 2 0 30'),
  ]) {
    testWidgets('a video with watermark ${watermark.name} has no end card', (
      tester,
    ) async {
      final rec = touch('a.mp4', 'abc');
      touch('.a/transcript.srt', '1\n00:00:01,000 --> 00:00:02,000\nhi\n');
      final media = FakeMediaTools();
      final job = VideoJob(
        library: library,
        recording: library.describe(rec),
        languages: LanguageList(root),
        media: media,
        video: File(p.join(root.path, 'out.mp4')),
        colors: darkVariant(appColorScheme(Brightness.dark)),
        options: RecordingShareOptions(
          subtitles: const SubtitleTrack.transcript(),
          watermark: watermark,
        ),
      );
      await tester.runAsync(job.run);

      expect(job.state, JobState.done, reason: job.error);
      expect(media.calls.last, 'burn a.mp4 64x36 3.0s sound band 8 10$extra');
      expect(media.cornerFrames, watermark == Watermark.icon ? 90 : 0);
    });
  }

  group('with a voice-over', () {
    late File rec;
    late FakeMediaTools media;
    late Directory out;

    void setUpRecording(String name) {
      rec = touch(name, 'abcdefghij');
      library.voiceOverFile(rec, 'ja')
        ..createSync(recursive: true)
        ..writeAsStringSync('ABCDEFGHIJ');
      media = FakeMediaTools();
      out = Directory(p.join(root.path, 'out'))..createSync();
    }

    Future<File> export({bool underneath = false, TrimRange? trim}) =>
        exportRecording(
          library,
          media,
          library.describe(rec),
          out,
          voice: (lang: 'ja', underneath: underneath),
          trim: trim,
        );

    final trim = TrimRange(1000, 4000, 10000);

    test('a sound recording is shared as the voice-over', () async {
      setUpRecording('a.mp3');
      final file = await export();
      expect(p.basename(file.path), 'a.m4a');
      expect(file.readAsStringSync(), 'ABCDEFGHIJ');
      expect((await export(trim: trim)).readAsStringSync(), 'BCD');
      expect(out.listSync(), hasLength(1));
    });

    test('the original underneath is mixed for the kept part only', () async {
      setUpRecording('a.mp3');
      await export(underneath: true, trim: trim);
      expect(
        media.calls.last,
        'addVoiceOver voiceover.ja.m4a underneath clip 1.0 3.0',
      );
      expect(out.listSync(), hasLength(1));
    });

    test('a whole video keeps its picture as it is', () async {
      setUpRecording('a.webm');
      final file = await export();
      expect(p.basename(file.path), 'a.mkv');
      expect(media.calls.last, 'addVoiceOver voiceover.ja.m4a picture');
    });

    test('a trimmed video takes the same part of the voice-over', () async {
      setUpRecording('a.mp4');
      await export(trim: trim);
      expect(
        media.calls.last,
        'trim a.mp4 1.0 3.0 picture with voiceover.ja.m4a clip 1.0 3.0',
      );
      await export(underneath: true, trim: trim);
      expect(media.calls.last, 'trim a.mp4 1.0 3.0 picture with sound.m4a');
      expect(out.listSync(), hasLength(1));
    });

    test('each stage of a copy says how much of it is done', () async {
      Future<List<Object>> reports({
        required bool underneath,
        TrimRange? trim,
      }) async {
        final all = <Object>[];
        await exportRecording(
          library,
          media,
          library.describe(rec),
          out,
          voice: (lang: 'ja', underneath: underneath),
          trim: trim,
          report: (fraction, text, done) =>
              all.add(((fraction * 100).round(), statusLine(text, done: done))),
        );
        return all;
      }

      setUpRecording('a.mp4');
      final four = TrimRange(1000, 5000, 10000);
      expect(await reports(underneath: true, trim: four), [
        (0, 'Adding the voice-over (0:00 of 0:04)'),
        (25, 'Adding the voice-over (0:02 of 0:04)'),
        (50, 'Writing the file (0:00 of 0:04)'),
        (75, 'Writing the file (0:02 of 0:04)'),
      ]);
      expect(await reports(underneath: false, trim: four), [
        (0, 'Writing the file (0:00 of 0:04)'),
        (50, 'Writing the file (0:02 of 0:04)'),
      ]);
    });

    testWidgets('made videos use it as their sound', (tester) async {
      for (final (name, underneath, call) in [
        ('a.mp3', false, 'encode voiceover.ja.m4a'),
        ('a.mp3', true, 'encode sound.m4a'),
        ('b.mp4', false, 'with voiceover.ja.m4a clip 1.0 3.0'),
        ('b.mp4', true, 'with sound.m4a'),
      ]) {
        setUpRecording(name);
        final colors = darkVariant(appColorScheme(Brightness.dark));
        final video = File(p.join(out.path, 'out.mp4'));
        final voice = (lang: 'ja', underneath: underneath);
        final recording = library.describe(rec);
        final job = VideoJob(
          library: library,
          recording: recording,
          languages: LanguageList(root),
          media: media,
          video: video,
          colors: colors,
          options: RecordingShareOptions(
            watermark: Watermark.icon,
            trim: trim,
            voice: voice,
          ),
        );
        final statuses = <String>{};
        job.addListener(() => statuses.add(job.status));
        await tester.runAsync(job.run);
        expect(job.state, JobState.done, reason: job.error);
        expect(
          statuses.where((s) => s.startsWith('Adding')),
          underneath
              ? [
                  'Adding the voice-over (0:00 of 0:03)',
                  'Adding the voice-over (0:02 of 0:03)',
                ]
              : isEmpty,
        );
        expect(media.calls.last, contains(call));
        expect(out.listSync(), hasLength(1));
        if (!recording.isVideo) {
          expect(
            media.calls,
            contains(
              underneath
                  ? 'levels sound.m4a 0.0 3.0'
                  : 'levels voiceover.ja.m4a 1.0 3.0',
            ),
          );
        }
      }
    });
  });

  testWidgets('a trimmed audio recording makes only the kept part', (
    tester,
  ) async {
    final rec = touch('a.mp3', 'abcdefghij');
    final media = FakeMediaTools();
    final job = VideoJob(
      library: library,
      recording: library.describe(rec),
      languages: LanguageList(root),
      media: media,
      video: File(p.join(root.path, 'out.mp4')),
      colors: darkVariant(appColorScheme(Brightness.dark)),
      options: RecordingShareOptions(trim: TrimRange(1500, 4000, 10000)),
    );
    await tester.runAsync(job.run);

    expect(job.state, JobState.done, reason: job.error);
    expect(media.calls, [
      'duration a.mp3',
      'levels a.mp3 1.5 2.5',
      'encode a.mp3 720 $videoFps 2.5s circle 392 clip 1.5 2.5',
    ]);
    expect(media.frameSizes, hasLength(60));
    expect(job.progress, closeTo(59 / 60, 1e-9));
    expect(job.moment.value?.frame, hasLength(720 * 720 * 4));
  });

  testWidgets('a trimmed video makes only the kept part', (tester) async {
    final rec = touch('a.mp4', 'abcdefghij');
    final media = FakeMediaTools();
    final job = VideoJob(
      library: library,
      recording: library.describe(rec),
      languages: LanguageList(root),
      media: media,
      video: File(p.join(root.path, 'out.mp4')),
      colors: darkVariant(appColorScheme(Brightness.dark)),
      options: RecordingShareOptions(
        watermark: Watermark.icon,
        trim: TrimRange(1500, 4000, 10000),
      ),
    );
    await tester.runAsync(job.run);

    expect(job.state, JobState.done, reason: job.error);
    expect(
      media.calls.last,
      'burn a.mp4 64x36 2.5s sound clip 1.5 2.5 corner 2 0 30',
    );
    expect(media.frameSizes, isEmpty);
    expect(media.cornerFrames, 75);
    expect(job.moment.value?.source, closeTo(1.5, 1e-9));
    expect(job.moment.value?.frame, isNull);
  });

  testWidgets('cancelling while the sound is mixed leaves nothing behind', (
    tester,
  ) async {
    final rec = touch('a.mp3', 'abcdefghij');
    library.voiceOverFile(rec, 'ja')
      ..createSync(recursive: true)
      ..writeAsStringSync('ABCDEFGHIJ');
    final out = Directory(p.join(root.path, 'out'))..createSync();
    final media = FakeMediaTools();
    final job = VideoJob(
      library: library,
      recording: library.describe(rec),
      languages: LanguageList(root),
      media: media,
      video: File(p.join(out.path, 'out.mp4')),
      colors: darkVariant(appColorScheme(Brightness.dark)),
      options: const RecordingShareOptions(
        voice: (lang: 'ja', underneath: true),
      ),
    );
    await tester.runAsync(() async {
      final hold = media.voiceHold = Completer();
      final running = job.run();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      job.cancel();
      hold.complete();
      await running;
    });
    expect(media.calls.last, 'addVoiceOver voiceover.ja.m4a underneath');
    expect(job.state, JobState.cancelled);
    expect(out.listSync(), isEmpty);
  });

  test('sharing draws a new video only when something is added', () {
    final sound = library.describe(touch('a.mp3'));
    final video = library.describe(touch('b.mp4'));
    const plain = RecordingShareOptions(watermark: Watermark.none);
    expect(plain.drawsVideo(sound), isFalse);
    expect(plain.drawsVideo(video), isFalse);
    expect(const RecordingShareOptions().drawsVideo(sound), isFalse);
    expect(const RecordingShareOptions().drawsVideo(video), isTrue);
    expect(
      const RecordingShareOptions(asVideo: true).drawsVideo(sound),
      isTrue,
    );
  });

  test('the corner logo follows the shorter side', () {
    expect(cornerLogoSize(200, 112.5), (size: 112.5 * 0.11, margin: 4.5));
    expect(cornerLogoSize(112.5, 200), cornerLogoSize(200, 112.5));
    expect(cornerLogoBox(1080, 1920), (size: 118, margin: 42));
    expect(cornerLogoBox(1920, 1080), cornerLogoBox(1080, 1920));
  });

  group('translated on-screen text', () {
    const sign = ScreenText(
      id: 'a',
      start: 1,
      end: 2,
      text: 'Hafentor',
      box: (left: 0.1, top: 0, width: 0.8, height: 0.2),
      translations: {'en': 'Gate'},
    );

    testWidgets('is drawn over the video while it shows', (tester) async {
      final rec = touch('a.mp4', 'abc');
      writeScreenTexts(library, rec, [sign]);
      final media = FakeMediaTools()..size = (width: 640, height: 360);
      final job = VideoJob(
        library: library,
        recording: library.describe(rec),
        languages: LanguageList(root),
        media: media,
        video: File(p.join(root.path, 'out.mp4')),
        colors: darkVariant(appColorScheme(Brightness.dark)),
        options: const RecordingShareOptions(
          textsIn: 'en',
          watermark: Watermark.none,
        ),
      ) as VideoSubtitlesJob;
      await tester.runAsync(job.run);
      expect(job.state, JobState.done, reason: job.error);
      expect(media.calls.last, contains(' texts '));
      expect(media.calls.last, isNot(contains(' band ')));
      expect(media.textFrames, hasLength(15));
      bool drawn(int i) => media.textFrames[i].any((byte) => byte != 0);
      expect(
        [for (var i = 0; i < 15; i++) drawn(i)],
        [for (var i = 0; i < 15; i++) i >= 5 && i < 10],
      );
      final place = job.texts!.placedIn(const Size(640, 360)).places['a']!;
      expect(place.top, greaterThan(72));
    });

    test('follows a trim, and keeps clear of the logo', () {
      final rec = library.describe(touch('a.mp4', 'abc'));
      writeScreenTexts(library, rec.file, [sign]);
      final texts = RecordingShareOptions(
        textsIn: 'en',
        trim: TrimRange(500, 1500, 3000),
      ).texts(library, rec, LanguageList(root))!;
      expect((texts.texts.single.start, texts.texts.single.end), (0.5, 1));
      expect(texts.firstShown, 0.5);
      const size = Size(300, 600);
      final wide = ExportedTexts(
        [
          sign.copyWith(translations: {'en': 'A long line about the harbour'}),
        ],
        texts.language,
        logo: true,
      ).placedIn(size).places['a']!;
      final logo = cornerLogoSize(size.width, size.height);
      expect(wide.top, greaterThan(logo.margin + logo.size));
    });

    test('makes sharing draw a new video', () {
      expect(
        const RecordingShareOptions(
          watermark: Watermark.none,
          textsIn: 'en',
        ).drawsVideo(library.describe(touch('b.mp4'))),
        isTrue,
      );
    });
  });
}
