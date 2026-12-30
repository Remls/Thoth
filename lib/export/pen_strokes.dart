import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../library/recording_meta.dart';
import '../subtitles/srt.dart';
import '../subtitles/subtitle_tracks.dart';
import 'thoth_mark.dart';

/// Seconds the nib takes to reach the circle or lift off it.
const _penSeconds = 0.25;

/// The stretches of [cues] that show a subtitle, in seconds, one per line.
List<Span> penSpans(List<Cue> cues) => [
  for (final cue in cues)
    if (subtitleText(cue).trim().isNotEmpty) (start: cue.start, end: cue.end),
];

/// How far the mark dips at [seconds], from 0 resting to 1 with the nib on
/// the circle. It eases down when a subtitle in [spans] appears and back up
/// when it goes, so between lines that follow closely it lifts only part of
/// the way.
double penAt(List<Span> spans, double seconds) {
  double ease(double x) {
    final t = x.clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  var pen = 0.0;
  for (final span in _around(spans, seconds, _penSeconds)) {
    final here = seconds < span.end
        ? ease((seconds - span.start) / _penSeconds)
        : 1 - ease((seconds - span.end) / _penSeconds);
    pen = math.max(pen, here);
  }
  return pen;
}

/// How far the moon disc dips at [seconds]: it follows [penAt] on a spring,
/// so it trails the nib, overshoots a little and settles.
double moonAt(List<Span> spans, double seconds) =>
    MoonSpring(spans).at(seconds);

/// The moon's spring over [spans], carried forward from the last moment
/// asked for when moments come in order, as frames do.
class MoonSpring {
  MoonSpring(this.spans);

  final List<Span> spans;
  double? _time;
  double _moon = 0;
  double _speed = 0;

  /// How far the moon disc dips at [seconds], as [moonAt] gives it.
  double at(double seconds) {
    const omega = 2 * math.pi * 3;
    const damping = 0.45;
    const step = 1 / 240;
    final last = _time;
    if (last == null || seconds < last || seconds - last > 1) {
      _time = seconds - 1;
      _moon = penAt(spans, _time!);
      _speed = 0;
    }
    var time = _time!;
    while (time < seconds) {
      final dt = math.min(step, seconds - time);
      final pull =
          omega * omega * (penAt(spans, time) - _moon) -
          2 * damping * omega * _speed;
      _speed += pull * dt;
      _moon += _speed * dt;
      time += dt;
    }
    _time = time;
    return _moon;
  }
}

/// Seconds the circle takes to turn once under the pen, like a record.
const _turnSeconds = 5.0;

/// Seconds a stroke takes to fade once the pen lifts.
const _strokeFadeSeconds = 1.5;

/// Whether any stroke shows on the circle at [seconds].
bool strokesShow(List<Span> spans, double seconds) =>
    _around(spans, seconds, _strokeFadeSeconds).any(
      (s) =>
          seconds >= s.start + _penSeconds &&
          seconds < s.end + _strokeFadeSeconds,
    );

/// The latest end among the first spans of a list, for [_around].
final _endsSoFar = Expando<List<double>>();

/// The spans in [spans] that started by [seconds] and ended less than
/// [after] seconds before it, found from the end without scanning the rest.
Iterable<Span> _around(List<Span> spans, double seconds, double after) sync* {
  final ends = _endsSoFar[spans] ??= () {
    var latest = double.negativeInfinity;
    return [for (final s in spans) latest = math.max(latest, s.end)];
  }();
  var low = 0;
  var high = spans.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (spans[middle].start <= seconds) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  for (var i = low - 1; i >= 0 && ends[i] + after > seconds; i--) {
    yield spans[i];
  }
}

/// Draws in [color] the strokes the pen has written by [seconds] around the
/// circle that [box] holds, as [paintThothMark] maps it. The pen touches
/// the bottom of the circle while a subtitle in [spans] shows, and the
/// circle turns clockwise under it, so each stroke grows from the bottom
/// and travels round. Older ink is thinner and fainter, a stroke is at
/// most one full turn long, and it fades once the pen lifts.
void paintRecordStrokes(
  Canvas canvas,
  Rect box,
  Color color,
  List<Span> spans,
  double seconds,
) {
  canvas.save();
  canvas.translate(box.left, box.top);
  canvas.scale(box.width / 72, box.height / 72);
  canvas.translate(-18, -18);
  const width = 3.0;
  const center = Offset(54, 54);
  const edge = 36.0;
  const turn = 2 * math.pi / _turnSeconds;
  for (final span in _around(spans, seconds, _strokeFadeSeconds)) {
    final touch = span.start + _penSeconds;
    final lift = math.max(span.end, touch);
    if (seconds < touch || seconds >= lift + _strokeFadeSeconds) continue;
    final fade = seconds <= lift
        ? 1.0
        : 1 - (seconds - lift) / _strokeFadeSeconds;
    final newest = math.min(seconds, lift);
    final sweep = math.min((newest - touch) * turn, 2 * math.pi);
    if (sweep <= 0) continue;
    final head = math.pi / 2 + (seconds - newest) * turn;
    final pieces = math.max(2, (sweep / (2 * math.pi) * 96).ceil());
    Offset at(double angle, double radius) =>
        center + Offset(math.cos(angle), math.sin(angle)) * radius;
    final round = sweep < 2 * math.pi;
    // How far the rounded head reaches: none under the nib while writing,
    // growing as the circle carries the head away after the pen lifts.
    final cap = round
        ? math.min(
            math.min(sweep / 2, width * 0.5 / (edge - width * 0.5)),
            (seconds - newest) * turn,
          )
        : 0.0;
    final outer = <Offset>[];
    final inner = <Offset>[];
    for (var i = 0; i <= pieces; i++) {
      final age = i / pieces;
      final angle = head + cap + (sweep - cap) * age;
      outer.add(at(angle, edge));
      inner.add(at(angle, edge - width * (1 - 0.5 * age)));
    }
    final tailHalf = width * 0.25;
    final headHalf = width * 0.5;
    final shape = Path()..moveTo(outer.first.dx, outer.first.dy);
    for (final point in outer.skip(1)) {
      shape.lineTo(point.dx, point.dy);
    }
    if (round) {
      shape.arcToPoint(inner.last, radius: Radius.circular(tailHalf));
    } else {
      shape.lineTo(inner.last.dx, inner.last.dy);
    }
    for (final point in inner.reversed.skip(1)) {
      shape.lineTo(point.dx, point.dy);
    }
    if (cap > 0) {
      shape.arcToPoint(outer.first, radius: Radius.circular(headHalf));
    }
    shape.close();
    canvas.drawPath(
      shape,
      Paint()
        ..shader = SweepGradient(
          endAngle: sweep,
          colors: [
            color.withValues(alpha: fade),
            color.withValues(alpha: fade * 0.3),
          ],
          transform: GradientRotation(head),
        ).createShader(Rect.fromCircle(center: center, radius: edge)),
    );
  }
  canvas.restore();
}
