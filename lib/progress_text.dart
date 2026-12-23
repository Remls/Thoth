import 'dart:math';

/// A byte count as B, KB, MB or GB.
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

/// Lets a frequent update through at most once per [every].
class Throttle {
  Throttle([this.every = const Duration(milliseconds: 200)]);

  final Duration every;
  final _since = Stopwatch();

  /// Whether an update may go through now. The first call always may.
  bool get ready {
    if (_since.isRunning && _since.elapsed < every) return false;
    _since
      ..reset()
      ..start();
    return true;
  }
}

/// [n] in short form: as it is below a thousand, else in thousands (k) or
/// millions (M) to one decimal place, without a trailing ".0".
String formatCompact(int n) {
  if (n.abs() < 1000) return '$n';
  final (scale, unit) = n.abs() < 999950 ? (1e3, 'k') : (1e6, 'M');
  final value = (n / scale).toStringAsFixed(1);
  return '${value.endsWith('.0') ? value.substring(0, value.length - 2) : value}$unit';
}

/// The part being worked on, [progress] in percent and the [size] done, each
/// when known, to follow what a job is doing: ", part 2 of 4, 67%".
String progressDetail(
  double? progress, {
  ({int done, int total})? parts,
  String? size,
}) {
  final percent = progress == null ? null : '${(progress * 100).floor()}%';
  return [
    if (parts != null)
      ', part ${min(parts.done + 1, parts.total)} of ${parts.total}',
    ...switch ((percent, size)) {
      (final percent?, final size?) => [', $percent ($size)'],
      (final one?, null) || (null, final one?) => [', $one'],
      (null, null) => const <String>[],
    },
  ].join();
}
