import '../settings/settings.dart';
import 'video_downloader.dart';

/// Keeps yt-dlp at its latest stable version, updating it at most once a
/// day.
class YtdlpUpdater {
  YtdlpUpdater({
    required this.settings,
    required this.downloader,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Settings settings;
  final VideoDownloader downloader;
  final DateTime Function() _now;

  Future<void>? _due;

  /// Updates yt-dlp when the last update was a day ago or more and nothing is
  /// using it. A failed update is left for the next time. Calls while one
  /// runs share it.
  Future<void> updateIfDue() =>
      _due ??= _updateIfDue().whenComplete(() => _due = null);

  Future<void> _updateIfDue() async {
    final last = settings.ytdlpChecked;
    if (last != null && _now().difference(last) < const Duration(days: 1)) {
      return;
    }
    if (downloader.busy) return;
    try {
      await downloader.update();
    } on Exception {
      return;
    }
    await settings.setYtdlpChecked(_now());
  }
}
