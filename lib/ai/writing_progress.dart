import 'dart:math';

import '../subtitles/srt.dart';

/// Estimates how much of an SRT a model has written from the text it has
/// streamed so far.
class WritingProgress {
  /// Goes by the time the last cue ends, in audio [seconds] long.
  WritingProgress.ofAudio(double seconds) : _total = seconds, _byTime = true;

  /// Goes by the number of cues, out of [cues].
  WritingProgress.ofCues(int cues) : _total = cues.toDouble(), _byTime = false;

  /// The estimate stays below this until the reply ends.
  static const most = 0.99;

  final double _total;
  final bool _byTime;
  var _cues = 0;
  var _line = '';

  /// The estimate from 0 to [most], or null before the first cue. It never
  /// goes down.
  double? value;

  /// Takes the next [chunk] of the reply and returns [value].
  double? add(String chunk) {
    final lines = '$_line$chunk'.split('\n');
    _line = lines.removeLast();
    for (final line in lines) {
      if (line.contains('-->')) _cue(line);
    }
    return value;
  }

  void _cue(String line) {
    if (_total <= 0) return;
    _cues++;
    final double at;
    if (_byTime) {
      final cue = parseSrt(normalizeSrtTimestamps(line)).firstOrNull;
      // A time past the end of the audio is the model's mistake.
      if (cue == null || cue.end > _total + 5) return;
      at = cue.end;
    } else {
      at = _cues.toDouble();
    }
    value = max(value ?? 0, min(at / _total, most));
  }
}
