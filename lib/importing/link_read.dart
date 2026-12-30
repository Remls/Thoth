import 'dart:async';

import 'package:flutter/foundation.dart';

import 'video_downloader.dart';

/// yt-dlp reading the details of the link [url]. Starts when made, and
/// notifies when [stage], [info] or [problem] changes.
class LinkRead extends ChangeNotifier {
  LinkRead(this._downloader, this.url) {
    _start();
  }

  final VideoDownloader _downloader;
  final String url;

  /// What yt-dlp last said it was doing.
  String? stage;

  /// The details, once they are read.
  VideoInfo? info;

  /// Why the link could not be read, or null.
  String? problem;

  /// Whether a download has taken this over from the field that started it.
  bool taken = false;

  static int _count = 0;
  String? _id;
  late Future<VideoInfo> _details;

  bool get running => _id != null;

  /// The details of the link, read again when that failed before.
  Future<VideoInfo> details() {
    if (!running && info == null) _start();
    return _details;
  }

  void _start() {
    final id = _id = 'read-${++_count}';
    stage = null;
    problem = null;
    _details = _read(id);
    unawaited(_details.then((_) {}, onError: (_) {}));
  }

  Future<VideoInfo> _read(String id) async {
    try {
      return info = await _downloader.info(
        url,
        id: id,
        onLine: (line) {
          final said = downloaderStage(line);
          if (said == null || _id != id) return;
          stage = said;
          notifyListeners();
        },
      );
    } on Object catch (e) {
      problem = e is DownloadFailure ? e.message : 'Could not read the link';
      rethrow;
    } finally {
      _id = null;
      notifyListeners();
    }
  }

  void cancel() {
    if (_id case final id?) {
      unawaited(_downloader.cancel(id).catchError((_) {}));
    }
  }
}
