import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../jobs/job.dart';
import '../jobs/job_bar.dart';
import '../subtitles/srt.dart';

/// Shown where generated content is missing: the control to start generating
/// it, or the progress of a running job.
class JobPanel extends StatelessWidget {
  const JobPanel({
    super.key,
    required this.icon,
    required this.title,
    required this.actionLabel,
    required this.onStart,
    required this.job,
    this.note,
    this.options,
    this.secondary,
    this.outputRtl = false,
    this.showOutput,
  });

  final IconData icon;
  final String title;
  final String actionLabel;

  /// Starts the job. Null disables the button.
  final VoidCallback? onStart;

  /// The latest run, if any.
  final Job? job;

  /// Explains what the action does or what it is waiting on.
  final String? note;

  /// Extra controls shown above the button.
  final Widget? options;

  /// The label and action of a second button, before the main one.
  final (String, VoidCallback)? secondary;

  /// Whether the streamed output reads right to left.
  final bool outputRtl;

  /// The streamed output as shown, when it differs from what the model
  /// writes.
  final String Function(String output)? showOutput;

  @override
  Widget build(BuildContext context) {
    final job = this.job;
    if (job == null) return _idle(context, null);
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) => job.state == JobState.running
          ? _running(context, job)
          : _idle(context, job),
    );
  }

  Widget _idle(BuildContext context, Job? ended) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: .min,
          children: [
            Icon(icon, size: 48, color: scheme.outline),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            if (options != null) ...[options!, const SizedBox(height: 16)],
            if (note != null) ...[
              Text(
                note!,
                textAlign: .center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
            ],
            Wrap(
              alignment: .center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (secondary case (final label, final onPressed))
                  OutlinedButton(onPressed: onPressed, child: Text(label)),
                FilledButton(onPressed: onStart, child: Text(actionLabel)),
              ],
            ),
            if (ended?.state == JobState.failed) ...[
              const SizedBox(height: 16),
              Text(
                ended!.error ?? 'Failed',
                textAlign: .center,
                style: TextStyle(color: scheme.error),
              ),
            ],
            if (ended?.state == JobState.cancelled) ...[
              const SizedBox(height: 16),
              Text(
                'Cancelled',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _running(BuildContext context, Job job) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          JobStatusLine(job),
          const SizedBox(height: 12),
          JobBar(job),
          const SizedBox(height: 12),
          Expanded(
            child: SingleChildScrollView(
              reverse: true,
              child: Align(
                alignment: outputRtl ? .topRight : .topLeft,
                child: Text(
                  showOutput?.call(outputTail(job.output.toString())) ??
                      outputTail(job.output.toString()),
                  textDirection: outputRtl ? .rtl : .ltr,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: OutlinedButton.icon(
              onPressed: job.cancel,
              icon: const Icon(Symbols.close),
              label: const Text('Cancel'),
            ),
          ),
        ],
      ),
    );
  }
}

/// How many characters of a running job's output its panel shows.
const _tailLength = 4000;

/// The end of [output] that a running job's panel shows: about the last
/// [_tailLength] characters, starting at a line break so no line is cut.
String outputTail(String output) {
  if (output.length <= _tailLength) return output;
  final from = output.indexOf('\n', output.length - _tailLength);
  return from < 0
      ? output.substring(output.length - _tailLength)
      : output.substring(from + 1);
}

/// [job]'s status with how long it has run, and below it what the model is
/// thinking about while it thinks.
class JobStatusLine extends StatefulWidget {
  const JobStatusLine(this.job, {super.key});

  final Job job;

  @override
  State<JobStatusLine> createState() => _JobStatusLineState();
}

class _JobStatusLineState extends State<JobStatusLine> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final job = widget.job;
    final started = job.startedAt;
    final thought = job.thought;
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Row(
          crossAxisAlignment: .baseline,
          textBaseline: .alphabetic,
          children: [
            Expanded(
              child: Text(job.status, style: theme.textTheme.titleSmall),
            ),
            if (started != null) ...[
              const SizedBox(width: 12),
              Text(
                formatClock(
                  DateTime.now().difference(started).inSeconds.toDouble(),
                ),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
        if (thought != null) ...[
          const SizedBox(height: 4),
          Text(
            thought,
            maxLines: 1,
            overflow: .ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
        ],
      ],
    );
  }
}
