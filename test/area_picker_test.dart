import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/on_screen_text/area_picker.dart';
import 'package:thoth/on_screen_text/screen_text.dart';

void main() {
  late Uint8List png;
  ScreenBox? area;

  Future<void> show(
    WidgetTester tester, {
    ScreenBox? from,
    double height = 248,
  }) async {
    area = from;
    png = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.teal, .src);
      final image = await recorder.endRecording().toImage(40, 20);
      final data = await image.toByteData(format: .png);
      return data!.buffer.asUint8List();
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 448,
            height: height,
            child: StatefulBuilder(
              builder: (context, setState) => AreaPicker(
                png: png,
                area: area,
                onChanged: (box) => setState(() => area = box),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The top left corner of the picture, 400 by 200, before zooming.
  Offset cornerOf(WidgetTester tester) =>
      tester.getCenter(find.byType(AreaPicker)) - const Offset(200, 100);

  /// Drags from one place to another, in logical pixels from [cornerOf].
  Future<void> drag(WidgetTester tester, Offset from, Offset to) async {
    final corner = cornerOf(tester);
    final finger = await tester.startGesture(corner + from);
    for (var i = 1; i <= 10; i++) {
      await finger.moveTo(corner + Offset.lerp(from, to, i / 10)!);
      await tester.pump();
    }
    await finger.up();
    await tester.pump();
  }

  /// The sides of the box in hundredths.
  List<int> sides() => [
    for (final side in [
      area!.left,
      area!.top,
      area!.left + area!.width,
      area!.top + area!.height,
    ])
      (side * 100).round(),
  ];

  const box = (left: 0.25, top: 0.25, width: 0.5, height: 0.5);

  testWidgets('one finger draws a box', (tester) async {
    await show(tester);
    await drag(tester, const Offset(300, 150), const Offset(100, 50));
    expect(sides(), [25, 25, 75, 75]);
    await drag(tester, const Offset(10, 10), const Offset(50, 30));
    expect(sides(), [3, 5, 13, 15]);
  });

  for (final (name, from, by, expected) in [
    (
      'the left side',
      const Offset(100, 100),
      const Offset(-40, 0),
      [15, 25, 75, 75],
    ),
    (
      'the right side',
      const Offset(300, 100),
      const Offset(40, 9),
      [25, 25, 85, 75],
    ),
    ('the top', const Offset(200, 50), const Offset(0, -20), [25, 15, 75, 75]),
    (
      'the bottom',
      const Offset(200, 150),
      const Offset(0, 20),
      [25, 25, 75, 85],
    ),
    (
      'a corner',
      const Offset(300, 150),
      const Offset(40, 20),
      [25, 25, 85, 85],
    ),
    (
      'the middle',
      const Offset(200, 100),
      const Offset(-40, 20),
      [15, 35, 65, 85],
    ),
    (
      'the middle past the edge',
      const Offset(200, 100),
      const Offset(190, 0),
      [50, 25, 100, 75],
    ),
    (
      'a side past the other',
      const Offset(100, 100),
      const Offset(280, 0),
      [73, 25, 75, 75],
    ),
  ]) {
    testWidgets('dragging $name', (tester) async {
      await show(tester, from: box);
      await drag(tester, from, from + by);
      expect(sides(), expected);
    });
  }

  Future<void> zoom(WidgetTester tester) async {
    final corner = cornerOf(tester);
    final a = await tester.startGesture(corner + const Offset(150, 100));
    final b = await tester.startGesture(corner + const Offset(250, 100));
    for (var i = 1; i <= 5; i++) {
      await a.moveBy(const Offset(-10, 0));
      await b.moveBy(const Offset(10, 0));
      await tester.pump();
    }
    await a.up();
    await b.up();
    await tester.pump();
  }

  testWidgets('two fingers zoom and leave the box', (tester) async {
    await show(tester, from: box);
    await zoom(tester);
    expect(sides(), [25, 25, 75, 75]);

    // Twice as large around the middle, so the left side is at 0.
    await drag(tester, const Offset(2, 100), const Offset(82, 100));
    expect(sides(), [35, 25, 75, 75]);
  });

  testWidgets('zooming uses the space around the picture', (tester) async {
    await show(tester, from: box, height: 548);
    await zoom(tester);
    // The top of the picture is now 100 above where it was.
    await drag(tester, const Offset(200, 0), const Offset(200, -80));
    expect(sides(), [25, 5, 75, 75]);
  });

  testWidgets('a box can start outside the picture', (tester) async {
    await show(tester);
    await drag(tester, const Offset(-15, -15), const Offset(100, 50));
    expect(sides(), [0, 0, 25, 25]);
  });
}
