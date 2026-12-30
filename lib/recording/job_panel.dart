import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../jobs/job.dart';
import '../jobs/job_bar.dart';
import '../subtitles/srt.dart';

/// The control to start making missing content, or the progress of the job
/// making it.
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

  final VoidCallback? onStart;

  final Job? job;

  /// What the action does or is waiting on.
  final String? note;

  /// Extra controls shown above the button.
  final Widget? options;

  /// The label and action of a second button, before the main one.
  final (String, VoidCallback)? secondary;

  final bool outputRtl;

  /// The output as shown, when it differs from what the model writes.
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

/// In characters.
const _tailLength = 4000;

/// About the last [_tailLength] characters of [output], from the start of a
/// line.
String outputTail(String output) {
  if (output.length <= _tailLength) return output;
  final from = output.indexOf('\n', output.length - _tailLength);
  return from < 0
      ? output.substring(output.length - _tailLength)
      : output.substring(from + 1);
}

/// [job]'s status and how long it has run, above the model's latest thought.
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
