import 'package:material_ui/material_ui.dart';

import 'job.dart';

/// A ring that fills with [job]'s progress, and spins while there is no
/// job, the job has no progress to show, or it is still at zero.
class JobRing extends StatelessWidget {
  const JobRing(this.job, {super.key, this.size = 12});

  final Job? job;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([?job]),
      builder: (context, _) {
        final progress = job?.progress;
        return SizedBox.square(
          dimension: size,
          child: CircularProgressIndicator(
            value: progress == null || progress <= 0 ? null : progress,
            strokeWidth: 2,
            backgroundColor: Theme.of(context)
                .colorScheme
                .surfaceContainerHighest,
          ),
        );
      },
    );
  }
}
