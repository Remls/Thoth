import 'package:material_ui/material_ui.dart';

import 'job.dart';

/// The most parts a [JobBar] draws as segments.
const maxBarSegments = 12;

/// How far [job] is, as a bar. A job in parts gets a segment for each: full
/// when the part is done, and filling with the job's progress for the part
/// it is on. With more than [maxBarSegments] parts, one bar shows how many
/// are done. The bar runs without a value while the progress is not known.
class JobBar extends StatelessWidget {
  const JobBar(this.job, {super.key});

  final Job job;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) {
        final count = job.partCount;
        if (count == null) return LinearProgressIndicator(value: job.progress);
        final (:done, :total) = count;
        if (total > maxBarSegments) {
          return LinearProgressIndicator(value: done / total);
        }
        return Row(
          spacing: 3,
          children: [
            for (var i = 0; i < total; i++)
              Expanded(
                child: LinearProgressIndicator(
                  value: i < done
                      ? 1
                      : i == done
                      ? job.progress
                      : 0,
                ),
              ),
          ],
        );
      },
    );
  }
}
