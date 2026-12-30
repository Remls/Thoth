import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/ui/dates.dart';

void main() {
  test('shortDate adds the year only when it differs', () {
    expect(shortDate(DateTime(2026, 3, 1), DateTime(2026, 5, 5)), '1 Mar');
    expect(
      shortDate(DateTime(2025, 12, 9), DateTime(2026, 5, 5)),
      '9 Dec 2025',
    );
  });

  test('recentDate has the hour only for today and yesterday', () {
    final now = DateTime(2026, 1, 1, 9);
    expect(recentDate(DateTime(2026, 1, 1, 8, 5), now), 'today, 08:05');
    expect(recentDate(DateTime(2025, 12, 31, 23), now), 'yesterday, 23:00');
    expect(recentDate(DateTime(2025, 12, 30, 23), now), '30 Dec 2025');
  });

  test('minuteAfter rounds up and names the day', () {
    final now = DateTime(2025, 12, 31, 9);
    expect(
      minuteAfter(DateTime(2025, 12, 31, 23, 58, 20), now),
      '23:59 on 31 Dec',
    );
    expect(
      minuteAfter(DateTime(2025, 12, 31, 23, 59, 20), now),
      '00:00 on 1 Jan 2026',
    );
  });

  test('lastChecked is null before the first check', () {
    final now = DateTime(2026, 5, 5, 9);
    expect(lastChecked(null, now), isNull);
    expect(
      lastChecked(DateTime(2026, 5, 5, 8, 5), now),
      'Last checked today, 08:05',
    );
  });
}
