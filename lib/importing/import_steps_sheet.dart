import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../jobs/job.dart';
import '../jobs/job_ring.dart';
import '../session.dart';
import '../ui/sheet.dart';
import 'import_steps.dart';

/// Shows the import steps of the recording at [relPath]. Closes when the run
/// ends.
Future<void> showImportSteps(
  BuildContext context,
  Session session, {
  required String relPath,
  required String name,
}) {
  return showSheet<void>(
    context,
    builder: (_) => _StepsSheet(session: session, relPath: relPath, name: name),
  );
}

class _StepsSheet extends StatefulWidget {
  const _StepsSheet({
    required this.session,
    required this.relPath,
    required this.name,
  });

  final Session session;
  final String relPath;
  final String name;

  @override
  State<_StepsSheet> createState() => _StepsSheetState();
}

class _StepsSheetState extends State<_StepsSheet> {
  ImportRuns get _imports => widget.session.imports;
  bool _closed = false;
  late final _opened = _imports.of(widget.relPath);

  /// The run opened, or the one that took its place.
  ImportRun? get _run =>
      _imports.all.contains(_opened) ? _opened : _imports.of(widget.relPath);

  @override
  void initState() {
    super.initState();
    _opened;
    _imports.addListener(_closeWhenEnded);
  }

  @override
  void dispose() {
    _imports.removeListener(_closeWhenEnded);
    super.dispose();
  }

  void _closeWhenEnded() {
    if (_closed || _run != null) return;
    _closed = true;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return ListenableBuilder(
      listenable: _imports,
      builder: (context, _) {
        final run = _run;
        if (run == null) return const SizedBox.shrink();
        final failed = run.failedAt != null;
        return Column(
          mainAxisSize: .min,
          crossAxisAlignment: .stretch,
          children: [
            Flexible(
              child: SheetBody(
                title: run.download == null ? widget.name : run.name,
                children: [
                  for (final (i, step) in run.steps.indexed)
                    _StepRow(
                      label: stepLabel(
                        step,
                        run.states[i],
                        session.languages.resolve(step.lang).name,
                      ),
                      state: run.states[i],
                      error: run.errorAt(i),
                      waiting: waitingFor(_imports, run, i),
                      job: run.states[i] == .running
                          ? _imports.jobOf(run, i)
                          : null,
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
              child: Wrap(
                alignment: .end,
                spacing: 8,
                children: failed
                    ? [
                        TextButton(
                          onPressed: () => _imports.stop(run),
                          child: const Text('Stop here'),
                        ),
                        TextButton(
                          onPressed: () => _imports.skip(run),
                          child: const Text('Skip step'),
                        ),
                        FilledButton(
                          onPressed: () => _imports.retry(run),
                          child: const Text('Retry'),
                        ),
                      ]
                    : [
                        if (run.nextAt != null)
                          TextButton(
                            onPressed: () => _imports.stop(run),
                            child: Text(switch (run.runningCount) {
                              0 => 'Stop here',
                              1 => 'Stop after this step',
                              _ => 'Stop after these steps',
                            }),
                          ),
                        FilledButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Hide'),
                        ),
                      ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// One step with its mark, and its [error], what it is [waiting] for or the
/// status of its [job].
class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.label,
    required this.state,
    this.error,
    this.waiting,
    this.job,
  });

  final String label;
  final StepStatus state;
  final String? error;
  final String? waiting;
  final Job? job;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final running = job;
    final Widget mark = switch (state) {
      .done => Icon(Symbols.check, color: scheme.primary),
      .failed => Icon(Symbols.error, color: scheme.error),
      .skipped => const Icon(Symbols.block),
      .waiting => Icon(
        waiting == null ? Symbols.radio_button_unchecked : Symbols.schedule,
      ),
      .running => JobRing(running, size: 20),
    };
    if (running == null) {
      return SheetOption(
        leading: mark,
        title: label,
        subtitle: state == .skipped ? 'Skipped' : error ?? waiting,
        destructive: state == .failed,
      );
    }
    return ListenableBuilder(
      listenable: running,
      builder: (context, _) => SheetOption(
        leading: mark,
        title: label,
        subtitle: running.status.isEmpty ? null : running.status,
        selected: true,
        trailing: TextButton(
          onPressed: running.cancel,
          child: const Text('Cancel'),
        ),
      ),
    );
  }
}
