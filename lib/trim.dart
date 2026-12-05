import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'media_tools.dart';
import 'srt.dart';

int _ms(double seconds) => (seconds * 1000).round();

/// [seconds] in whole tenths, rounded down.
int tenthsDown(double seconds) => _ms(seconds) ~/ 100;

/// [seconds] in whole tenths, rounded up.
int tenthsUp(double seconds) => (_ms(seconds) + 99) ~/ 100;

/// The part of a recording [total] tenths of a second long that runs from
/// [start] to [end], in tenths of a second. It is at least a tenth long.
class TrimRange {
  TrimRange(int start, int end, this.total)
    : start = start.clamp(0, total - 1),
      end = end.clamp(start.clamp(0, total - 1) + 1, total);

  /// The whole of a recording [seconds] long.
  factory TrimRange.whole(double seconds) {
    final total = math.max(1, tenthsUp(seconds));
    return TrimRange(0, total, total);
  }

  /// From the start of line [first] to the end of line [last] of [cues], in
  /// either order, widened to whole tenths.
  factory TrimRange.lines(List<Cue> cues, int first, int last, int total) {
    final (a, b) = first <= last ? (first, last) : (last, first);
    return TrimRange(tenthsDown(cues[a].start), tenthsUp(cues[b].end), total);
  }

  final int start;
  final int end;
  final int total;

  bool get isWhole => start == 0 && end == total;

  /// This range with its start at [tenths], kept a tenth before its end.
  TrimRange withStart(int tenths) =>
      TrimRange(tenths.clamp(0, end - 1), end, total);

  /// This range with its end at [tenths], kept a tenth after its start.
  TrimRange withEnd(int tenths) => TrimRange(start, tenths, total);

  /// This range with a typed start at [tenths]. A start at or past the end
  /// moves the end to the recording's end.
  TrimRange typedStart(int tenths) =>
      tenths < end ? withStart(tenths) : TrimRange(tenths, total, total);

  /// This range with a typed end at [tenths]. An end at or before the start
  /// moves the start to the recording's start.
  TrimRange typedEnd(int tenths) =>
      tenths > start ? withEnd(tenths) : TrimRange(0, tenths, total);

  Clip get clip => (start: start / 10, length: (end - start) / 10);

  @override
  bool operator ==(Object other) =>
      other is TrimRange &&
      other.start == start &&
      other.end == end &&
      other.total == total;

  @override
  int get hashCode => Object.hash(start, end, total);
}

/// [tenths] moved to the nearest start or end of a line in [cues] within
/// [within] tenths, else unchanged. Line times are rounded outward, down
/// for a range's [start] marker and up for its end marker.
int snapToLines(
  int tenths,
  List<Cue> cues, {
  required bool start,
  int within = 3,
}) {
  var best = tenths;
  var bestGap = within + 1;
  for (final cue in cues) {
    for (final t in [cue.start, cue.end]) {
      final edge = start ? tenthsDown(t) : tenthsUp(t);
      final gap = (edge - tenths).abs();
      if (gap < bestGap) {
        best = edge;
        bestGap = gap;
      }
    }
  }
  return best;
}

enum LineCover { outside, partly, inside }

/// How much of [cue] falls inside [range].
LineCover lineCover(Cue cue, TrimRange range) {
  final from = range.start * 100;
  final to = range.end * 100;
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
  final from = range.start * 100;
  final to = range.end * 100;
  final out = <Cue>[];
  for (final cue in cues) {
    final start = _ms(cue.start).clamp(from, to);
    final end = _ms(cue.end).clamp(from, to);
    if (end - start < minMs) continue;
    out.add(Cue((start - from) / 1000, (end - from) / 1000, cue.items));
  }
  return out;
}

/// [tenths] as m:ss.t, or h:mm:ss.t from an hour up.
String formatTenths(int tenths) {
  final h = tenths ~/ 36000;
  final m = (tenths % 36000) ~/ 600;
  final s = (tenths % 600) ~/ 10;
  final t = tenths % 10;
  final ss = '${s.toString().padLeft(2, '0')}.$t';
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

/// [digits] laid out as a time, filling from the right like a timer: the
/// last digit is tenths, the two before it seconds, the two before those
/// minutes, and any more hours. Groups keep what was typed, so seconds can
/// read 75.
String timeFromDigits(String digits) {
  final d = digits.padLeft(4, '0');
  final tenth = d.substring(d.length - 1);
  final seconds = d.substring(d.length - 3, d.length - 1);
  final rest = d.substring(0, d.length - 3);
  if (rest.length <= 2) return '${int.parse(rest)}:$seconds.$tenth';
  final hours = rest.substring(0, rest.length - 2);
  return '${int.parse(hours)}:${rest.substring(rest.length - 2)}:'
      '$seconds.$tenth';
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

/// The time [timeFromDigits] laid out in [text], in tenths.
int tenthsFromTime(String text) {
  final parts = text.split(RegExp('[:.]')).map(int.parse).toList();
  final tenth = parts.removeLast();
  var seconds = 0;
  for (final part in parts) {
    seconds = seconds * 60 + part;
  }
  return seconds * 10 + tenth;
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

/// The part of a recording the trim timeline shows, in tenths.
typedef TimelineView = ({int from, int to});

/// How many times closer than the whole recording the timeline can zoom.
const maxZoom = 20;

/// [view] of a recording [total] tenths long, zoomed by [scale] around the
/// point [focal] of the way across it, then moved later by [shift] of its
/// width.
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
