import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/on_screen_text/text_line.dart';

const _width = 200;
const _height = 160;

/// A map with a bar [length] by [thickness] around ([x], [y]), turned by
/// [degrees].
Float32List _bar(
  double x,
  double y,
  double length,
  double thickness, {
  double degrees = 0,
  double value = 0.9,
}) {
  final angle = degrees * pi / 180;
  final map = Float32List(_width * _height);
  for (var i = 0; i < map.length; i++) {
    final dx = i % _width + 0.5 - x;
    final dy = i ~/ _width + 0.5 - y;
    final along = dx * cos(angle) + dy * sin(angle);
    final across = dy * cos(angle) - dx * sin(angle);
    if (along.abs() < length / 2 && across.abs() < thickness / 2) {
      map[i] = value;
    }
  }
  return map;
}

void main() {
  test('finds a straight line and grows it by its height', () {
    final line = linesIn(_bar(100, 50, 80, 10), _width).single;
    expect(line.x, closeTo(100, 0.5));
    expect(line.y, closeTo(50, 0.5));
    expect(line.width, closeTo(90, 0.5));
    expect(line.height, closeTo(20, 0.5));
    expect(line.angle, closeTo(0, 0.01));
    expect(line.score, closeTo(0.9, 0.001));
  });

  test('measures the tilt either way', () {
    for (final degrees in [20.0, -20.0]) {
      final line = linesIn(
        _bar(100, 80, 100, 10, degrees: degrees),
        _width,
      ).single;
      expect(line.angle * 180 / pi, closeTo(degrees, 1));
      expect(line.x, closeTo(100, 1));
      expect(line.y, closeTo(80, 1));
      expect(line.width, closeTo(110, 4));
    }
  });

  test('keeps separate lines apart', () {
    final map = _bar(100, 40, 80, 10);
    final other = _bar(100, 60, 80, 8);
    for (var i = 0; i < map.length; i++) {
      map[i] = max(map[i], other[i]);
    }
    expect([for (final l in linesIn(map, _width)) l.y.round()], [40, 60]);
  });

  test('leaves out specks and lines the model is unsure of', () {
    expect(linesIn(_bar(100, 50, 4, 4), _width), isEmpty);
    expect(linesIn(_bar(100, 50, 80, 10, value: 0.5), _width), isEmpty);
    expect(linesIn(Float32List(_width * _height), _width), isEmpty);
  });

  test('stays inside a map with text at its edges', () {
    final map = Float32List(_width * _height)
      ..fillRange(0, _width * _height, 0.9);
    expect(linesIn(map, _width), hasLength(1));
  });
}
