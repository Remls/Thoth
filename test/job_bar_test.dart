import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/jobs/job_bar.dart';

class _StubJob extends Job {
  @override
  Future<void> perform() async {}
}

void main() {
  testWidgets('draws a segment per part and fills the current one', (
    tester,
  ) async {
    final job = _StubJob();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: JobBar(job))));
    List<double?> values() => [
      for (final bar in tester.widgetList<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      ))
        bar.value,
    ];

    expect(values(), [null]);

    job.setStatus('Preparing', progress: 0.3);
    await tester.pump();
    expect(values(), [0.3]);

    job
      ..setParts(1, 4)
      ..setStatus('Uploading', progress: 0.6);
    await tester.pump();
    expect(values(), [1, 0.6, 0, 0]);

    job.setStatus('Writing');
    await tester.pump();
    expect(values(), [1, null, 0, 0]);

    job
      ..setParts(4, 4)
      ..setStatus('Finishing');
    await tester.pump();
    expect(values(), [1, 1, 1, 1]);

    job
      ..setParts(5, maxBarSegments + 8)
      ..setStatus('Writing');
    await tester.pump();
    expect(values(), [0.25]);

    job.setStatus('Writing', progress: 0.5);
    await tester.pump();
    expect(values(), [0.275]);

    job
      ..setParts(0, 1)
      ..setStatus('Writing', progress: 0.5);
    await tester.pump();
    expect(values(), [0.5]);
  });
}
