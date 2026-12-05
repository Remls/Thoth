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
