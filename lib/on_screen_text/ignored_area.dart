import 'dart:math';

import 'screen_text.dart';
import 'text_line.dart';

/// In seconds.
typedef AreaSpan = ({double start, double end});

/// A place in a video whose text is not looked for.
class IgnoredArea {
  const IgnoredArea({required this.box, this.span});

  /// Null when [json] lacks a box, or has times out of order.
  static IgnoredArea? tryParse(Object? json) {
    if (json is! Map) return null;
    final ScreenBox box;
    switch (json['box']) {
      case [num left, num top, num width, num height]
          when width > 0 && height > 0:
        box = (
          left: left.toDouble(),
          top: top.toDouble(),
          width: width.toDouble(),
          height: height.toDouble(),
        );
      default:
        return null;
    }
    return switch ((json['start'], json['end'])) {
      (null, null) => IgnoredArea(box: box),
      (num start, num end) when end > start => IgnoredArea(
        box: box,
        span: (start: start.toDouble(), end: end.toDouble()),
      ),
      _ => null,
    };
  }

  final ScreenBox box;

  /// When it is on. Null is the whole video.
  final AreaSpan? span;

  bool isOnAt(double second) => switch (span) {
    (:final start, :final end) => second >= start && second < end,
    null => true,
  };

  Map<String, Object?> toJson() => {
    'box': [
      for (final side in [box.left, box.top, box.width, box.height])
        rounded(side, 1000),
    ],
    if (span case (:final start, :final end)) ...{
      'start': rounded(start, 100),
      'end': rounded(end, 100),
    },
  };
}

/// The [lines] in the picture at [second], [width] by [height] pixels, that are
/// at most half in [areas].
List<TextLine> linesOutside(
  List<IgnoredArea> areas,
  double second,
  List<TextLine> lines,
  int width,
  int height,
) {
  final boxes = [
    for (final area in areas)
      if (area.isOnAt(second)) area.box,
  ];
  if (boxes.isEmpty) return lines;
  return [
    for (final line in lines)
      if (!_isMostlyIn(boxes, line, width, height)) line,
  ];
}

bool _isMostlyIn(List<ScreenBox> boxes, TextLine line, int width, int height) {
  const along = 24, across = 5;
  final dx = cos(line.angle), dy = sin(line.angle);
  var inside = 0;
  for (var column = 0; column < along; column++) {
    final a = ((column + 0.5) / along - 0.5) * line.width;
    for (var row = 0; row < across; row++) {
      final b = ((row + 0.5) / across - 0.5) * line.height;
      final x = (line.x + a * dx - b * dy) / width;
      final y = (line.y + a * dy + b * dx) / height;
      if (boxes.any(
        (box) =>
            x >= box.left &&
            x < box.left + box.width &&
            y >= box.top &&
            y < box.top + box.height,
      )) {
        inside++;
      }
    }
  }
  return inside * 2 > along * across;
}

/// [areas] cut to [start] to [end] seconds, timed from [start]. A null [end]
/// runs to the end. One that is on all that time is on for the whole video.
List<IgnoredArea> areasBetween(
  List<IgnoredArea> areas,
  double start,
  double? end,
) => [for (final area in areas) ?_between(area, start, end)];

IgnoredArea? _between(IgnoredArea area, double start, double? end) {
  final span = area.span;
  if (span == null) return area;
  final from = max(span.start, start), to = min(span.end, end ?? span.end);
  if (to - from < 0.1) return null;
  return IgnoredArea(
    box: area.box,
    span: from == start && to == end
        ? null
        : (start: from - start, end: to - start),
  );
}

/// The areas of recordings that follow each other, moved to their times in the
/// joined one. The same box in recordings next to each other is one area.
List<IgnoredArea> joinAreas(
  List<({List<IgnoredArea> areas, double duration})> parts,
) {
  final joined = <IgnoredArea>[];
  var offset = 0.0;
  for (final (:areas, :duration) in parts) {
    for (final area in areas) {
      final span = area.span ?? (start: 0.0, end: duration);
      final start = span.start + offset, end = span.end + offset;
      final same = joined.indexWhere(
        (other) =>
            other.box == area.box && (other.span!.end - start).abs() < 0.2,
      );
      if (same < 0) {
        joined.add(IgnoredArea(box: area.box, span: (start: start, end: end)));
      } else {
        joined[same] = IgnoredArea(
          box: area.box,
          span: (start: joined[same].span!.start, end: end),
        );
      }
    }
    offset += duration;
  }
  return [
    for (final area in joined)
      if (area.span!.start <= 0 && area.span!.end >= offset - 0.01)
        IgnoredArea(box: area.box)
      else
        area,
  ];
}
