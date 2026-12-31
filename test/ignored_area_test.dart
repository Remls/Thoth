import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/on_screen_text/ignored_area.dart';
import 'package:thoth/on_screen_text/screen_text.dart';
import 'package:thoth/on_screen_text/text_line.dart';

const _right = (left: 0.75, top: 0.0, width: 0.25, height: 1.0);
const _corner = (left: 0.0, top: 0.8, width: 0.2, height: 0.2);

TextLine _line(double x, double y, {double angle = 0}) =>
    TextLine(x: x, y: y, width: 100, height: 20, angle: angle, score: 0.9);

List<(ScreenBox, Object?)> _of(List<IgnoredArea> areas) => [
  for (final area in areas) (area.box, area.span),
];

void main() {
  List<TextLine> outside(
    List<IgnoredArea> areas,
    List<TextLine> lines, {
    double second = 5,
  }) => linesOutside(areas, second, lines, 400, 200);

  test('drops lines more than half inside', () {
    const area = IgnoredArea(box: _right);
    final inside = _line(350, 100);
    final mostly = _line(310, 100);
    final partly = _line(290, 100);
    final away = _line(100, 100);
    expect(outside([area], [inside, mostly, partly, away]), [partly, away]);
    // Upright, all of it is on one side.
    final upright = _line(315, 100, angle: pi / 2);
    expect(outside([area], [upright]), isEmpty);
  });

  test('counts areas together, and only while they are on', () {
    final line = _line(200, 100);
    const left = IgnoredArea(box: (left: 0.4, top: 0, width: 0.08, height: 1));
    const right = IgnoredArea(
      box: (left: 0.52, top: 0, width: 0.1, height: 1),
      span: (start: 4, end: 6),
    );
    expect(outside([left], [line]), [line]);
    expect(outside([left, right], [line]), isEmpty);
    expect(outside([left, right], [line], second: 6), [line]);
  });

  test('cuts areas to a part', () {
    const areas = [
      IgnoredArea(box: _right),
      IgnoredArea(box: _corner, span: (start: 10, end: 30)),
    ];
    expect(_of(areasBetween(areas, 20, 40)), [
      (_right, null),
      (_corner, (start: 0.0, end: 10.0)),
    ]);
    expect(_of(areasBetween(areas, 12, 28)), [(_right, null), (_corner, null)]);
    expect(_of(areasBetween(areas, 30, null)), [(_right, null)]);
  });

  test('joins the areas of recordings that follow each other', () {
    const whole = IgnoredArea(box: _right);
    const first = IgnoredArea(box: _corner);
    expect(
      _of(
        joinAreas([
          (areas: [whole, first], duration: 10),
          (areas: [whole], duration: 20),
        ]),
      ),
      [(_right, null), (_corner, (start: 0.0, end: 10.0))],
    );
  });
}
