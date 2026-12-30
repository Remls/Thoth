import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../media/media_tools.dart';
import '../subtitles/srt.dart';

int _ms(double seconds) => (seconds * 1000).round();

/// [seconds] in whole milliseconds, rounded up.
int msUp(double seconds) => (seconds * 1000 - 1e-6).ceil();

/// [ms] moved to the next whole tenth of a second after it, or before it
/// when [up] is false.
int nextTenth(int ms, {required bool up}) =>
    up ? (ms ~/ 100 + 1) * 100 : (ms % 100 == 0 ? ms - 100 : ms ~/ 100 * 100);

/// The part of a recording [total] milliseconds long that runs from [start]
/// to [end], in milliseconds. It is at least a millisecond long.
class TrimRange {
  TrimRange(int start, int end, this.total)
    : start = start.clamp(0, total - 1),
      end = end.clamp(start.clamp(0, total - 1) + 1, total);

  /// The whole of a recording [seconds] long.
  factory TrimRange.whole(double seconds) {
    final total = math.max(1, msUp(seconds));
    return TrimRange(0, total, total);
  }

  /// From the start of line [first] to the end of line [last] of [cues], in
  /// either order.
  factory TrimRange.lines(List<Cue> cues, int first, int last, int total) {
    final (a, b) = first <= last ? (first, last) : (last, first);
    return TrimRange(_ms(cues[a].start), _ms(cues[b].end), total);
  }

  final int start;
  final int end;
  final int total;

  bool get isWhole => start == 0 && end == total;

  /// This range with its start at [ms], kept before its end.
  TrimRange withStart(int ms) => TrimRange(ms.clamp(0, end - 1), end, total);

  /// This range with its end at [ms], kept after its start.
  TrimRange withEnd(int ms) => TrimRange(start, ms, total);

  /// This range with a typed start at [ms]. A start at or past the end
  /// moves the end to the recording's end.
  TrimRange typedStart(int ms) =>
      ms < end ? withStart(ms) : TrimRange(ms, total, total);

  /// This range with a typed end at [ms]. An end at or before the start
  /// moves the start to the recording's start.
  TrimRange typedEnd(int ms) =>
      ms > start ? withEnd(ms) : TrimRange(0, ms, total);

  Clip get clip => (start: start / 1000, length: (end - start) / 1000);

  @override
  bool operator ==(Object other) =>
      other is TrimRange &&
      other.start == start &&
      other.end == end &&
      other.total == total;

  @override
  int get hashCode => Object.hash(start, end, total);
}

/// [ms] moved to the nearest start or end of a line in [cues] within
/// [within] milliseconds, else unchanged.
int snapToLines(int ms, List<Cue> cues, {int within = 300}) {
  var best = ms;
  var bestGap = within + 1;
  for (final cue in cues) {
    for (final t in [cue.start, cue.end]) {
      final edge = _ms(t);
      final gap = (edge - ms).abs();
      if (gap < bestGap) {
        best = edge;
        bestGap = gap;
      }
    }
  }
  return best;
}

/// The extension of a part cut from [recording]: MP4 with a [picture], else
/// its own.
String trimmedExtension(File recording, {required bool picture}) =>
    picture ? '.mp4' : p.extension(recording.path);

enum LineCover { outside, partly, inside }

/// How much of [cue] falls inside [range].
LineCover lineCover(Cue cue, TrimRange range) {
  final from = range.start;
  final to = range.end;
  final start = _ms(cue.start);
  final end = _ms(cue.end);
  if (end <= from || start >= to) return LineCover.outside;
  if (start >= from && end <= to) return LineCover.inside;
  return LineCover.partly;
}

/// The lines of [cues] that [range] keeps, timed from its start. Lines it
/// cuts through are cut to fit, and lines that keep less than
/// [minMs] milliseconds are left out.
List<Cue> trimCues(List<Cue> cues, TrimRange range, {int minMs = 100}) {
  final from = range.start;
  final to = range.end;
  final out = <Cue>[];
  for (final cue in cues) {
    final start = _ms(cue.start).clamp(from, to);
    final end = _ms(cue.end).clamp(from, to);
    if (end - start < minMs) continue;
    out.add(Cue((start - from) / 1000, (end - from) / 1000, cue.items));
  }
  return out;
}

/// [ms] as m:ss.t, or as m:ss.mmm when it falls between tenths, with the
/// hours in front from an hour up.
String formatTime(int ms) => ms % 100 == 0
    ? _clock(ms ~/ 1000, '${ms % 1000 ~/ 100}')
    : formatTimeExact(ms);

/// [ms] as m:ss.mmm, or h:mm:ss.mmm from an hour up.
String formatTimeExact(int ms) =>
    _clock(ms ~/ 1000, (ms % 1000).toString().padLeft(3, '0'));

String _clock(int seconds, String fraction) {
  final h = seconds ~/ 3600;
  final m = seconds % 3600 ~/ 60;
  final ss = '${(seconds % 60).toString().padLeft(2, '0')}.$fraction';
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

/// [digits] laid out as a time, filling from the right like a timer: the
/// last three digits are milliseconds, the two before them seconds, the two
/// before those minutes, and any more hours. Groups keep what was typed, so
/// seconds can read 75.
String timeFromDigits(String digits) {
  final d = digits.padLeft(6, '0');
  final ms = d.substring(d.length - 3);
  final seconds = d.substring(d.length - 5, d.length - 3);
  final rest = d.substring(0, d.length - 5);
  if (rest.length <= 2) return '${int.parse(rest)}:$seconds.$ms';
  final hours = rest.substring(0, rest.length - 2);
  return '${int.parse(hours)}:${rest.substring(rest.length - 2)}:'
      '$seconds.$ms';
}

/// What is wrong with the time [timeFromDigits] laid out in [text], or
/// null when it is a time.
String? timeError(String text) {
  final parts = text.split(RegExp('[:.]')).map(int.parse).toList();
  if (parts[parts.length - 2] > 59) return 'Seconds over 59';
  if (parts.length > 3 && parts[parts.length - 3] > 59) {
    return 'Minutes over 59';
  }
  return null;
}

/// The time [timeFromDigits] laid out in [text], in milliseconds.
int msFromTime(String text) {
  final parts = text.split(RegExp('[:.]')).map(int.parse).toList();
  final ms = parts.removeLast();
  var seconds = 0;
  for (final part in parts) {
    seconds = seconds * 60 + part;
  }
  return seconds * 1000 + ms;
}

/// Keeps a time field to digits that fill from the right, as
/// [timeFromDigits] lays them out, with the caret at the end. Deleting the
/// last digit leaves the field empty.
class TimeDigitsFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final typed = newValue.text.replaceAll(RegExp(r'\D'), '');
    final digits = typed.replaceFirst(RegExp('^0+'), '');
    final deleting = newValue.text.length < oldValue.text.length;
    final text = typed.isEmpty || digits.isEmpty && deleting
        ? ''
        : timeFromDigits(digits);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// The sample rate the trim timeline measures loudness at.
const _timelineRate = 1000;

/// Measured timelines by recording path, with the size and modification
/// time they were measured at.
final _timelines = <String, ({String stamp, Future<List<double>> levels})>{};

/// The loudness of the whole of [file], [seconds] long, for the trim
/// timeline, kept until the file changes.
Future<List<double>> timelineLevels(
  MediaTools media,
  File file,
  double seconds,
) {
  final stat = file.statSync();
  final stamp = '${stat.size} ${stat.modified.millisecondsSinceEpoch}';
  final kept = _timelines[file.path];
  if (kept != null && kept.stamp == stamp) return kept.levels;
  final levels = media.levels(
    file,
    start: 0,
    length: seconds,
    fps: (600 / seconds).ceil().clamp(1, 24),
    sampleRate: _timelineRate,
  );
  _timelines.remove(file.path);
  if (_timelines.length >= 8) _timelines.remove(_timelines.keys.first);
  _timelines[file.path] = (stamp: stamp, levels: levels);
  unawaited(
    levels.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_timelines[file.path]?.levels, levels)) {
          _timelines.remove(file.path);
        }
      },
    ),
  );
  return levels;
}

/// The part of a recording the trim timeline shows, in milliseconds.
typedef TimelineView = ({int from, int to});

/// How many times closer than the whole recording the timeline can zoom.
const maxZoom = 20;

/// [view] of a recording [total] milliseconds long, zoomed by [scale]
/// around the point [focal] of the way across it, then moved later by
/// [shift] of its width.
/// It stays inside the recording and no more than [maxZoom] times closer
/// than the whole.
TimelineView zoomView(
  TimelineView view,
  int total, {
  required double scale,
  required double focal,
  double shift = 0,
}) {
  final span = view.to - view.from;
  final narrowest = math.max(1, (total / maxZoom).ceil());
  final next = (span / scale).round().clamp(narrowest, total);
  final anchor = view.from + focal * span;
  final from = (anchor - (focal - shift) * next).round().clamp(0, total - next);
  return (from: from, to: from + next);
}

/// The loudness of [file] from [start] for [length] seconds, measured
/// finely enough for about 600 bars across.
Future<List<double>> windowLevels(
  MediaTools media,
  File file,
  double start,
  double length,
) => media.levels(
  file,
  start: start,
  length: length,
  fps: (600 / length).ceil().clamp(1, 100),
  sampleRate: _timelineRate,
);
