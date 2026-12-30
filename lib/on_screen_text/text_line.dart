import 'dart:math';
import 'dart:typed_data';

/// A color without its brightness: how much more blue and red it is than gray.
typedef Tint = ({double blue, double red});

/// A line of text in a picture, in pixels. The box is [width] along the text
/// and [height] across it, around ([x], [y]), turned clockwise by [angle]
/// radians.
class TextLine {
  const TextLine({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.angle,
    required this.score,
    this.tint,
  });

  final double x;
  final double y;
  final double width;
  final double height;
  final double angle;

  /// How sure the model is, from 0 to 1.
  final double score;

  /// The color of its letters, or null when it is not known.
  final Tint? tint;

  TextLine tinted(Tint tint) => TextLine(
    x: x,
    y: y,
    width: width,
    height: height,
    angle: angle,
    score: score,
    tint: tint,
  );

  /// Whether the point at [px], [py] is in the box.
  bool holds(double px, double py) {
    final dx = px - x, dy = py - y;
    return (dx * cos(angle) + dy * sin(angle)).abs() <= width / 2 &&
        (dy * cos(angle) - dx * sin(angle)).abs() <= height / 2;
  }
}

/// How likely a pixel is text for it to be part of a line.
const _threshold = 0.3;

/// The lowest average likelihood of a line.
const _minScore = 0.6;

/// The fewest pixels in a line.
const _minPixels = 20;

/// How much a line grows on every side, as a share of its height. The model
/// marks the middle of the letters.
const _growth = 0.5;

/// The lines in [map], which holds how likely each pixel of a picture [width]
/// pixels wide is to be text.
List<TextLine> linesIn(Float32List map, int width) {
  final height = map.length ~/ width;
  final seen = Uint8List(map.length);
  final out = <TextLine>[];
  final pixels = <int>[];
  for (var start = 0; start < map.length; start++) {
    if (map[start] <= _threshold || seen[start] == 1) continue;
    pixels
      ..clear()
      ..add(start);
    seen[start] = 1;
    void visit(int at) {
      if (map[at] <= _threshold || seen[at] == 1) return;
      seen[at] = 1;
      pixels.add(at);
    }

    for (var i = 0; i < pixels.length; i++) {
      final at = pixels[i];
      final x = at % width;
      final y = at ~/ width;
      if (x > 0) visit(at - 1);
      if (x < width - 1) visit(at + 1);
      if (y > 0) visit(at - width);
      if (y < height - 1) visit(at + width);
    }
    if (pixels.length < _minPixels) continue;
    final line = _lineOf(pixels, map, width);
    if (line.score >= _minScore) out.add(line);
  }
  return out;
}

/// The box around [pixels], turned the way they spread the most.
TextLine _lineOf(List<int> pixels, Float32List map, int width) {
  final count = pixels.length;
  var score = 0.0, meanX = 0.0, meanY = 0.0;
  for (final at in pixels) {
    score += map[at];
    meanX += at % width;
    meanY += at ~/ width;
  }
  meanX /= count;
  meanY /= count;
  var xx = 0.0, yy = 0.0, xy = 0.0;
  for (final at in pixels) {
    final x = at % width - meanX;
    final y = at ~/ width - meanY;
    xx += x * x;
    yy += y * y;
    xy += x * y;
  }
  final angle = atan2(2 * xy, xx - yy) / 2;
  final dx = cos(angle), dy = sin(angle);
  var left = double.infinity, top = double.infinity;
  var right = double.negativeInfinity, bottom = double.negativeInfinity;
  for (final at in pixels) {
    final x = at % width - meanX;
    final y = at ~/ width - meanY;
    final along = x * dx + y * dy;
    final across = y * dx - x * dy;
    left = min(left, along);
    right = max(right, along);
    top = min(top, across);
    bottom = max(bottom, across);
  }
  final along = (left + right) / 2;
  final across = (top + bottom) / 2;
  final tall = bottom - top + 1;
  return TextLine(
    x: meanX + along * dx - across * dy + 0.5,
    y: meanY + along * dy + across * dx + 0.5,
    width: right - left + 1 + 2 * _growth * tall,
    height: tall * (1 + 2 * _growth),
    angle: angle,
    score: score / count,
  );
}
