import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/on_screen_text/rgb_picture.dart';
import 'package:thoth/on_screen_text/text_block.dart';
import 'package:thoth/on_screen_text/text_line.dart';

TextLine _line(
  double x,
  double y,
  double width, {
  double height = 20,
  double degrees = 0,
}) => TextLine(
  x: x,
  y: y,
  width: width,
  height: height,
  angle: degrees * pi / 180,
  score: 0.9,
);

void main() {
  test('joins the rows of a tilted message', () {
    const degrees = 20.0;
    const angle = degrees * pi / 180;
    final block = blocksOf([
      for (var row = 0; row < 4; row++)
        _line(
          300 - row * 24 * sin(angle),
          200 + row * 24 * cos(angle),
          160,
          degrees: degrees,
        ),
    ]).single;
    expect(block.rows, 4);
    expect(block.angle, closeTo(angle, 0.001));
    expect(block.width, closeTo(160, 0.1));
    expect(block.height, closeTo(3 * 24 + 20, 0.1));
    expect(block.x, closeTo(300 - 36 * sin(angle), 0.1));
    expect(block.y, closeTo(200 + 36 * cos(angle), 0.1));
  });

  test('joins the rows of a message further apart when they line up', () {
    int blocks(List<TextLine> lines) => blocksOf(lines).length;
    final row = _line(200, 100, 200);
    expect(blocks([row, _line(203, 137, 300), _line(198, 174, 90)]), 1);
    expect(blocks([row, _line(180, 137, 160)]), 1);
    expect(blocks([row, _line(240, 137, 160)]), 2);
    expect(blocks([row, _line(200, 146, 200, height: 28)]), 2);
    expect(blocks([row, _line(200, 144, 200)]), 2);
  });

  test('keeps rows of other colors apart, but not words in one row', () {
    const white = (blue: 0.0, red: 0.0);
    const yellow = (blue: -170.0, red: 25.0);
    final line = _line(100, 50, 80).tinted(white);
    expect(blocksOf([line, _line(100, 72, 80).tinted(white)]), hasLength(1));
    expect(blocksOf([line, _line(100, 72, 80).tinted(yellow)]), hasLength(2));
    expect(blocksOf([line, _line(190, 50, 80).tinted(yellow)]), hasLength(1));
  });

  test('takes the color of the letters from the brightest pixels', () {
    final bytes = Uint8List(100 * 40 * 3);
    for (var y = 15; y < 25; y++) {
      for (var x = 20; x < 80; x += 2) {
        bytes.setAll((y * 100 + x) * 3, [255, 240, 0]);
      }
    }
    final tint = RgbPicture(bytes, 100, 40).tintOf(_line(50, 20, 60));
    expect(tint.blue, lessThan(-200));
    expect(tint.red, greaterThan(20));
  });

  test('joins the pieces of one row', () {
    final block = blocksOf([_line(100, 50, 80), _line(195, 52, 80)]).single;
    expect(block.rows, 1);
    expect(block.width, closeTo(175, 0.1));
  });

  test('keeps text of another place, size or tilt apart', () {
    expect(blocksOf([_line(100, 50, 80), _line(100, 150, 80)]), hasLength(2));
    expect(
      blocksOf([_line(100, 50, 200, height: 50), _line(100, 90, 80)]),
      hasLength(2),
    );
    expect(
      blocksOf([_line(100, 50, 80), _line(100, 72, 80, degrees: 25)]),
      hasLength(2),
    );
  });

  test('levels a tilt but leaves text that runs down the picture', () {
    final tilted = blocksOf([_line(0, 0, 100, degrees: 30)]).single;
    expect(tilted.level.angle, tilted.angle);
    for (final degrees in [88.0, -88.0]) {
      final down = blocksOf([_line(0, 0, 100, degrees: degrees)]).single.level;
      expect(down.angle.abs() * 180 / pi, closeTo(2, 0.01));
      expect((down.width, down.height), (20, 100));
    }
  });

  test('gives the place of tilted text as an upright box in the picture', () {
    final box = blocksOf([_line(100, 50, 100, height: 20, degrees: 90)]).single
        .boundsIn(200, 80);
    expect(box.left, closeTo(0.45, 0.001));
    expect(box.width, closeTo(0.1, 0.001));
    expect((box.top, box.top + box.height), (0, 1));
  });

  test('goes on behind something only on the same rows and not too far', () {
    TextBlock at(double x, double y, {double height = 20}) =>
        blocksOf([_line(x, y, 120, height: height)]).single;
    final left = at(100, 50);
    expect(left.continuesIn(at(300, 52)), isTrue);
    final short = blocksOf([_line(300, 50, 60, degrees: 6)]).single;
    expect(left.continuesIn(short), isTrue);
    expect(short.continuesIn(left), isTrue);
    expect(left.continuesIn(at(300, 75)), isFalse);
    expect(left.continuesIn(at(450, 50)), isFalse);
    expect(left.continuesIn(at(300, 50, height: 40)), isFalse);
  });

  test('counts as moved only when both ends move the same way', () {
    TextBlock span(double from, double to) =>
        blocksOf([_line((from + to) / 2, 50, to - from)]).single;
    expect(span(120, 300).movedFrom(span(100, 300)), 0);
    expect(span(130, 340).movedFrom(span(100, 300)), closeTo(30, 0.1));
  });

  test('takes specks and tiny print as unreadable', () {
    expect(blocksOf([_line(0, 0, 100)]).single.isReadable, isTrue);
    expect(blocksOf([_line(0, 0, 30)]).single.isReadable, isFalse);
    expect(blocksOf([_line(0, 0, 100, height: 8)]).single.isReadable, isFalse);
  });
}
