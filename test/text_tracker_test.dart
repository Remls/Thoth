import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/on_screen_text/rgb_picture.dart';
import 'package:thoth/on_screen_text/screen_text.dart';
import 'package:thoth/on_screen_text/text_block.dart';
import 'package:thoth/on_screen_text/text_line.dart';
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
    expect(track.moments, hasLength(1));
  });

  group('from one picture', () {
    TextLine line(_Text text) => TextLine(
      x: text.x,
      y: text.y,
      width: _textWidth.toDouble(),
      height: _textHeight.toDouble(),
      angle: 0,
      score: 0.7,
    );
    List<(int, int)> follow(
      List<_Text> Function(int index) shown, {
      ScreenBox? box,
      List<TextLine>? lines,
    }) => [
      for (final track in followFrom(
        _still(20, shown(20)).gray,
        lines ?? [for (final text in shown(20)) line(text)],
        [for (var i = 0; i < 40; i++) _still(i, shown(i)).gray],
        before: 20,
        box: box,
      ))
        (track.first, track.last),
    ];

    test('follows its text both ways', () {
      const other = (seed: 2, x: 160.0, y: 30.0);
      final found = follow(
        (i) => [if (i >= 12 && i <= 31) text, if (i >= 18 && i <= 22) other],
      );
      expect(found.toSet(), {(12, 31), (18, 22)});
    });

    test('keeps text that shows in that picture only', () {
      final found = follow((i) => [if (i == 20) text]);
      expect(found.single, (20, 20));
    });

    test('follows the text in a box, or the box without any', () {
      const box = (left: 0.2, top: 0.4, width: 0.6, height: 0.2);
      List<_Text> shown(int i) => [if (i >= 12 && i <= 31) text];
      expect(follow(shown, box: box).single, (12, 31));
      expect(follow(shown, box: box, lines: const []), hasLength(1));
    });
  });

  test('ends early once stopped', () {
    final tracker = TextTracker(every: _every);
    for (var i = 0; i < 40; i++) {
      tracker.add(_still(i, [text]), [if (tracker.isDue) _block(text)]);
    }
    expect(tracker.finish(isStopped: () => true), isEmpty);
  });

  test('keeps text shown for all of a long video only when asked to', () {
    for (final keepLong in [false, true]) {
      final tracker = TextTracker(every: _every);
      for (var i = 0; i < 61 * _every; i++) {
        tracker.add(_still(i, [text]), [if (tracker.isDue) _block(text)]);
      }
      expect(tracker.finish(keepLong: keepLong), hasLength(keepLong ? 1 : 0));
    }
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

  test('separates texts that share some of their letters', () {
    final before = _still(0, [text]);
    final after = _still(0, [(seed: 2, x: 160, y: 80)]);
    const shared = 80 + _textWidth * 2 ~/ 5;
    for (var y = 0; y < _height; y++) {
      final row = y * _width * 3;
      after.bytes.setRange(row, row + shared * 3, before.bytes, row);
    }
    final tracker = TextTracker(every: _every);
    for (var i = 0; i < 40; i++) {
      tracker.add(i < 17 ? before : after, [if (tracker.isDue) _block(text)]);
    }
    expect(
      [for (final t in tracker.finish()) (t.first, t.last)],
      [(0, 16), (17, 39)],
    );
  });

  test('separates texts of other lengths that replace each other', () {
    final tracker = TextTracker(every: _every);
    for (var i = 0; i < 40; i++) {
      final seed = i < 17 ? 1 : 2;
      tracker.add(_still(i, [(seed: seed, x: 160, y: 80)]), [
        if (tracker.isDue)
          TextBlock(
            x: 160,
            y: 80,
            width: i < 17 ? 160 : 110,
            height: 20,
            angle: 0,
            rows: 1,
            lineHeight: 20,
            score: 0.98,
          ),
      ]);
    }
    expect(
      [for (final t in tracker.finish()) (t.first, t.last)],
      [(0, 16), (17, 39)],
    );
  });

  group('rows in two colors', () {
    const other = (seed: 2, x: 160.0, y: 104.0);
    TextBlock row(_Text text, Tint tint) => TextBlock(
      x: text.x,
      y: text.y,
      width: 160,
      height: 20,
      angle: 0,
      rows: 1,
      lineHeight: 20,
      score: 0.95,
      tint: tint,
    );
    List<TextTrack> track(int until) {
      final tracker = TextTracker(every: _every);
      for (var i = 0; i < 40; i++) {
        tracker.add(_still(0, [text, if (i < until) other]), [
          if (tracker.isDue) ...[
            row(text, (blue: 0, red: 0)),
            if (i < until) row(other, (blue: -170, red: 25)),
          ],
        ]);
      }
      return tracker.finish();
    }

    test('are one text when they show together', () {
      expect(track(40).single.block.height, closeTo(44, 1));
    });

    test('are two when one leaves first', () {
      expect([
        for (final t in track(20)) (t.first, t.last),
      ], unorderedEquals([(0, 39), (0, 19)]));
    });
  });

  test('takes in the rest of text that moves', () {
    final tracker = TextTracker(every: _every);
    for (var i = 0; i < 30; i++) {
      final now = (seed: 1, x: 100 + i * 4.0, y: 80.0);
      final whole = i >= 10;
      tracker.add(_still(0, [now]), [
        if (tracker.isDue)
          TextBlock(
            x: now.x + (whole ? 0 : 40),
            y: 80,
            width: whole ? 160 : 80,
            height: 20,
            angle: 0,
            rows: 1,
            lineHeight: 20,
            score: 0.95,
          ),
      ]);
    }
    final track = tracker.finish().single;
    expect((track.first, track.last), (0, 29));
    expect(track.block.width, 160);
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

  test('ends text that slowly turns into something else', () {
    final other = _still(0, [(seed: 9, x: 160, y: 80)]);
    final tracker = TextTracker(every: _every);
    for (var i = 0; i < 60; i++) {
      final share = ((i - 20) / 8).clamp(0.0, 1.0);
      final still = _still(0, [text]);
      for (var at = 0; at < still.bytes.length; at++) {
        still.bytes[at] =
            (still.bytes[at] * (1 - share) + other.bytes[at] * share).round();
      }
      tracker.add(still, [if (tracker.isDue && i <= 20) _block(text)]);
    }
    final track = tracker.finish().single;
    expect(track.first, 0);
    expect(track.last, inInclusiveRange(21, 27));
  });

  group('text with something in front of it', () {
    /// The parts of a line from 60 to 260 that show beside a gap 60 wide
    /// around [middle].
    List<TextBlock> parts(double middle) => blocksOf([
      for (final (from, to) in [(60.0, middle - 30), (middle + 30, 260.0)])
        TextLine(
          x: (from + to) / 2,
          y: 80,
          width: to - from,
          height: 20,
          angle: 0,
          score: 0.95,
        ),
    ]);

    List<TextTrack> track(double Function(int index) middleAt) {
      final tracker = TextTracker(every: _every);
      for (var i = 0; i < 40; i++) {
        tracker.add(_still(0, [text]), [
          if (tracker.isDue) ...parts(middleAt(i)),
        ]);
      }
      return tracker.finish();
    }

    test('is one text over its whole width', () {
      final found = track((_) => 160).single;
      expect((found.first, found.last), (0, 39));
      expect(found.block.width, closeTo(200, 1));
      expect(found.block.x, closeTo(160, 1));
      expect(found.moments, hasLength(1));
    });

    test('is shown at moments that show different parts', () {
      final found = track((i) => i < 20 ? 130 : 190).single;
      expect(found.moments, hasLength(2));
      expect(found.moments.where((at) => at < 20), hasLength(1));
    });
  });

  test('leaves out text the model is unsure of', () {
    expect(_track(30, (i) => [text], score: 0.7), isEmpty);
  });

  /// Tracks [text] from the still at [first] to the one at [last], found as one
  /// line of this [width].
  List<TextTrack> trackLine(int first, int last, double width, double score) {
    final tracker = TextTracker(every: _every);
    for (var i = 0; i < 40; i++) {
      final shows = i >= first && i <= last;
      tracker.add(_still(i, [if (shows) text]), [
        if (shows && tracker.isDue)
          ...blocksOf([
            TextLine(
              x: text.x,
              y: text.y,
              width: width,
              height: 20,
              angle: 0,
              score: score,
            ),
          ]),
      ]);
    }
    return tracker.finish();
  }

  test('keeps short text seen once when the model is certain', () {
    expect(trackLine(9, 13, 100, 0.95), isEmpty);
    expect(trackLine(9, 13, 100, 0.98).single.moments, [10]);
  });

  test('shows text away from its ends', () {
    final track = trackLine(5, 30, 200, 0.95).single;
    expect(track.moments.single, inInclusiveRange(10, 25));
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
