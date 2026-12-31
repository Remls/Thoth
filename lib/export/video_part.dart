import 'dart:math';

import '../editing/trim.dart';
import '../subtitles/srt.dart';
import '../ui/progress_text.dart';

/// Null for the beginning or end of the video.
typedef VideoPart = ({Duration? start, Duration? end});

/// The part from [from] to [to], written as [formatTimeExact] does and each
/// empty for that end of the video. The part is null for the whole video. With
/// a [problem], the times cannot be used.
({VideoPart? part, String? problem}) readPart(
  String from,
  String to,
  Duration length,
) {
  Duration read(String text) => Duration(milliseconds: msFromTime(text));
  final start = from.isEmpty ? Duration.zero : read(from);
  final end = to.isEmpty ? length : read(to);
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
String partFieldText(Duration? time) =>
    time == null ? '' : formatTimeExact(time.inMilliseconds);

/// [part] of a video [length] long, in words.
String partLabel(VideoPart? part, Duration length) {
  if (part == null) return 'Whole video';
  final start = part.start ?? Duration.zero;
  final end = part.end ?? length;
  return 'Roughly ${_clockOf(start)} to ${_clockOf(end)}';
}

/// [part] as yt-dlp's `--download-sections` option takes it.
String downloadSection(VideoPart part) {
  String seconds(Duration time) => '${time.inMilliseconds / 1000}';
  final end = part.end;
  return '*${seconds(part.start ?? Duration.zero)}-'
      '${end == null ? 'inf' : seconds(end)}';
}

/// About how many bytes [part] of a video [length] long is, when all of it
/// is about [bytes].
int bytesOfPart(int bytes, VideoPart part, Duration length) {
  final start = part.start ?? Duration.zero;
  final end = part.end ?? length;
  return (bytes * (end - start).inMilliseconds / length.inMilliseconds).round();
}

/// The amount and progress with [bytes] written of about [expected]. The
/// progress is null when [expected] is unknown or passed.
({String done, double? progress}) partProgress(int bytes, int? expected) {
  final size = formatBytes(bytes);
  if (expected == null || expected <= 0 || bytes > expected) {
    return (done: size, progress: null);
  }
  return (
    done: '$size of about ${formatBytes(expected)}',
    progress: min(bytes / expected, 0.99),
  );
}
