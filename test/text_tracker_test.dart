import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/on_screen_text/rgb_picture.dart';
import 'package:thoth/on_screen_text/text_block.dart';
import 'package:thoth/on_screen_text/text_tracker.dart';

const _width = 320;
const _height = 160;
const _every = 5;

/// Text as strokes that depend on [seed], around ([x], [y]).
typedef _Text = ({int seed, double x, double y});

const _textWidth = 160;
const _textHeight = 20;

RgbPicture _still(int index, List<_Text> texts) {
  final bytes = Uint8List(_width * _height * 3);
  for (var i = 0; i < _width * _height; i++) {
    final shade = 90 + (40 * sin((i % _width + index * 7) / 40)).round();
    bytes.fillRange(i * 3, i * 3 + 3, shade);
  }
  for (final text in texts) {
    final strokes = Random(text.seed);
    for (var column = 0; column < _textWidth; column += 4) {
      final top = strokes.nextInt(12);
      final tall = 4 + strokes.nextInt(5);
      if (strokes.nextInt(4) == 0) continue;
      for (var y = top; y < top + tall; y++) {
        for (var x = column; x < column + 3; x++) {
          final row = (text.y - _textHeight / 2).round() + y;
          final at = (row * _width + (text.x - _textWidth / 2).round() + x) * 3;
          bytes.fillRange(at, at + 3, 250);
        }
      }
    }
  }
  return RgbPicture(bytes, _width, _height);
}

TextBlock _block(_Text text, {double score = 0.95}) => TextBlock(
  x: text.x,
  y: text.y,
  width: _textWidth.toDouble(),
  height: _textHeight.toDouble(),
  angle: 0,
  rows: 1,
  lineHeight: _textHeight.toDouble(),
  score: score,
);

List<TextTrack> _track(
  int stills,
  List<_Text> Function(int index) shown, {
  double score = 0.95,
}) {
  final tracker = TextTracker(every: _every);
  for (var i = 0; i < stills; i++) {
    final texts = shown(i);
    tracker.add(_still(i, texts), [
      if (tracker.isDue)
        for (final text in texts) _block(text, score: score),
    ]);
  }
  return tracker.finish();
}

void main() {
  const text = (seed: 1, x: 160.0, y: 80.0);

  test('times text to the still, between looks of the model', () {
    final track = _track(40, (i) => [if (i >= 7 && i <= 23) text]).single;
    expect((track.first, track.last), (7, 23));
    expect(track.found, 3);
  });

  test('separates texts that replace each other in one place', () {
    final tracks = _track(
      45,
      (i) => [
        if (i >= 6 && i < 38)
          (seed: i < 17 ? 1 : (i < 28 ? 2 : 3), x: 160, y: 80),
      ],
    );
    expect(
      [for (final t in tracks) (t.first, t.last)],
      [(6, 16), (17, 27), (28, 37)],
    );
  });

  test('follows text that moves', () {
    final track = _track(
      40,
      (i) => [
        if (i >= 5 && i <= 30) (seed: 1, x: 100 + i * 4.0, y: 60 + i * 1.0),
      ],
    ).single;
    expect((track.first, track.last), (5, 30));
  });

  test('leaves out text the model is unsure of', () {
    expect(_track(30, (i) => [text], score: 0.7), isEmpty);
  });

  test('leaves out text shown for most of a long video', () {
    const logo = (seed: 5, x: 160.0, y: 30.0);
    final tracks = _track(
      61 * _every,
      (i) => [logo, if (i >= 50 && i < 70) text],
    );
    expect([for (final t in tracks) (t.first, t.last)], [(50, 69)]);
    expect(_track(20, (i) => [logo]), hasLength(1));
  });
}
