import 'dart:async';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';

/// How many runs the ffmpeg plugin remembers, its most. It never reports the
/// end of a run it has forgotten.
const _remembered = 999;

/// How many runs can start after one that has not ended.
const _mostAfter = 900;

/// The app's runs of ffmpeg and ffprobe, in the order they start.
class FfmpegRuns {
  FfmpegRuns._();

  static final instance = FfmpegRuns._();

  late final _ready = FFmpegKitConfig.setSessionHistorySize(_remembered);

  /// The numbers of the runs that have not ended, lowest first.
  final _running = <int>[];
  var _started = 0;
  var _ended = Completer<void>();

  /// Does [work], which is one run. Waits first while the plugin could forget
  /// an earlier run that has not ended, or until [cancelled] completes.
  Future<T> run<T>(Future<T> Function() work, {Future<void>? cancelled}) async {
    await _ready;
    var isCancelled = false;
    unawaited(cancelled?.then((_) => isCancelled = true));
    while (!isCancelled &&
        _running.isNotEmpty &&
        _started - _running.first >= _mostAfter) {
      await Future.any([_ended.future, ?cancelled]);
    }
    final number = _started++;
    _running.add(number);
    try {
      return await work();
    } finally {
      _running.remove(number);
      _ended.complete();
      _ended = Completer();
    }
  }
}
