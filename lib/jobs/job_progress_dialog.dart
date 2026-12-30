import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../library/backup.dart';
import '../subtitles/srt.dart';
import '../ui/notice.dart';
import '../ui/progress_text.dart';
import 'job.dart';
import 'job_bar.dart';

/// Runs [task] behind a progress dialog titled [title] that cannot be
/// dismissed. [task] reports how far it has got as a fraction and a line of
/// text. [run] runs the job made of it, by default just [Job.run].
Future<T> runWithProgressDialog<T>(
  BuildContext context,
  String title,
  Future<T> Function(void Function(double fraction, String text) report) task, {
  Future<void> Function(Job job)? run,
}) async {
  final job = TaskJob(task);
  final navigator = Navigator.of(context, rootNavigator: true);
  final dialog = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(title),
        content: ListenableBuilder(
          listenable: job,
          builder: (context, _) => Column(
            mainAxisSize: .min,
            crossAxisAlignment: .start,
            children: [
              LinearProgressIndicator(value: job.progress ?? 0),
              const SizedBox(height: 12),
              Text(job.status),
            ],
          ),
        ),
      ),
    ),
  );
  unawaited(navigator.push(dialog));
  await (run?.call(job) ?? job.run());
  if (dialog.isActive) navigator.removeRoute(dialog);
  if (job.failure case (final error, final trace)) {
    Error.throwWithStackTrace(error, trace);
  }
  return job.result;
}

/// Passes byte counts to a progress dialog's [report] as a fraction and
/// the amounts.
ByteProgress bytesTo(void Function(double fraction, String text) report) =>
    (done, total) =>
        report(total == 0 ? 1 : done / total, formatBytesOf(done, total));

/// Shows [job]'s status in a dialog with a Cancel button until it ends.
/// With [canHide], a Hide button and Back close the dialog while the job
/// runs on. With [showElapsed], it also shows how long the job has run.
Future<void> showJobProgress(
  BuildContext context,
  Job job, {
  required String title,
  bool canHide = false,
  bool showElapsed = false,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: canHide,
      child: ListenableBuilder(
        listenable: job,
        builder: (context, _) {
          if (job.state != JobState.running) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted) Navigator.pop(context);
            });
          }
          return AlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              children: [
                JobBar(job),
                const SizedBox(height: 12),
                Text(job.status),
                if (showElapsed) ...[const SizedBox(height: 4), _Elapsed(job)],
              ],
            ),
            actions: [
              TextButton(onPressed: job.cancel, child: const Text('Cancel')),
              if (canHide)
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Hide'),
                ),
            ],
          );
        },
      ),
    ),
  );
}

class _Elapsed extends StatefulWidget {
  const _Elapsed(this.job);

  final Job job;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  late final Timer _tick = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final started = widget.job.startedAt;
    final seconds = started == null
        ? 0.0
        : DateTime.now().difference(started).inSeconds.toDouble();
    return Text(
      'Running for ${formatClock(seconds)}',
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// Says that [job], called [name], failed or was cancelled.
void showUnfinished(Job job, String name) => job.state == JobState.failed
    ? showFailure('$name failed', detail: job.error)
    : showNotice('$name cancelled');
