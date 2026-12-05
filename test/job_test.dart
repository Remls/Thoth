import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/job.dart';
import 'package:thoth/job_panel.dart';

class _StreamingJob extends Job {
  @override
  Future<void> perform() async {}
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
}
