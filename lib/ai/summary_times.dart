import '../subtitles/srt.dart';

const _clock = r'(?:\d{1,2}:)?\d{1,3}:[0-5]\d';

/// One or more times of the recording in square brackets, such as `[12:34]`.
/// Group 1 is what the brackets hold.
final timesPattern = RegExp(
  '\\[($_clock(?:\\s*[,;、،–-]\\s*$_clock)*)\\](?!\\()',
);

final _time = RegExp(_clock);

/// The times in [match], a match of [timesPattern], as written and in seconds.
List<(String, double)> timesIn(Match match) => [
  for (final time in _time.allMatches(match[1]!))
    (time[0]!, parseClock(time[0]!)!),
];

/// [summary] without its times.
String withoutTimes(String summary) =>
    summary.replaceAll(RegExp('[ \\t]*${timesPattern.pattern}'), '');
