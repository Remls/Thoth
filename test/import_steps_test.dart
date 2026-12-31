import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/importing/import_plan.dart';
import 'package:thoth/importing/import_steps.dart';
import 'package:thoth/importing/link_import.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/on_screen_text/detect_text_job.dart';
import 'package:thoth/on_screen_text/text_finder.dart';

import 'fake_media_tools.dart';

mixin _EndsWhenTold on Job {
  final finish = Completer<void>();

  @override
  Future<void> perform() => finish.future;
}

class _StepJob extends Job with _EndsWhenTold {}

class _DetectJob extends DetectTextJob with _EndsWhenTold {
  _DetectJob(Library library, File recording)
    : super(
        library: library,
        recording: recording,
        media: FakeMediaTools(),
        finder: _NoFinder(),
      );
}

class _NoFinder implements TextFinder {
  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

/// A download that ends when told, writing [name] into its folder.
class _DownloadJob extends LinkImportJob {
  _DownloadJob(Library library, String relPath)
    : name = p.basename(relPath),
      super(
        library: library,
        folder: Directory(p.dirname(p.join(library.root.path, relPath))),
        outputStem: p.basenameWithoutExtension(relPath),
      );

  final finish = Completer<String?>();
  final String name;

  @override
  Future<void> perform() async {
    checkedStem();
    final written = await finish.future;
    if (isCancelled) throw const JobFailure('cancelled');
    result = File(p.join(folder.path, written ?? name))..writeAsStringSync('x');
  }
}

const _link = VideoLink('https://example.com/v', (
  title: 'Clip',
  description: null,
  duration: null,
  ext: 'mp4',
  site: null,
  formats: [],
  saved: null,
));

const _plan = ImportPlan(
  transcribe: true,
  lang: 'ja',
  translate: true,
  translateInto: ['dv'],
  summarize: true,
  summarizeIn: ['en'],
);

void main() {
  late Directory root;
  late Library library;
  late Map<String, _EndsWhenTold> jobs;
  late List<String> started;
  late List<String> failures;
  late ImportRuns runs;
  late List<_DownloadJob> downloads;
  String? refuse;
  late bool local;

  Recording? recordingAt(String relPath) {
    final file = library.recordingAt(relPath);
    return file == null ? null : library.describe(file);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('import_steps_test');
    library = Library(root);
    for (final name in ['a.mp3', 'b.mp3']) {
      File('${root.path}/$name').writeAsStringSync(name);
    }
    jobs = {};
    started = [];
    failures = [];
    downloads = [];
    refuse = null;
    local = false;
    runs = ImportRuns(
      recordingAt: recordingAt,
      startStep: (r, run, step) {
        if (refuse != null) return refuse;
        final key = '${r.relPath} $step';
        started.add(key);
        jobs[key] = step.kind == StepKind.screenText
            ? (_DetectJob(library, r.file)..run())
            : (_StepJob()..run());
        return null;
      },
      jobOf: (r, step) => jobs['${r.relPath} $step'],
      startDownload: (run) {
        final job = _DownloadJob(library, run.relPath)..run();
        downloads.add(job);
        return job;
      },
      isLocal: (_, step) => local && step.kind == StepKind.transcribe,
      onFailed: (run, index) => failures.add('${run.relPath} $index'),
    );
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<void> finish(String key) async {
    jobs[key]!.finish.complete();
    await pumpEventQueue();
  }

  Future<void> fail(String key, String why) async {
    jobs[key]!.finish.completeError(JobFailure(why));
    await pumpEventQueue();
  }

  test('steps run one after another and the run then ends', () async {
    runs.add('a.mp3', _plan);
    final run = runs.of('a.mp3')!;
    expect(started, ['a.mp3 transcribe:ja']);
    expect(run.runningAt, 0);
    expect(runPosition(run), '1 of 4');

    await finish('a.mp3 transcribe:ja');
    expect(started.last, 'a.mp3 translate:en');
    expect(runStatus(run, (code) => code), 'Step 2 of 4: translating into en');

    await finish('a.mp3 translate:en');
    await finish('a.mp3 translate:dv');
    expect(started.last, 'a.mp3 summarize:en');
    expect(runs.jobOf(run, 3), jobs['a.mp3 summarize:en']);

    await finish('a.mp3 summarize:en');
    expect(runs.all, isEmpty);
    expect(run.states, everyElement(StepStatus.done));
    expect(failures, isEmpty);
  });

  test('one step runs at a time across recordings', () async {
    runs
      ..add('a.mp3', const ImportPlan(transcribe: true, lang: 'ja'))
      ..add('b.mp3', const ImportPlan(transcribe: true, lang: 'ja'));
    expect(started, ['a.mp3 transcribe:ja']);
    expect(runStatus(runs.of('b.mp3')!, (code) => code), 'Waiting');

    await finish('a.mp3 transcribe:ja');
    expect(started, ['a.mp3 transcribe:ja', 'b.mp3 transcribe:ja']);
  });

  test('a failed step waits for a retry while other runs carry on', () async {
    runs
      ..add('a.mp3', _plan)
      ..add('b.mp3', const ImportPlan(transcribe: true, lang: 'ja'));
    await finish('a.mp3 transcribe:ja');
    await fail('a.mp3 translate:en', 'Network error');

    final run = runs.of('a.mp3')!;
    expect(run.failedAt, 1);
    expect(run.error, 'Network error');
    expect(failures, ['a.mp3 1']);
    expect(runStatus(run, (code) => code), 'Step 2 of 4 failed');
    expect(started.last, 'b.mp3 transcribe:ja');
    await finish('b.mp3 transcribe:ja');

    runs.retry(run);
    expect(run.error, isNull);
    expect(started.last, 'a.mp3 translate:en');
    await finish('a.mp3 translate:en');
    expect(run.states.take(2), everyElement(StepStatus.done));
    expect(started.last, 'a.mp3 translate:dv');
  });

  test('skipping a failed step also skips what needs it', () async {
    runs.add('a.mp3', _plan);
    final run = runs.of('a.mp3')!;
    await finish('a.mp3 transcribe:ja');
    await fail('a.mp3 translate:en', 'Network error');

    runs.skip(run);
    expect(run.states, [
      StepStatus.done,
      StepStatus.skipped,
      StepStatus.running,
      StepStatus.skipped,
    ]);
    expect(started.last, 'a.mp3 translate:dv');
    await finish('a.mp3 translate:dv');
    expect(runs.all, isEmpty);
  });

  test('stopping drops the steps that have not started', () async {
    runs.add('a.mp3', _plan);
    final run = runs.of('a.mp3')!;
    runs.stop(run);
    expect(run.states.skip(1), everyElement(StepStatus.skipped));
    await finish('a.mp3 transcribe:ja');
    expect(runs.all, isEmpty);
    expect(started, ['a.mp3 transcribe:ja']);
  });

  test('cancelling a step ends its run without a failure', () async {
    runs
      ..add('a.mp3', _plan)
      ..add('b.mp3', _plan);
    jobs['a.mp3 transcribe:ja']!.cancel();
    await fail('a.mp3 transcribe:ja', 'cancelled');
    expect(runs.of('a.mp3'), isNull);
    expect(failures, isEmpty);
    expect(started.last, 'b.mp3 transcribe:ja');
  });

  test('a step that cannot start fails with the reason', () async {
    refuse = 'Add a Gemini API key in Settings';
    runs.add('a.mp3', const ImportPlan(transcribe: true, lang: 'ja'));
    final run = runs.of('a.mp3')!;
    expect(run.failedAt, 0);
    expect(run.error, 'Add a Gemini API key in Settings');
  });

  test('a run follows its recording and ends when it is gone', () async {
    Directory('${root.path}/set').createSync();
    File('${root.path}/a.mp3').renameSync('${root.path}/set/c.mp3');
    runs
      ..add('b.mp3', _plan)
      ..add('a.mp3', _plan)
      ..moved('a.mp3', 'set/c.mp3');
    expect(runs.of('set/c.mp3'), isNotNull);

    runs.moved('set', 'other');
    expect(runs.of('other/c.mp3'), isNotNull);

    runs.add('gone.mp3', _plan);
    await finish('b.mp3 transcribe:ja');
    await fail('b.mp3 translate:en', 'Network error');
    runs.stop(runs.of('b.mp3')!);
    expect(runs.of('other/c.mp3'), isNull);
    expect(runs.of('gone.mp3'), isNull);
    expect(failures, ['b.mp3 1']);
  });

  test('a download starts at once and its steps follow it', () async {
    runs.add('a.mp3', _plan);
    final download = runs.addDownload('set/clip.mp4', _link, _plan);
    final run = runs.downloading.single;
    expect(run.steps.first, downloadStep);
    expect(run.runningAt, 0);
    expect(runs.jobOf(run, 0), download);
    expect(
      runStatus(run, (code) => code, progress: 0.42),
      'Step 1 of 5: downloading (42%)',
    );
    expect(
      runStatus(run, (code) => code, progress: 0.42, size: '3.1 MB'),
      'Step 1 of 5: downloading (42%, 3.1 MB)',
    );
    expect(
      runStatus(
        run,
        (code) => code,
        progress: 0.42,
        parts: (done: 1, total: 2, of: 'file'),
      ),
      'Step 1 of 5, file 2 of 2: downloading (42%)',
    );
    expect(
      runStatus(run, (code) => code, size: '3.1 MB'),
      'Step 1 of 5: downloading (3.1 MB)',
    );
    expect(started, ['a.mp3 transcribe:ja']);

    downloads.single.finish.complete('clip.webm');
    await pumpEventQueue();
    expect(runs.downloading, isEmpty);
    expect(run.relPath, 'set/clip.webm');
    expect(run.states.first, StepStatus.done);
    expect(started, ['a.mp3 transcribe:ja']);

    await finish('a.mp3 transcribe:ja');
    expect(started.last, 'a.mp3 translate:en');
  });

  test('a failed download waits, and runs again on retry', () async {
    runs.addDownload('clip.mp4', _link, _plan);
    final run = runs.downloading.single;
    downloads.single.finish.completeError(const JobFailure('Not found'));
    await pumpEventQueue();
    expect(run.failedAt, 0);
    expect(run.error, 'Not found');
    expect(runs.downloading, [run]);
    expect(failures, ['clip.mp4 0']);

    runs.retry(run);
    expect(downloads, hasLength(2));
    expect(run.runningAt, 0);

    downloads.last.finish.completeError(const JobFailure('Not found'));
    await pumpEventQueue();
    runs.skip(run);
    expect(runs.all, isEmpty);
    expect(started, isEmpty);
  });

  test('stopping keeps the download and drops what follows', () async {
    runs.addDownload('clip.mp4', _link, _plan);
    final run = runs.downloading.single;
    runs.stop(run);
    expect(runs.all, [run]);
    expect(run.states.skip(1), everyElement(StepStatus.skipped));

    downloads.single.finish.complete(null);
    await pumpEventQueue();
    expect(runs.all, isEmpty);
    expect(started, isEmpty);
  });

  test('cancelling a download drops its run', () async {
    runs.addDownload('clip.mp4', _link, _plan);
    downloads.single.cancel();
    downloads.single.finish.complete(null);
    await pumpEventQueue();
    expect(runs.all, isEmpty);
    expect(failures, isEmpty);
  });

  group('a folder made for a download', () {
    late Directory made;
    setUp(() => made = Directory('${root.path}/new'));

    Future<void> cancel(_DownloadJob job) async {
      job.cancel();
      job.finish.complete(null);
      await pumpEventQueue();
    }

    test('goes when the download is cancelled', () async {
      runs.addDownload('new/clip.mp4', _link, _plan);
      expect(made.existsSync(), isTrue);
      await cancel(downloads.single);
      expect(made.existsSync(), isFalse);
    });

    test('goes when a failed download is given up, retried or not', () async {
      runs.addDownload('new/clip.mp4', _link, _plan);
      final run = runs.downloading.single;
      downloads.last.finish.completeError(const JobFailure('Not found'));
      await pumpEventQueue();
      expect(made.existsSync(), isTrue);
      runs.retry(run);
      downloads.last.finish.completeError(const JobFailure('Not found'));
      await pumpEventQueue();
      runs.stop(run);
      expect(made.existsSync(), isFalse);
    });

    test('goes with the last download into it', () async {
      runs
        ..addDownload('new/a.mp4', _link, _plan)
        ..addDownload('new/b.mp4', _link, _plan);
      await cancel(downloads.first);
      expect(made.existsSync(), isTrue);
      await cancel(downloads.last);
      expect(made.existsSync(), isFalse);
    });

    test('stays when it holds something', () async {
      runs.addDownload('new/clip.mp4', _link, _plan);
      File('${made.path}/other.mp3').writeAsStringSync('x');
      await cancel(downloads.single);
      expect(made.existsSync(), isTrue);
    });

    test('stays when it was there before', () async {
      made.createSync();
      runs.addDownload('new/clip.mp4', _link, _plan);
      await cancel(downloads.single);
      expect(made.existsSync(), isTrue);
    });
  });

  test('a plan with no steps starts nothing', () {
    runs.add('a.mp3', const ImportPlan());
    expect(runs.all, isEmpty);
    expect(started, isEmpty);
  });

  test('steps are named by what they do and how far they are', () {
    const step = PlanStep(StepKind.translate, 'en');
    expect(
      stepLabel(step, StepStatus.waiting, 'English'),
      'Translate into English',
    );
    expect(
      stepLabel(step, StepStatus.running, 'English'),
      'Translating into English',
    );
    expect(
      stepLabel(step, StepStatus.done, 'English'),
      'Translated into English',
    );
    expect(
      stepLabel(
        const PlanStep(StepKind.voiceOver, 'ja'),
        StepStatus.running,
        'Japanese',
      ),
      'Making a voice-over in Japanese',
    );
    expect(stepLabel(downloadStep, StepStatus.running, ''), 'Downloading');
    expect(
      stepLabel(
        const PlanStep(StepKind.summarize, 'ja'),
        StepStatus.failed,
        'Japanese',
      ),
      'Summarize in Japanese',
    );
  });

  group('on-screen text', () {
    const plan = ImportPlan(
      transcribe: true,
      lang: 'en',
      screenText: true,
      translate: true,
      translateInto: ['dv'],
      voiceOver: true,
      voiceOverIn: ['dv'],
    );

    /// Ends the detecting step with [count] texts.
    Future<void> detected(int count) async {
      (jobs['v.mp4 screenText:en']! as DetectTextJob).count = count;
      await finish('v.mp4 screenText:en');
    }

    setUp(() => File('${root.path}/v.mp4').writeAsStringSync('v'));

    StepStatus stateOf(ImportRun run, StepKind kind) =>
        run.states[run.steps.indexWhere((step) => step.kind == kind)];

    Future<void> noSpeech(String key) async {
      jobs[key]!.finish.completeError(const NoSpeechFailure('no speech found'));
      await pumpEventQueue();
    }

    test('is detected beside the other steps, and only in videos', () async {
      runs.add('a.mp3', plan);
      expect(
        runs.of('a.mp3')!.steps.map((step) => step.kind),
        isNot(contains(StepKind.screenText)),
      );
      runs.add('v.mp4', plan);
      final run = runs.of('v.mp4')!;
      expect(run.steps.map((step) => step.kind), [
        StepKind.screenText,
        StepKind.transcribe,
        StepKind.translate,
        StepKind.voiceOver,
      ]);
      expect(started, ['a.mp3 transcribe:en', 'v.mp4 screenText:en']);
      expect(runPosition(run), '1 of 4');
      expect(waitingFor(runs, run, 1), 'Waiting for a');
      expect(waitingFor(runs, run, 2), isNull);

      await finish('a.mp3 transcribe:en');
      await finish('a.mp3 translate:dv');
      await finish('a.mp3 voiceOver:dv');
      expect(started.last, 'v.mp4 transcribe:en');
      expect(run.runningCount, 2);
      expect(runPosition(run), '2 of 4');
      expect(run.runningOf(detecting: true), 0);
      expect(run.runningOf(detecting: false), 1);
      await detected(3);
      expect(run.runningCount, 1);
      await finish('v.mp4 transcribe:en');
      expect(started.last, 'v.mp4 translate:dv');
    });

    test('is detected in one video at a time', () async {
      File('${root.path}/w.mp4').writeAsStringSync('w');
      runs
        ..add('v.mp4', plan)
        ..add('w.mp4', plan);
      final second = runs.of('w.mp4')!;
      expect(started, ['v.mp4 transcribe:en', 'v.mp4 screenText:en']);
      expect(runPosition(second), 'Waiting');
      expect(waitingFor(runs, second, 0), 'Waiting for v');
      expect(waitingFor(runs, second, 1), 'Waiting for v');
      await detected(1);
      expect(started.last, 'w.mp4 screenText:en');
      expect(waitingFor(runs, second, 0), isNull);
      expect(waitingFor(runs, second, 1), 'Waiting for v');
    });

    test(
      'waits for a transcript made on the device, and it for that',
      () async {
        local = true;
        File('${root.path}/w.mp4').writeAsStringSync('w');
        runs.add('v.mp4', plan);
        final run = runs.of('v.mp4')!;
        expect(started, ['v.mp4 transcribe:en']);
        expect(waitingFor(runs, run, 0), 'Waiting for the transcript');
        runs.add('w.mp4', plan);
        expect(waitingFor(runs, runs.of('w.mp4')!, 0), 'Waiting for v');

        await finish('v.mp4 transcribe:en');
        expect(started.skip(1), ['v.mp4 translate:dv', 'v.mp4 screenText:en']);
        await finish('v.mp4 translate:dv');
        await finish('v.mp4 voiceOver:dv');
        expect(started.last, 'v.mp4 voiceOver:dv');
        expect(waitingFor(runs, runs.of('w.mp4')!, 1), 'Waiting for v');
        await detected(1);
        expect(started.last, 'w.mp4 transcribe:en');
      },
    );

    test('is still detected in a video without speech', () async {
      runs.add('v.mp4', plan);
      final run = runs.of('v.mp4')!;
      await noSpeech('v.mp4 transcribe:en');
      expect(failures, isEmpty);
      expect(run.runningAt, 0);
      await detected(2);
      expect(runs.all, isEmpty);
      expect(run.states, [
        StepStatus.done,
        StepStatus.skipped,
        StepStatus.skipped,
        StepStatus.skipped,
      ]);
    });

    test('missing as well as speech fails, whichever ends first', () async {
      runs.add('v.mp4', plan);
      final run = runs.of('v.mp4')!;
      await noSpeech('v.mp4 transcribe:en');
      await detected(0);
      expect(run.error, 'No speech or on-screen text detected');
      runs.skip(run);
      expect(runs.all, isEmpty);
      expect(run.states, everyElement(StepStatus.skipped));

      runs.add('v.mp4', plan);
      final other = runs.of('v.mp4')!;
      await detected(0);
      expect(failures, hasLength(1));
      await noSpeech('v.mp4 transcribe:en');
      expect(other.error, 'No speech or on-screen text detected');
    });

    test('needs no transcript, and does nothing for a sound file', () async {
      const alone = ImportPlan(screenText: true, lang: 'en');
      runs.add('a.mp3', alone);
      expect(runs.all, isEmpty);
      runs.add('v.mp4', alone);
      final run = runs.of('v.mp4')!;
      await detected(0);
      expect(run.error, 'No on-screen text detected');
      runs.retry(run);
      await detected(1);
      expect(runs.all, isEmpty);
    });

    test('that fails waits while the other steps carry on', () async {
      runs.add('v.mp4', plan);
      final run = runs.of('v.mp4')!;
      await fail('v.mp4 screenText:en', 'offline');
      await finish('v.mp4 transcribe:en');
      expect(started.last, 'v.mp4 translate:dv');
      await fail('v.mp4 translate:dv', 'busy');
      expect((run.errorAt(0), run.errorAt(2)), ('offline', 'busy'));
      runs.retry(run, 0);
      expect(started.last, 'v.mp4 screenText:en');
      expect((run.errorAt(0), run.error), (null, 'busy'));
      runs.skip(run);
      await detected(1);
      expect(runs.all, isEmpty);
    });

    test('that is cancelled is the only step skipped', () async {
      runs.add('v.mp4', plan);
      final run = runs.of('v.mp4')!;
      jobs['v.mp4 screenText:en']!.cancel();
      await fail('v.mp4 screenText:en', 'cancelled');
      expect(stateOf(run, .screenText), StepStatus.skipped);
      expect(stateOf(run, .transcribe), StepStatus.running);
      expect(stateOf(run, .translate), StepStatus.waiting);
    });

    test('goes on when another step is cancelled', () async {
      runs.add('v.mp4', plan);
      final run = runs.of('v.mp4')!;
      jobs['v.mp4 transcribe:en']!.cancel();
      await fail('v.mp4 transcribe:en', 'cancelled');
      expect(run.states, [
        StepStatus.running,
        StepStatus.skipped,
        StepStatus.skipped,
        StepStatus.skipped,
      ]);
      await detected(1);
      expect(runs.all, isEmpty);
    });
  });
}
