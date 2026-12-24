const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// [time] as a day and month, with the year when it is not [now]'s.
String shortDate(DateTime time, DateTime now) {
  final day = '${time.day} ${_months[time.month - 1]}';
  return time.year == now.year ? day : '$day ${time.year}';
}

/// [time] as today or yesterday with the hour, or as a [shortDate] before
/// then.
String recentDate(DateTime time, DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  final clock = '${two(time.hour)}:${two(time.minute)}';
  bool isDay(int day) =>
      DateTime(time.year, time.month, time.day) ==
      DateTime(now.year, now.month, day);
  if (isDay(now.day)) return 'today, $clock';
  if (isDay(now.day - 1)) return 'yesterday, $clock';
  return shortDate(time, now);
}

/// What an update row says before a check: when the last one was, or null
/// when there has been none.
String? lastChecked(DateTime? time, DateTime now) =>
    time == null ? null : 'Last checked ${recentDate(time, now)}';

/// What an update row says when a check found nothing newer.
const latestVersionText = 'You have the latest version';
