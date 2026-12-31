import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/ui/progress_text.dart';

void main() {
  test('formatBytesOf puts both amounts in the unit of the total', () {
    expect(formatBytesOf(5, 900), '5 of 900 B');
    expect(formatBytesOf(512, 2048), '0.5 of 2.0 KB');
    expect(formatBytesOf(1258291, 5033165), '1.2 of 4.8 MB');
    expect(formatBytesOf(0, 0), '0 of 0 B');
  });

  test('statusLine has the largest place first and what is done last', () {
    expect(statusLine('Looking for text'), 'Looking for text');
    expect(
      statusLine(
        'Uploading',
        where: [placeOf('recording', 2, 5), null, placeOf('part', 1, 3)],
        done: '3.0 of 12.0 MB',
      ),
      'Recording 2 of 5, part 1 of 3: uploading (3.0 of 12.0 MB)',
    );
    expect(statusLine('', where: ['step 2 of 4']), 'Step 2 of 4');
  });

  test('jobLine has the step and part in front', () {
    expect(
      jobLine(
        'Translating into English',
        step: 'step 2 of 4',
        parts: (done: 1, total: 7, of: 'part'),
        progress: 0.67,
      ),
      'Step 2 of 4, part 2 of 7: translating into English (67%)',
    );
    expect(jobLine('Splitting'), 'Splitting');
  });

  test('one of one is not counted', () {
    expect(placeOf('part', 1, 1), isNull);
    expect(placeOf('part', 2, 3), 'part 2 of 3');
    expect(countOf(0, 1), isNull);
    expect(countOf(2, 3), '2 of 3');
  });

  test('Throttle lets the first update through, then waits', () async {
    final throttle = Throttle(const Duration(milliseconds: 50));
    expect(throttle.ready, isTrue);
    expect(throttle.ready, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(throttle.ready, isTrue);
  });

  test('formatCompact shortens thousands and millions', () {
    expect(formatCompact(900), '900');
    expect(formatCompact(1000), '1k');
    expect(formatCompact(10572), '10.6k');
    expect(formatCompact(999949), '999.9k');
    expect(formatCompact(999950), '1M');
    expect(formatCompact(1250000), '1.3M');
  });
}
