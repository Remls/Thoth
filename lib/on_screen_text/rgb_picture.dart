import 'dart:math';
import 'dart:typed_data';

import 'text_block.dart';
import 'text_line.dart';

/// A picture as raw RGB.
class RgbPicture {
  const RgbPicture(this.bytes, this.width, this.height);

  final Uint8List bytes;
  final int width;
  final int height;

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

  /// The color of the brightest fifth of [line]'s box.
  Tint tintOf(TextLine line) {
    final dx = cos(line.angle), dy = sin(line.angle);
    final columns = max(1, line.width.floor());
    final rows = max(1, line.height.floor());
    final pixels = <int>[];
    final counts = Int32List(256);
    for (var row = 0; row < rows; row++) {
      final across = row + 0.5 - rows / 2;
      for (var column = 0; column < columns; column++) {
        final along = column + 0.5 - columns / 2;
        final x = (line.x + along * dx - across * dy).floor();
        final y = (line.y + along * dy + across * dx).floor();
        if (x < 0 || x >= width || y < 0 || y >= height) continue;
        final at = (y * width + x) * 3;
        pixels.add(at);
        counts[_brightnessAt(at)]++;
      }
    }
    var least = 256;
    for (var count = 0; least > 0 && count * 5 < pixels.length;) {
      count += counts[--least];
    }
    var blue = 0.0, red = 0.0, count = 0;
    for (final at in pixels) {
      final brightness = _brightnessAt(at);
      if (brightness < least) continue;
      red += bytes[at] - brightness;
      blue += bytes[at + 2] - brightness;
      count++;
    }
    return count == 0
        ? (blue: 0, red: 0)
        : (blue: blue / count, red: red / count);
  }

  GrayPicture get gray {
    final out = Uint8List(width * height);
    for (var i = 0, at = 0; i < out.length; i++, at += 3) {
      out[i] = _brightnessAt(at);
    }
    return GrayPicture(out, width, height);
  }

  /// How bright each pixel in [area] is, from 0 to 255.
  Uint8List grayIn(Rectangle<int> area) {
    final out = Uint8List(area.width * area.height);
    var to = 0;
    for (var y = area.top; y < area.bottom; y++) {
      for (var x = area.left; x < area.right; x++) {
        out[to++] = _brightnessAt((y * width + x) * 3);
      }
    }
    return out;
  }

  /// The brightness from 0 to 255 of the pixel that starts at byte [at].
  int _brightnessAt(int at) =>
      (bytes[at] * 77 + bytes[at + 1] * 150 + bytes[at + 2] * 29) >> 8;
}

/// How bright each pixel of a picture is, from 0 to 255.
class GrayPicture {
  const GrayPicture(this.bytes, this.width, this.height);

  final Uint8List bytes;
  final int width;
  final int height;
}
