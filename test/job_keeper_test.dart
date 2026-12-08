import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/job.dart';
import 'package:thoth/job_keeper.dart';
import 'package:thoth/session.dart';

class _FakeKeeper implements BackgroundKeeper {
  final calls = <String>[];

  @override
  Future<void> keepAlive(List<String> lines) async =>
      calls.add('keep: ${lines.join(' | ')}');

  @override
  Future<void> release() async => calls.add('release');

  @override
  Future<void> announce(String title, String text) async =>
      calls.add('announce: $title | $text');
}

class _FakeJob extends Job {
  @override
  Future<void> perform() async {}

  void end(JobState result, [String? message]) {
    state = result;
    error = message;
  }
}

void main() {
  late _FakeKeeper keeper;
  late bool onScreen;
  late JobKeeper jobs;
  late List<String> messages;

  void start(JobKind kind, String target, Job job) =>
      jobs.debugStarted(kind, target, job);
  void finish(JobKind kind, String target, Job job) =>
      jobs.debugFinished(kind, target, job);

  setUp(() {
    keeper = _FakeKeeper();
    onScreen = true;
    messages = [];
    jobs = JobKeeper(
      keeper,
      isOnScreen: () => onScreen,
      showMessage: messages.add,
    );
  });

  test('holds the service while a job runs and mirrors its status', () {
    final job = _FakeJob();
    start(JobKind.transcribe, 'set/talk.mp3', job);
    job.setStatus('Uploading 4.0 MB');
    job.setStatus('Uploading 4.0 MB');
    job.appendOutput('text');
    job.setStatus('Transcribing');
    job.end(JobState.done);
    finish(JobKind.transcribe, 'set/talk.mp3', job);

    expect(keeper.calls, [
      'keep: Transcription, talk',
      'keep: Transcription, talk: Uploading 4.0 MB',
      'keep: Transcription, talk: Transcribing',
      'release',
    ]);
  });

  test('stays held until the last of several jobs ends', () {
    final a = _FakeJob();
    final b = _FakeJob();
    start(JobKind.translate, 'a.mp3', a);
    start(JobKind.summary, 'b.mp3', b);
    a.end(JobState.done);
    finish(JobKind.translate, 'a.mp3', a);
    b.setStatus('Summarizing');
    b.end(JobState.done);
    finish(JobKind.summary, 'b.mp3', b);

    expect(keeper.calls, [
      'keep: Translation, a',
      'keep: Translation, a | Summary, b',
      'keep: Summary, b',
      'keep: Summary, b: Summarizing',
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

  test('shows what the model is thinking about in the notification', () {
    final job = _FakeJob();
    start(JobKind.transcribe, 'set/talk.mp3', job);
    job.setStatus('Transcribing');
    job.setThought('Listening closely');
    job.appendOutput('text');
    job.setStatus('Saving');

    expect(keeper.calls, [
      'keep: Transcription, talk',
      'keep: Transcription, talk: Transcribing',
      'keep: Transcription, talk: Listening closely',
      'keep: Transcription, talk: Saving',
    ]);
  });

  test('reports the time and tokens a model job took', () {
    final seen = _FakeJob()
      ..tokens = 12345
      ..took = const Duration(minutes: 2, seconds: 14)
      ..end(JobState.done);
    start(JobKind.transcribe, 'set/talk.mp3', seen);
    finish(JobKind.transcribe, 'set/talk.mp3', seen);
    expect(messages, ['Transcribed talk in 2:14, 12.3k tokens']);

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
}
