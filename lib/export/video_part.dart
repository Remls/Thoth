import 'dart:math';

import '../subtitles/srt.dart';
import '../ui/progress_text.dart';

/// Null for the beginning or end of the video.
typedef VideoPart = ({Duration? start, Duration? end});

final _clock = RegExp(r'^(?:(?:(\d+):)?(\d+):)?(\d+)$');

/// The time in [text], as s, m:ss or h:mm:ss, or null.
Duration? parseClock(String text) {
  final match = _clock.firstMatch(text.trim());
  if (match == null) return null;
  final hours = int.parse(match.group(1) ?? '0');
  final minutes = int.parse(match.group(2) ?? '0');
  final seconds = int.parse(match.group(3)!);
  if (match.group(2) != null && seconds > 59) return null;
  if (match.group(1) != null && minutes > 59) return null;
  return Duration(hours: hours, minutes: minutes, seconds: seconds);
}

/// The part from [from] to [to], each empty for that end of the video. The part
/// is null for the whole video. With a [problem], the times cannot be used.
({VideoPart? part, String? problem}) readPart(
  String from,
  String to,
  Duration length,
) {
  final start = from.trim().isEmpty ? Duration.zero : parseClock(from);
  final end = to.trim().isEmpty ? length : parseClock(to);
  if (start == null || end == null) {
    return (part: null, problem: 'Write a time like 1:30 or 1:02:30');
  }
  if (start >= length || end > length) {
    final whole = formatClock(length.inMilliseconds / 1000);
    return (part: null, problem: 'The video is $whole long');
  }
  if (end <= start) {
    return (part: null, problem: 'The end must come after the start');
  }
  if (start == Duration.zero && end == length) {
    return (part: null, problem: null);
  }
  return (
    part: (
      start: start == Duration.zero ? null : start,
      end: end == length ? null : end,
    ),
    problem: null,
  );
}

String _clockOf(Duration time) => formatClock(time.inMilliseconds / 1000);

/// [time] as the part fields take it.
String partFieldText(Duration? time) => time == null ? '' : _clockOf(time);

/// [part] of a video [length] long, in words.
String partLabel(VideoPart? part, Duration length) {
  if (part == null) return 'Whole video';
  final start = part.start ?? Duration.zero;
  final end = part.end ?? length;
  return 'Roughly ${_clockOf(start)} to ${_clockOf(end)}';
}

/// [part] as yt-dlp's `--download-sections` option takes it.
String downloadSection(VideoPart part) {
  final start = (part.start ?? Duration.zero).inSeconds;
  return '*$start-${part.end?.inSeconds ?? 'inf'}';
}

/// About how many bytes [part] of a video [length] long is, when all of it
/// is about [bytes].
int bytesOfPart(int bytes, VideoPart part, Duration length) {
  final start = part.start ?? Duration.zero;
  final end = part.end ?? length;
  return (bytes * (end - start).inMilliseconds / length.inMilliseconds).round();
}

/// The status line and progress with [bytes] written of about [expected]. The
/// progress is null when [expected] is unknown or passed.
({String status, double? progress}) partProgress(int bytes, int? expected) {
  final size = formatBytes(bytes);
  if (expected == null || expected <= 0 || bytes > expected) {
    return (status: '$size downloaded', progress: null);
  }
  return (
    status: '$size of about ${formatBytes(expected)}',
    progress: min(bytes / expected, 0.99),
  );
}
