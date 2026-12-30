import 'dart:math';
import 'dart:typed_data';

import 'text_block.dart';

/// A picture as raw RGB.
class RgbPicture {
  const RgbPicture(this.bytes, this.width, this.height);

  final Uint8List bytes;
  final int width;
  final int height;

  RgbPicture copy() => RgbPicture(Uint8List.fromList(bytes), width, height);

  /// The text of [block] turned upright, as raw RGBA. [scaleX] and [scaleY] are
  /// how much larger this picture is than the one [block] was found in.
  ({Uint8List rgba, int width, int height}) upright(
    TextBlock block, {
    double scaleX = 1,
    double scaleY = 1,
  }) {
    final dx = cos(block.angle), dy = sin(block.angle);
    final outWidth = max(
      1,
      (block.width * _length(dx * scaleX, dy * scaleY)).round(),
    );
    final outHeight = max(
      1,
      (block.height * _length(dy * scaleX, dx * scaleY)).round(),
    );
    final out = Uint8List(outWidth * outHeight * 4);
    var at = 0;
    for (var row = 0; row < outHeight; row++) {
      final across = ((row + 0.5) / outHeight - 0.5) * block.height;
      for (var column = 0; column < outWidth; column++) {
        final along = ((column + 0.5) / outWidth - 0.5) * block.width;
        final x = (block.x + along * dx - across * dy) * scaleX - 0.5;
        final y = (block.y + along * dy + across * dx) * scaleY - 0.5;
        _blend(x, y, out, at);
        out[at + 3] = 255;
        at += 4;
      }
    }
    return (rgba: out, width: outWidth, height: outHeight);
  }

  static double _length(double a, double b) => sqrt(a * a + b * b);

  /// Writes the color between the pixels around ([x], [y]) to [out] at [at].
  void _blend(double x, double y, Uint8List out, int at) {
    final left = x.floor(), top = y.floor();
    final right = x - left, down = y - top;
    final x0 = left.clamp(0, width - 1), x1 = (left + 1).clamp(0, width - 1);
    final y0 = top.clamp(0, height - 1), y1 = (top + 1).clamp(0, height - 1);
    for (var channel = 0; channel < 3; channel++) {
      final a = bytes[(y0 * width + x0) * 3 + channel];
      final b = bytes[(y0 * width + x1) * 3 + channel];
      final c = bytes[(y1 * width + x0) * 3 + channel];
      final d = bytes[(y1 * width + x1) * 3 + channel];
      final upper = a + (b - a) * right;
      final lower = c + (d - c) * right;
      out[at + channel] = (upper + (lower - upper) * down).round();
    }
  }

  /// The brightness from 0 to 255 at ([x], [y]), or at the nearest edge.
  double brightness(double x, double y) {
    final column = x.floor().clamp(0, width - 1);
    final row = y.floor().clamp(0, height - 1);
    final at = (row * width + column) * 3;
    return bytes[at] * 0.299 + bytes[at + 1] * 0.587 + bytes[at + 2] * 0.114;
  }
}
