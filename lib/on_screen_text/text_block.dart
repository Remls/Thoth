import 'dart:math';

import 'screen_text.dart';
import 'text_line.dart';

/// Lines of text that belong together, in pixels. The box is placed like a
/// [TextLine]'s.
class TextBlock {
  const TextBlock({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.angle,
    required this.rows,
    required this.lineHeight,
    required this.score,
    this.tint,
    this.lines = const [],
  });

  final double x;
  final double y;
  final double width;
  final double height;
  final double angle;

  /// How many lines there are from top to bottom.
  final int rows;

  /// The middle height of the lines.
  final double lineHeight;

  /// How sure the model is, from 0 to 1.
  final double score;

  /// The color of its widest line, or null when it is not known.
  final Tint? tint;

  /// What it is made of, as the model found it.
  final List<TextLine> lines;

  TextBlock movedTo(double x, double y) => TextBlock(
    x: x,
    y: y,
    width: width,
    height: height,
    angle: angle,
    rows: rows,
    lineHeight: lineHeight,
    score: score,
    tint: tint,
  );

  TextBlock grownBy(double margin) => TextBlock(
    x: x,
    y: y,
    width: width + 2 * margin,
    height: height + 2 * margin,
    angle: angle,
    rows: rows,
    lineHeight: lineHeight,
    score: score,
  );

  /// Whether this is large and long enough to be text someone would read.
  bool get isReadable =>
      lineHeight >= _smallest && (rows > 1 || width >= lineHeight * _longLine);

  /// Whether this is long enough to trust when it was found only once.
  bool get isLong => rows > 2 || width >= lineHeight * 6 && !_isSteep;

  bool get _isSteep => angle.abs() > pi / 3;

  /// The same box, with its sides swapped when the text runs down the picture.
  TextBlock get level => _isSteep
      ? TextBlock(
          x: x,
          y: y,
          width: height,
          height: width,
          angle: angle - pi / 2 * angle.sign,
          rows: rows,
          lineHeight: lineHeight,
          score: score,
        )
      : this;

  /// The upright box around this in a picture [pictureWidth] by [pictureHeight]
  /// pixels, without what is outside the picture.
  ScreenBox boundsIn(int pictureWidth, int pictureHeight) {
    final wide = (width * cos(angle)).abs() + (height * sin(angle)).abs();
    final high = (width * sin(angle)).abs() + (height * cos(angle)).abs();
    double at(double pixels, int side) => (pixels / side).clamp(0.0, 1.0);
    final left = at(x - wide / 2, pictureWidth);
    final top = at(y - high / 2, pictureHeight);
    return (
      left: left,
      top: top,
      width: at(x + wide / 2, pictureWidth) - left,
      height: at(y + high / 2, pictureHeight) - top,
    );
  }

  /// Whether [other] has about the same size and tilt.
  bool isShapedLike(TextBlock other) =>
      _alike(width, other.width, 1.3) &&
      _alike(height, other.height, 1.4) &&
      _turn(angle, other.angle).abs() < _sameTilt;

  /// Whether the middle of either block is inside the other.
  bool overlaps(TextBlock other) => _holds(other) || other._holds(this);

  /// The middle of [other] along and across this block, from its own middle.
  (double, double) _placeOf(TextBlock other) =>
      _place(other.x - x, other.y - y, angle);

  /// Whether [other] is in about the same color, as far as is known.
  bool isColoredLike(TextBlock other) => _tintedAlike(tint, other.tint);

  /// Whether [other] is lettered at about the same size and tilt, in about the
  /// same color.
  bool isLetteredLike(TextBlock other) =>
      isColoredLike(other) && _isSetLike(other);

  bool _isSetLike(TextBlock other) =>
      _alike(lineHeight, other.lineHeight, 1.7) &&
      _turn(angle, other.angle).abs() <
          (_isShort || other._isShort ? 2 * _sameTilt : _sameTilt);

  /// Whether this is too short for its tilt to be exact.
  bool get _isShort => width < lineHeight * 5;

  /// Whether [other] could be the rest of this text, with something standing in
  /// front of the middle.
  bool continuesIn(TextBlock other) {
    if (!isLetteredLike(other)) return false;
    final (wide, narrow) = width >= other.width ? (this, other) : (other, this);
    final (along, across) = wide._placeOf(narrow);
    final shared = (height + other.height) / 2 - across.abs();
    if (shared < min(height, other.height) * _sameRows) return false;
    final gap = along.abs() - (width + other.width) / 2;
    return gap < max(lineHeight, other.lineHeight) * _hiddenGap;
  }

  /// Whether [other] is right above or below this, in any color.
  bool isNextTo(TextBlock other) {
    if (!_isSetLike(other)) return false;
    final (along, across) = _placeOf(other);
    return along.abs() < max(width, other.width) / 2 &&
        across.abs() - (height + other.height) / 2 <
            max(lineHeight, other.lineHeight) * _rowGap;
  }

  /// How far this has moved from [before], in pixels. A side that something
  /// covers or uncovers does not count.
  double movedFrom(TextBlock before) {
    final (along, across) = before._placeOf(this);
    double shift(double middle, double size, double sizeBefore) {
      final low = middle - (size - sizeBefore) / 2;
      final high = middle + (size - sizeBefore) / 2;
      return low * high <= 0 ? 0 : min(low.abs(), high.abs());
    }

    return max(
      shift(along, width, before.width),
      shift(across, height, before.height),
    );
  }

  double get area => width * height;

  /// The part of this block that [other] covers, or null when that is too small
  /// to compare.
  TextBlock? sharedWith(TextBlock other) {
    final (along, across) = _placeOf(other);
    final left = max(-width / 2, along - other.width / 2);
    final right = min(width / 2, along + other.width / 2);
    final top = max(-height / 2, across - other.height / 2);
    final bottom = min(height / 2, across + other.height / 2);
    if (right - left < lineHeight * _longLine ||
        bottom - top < lineHeight / 2) {
      return null;
    }
    final x = (left + right) / 2, y = (top + bottom) / 2;
    return TextBlock(
      x: this.x + x * cos(angle) - y * sin(angle),
      y: this.y + x * sin(angle) + y * cos(angle),
      width: right - left,
      height: bottom - top,
      angle: angle,
      rows: max(1, ((bottom - top) / lineHeight).round()),
      lineHeight: lineHeight,
      score: score,
      tint: tint,
    );
  }

  /// Whether nearly all of the smaller [other] is in this block.
  bool contains(TextBlock other) {
    if (other.area > area * 0.8) return false;
    final (along, across) = _placeOf(other);
    final slack = other.lineHeight / 4;
    return along.abs() + other.width / 2 <= width / 2 + slack &&
        across.abs() + other.height / 2 <= height / 2 + slack;
  }

  bool _holds(TextBlock other) {
    final (along, across) = _placeOf(other);
    return along.abs() < width / 2 && across.abs() < height / 2;
  }
}

/// The lowest line height that can be read, in pixels.
const _smallest = 10;

/// The largest difference in tilt between lines of one block, in radians.
const _sameTilt = 0.17;

/// A line at least this many times as wide as it is high has a tilt that can be
/// trusted.
const _longLine = 2.5;

/// How far apart the colors of two texts are.
const _otherTint = 60;

/// The largest gap between two rows of one block, in line heights.
const _rowGap = 0.6;

/// The largest gap between two rows that line up, in line heights.
const _alignedGap = 1.0;

/// How far apart the middles or ends of rows that line up are, in line heights.
const _aligned = 0.6;

/// The share of the lower of two pieces that is level with the other when they
/// are one text.
const _sameRows = 0.6;

/// The largest gap that something in front of one text leaves, in line heights.
const _hiddenGap = 10;

/// The largest gap between two pieces of one row, in line heights.
const _pieceGap = 1.0;

bool _alike(double a, double b, double ratio) => max(a, b) <= min(a, b) * ratio;

/// The turn from [a] to [b], where half a turn changes nothing.
double _turn(double a, double b) {
  final turn = (b - a) % pi;
  return turn > pi / 2 ? turn - pi : turn;
}

/// ([dx], [dy]) along and across text turned by [angle].
(double, double) _place(double dx, double dy, double angle) =>
    (dx * cos(angle) + dy * sin(angle), dy * cos(angle) - dx * sin(angle));

bool _isLong(TextLine line) => line.width >= line.height * _longLine;

/// Whether [a] and [b] are about the same color, as far as is known.
bool _tintedAlike(Tint? a, Tint? b) => switch ((a, b)) {
  (final a?, final b?) =>
    (a.blue - b.blue).abs() + (a.red - b.red).abs() < _otherTint,
  _ => true,
};

bool _belong(TextLine a, TextLine b) {
  if (!_alike(a.height, b.height, 1.7)) return false;
  final (wide, narrow) = a.width >= b.width ? (a, b) : (b, a);
  if (_isLong(narrow) && _turn(wide.angle, narrow.angle).abs() > _sameTilt) {
    return false;
  }
  final (along, across) = _place(
    narrow.x - wide.x,
    narrow.y - wide.y,
    _isLong(wide) ? wide.angle : 0,
  );
  final height = max(a.height, b.height);
  final gap = along.abs() - (a.width + b.width) / 2;
  final level = across.abs() < height * 0.4;
  if (!_tintedAlike(a.tint, b.tint)) {
    return level &&
        _alike(a.height, b.height, 1.3) &&
        gap.abs() < height * _pieceGap;
  }
  if (level) return gap < height * _pieceGap;
  final offset = along.abs();
  final linesUp =
      _isLong(narrow) &&
      _alike(a.height, b.height, 1.3) &&
      min(offset, (offset - (wide.width - narrow.width) / 2).abs()) <
          height * _aligned;
  final most = height * (linesUp ? _alignedGap : _rowGap);
  return gap < 0 && across.abs() - (a.height + b.height) / 2 < most;
}

/// [lines] joined into blocks.
List<TextBlock> blocksOf(List<TextLine> lines) {
  final left = [...lines];
  final out = <TextBlock>[];
  while (left.isNotEmpty) {
    final block = [left.removeLast()];
    for (var i = 0; i < block.length; i++) {
      left.removeWhere((line) {
        if (!_belong(block[i], line)) return false;
        block.add(line);
        return true;
      });
    }
    out.add(_blockOf(block));
  }
  return out;
}

TextBlock _blockOf(List<TextLine> lines) {
  final first = lines.reduce((a, b) => a.width >= b.width ? a : b);
  var angle = 0.0;
  if (_isLong(first)) {
    var turn = 0.0, weight = 0.0;
    for (final line in lines.where(_isLong)) {
      turn += _turn(first.angle, line.angle) * line.width;
      weight += line.width;
    }
    angle = first.angle + turn / weight;
  }
  final heights = [for (final line in lines) line.height]..sort();
  final lineHeight = heights[heights.length ~/ 2];
  var left = double.infinity, top = double.infinity;
  var right = double.negativeInfinity, bottom = double.negativeInfinity;
  var score = 0.0, weight = 0.0;
  final middles = <double>[];
  for (final line in lines) {
    final (along, across) = _place(line.x - first.x, line.y - first.y, angle);
    left = min(left, along - line.width / 2);
    right = max(right, along + line.width / 2);
    top = min(top, across - line.height / 2);
    bottom = max(bottom, across + line.height / 2);
    middles.add(across);
    score += line.score * line.width;
    weight += line.width;
  }
  middles.sort();
  var rows = 1;
  for (var i = 1; i < middles.length; i++) {
    if (middles[i] - middles[i - 1] > lineHeight * 0.4) rows++;
  }
  final along = (left + right) / 2;
  final across = (top + bottom) / 2;
  return TextBlock(
    x: first.x + along * cos(angle) - across * sin(angle),
    y: first.y + along * sin(angle) + across * cos(angle),
    width: right - left,
    height: bottom - top,
    angle: angle,
    rows: rows,
    lineHeight: lineHeight,
    score: score / weight,
    tint: first.tint,
    lines: lines,
  );
}

/// What is in [box] of a picture [width] by [height] pixels, as one line.
TextBlock blockIn(ScreenBox box, int width, int height) => TextBlock(
  x: (box.left + box.width / 2) * width,
  y: (box.top + box.height / 2) * height,
  width: box.width * width,
  height: box.height * height,
  angle: 0,
  rows: 1,
  lineHeight: box.height * height,
  score: 1,
);

/// The box around [blocks], tilted like the widest one.
TextBlock boxAround(List<TextBlock> blocks) {
  final widest = blocks.reduce((a, b) => a.width >= b.width ? a : b);
  var left = double.infinity, top = double.infinity;
  var right = double.negativeInfinity, bottom = double.negativeInfinity;
  for (final block in blocks) {
    final (along, across) = widest._placeOf(block);
    left = min(left, along - block.width / 2);
    right = max(right, along + block.width / 2);
    top = min(top, across - block.height / 2);
    bottom = max(bottom, across + block.height / 2);
  }
  final angle = widest.angle;
  final along = (left + right) / 2;
  final across = (top + bottom) / 2;
  return TextBlock(
    x: widest.x + along * cos(angle) - across * sin(angle),
    y: widest.y + along * sin(angle) + across * cos(angle),
    width: right - left,
    height: bottom - top,
    angle: angle,
    rows: blocks.map((block) => block.rows).reduce(max),
    lineHeight: widest.lineHeight,
    score: blocks.map((block) => block.score).reduce(max),
    tint: widest.tint,
  );
}
