import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/jobs/job_keeper.dart';
import 'package:thoth/jobs/job_progress_dialog.dart';
import 'package:thoth/on_screen_text/detect_text_job.dart';
import 'package:thoth/session.dart';
import 'package:thoth/settings/updates.dart';

class _FakeKeeper implements BackgroundKeeper {
  final calls = <String>[];
  final percents = <List<int?>>[];

  @override
  Future<void> keepAlive(List<JobNote> jobs) async {
    calls.add(
      'keep: ${[for (final j in jobs) '${j.title} / ${j.status} / ${j.thought}'].join(' | ')}',
    );
    percents.add([for (final j in jobs) j.percent]);
  }

  @override
  Future<void> release() async => calls.add('release');

  final opens = <String?>[];

  @override
  Future<void> announce(String title, String text, {String? open}) async {
    calls.add('announce: $title | $text');
    opens.add(open);
  }
}

class _FakeJob extends Job {
  @override
  Future<void> perform() async {}

  void end(JobState result, [String? message]) {
    state = result;
    error = message;
  }
}

class _DetectJob extends _FakeJob implements DetectTextJob {
  @override
  int count = 0;

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

void main() {
  late _FakeKeeper keeper;
  late bool onScreen;
  late JobKeeper jobs;
  late List<(String, String)> messages;
  late List<String?> viewed;

  void start(JobKind kind, String target, Job job, {String? language}) =>
      jobs.debugStarted(kind, target, job, language: language);
  void finish(JobKind kind, String target, Job job) =>
      jobs.debugFinished(kind, target, job);

  setUp(() {
    keeper = _FakeKeeper();
    onScreen = true;
    messages = [];
    viewed = [];
    jobs = JobKeeper(
      keeper,
      isOnScreen: () => onScreen,
      showMessage: (heading, detail, recording) {
        messages.add((heading, detail));
        viewed.add(recording);
      },
    );
  });

  test('sends each job\'s progress in whole percent', () {
    final a = _FakeJob();
    final b = _FakeJob();
    start(JobKind.rechunk, 'set/talk.mp3', a);
    a.setStatus('Cutting chunks', progress: 0);
    a.setStatus('Cutting chunks', progress: 0.004);
    a.setParts(1, 4);
    a.setStatus('Cutting chunks', progress: 0.5);
    a.clearParts();
    start(JobKind.summary, 'set/other.mp3', b, language: 'English');
    a.setStatus('Moving the originals to the trash', progress: 1);

    expect(keeper.percents, [
      [null],
      [0],
      [37],
      [50, null],
      [100, null],
    ]);
  });

  test('several jobs show their percent where the status has no count', () {
    final a = _FakeJob();
    final b = _FakeJob();
    start(JobKind.translate, 'a.mp3', a, language: 'Japanese');
    a.setStatus('Writing with model-x', progress: 0.5);
    expect(keeper.calls.last, endsWith('a / Writing with model-x / null'));

    start(JobKind.rechunk, 'b.mp3', b);
    b.setStatus('Cutting chunks', done: '1 of 4', progress: 0.25);
    expect(keeper.calls.last, contains('/ Writing with model-x (50%) /'));
    expect(keeper.calls.last, contains('/ Cutting chunks (1 of 4) /'));
  });

  test('an import step comes first in the status', () {
    jobs = JobKeeper(
      keeper,
      isOnScreen: () => true,
      stepOf: (_, _) => 'step 3 of 5',
    );
    final job = _FakeJob();
    start(JobKind.screenText, 'talk.mp4', job);
    job.setStatus(
      'Detecting text',
      where: ['part 3 of 13'],
      done: '4:08 of 10:01',
    );
    expect(keeper.calls, [
      'keep: Detecting on-screen text: talk / Step 3 of 5 / null',
      'keep: Detecting on-screen text: talk / '
          'Step 3 of 5, part 3 of 13: detecting text (4:08 of 10:01) / null',
    ]);
  });

  test('holds the service while a job runs and mirrors its status', () {
    final job = _FakeJob();
    start(JobKind.transcribe, 'set/talk.mp3', job, language: 'Dhivehi');
    job.setStatus('Uploading (4.0 MB)');
    job.setStatus('Uploading (4.0 MB)');
    job.appendOutput('text');
    job.setStatus('Writing with model-x');
    job.end(JobState.done);
    finish(JobKind.transcribe, 'set/talk.mp3', job);

    expect(keeper.calls, [
      'keep: Transcribing Dhivehi: talk /  / null',
      'keep: Transcribing Dhivehi: talk / Uploading (4.0 MB) / null',
      'keep: Transcribing Dhivehi: talk / Writing with model-x / null',
      'release',
    ]);
  });

  test('stays held until the last of several jobs ends', () {
    final a = _FakeJob();
    final b = _FakeJob();
    start(JobKind.translate, 'a.mp3', a, language: 'Japanese');
    start(JobKind.summary, 'b.mp3', b, language: 'English');
    a.end(JobState.done);
    finish(JobKind.translate, 'a.mp3', a);
    b.setStatus('Writing with model-x');
    b.end(JobState.done);
    finish(JobKind.summary, 'b.mp3', b);

    expect(keeper.calls, [
      'keep: Translating into Japanese: a /  / null',
      'keep: Translating into Japanese: a /  / null | '
          'Summarizing in English: b /  / null',
      'keep: Summarizing in English: b /  / null',
      'keep: Summarizing in English: b / Writing with model-x / null',
      'release',
    ]);
  });

  test('announces failures on screen and finished jobs only off it', () {
    final seen = _FakeJob()..end(JobState.done);
    start(JobKind.summary, 'a.mp3', seen);
    finish(JobKind.summary, 'a.mp3', seen);
    final seenFailing = _FakeJob()..end(JobState.failed, 'no key');
    start(JobKind.summary, 'b.mp3', seenFailing);
    finish(JobKind.summary, 'b.mp3', seenFailing);
    final seenCancelled = _FakeJob()..end(JobState.cancelled);
    start(JobKind.summary, 'c.mp3', seenCancelled);
    finish(JobKind.summary, 'c.mp3', seenCancelled);
    expect(keeper.calls.where((c) => c.startsWith('announce')), [
      'announce: Summary failed | b: no key',
    ]);
    keeper.calls.clear();

    onScreen = false;
    final done = _FakeJob();
    start(JobKind.transcribe, 'set/talk.mp3', done);
    done.end(JobState.done);
    finish(JobKind.transcribe, 'set/talk.mp3', done);
    final failed = _FakeJob();
    start(JobKind.combine, '/library/set', failed);
    failed.end(JobState.failed, 'boom');
    finish(JobKind.combine, '/library/set', failed);
    final cancelled = _FakeJob();
    start(JobKind.rechunk, 'x.mp3', cancelled);
    cancelled.end(JobState.cancelled);
    finish(JobKind.rechunk, 'x.mp3', cancelled);

    expect(keeper.calls.where((c) => c.startsWith('announce')), [
      'announce: Transcription finished | talk',
      'announce: Combine failed | set: boom',
    ]);
  });

  test('shows what the model is thinking about under the status', () {
    final job = _FakeJob();
    start(JobKind.transcribe, 'set/talk.mp3', job, language: 'Dhivehi');
    job.setStatus('Part 2 of 4: writing with model-x');
    job.setThought('Identifying speakers');
    job.setStatus('Part 3 of 4: uploading (1.0 MB)');

    expect(keeper.calls, [
      'keep: Transcribing Dhivehi: talk /  / null',
      'keep: Transcribing Dhivehi: talk / Part 2 of 4: writing with model-x / '
          'null',
      'keep: Transcribing Dhivehi: talk / Part 2 of 4: writing with model-x / '
          'Identifying speakers',
      'keep: Transcribing Dhivehi: talk / Part 3 of 4: uploading (1.0 MB) / '
          'null',
    ]);
  });

  test('titles each kind of job by what it does', () {
    final starts = [
      (JobKind.folderFlat, '/library/set', null),
      (JobKind.folderHierarchical, '/library/set', null),
      (JobKind.rechunk, 'set/talk.mp3', null),
      (JobKind.combine, '/library/set', null),
      (JobKind.video, 'set/clip.mp4', null),
      (JobKind.linkImport, 'set/call.m4a', null),
    ];
    for (final (kind, target, language) in starts) {
      start(kind, target, _FakeJob(), language: language);
    }
    expect(keeper.calls.last.split(' | '), [
      'keep: Summarizing folder: set /  / null',
      'Summarizing folder: set /  / null',
      'Splitting: talk /  / null',
      'Combining: set /  / null',
      'Making a video: clip /  / null',
      'Downloading: call /  / null',
    ]);
  });

  test('reports the time and tokens a model job took', () {
    final seen = _FakeJob()
      ..tokens = 12345
      ..took = const Duration(minutes: 2, seconds: 14)
      ..end(JobState.done);
    start(JobKind.transcribe, 'set/talk.mp3', seen, language: 'Dhivehi');
    finish(JobKind.transcribe, 'set/talk.mp3', seen);
    expect(messages, [('Transcribed in Dhivehi', 'talk, 2:14, 12.3k tokens')]);

    onScreen = false;
    final away = _FakeJob()
      ..tokens = 900
      ..took = const Duration(seconds: 41)
      ..end(JobState.done);
    start(JobKind.translate, 'set/talk.mp3', away);
    finish(JobKind.translate, 'set/talk.mp3', away);
    expect(
      keeper.calls.last,
      'announce: Translation finished | talk, 0:41, 900 tokens',
    );
  });

  test('cuts a long failure reason short', () {
    final job = _FakeJob()..end(JobState.failed, '${'x' * 400} end');
    start(JobKind.transcribe, 'talk.mp3', job);
    finish(JobKind.transcribe, 'talk.mp3', job);
    expect(
      keeper.calls.last,
      'announce: Transcription failed | talk: ${'x' * maxFailureReason}…',
    );
  });

  test('a finished job on a recording opens it, a folder job does not', () {
    Job done() => _FakeJob()
      ..tokens = 10
      ..took = const Duration(seconds: 5)
      ..end(JobState.done);
    final summary = done();
    start(JobKind.summary, 'set/talk.mp3', summary, language: 'English');
    finish(JobKind.summary, 'set/talk.mp3', summary);
    final folder = done();
    start(JobKind.folderFlat, '/library/set', folder, language: 'English');
    finish(JobKind.folderFlat, '/library/set', folder);
    expect(viewed, ['recording:set/talk.mp3', null]);

    onScreen = false;
    final away = done();
    start(JobKind.translate, 'set/talk.mp3', away);
    finish(JobKind.translate, 'set/talk.mp3', away);
    final failed = _FakeJob()..end(JobState.failed, 'boom');
    start(JobKind.combine, '/library/set', failed);
    finish(JobKind.combine, '/library/set', failed);
    expect(keeper.opens, ['recording:set/talk.mp3', null]);
  });

  test('detected text is announced with what opens the choice', () async {
    void detect(int count) {
      final job = _DetectJob()..count = count;
      start(JobKind.screenText, 'set/talk.mp4', job);
      job.end(JobState.done);
      finish(JobKind.screenText, 'set/talk.mp4', job);
    }

    detect(14);
    expect(messages, [('14 texts detected', 'talk')]);
    expect(viewed, ['detected:set/talk.mp4']);
    onScreen = false;
    detect(1);
    detect(0);
    expect(keeper.calls.where((c) => c.startsWith('announce')), [
      'announce: 1 text detected | talk: tap to choose which to read',
      'announce: No on-screen text detected | talk',
    ]);
    expect(keeper.opens, ['detected:set/talk.mp4', 'recording:set/talk.mp4']);
  });

  test('a download for the app is announced only off screen', () async {
    _FakeJob ended(JobState state, [String? error]) =>
        _FakeJob()..end(state, error);
    void run(String name, Job job) {
      start(JobKind.localModel, name, job);
      finish(JobKind.localModel, name, job);
    }

    run('Aa, Bb', ended(JobState.done));
    run('Aa, Bb', ended(JobState.failed, 'boom'));
    expect(messages, isEmpty);
    expect(keeper.calls.where((c) => c.startsWith('announce')), isEmpty);
    expect(keeper.calls.first, 'keep: Downloading model: Aa, Bb /  / null');

    onScreen = false;
    run('Aa, Bb', ended(JobState.done));
    run('Aa, Bb', ended(JobState.failed, 'boom'));
    run('Aa, Bb', ended(JobState.cancelled));
    expect(keeper.calls.where((c) => c.startsWith('announce')), [
      'announce: Model download finished | Aa, Bb',
      'announce: Model download failed | Aa, Bb: boom',
    ]);
    expect(keeper.opens, [null, null]);
  });

  test('a finished backup asks to be saved when off screen', () {
    void run(JobKind kind, JobState state, [String? error]) {
      final job = _FakeJob();
      start(kind, 'copy.zip', job);
      job.end(state, error);
      finish(kind, 'copy.zip', job);
    }

    run(JobKind.backup, JobState.done);
    expect(keeper.calls, [
      'keep: Creating backup: copy.zip /  / null',
      'release',
    ]);
    onScreen = false;
    run(JobKind.backup, JobState.done);
    run(JobKind.restore, JobState.done);
    run(JobKind.restore, JobState.failed, 'boom');
    expect(keeper.calls.where((c) => c.startsWith('announce')), [
      'announce: Backup is ready | Tap to save copy.zip',
      'announce: Restore finished | copy.zip',
      'announce: Restore failed | copy.zip: boom',
    ]);
  });

  testWidgets('untilOnScreen waits for the app to return', (tester) async {
    void enter(AppLifecycleState state) =>
        tester.binding.handleAppLifecycleStateChanged(state);
    enter(.resumed);
    await untilOnScreen();
    enter(.inactive);
    enter(.hidden);
    enter(.paused);
    var back = false;
    unawaited(untilOnScreen().then((_) => back = true));
    await tester.pump();
    expect(back, isFalse);
    enter(.hidden);
    enter(.inactive);
    enter(.resumed);
    await tester.pump();
    expect(back, isTrue);
  });

  testWidgets('a task behind a progress dialog returns or throws', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final gate = Completer<int>();
    Job? ran;
    final result = runWithProgressDialog(
      context,
      'Working',
      (report) {
        report(0.5, 'Copying', '1 of 2');
        return gate.future;
      },
      run: (job) {
        ran = job;
        return job.run();
      },
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Working'), findsOneWidget);
    expect(find.text('Copying (1 of 2)'), findsOneWidget);
    expect(ran!.progress, 0.5);
    gate.complete(7);
    expect(await result, 7);
    await tester.pumpAndSettle();
    expect(find.text('Working'), findsNothing);

    await expectLater(
      runWithProgressDialog<void>(
        context,
        'Working',
        (_) async => throw const FormatException('bad'),
      ),
      throwsFormatException,
    );
    await tester.pumpAndSettle();
    expect(find.text('Working'), findsNothing);
  });

  test('an update downloaded off screen installs when tapped', () async {
    final cache = Directory.systemTemp.createTempSync('updates');
    addTearDown(() => cache.deleteSync(recursive: true));
    final job = UpdateDownloadJob(
      (name: 'app-1.2.3.apk', url: 'https://example.test/a', size: 3),
      cache,
      clientFactory: () =>
          MockClient((_) async => http.Response.bytes([1, 2, 3], 200)),
    );
    onScreen = false;
    start(JobKind.appUpdate, 'Thoth 1.2.3', job);
    await job.run();
    finish(JobKind.appUpdate, 'Thoth 1.2.3', job);

    expect(
      keeper.calls,
      contains(
        'keep: Downloading: Thoth 1.2.3 / Downloading (3 of 3 B) / null',
      ),
    );
    expect(
      keeper.calls.last,
      'announce: Thoth 1.2.3 is ready | Tap to install',
    );
    expect(keeper.opens, ['install:app-1.2.3.apk']);
    expect(downloadedUpdate(cache, 'app-1.2.3.apk')?.path, job.apk!.path);
    expect(downloadedUpdate(cache, '../app-1.2.3.apk')?.path, job.apk!.path);
    expect(downloadedUpdate(cache, 'other.apk'), isNull);
    expect(completeUpdate(cache, job.asset)?.path, job.apk!.path);
    job.apk!.writeAsBytesSync([1, 2]);
    expect(completeUpdate(cache, job.asset), isNull);
  });
}
