import 'dart:math';

import '../subtitles/srt.dart';

/// As B, KB, MB or GB.
String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(unit == 0 || value >= 100 ? 0 : 1)} '
      '${units[unit]}';
}

/// [done] of [total] bytes, both in the unit that suits [total].
String formatBytesOf(int done, int total) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var unit = 0;
  var scale = 1.0;
  while (total / scale >= 1024 && unit < units.length - 1) {
    scale *= 1024;
    unit++;
  }
  String amount(int bytes) =>
      (bytes / scale).toStringAsFixed(unit == 0 ? 0 : 1);
  return '${amount(done)} of ${amount(total)} ${units[unit]}';
}

class Throttle {
  Throttle([this.every = const Duration(milliseconds: 200)]);

  final Duration every;
  final _since = Stopwatch();

  /// Whether [every] has passed since the last update let through. The first
  /// always is.
  bool get ready {
    if (_since.isRunning && _since.elapsed < every) return false;
    _since
      ..reset()
      ..start();
    return true;
  }
}

/// As it is below a thousand, else in thousands (k) or millions (M) to one
/// decimal place, without a trailing ".0".
String formatCompact(int n) {
  if (n.abs() < 1000) return '$n';
  final (scale, unit) = n.abs() < 999950 ? (1e3, 'k') : (1e6, 'M');
  final value = (n / scale).toStringAsFixed(1);
  return '${value.endsWith('.0') ? value.substring(0, value.length - 2) : value}$unit';
}

/// How many of a job's parts are done. [of] is what one part is.
typedef PartCount = ({int done, int total, String of});

/// What a job is doing, as "Recording 2 of 5, part 3 of 13: looking for text
/// (4:08 of 10:01)". [where] is what it is on, the largest first, and [done] is
/// how much of [text] is done. Leaves out what is null.
String statusLine(String text, {List<String?> where = const [], String? done}) {
  final places = where.nonNulls.join(', ');
  final line = [
    if (places.isNotEmpty) places,
    if (text.isNotEmpty) places.isEmpty ? text : _lowered(text),
  ].join(': ');
  final whole = line.isEmpty ? line : line[0].toUpperCase() + line.substring(1);
  return done == null ? whole : '$whole ($done)';
}

String _lowered(String text) => text[0].toLowerCase() + text.substring(1);

/// Which [what] of [total] a job is on, as "part 3 of 13", or null when there
/// is only one.
String? placeOf(String what, int at, int total) =>
    total > 1 ? '$what $at of $total' : null;

/// How many of [total] are done, as "3 of 8", or null when there is only one.
String? countOf(int done, int total) => total > 1 ? '$done of $total' : null;

/// "45%".
String percentOf(double fraction) => '${(fraction * 100).floor()}%';

/// "4:08 of 10:01", from seconds.
String clockOf(double done, double total) =>
    '${formatClock(min(done, total))} of ${formatClock(total)}';

/// What a job is doing as a whole: [doing] with the part it is on after
/// [step], and its [progress] and [size] when known.
String jobLine(
  String doing, {
  String? step,
  PartCount? parts,
  double? progress,
  String? size,
}) {
  final done = [if (progress != null) percentOf(progress), ?size].join(', ');
  return statusLine(
    doing,
    where: [
      step,
      if (parts != null)
        placeOf(parts.of, min(parts.done + 1, parts.total), parts.total),
    ],
    done: done.isEmpty ? null : done,
  );
}
