import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/ui/progress_text.dart';

void main() {
  test('formatBytesOf puts both amounts in the unit of the total', () {
    expect(formatBytesOf(5, 900), '5 of 900 B');
    expect(formatBytesOf(512, 2048), '0.5 of 2.0 KB');
    expect(formatBytesOf(1258291, 5033165), '1.2 of 4.8 MB');
    expect(formatBytesOf(0, 0), '0 of 0 B');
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
