import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'rgb_picture.dart';

/// How far apart the edges of two boxes around the same text can be, in line
/// heights.
const _edges = 0.4;

/// The side of the squares two pictures are compared in, in line heights.
const _square = 0.4;

/// The lowest likeness of a square in two pictures of the same text.
const _alike = 0.9;

/// The least that brightness varies in a square with part of a letter.
const _stroke = 12.0;

/// The part of a video's picture with one text, for telling whether another
/// moment shows the same text in the same place, letter for letter.
class TextPatch {
  TextPatch._(this._bytes, this._area, this._box, this._lineHeight);

  /// The text in [box] of [picture], with lines [lineHeight] high.
  factory TextPatch.of(
    RgbPicture picture,
    Rectangle<double> box,
    double lineHeight,
  ) {
    final margin = lineHeight * _edges + 1;
    final left = max(0, (box.left - margin).floor());
    final top = max(0, (box.top - margin).floor());
    final right = min(picture.width, (box.right + margin).ceil());
    final bottom = min(picture.height, (box.bottom + margin).ceil());
    final area = Rectangle(
      left,
      top,
      max(0, right - left),
      max(0, bottom - top),
    );
    return TextPatch._(picture.grayIn(area), area, box, lineHeight);
  }

  /// What [toJson] gave.
  factory TextPatch.fromJson(Map<String, Object?> json) {
    final [left, top, width, height] = (json['area']! as List).cast<int>();
    final [x, y, wide, high] = [
      for (final side in json['box']! as List) (side as num).toDouble(),
    ];
    final bytes = zlib.decode(base64Decode(json['bytes']! as String));
    if (bytes.length != width * height) {
      throw const FormatException('the picture has another size');
    }
    return TextPatch._(
      Uint8List.fromList(bytes),
      Rectangle(left, top, width, height),
      Rectangle(x, y, wide, high),
      (json['line']! as num).toDouble(),
    );
  }

  Map<String, Object?> toJson() => {
    'area': [_area.left, _area.top, _area.width, _area.height],
    'box': [_box.left, _box.top, _box.width, _box.height],
    'line': _lineHeight,
    'bytes': base64Encode(zlib.encode(_bytes)),
  };

  /// How bright each pixel of [_area] is.
  final Uint8List _bytes;
  final Rectangle<int> _area;
  final Rectangle<double> _box;
  final double _lineHeight;

  /// Whether [other] shows the same text in the same place.
  bool isSameAs(TextPatch other) => leastLike(other) >= _alike;

  /// How alike the squares that differ most are, from -1 to 1. Stops at the
  /// first one below [enough].
  double leastLike(TextPatch other, {double enough = _alike}) {
    final most = min(_lineHeight, other._lineHeight) * _edges;
    if ((_box.left - other._box.left).abs() > most ||
        (_box.top - other._box.top).abs() > most ||
        (_box.right - other._box.right).abs() > most ||
        (_box.bottom - other._box.bottom).abs() > most) {
      return -1;
    }
    final shared = _area.intersection(other._area);
    if (shared == null) return -1;
    final side = max(4, (_lineHeight * _square).round());
    var least = 1.0;
    var strokes = 0;
    for (var top = shared.top; top < shared.bottom; top += side ~/ 2) {
      for (var left = shared.left; left < shared.right; left += side ~/ 2) {
        final alike = _likeness(
          other,
          left,
          top,
          min(left + side, shared.right),
          min(top + side, shared.bottom),
        );
        if (alike == null) continue;
        strokes++;
        least = min(least, alike);
        if (least < enough) return least;
      }
    }
    return strokes == 0 ? -1 : least;
  }

  /// How alike two pictures are in one square, or null when neither has part
  /// of a letter there.
  double? _likeness(TextPatch other, int left, int top, int right, int bottom) {
    var count = 0, a = 0, b = 0, aa = 0, bb = 0, ab = 0;
    for (var y = top; y < bottom; y++) {
      var at = (y - _area.top) * _area.width + left - _area.left;
      var to =
          (y - other._area.top) * other._area.width + left - other._area.left;
      for (var x = left; x < right; x++) {
        final p = _bytes[at++], q = other._bytes[to++];
        count++;
        a += p;
        b += q;
        aa += p * p;
        bb += q * q;
        ab += p * q;
      }
    }
    final varA = (aa - a * a / count) / count;
    final varB = (bb - b * b / count) / count;
    if (max(varA, varB) < _stroke * _stroke) return null;
    final shared = (ab - a * b / count) / count;
    return 2 * shared / (varA + varB);
  }
}
