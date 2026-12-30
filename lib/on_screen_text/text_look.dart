import 'dart:math';
import 'dart:typed_data';

import 'rgb_picture.dart';
import 'text_block.dart';

/// How the strokes in a block look, for telling whether two pictures show the
/// same text. What is behind the text counts little.
class TextLook {
  const TextLook._(this._cells, this.rows);

  /// The look of [block]'s box in [picture], in [rows] rows of cells. Each cell
  /// is the average of [parts] places across it.
  factory TextLook.of(
    GrayPicture picture,
    TextBlock block, {
    int? rows,
    int parts = 3,
  }) {
    final tall = rows ?? (block.rows * 16).clamp(24, 96);
    final brightness = Float32List(_columns * tall);
    final GrayPicture(:bytes, :width, :height) = picture;
    final dx = cos(block.angle), dy = sin(block.angle);
    final samples = _columns * parts;
    final step = block.width / samples;
    var at = 0;
    for (var row = 0; row < tall; row++) {
      final across = ((row + 0.5) / tall - 0.5) * block.height;
      var x = block.x + (step - block.width) / 2 * dx - across * dy;
      var y = block.y + (step - block.width) / 2 * dy + across * dx;
      for (var column = 0; column < _columns; column++) {
        var sum = 0;
        for (var part = 0; part < parts; part++) {
          final left = x < 0 ? 0 : (x >= width ? width - 1 : x.toInt());
          final top = y < 0 ? 0 : (y >= height ? height - 1 : y.toInt());
          sum += bytes[top * width + left];
          x += step * dx;
          y += step * dy;
        }
        brightness[at++] = sum / parts;
      }
    }
    return TextLook._(_contrast(brightness, tall), tall);
  }

  static const _columns = 128;

  /// The largest contrast that counts.
  static const _most = 40.0;

  final Float32List _cells;
  final int rows;

  /// Each cell's difference from the cells around it.
  static Float32List _contrast(Float32List cells, int rows) {
    final sums = Float64List((_columns + 1) * (rows + 1));
    for (var row = 0; row < rows; row++) {
      var line = 0.0;
      for (var column = 0; column < _columns; column++) {
        line += cells[row * _columns + column];
        sums[(row + 1) * (_columns + 1) + column + 1] =
            sums[row * (_columns + 1) + column + 1] + line;
      }
    }
    final out = Float32List(cells.length);
    for (var row = 0; row < rows; row++) {
      final top = max(0, row - 2), bottom = min(rows, row + 3);
      for (var column = 0; column < _columns; column++) {
        final left = max(0, column - 2), right = min(_columns, column + 3);
        final sum =
            sums[bottom * (_columns + 1) + right] -
            sums[top * (_columns + 1) + right] -
            sums[bottom * (_columns + 1) + left] +
            sums[top * (_columns + 1) + left];
        final mean = sum / ((bottom - top) * (right - left));
        out[row * _columns + column] = (cells[row * _columns + column] - mean)
            .clamp(-_most, _most);
      }
    }
    return out;
  }

  /// From about 0 for other text to 1 for the same.
  double likeness(TextLook other) {
    var ab = 0.0, aa = 0.0, bb = 0.0;
    for (var i = 0; i < _cells.length; i++) {
      final a = _cells[i], b = other._cells[i];
      ab += a * b;
      aa += a * a;
      bb += b * b;
    }
    return aa == 0 || bb == 0 ? 0 : ab / sqrt(aa * bb);
  }
}
