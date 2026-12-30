import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/jobs/job_progress_dialog.dart';
import 'package:thoth/recording/job_panel.dart';

class _StreamingJob extends Job {
  @override
  Future<void> perform() async {}
}

class _WaitingJob extends Job {
  final finish = Completer<void>();

  @override
  Future<void> perform() => finish.future;
}

void main() {
  test('streamed output reaches listeners at most every 200 ms', () async {
    final job = _StreamingJob();
    var heard = 0;
    job.addListener(() => heard++);
    for (var i = 0; i < 100; i++) {
      job.appendOutput('chunk $i\n');
    }
    expect(heard, 0);
    expect(job.output.toString(), startsWith('chunk 0\n'));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(heard, 1);
  });

  test('the panel shows the end of long output from a line break', () {
    expect(outputTail('short'), 'short');
    final lines = [for (var i = 0; i < 1000; i++) 'line $i'].join('\n');
    final tail = outputTail(lines);
    expect(tail.length, lessThanOrEqualTo(4000));
    expect(tail, endsWith('line 999'));
    expect(tail, startsWith('line '));
    expect(lines, contains('\n$tail'));
  });

  Future<void> openProgress(
    WidgetTester tester,
    Job job, {
    bool canHide = false,
    bool showElapsed = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showJobProgress(
              context,
              job,
              title: 'Working',
              canHide: canHide,
              showElapsed: showElapsed,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('the progress dialog stays until the job ends', (tester) async {
    final job = _WaitingJob();
    unawaited(job.run());
    await openProgress(tester, job);
    expect(find.text('Hide'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Working'), findsOneWidget);

    job.finish.complete();
    await tester.pump();
    expect(job.state, JobState.done);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Working'), findsNothing);
  });

  testWidgets('Hide and Back close the progress dialog and the job runs on', (
    tester,
  ) async {
    final job = _WaitingJob();
    unawaited(job.run());
    await openProgress(tester, job, canHide: true);
    await tester.tap(find.text('Hide'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Working'), findsNothing);
    expect(job.state, JobState.running);

    await tester.tap(find.text('open'));
    await tester.pump(const Duration(seconds: 1));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Working'), findsNothing);
    expect(job.state, JobState.running);

    job.finish.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(job.state, JobState.done);
  });

  testWidgets('the progress dialog can show how long the job has run', (
    tester,
  ) async {
    final job = _WaitingJob();
    unawaited(job.run());
    await openProgress(tester, job, showElapsed: true);
    expect(find.text('Running for 0:00'), findsOneWidget);

    job.finish.complete();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Running for'), findsNothing);
  });
}
