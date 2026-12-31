import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/importing/link_import.dart';
import 'package:thoth/importing/link_read.dart';
import 'package:thoth/importing/video_downloader.dart';
import 'package:thoth/importing/video_quality.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';

import 'fake_video_downloader.dart';

VideoLink _video({String? title, String? ext, String? site, int? seconds}) =>
    VideoLink('https://example.com/v', (
      title: title,
      description: null,
      duration: seconds == null ? null : Duration(seconds: seconds),
      ext: ext,
      site: site,
      formats: const [],
      saved: null,
    ));

VideoInfo _details({
  String? saved,
  String? description,
  int? seconds,
  List<VideoFormat> formats = const [],
}) => (
  title: 'Clip',
  description: description,
  duration: seconds == null ? null : Duration(seconds: seconds),
  ext: 'mp4',
  site: null,
  formats: formats,
  saved: saved,
);

void main() {
  late Directory root;
  late Library library;

  setUp(() {
    root = Directory.systemTemp.createTempSync('link_import_test');
    library = Library(root);
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('craigRecordingName uses the start time', () {
    expect(
      craigRecordingName(DateTime(2026, 1, 2, 3, 4)),
      'Craig 2026-01-02 03.04',
    );
    expect(craigRecordingName(null), 'Craig recording');
  });

  test('videoRecordingName keeps what a file name can hold', () {
    expect(videoRecordingName('A walk: part 1/2?'), 'A walk part 1 2');
    expect(videoRecordingName('  ..hidden  '), 'hidden');
    expect(videoRecordingName(null), 'Video');
    expect(videoRecordingName('///'), 'Video');
    expect(videoRecordingName('x' * 100), 'x' * 80);
  });

  test('findWebLink finds the first link in text', () {
    expect(
      findWebLink('Look: https://example.com/a?b=1 and http://x.y'),
      'https://example.com/a?b=1',
    );
    expect(findWebLink('no link here'), isNull);
  });

  test('a video link describes what it holds', () {
    expect(
      _video(site: 'TikTok', ext: 'mp4', seconds: 42).description,
      'TikTok video, 0:42',
    );
    expect(_video(site: 'Youtube', ext: 'mp4').description, 'YouTube video');
    expect(_video(ext: 'm4a', seconds: 75).description, 'Audio, 1:15');
    expect(_video(ext: 'm4a').ext, '.m4a');
    expect(_video(ext: 'mhtml').ext, '.mp4');
    expect(_video(title: 'A: b').suggestedName, 'A b');
    expect(
      VideoLink(
        'https://example.com/v',
        _details(),
        quality: (choice: QualityChoice.sound, limitMb: 100),
      ).ext,
      '.m4a',
    );
  });

  group('VideoImportJob', () {
    late FakeVideoDownloader downloader;
    late Directory folder;

    VideoImportJob importing(
      String stem, {
      String? saved,
      VideoQuality quality = defaultQuality,
    }) => VideoImportJob(
      library: library,
      url: 'https://example.com/v',
      info: saved == null ? null : _details(saved: saved),
      quality: quality,
      folder: folder,
      outputStem: stem,
      downloader: downloader,
    );

    setUp(() {
      downloader = FakeVideoDownloader();
      folder = Directory(p.join(root.path, 'clips'));
    });

    test('moves the download into the folder under its name', () async {
      final job = importing('Clip');
      final progress = <double?>[];
      final statuses = <String>[];
      job.addListener(() {
        progress.add(job.progress);
        statuses.add(job.status);
      });
      await job.run();

      expect(statuses.toSet().take(3), [
        'Starting yt-dlp',
        'Downloading webpage',
        'Downloading (50%)',
      ]);

      expect(job.state, JobState.done);
      expect(job.result?.path, p.join(folder.path, 'Clip.mp4'));
      expect(job.result?.readAsStringSync(), 'video');
      expect(readMeta(library, job.result!).importedAt, isNotNull);
      expect(
        readMeta(library, job.result!).importedFrom,
        'https://example.com/v',
      );
      expect(progress, containsAllInOrder([0.5, 1.0]));
      expect(folder.listSync().map((e) => p.basename(e.path)).toSet(), {
        'Clip.mp4',
        '.Clip',
      });
    });

    test('counts the picture and the sound as two parts', () async {
      downloader
        ..lines = const ['[info] abc: Downloading 1 format(s): 137+140']
        ..steps = const [0, 0.5, 1, 0, 0.5, 1];
      final job = importing('Clip');
      final seen = <(int?, String)>[];
      job.addListener(() {
        if (job.status.startsWith('File')) {
          seen.add((job.partCount?.done, job.status));
        }
      });
      await job.run();

      expect(job.state, JobState.done);
      expect(seen, [
        (0, 'File 1 of 2: downloading (0%)'),
        (0, 'File 1 of 2: downloading (50%)'),
        (0, 'File 1 of 2: downloading (100%)'),
        (1, 'File 2 of 2: downloading (0%)'),
        (1, 'File 2 of 2: downloading (50%)'),
        (1, 'File 2 of 2: downloading (100%)'),
      ]);
    });

    test('says it is finishing once every file is downloaded', () async {
      downloader
        ..lines = const ['[info] abc: Downloading 1 format(s): 137+140']
        ..steps = const [0.5, 1, 0.1, 1]
        ..lastLines = const [
          '[Merger] Merging formats into "/data/x/video.mp4"',
          'Deleting original file /data/x/video.f137.mp4 (pass -k to keep)',
        ];
      final job = importing('Clip');
      final seen = <(String, double?)>[];
      job.addListener(() => seen.add((job.status, job.progress)));
      await job.run();

      expect(job.state, JobState.done);
      final statuses = [for (final (status, _) in seen) status];
      expect(seen, contains(('Finishing', null)));
      expect(statuses, isNot(contains(startsWith('Merging'))));
      expect(statuses, isNot(contains(startsWith('Deleting'))));
    });

    test('fails with what yt-dlp said and leaves nothing', () async {
      downloader.failure = const DownloadFailure('Unsupported URL');
      final job = importing('Clip');
      await job.run();

      expect(job.state, JobState.failed);
      expect(job.error, 'Unsupported URL');
      expect(folder.listSync(), isEmpty);
    });

    test('downloads from the saved details, then deletes them', () async {
      final saved = File(p.join(root.path, 'saved.json'))
        ..writeAsStringSync('{}');
      final job = importing('Clip', saved: saved.path);
      await job.run();

      expect(job.state, JobState.done);
      expect(downloader.calls, [
        'download https://example.com/v',
        'from ${saved.path}',
      ]);
      expect(saved.existsSync(), isFalse);
    });

    test('stores the title and description of the video', () async {
      final job = VideoImportJob(
        library: library,
        url: 'https://example.com/v',
        info: _details(description: 'About tides.\n\n#tides\n'),
        folder: folder,
        outputStem: 'My name',
        downloader: downloader,
      );
      await job.run();

      expect(job.state, JobState.done);
      final meta = readMeta(library, job.result!);
      expect(meta.originalTitle, 'Clip');
      expect(meta.description, 'About tides.\n\n#tides');
    });

    test('reads the link again when the saved details are stale', () async {
      downloader.savedStale = true;
      final job = importing('Clip', saved: '/gone.json');
      await job.run();

      expect(job.state, JobState.done);
      expect(downloader.calls, [
        'download https://example.com/v',
        'from /gone.json',
        'download https://example.com/v',
      ]);
    });

    test('a download that breaks off midway is not started over', () async {
      downloader
        ..savedStale = true
        ..stalled = const [0.4];
      final job = importing('Clip', saved: '/gone.json');
      await job.run();

      expect(job.state, JobState.failed);
      expect(downloader.calls, hasLength(2));
    });

    group('while the link is being read', () {
      late LinkRead read;

      setUp(() {
        downloader.hold = Completer<void>();
        read = LinkRead(downloader, 'https://example.com/v');
      });

      VideoImportJob reading({bool named = false}) => VideoImportJob(
        library: library,
        url: read.url,
        read: read,
        named: named,
        folder: folder,
        outputStem: 'example.com',
        downloader: downloader,
      );

      test('waits for the details, then takes the name from them', () async {
        final job = reading();
        final done = job.run();
        await pumpEventQueue();
        expect(job.status, 'Downloading webpage');
        expect(downloader.calls, ['info https://example.com/v']);

        downloader.hold!.complete();
        await done;
        expect(job.state, JobState.done);
        expect(job.title, 'Clip');
        expect(p.basename(job.result!.path), 'Clip.mp4');
        expect(downloader.calls, hasLength(2));
      });

      test('keeps the name the user gave', () async {
        downloader.hold!.complete();
        final job = reading(named: true);
        await job.run();
        expect(p.basename(job.result!.path), 'example.com.mp4');
      });

      test('fails with why the link could not be read, then can be '
          'retried', () async {
        downloader.failure = const DownloadFailure('Unsupported URL');
        downloader.hold!.complete();
        final job = reading();
        await job.run();
        expect(job.state, JobState.failed);
        expect(job.error, 'Unsupported URL');

        downloader.failure = null;
        final again = reading();
        await again.run();
        expect(again.state, JobState.done);
        expect(p.basename(again.result!.path), 'Clip.mp4');
      });

      test('cancelling stops the read', () async {
        final job = reading();
        final done = job.run();
        await pumpEventQueue();
        job.cancel();
        await done;
        expect(job.state, JobState.cancelled);
        expect(downloader.calls, isNot(contains('download https')));
        expect(folder.listSync(), isEmpty);
      });
    });

    test('downloads the quality chosen', () async {
      await importing('a').run();
      await importing('b', quality: (choice: .highest, limitMb: 100)).run();
      expect(downloader.qualities, [QualityChoice.p480, QualityChoice.highest]);
    });

    test('settles the automatic quality once the link is read', () async {
      downloader.details = _details(
        formats: const [
          VideoFormat(lines: 480, bytes: 1000),
          VideoFormat(lines: 1080, bytes: 3000),
        ],
      );
      final job = VideoImportJob(
        library: library,
        url: 'https://example.com/v',
        read: LinkRead(downloader, 'https://example.com/v'),
        folder: folder,
        outputStem: 'Clip',
        downloader: downloader,
      );
      await job.run();
      expect(downloader.qualities, [QualityChoice.p1080]);
    });

    test('refuses a name in use', () async {
      folder.createSync();
      File(p.join(folder.path, 'Clip.mp3')).writeAsStringSync('x');
      final job = importing('Clip');
      await job.run();

      expect(job.error, 'A recording with that name already exists here');
      expect(downloader.calls, isEmpty);
    });

    test('takes the next free name when its own is taken meanwhile', () async {
      downloader.hold = Completer<void>();
      final job = importing('Clip');
      final done = job.run();
      await pumpEventQueue();
      File(p.join(folder.path, 'Clip.mp3')).writeAsStringSync('x');
      downloader.hold!.complete();
      await done;

      expect(job.state, JobState.done);
      expect(job.result?.path, p.join(folder.path, 'Clip (2).mp4'));
    });

    test('downloads only the part asked for', () async {
      final job = VideoImportJob(
        library: library,
        url: 'https://example.com/v',
        folder: folder,
        outputStem: 'Clip',
        downloader: downloader,
        part: (start: const Duration(minutes: 1), end: null),
      );
      await job.run();

      expect(job.state, JobState.done);
      expect(downloader.calls, ['download https://example.com/v *60.0-inf']);
    });

    test('shows how much of a part is downloaded', () async {
      downloader.hold = Completer<void>();
      final job = VideoImportJob(
        library: library,
        url: 'https://example.com/v',
        folder: folder,
        outputStem: 'Clip',
        downloader: downloader,
        part: (start: null, end: const Duration(seconds: 20)),
        info: _details(
          seconds: 40,
          formats: const [VideoFormat(lines: 480, bytes: 4096)],
        ),
        sizeEvery: const Duration(milliseconds: 5),
      );
      final done = job.run();
      await pumpEventQueue();
      final dir = Directory(p.join(folder.path, '.Clip.download.tmp'))
        ..createSync(recursive: true);
      File(p.join(dir.path, 'video.mp4.part'))
          .writeAsBytesSync(List.filled(512, 0));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(job.status, 'Downloading (512 B of about 2.0 KB)');
      expect(job.progress, 0.25);
      expect(job.downloaded, '512 B');

      downloader.hold!.complete();
      await done;
      expect(job.state, JobState.done);
    });

    test('refuses a file the app cannot open', () async {
      downloader.details = (
        title: 'Clip',
        description: null,
        duration: null,
        ext: 'mhtml',
        site: null,
        formats: const [],
        saved: null,
      );
      final job = importing('Clip');
      await job.run();

      expect(job.error, 'The app cannot open the downloaded .mhtml file');
      expect(folder.listSync(), isEmpty);
    });

    test('cancels the download', () async {
      downloader.hold = Completer<void>();
      final job = importing('Clip');
      final running = job.run();
      await pumpEventQueue();
      job.cancel();
      await running;

      expect(job.state, JobState.cancelled);
      expect(downloader.calls.last, 'cancel');
      expect(folder.listSync(), isEmpty);
    });
  });
}
