import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/library/library.dart';
import 'package:thoth/on_screen_text/choose_text_screen.dart';
import 'package:thoth/on_screen_text/detected_texts.dart';
import 'package:thoth/on_screen_text/text_scan.dart';
import 'package:thoth/ui/zoom_grid.dart';

import 'fake_media_tools.dart';

/// The smallest PNG there is.
final _png = Uint8List.fromList([
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, //
  0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 13, 73, 68, 65, 84,
  120, 156, 99, 248, 207, 192, 240, 31, 0, 5, 0, 1, 255, 137, 153, 61, 29, 0,
  0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
]);

void main() {
  late Directory root;
  late Library library;
  late File video;
  late List<String> haptics;
  Set<String>? read;

  setUp(() {
    root = Directory.systemTemp.createTempSync('choose_text_test');
    library = Library(root);
    video = File(p.join(root.path, 'a.mp4'))..writeAsStringSync('x');
    haptics = [];
    read = null;
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<DetectedTexts> show(WidgetTester tester, int count) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add('${call.arguments ?? 'hold'}');
        }
        return null;
      },
    );
    await tester.runAsync(() async {
      final run = DetectingTexts(library, video, parts: 1, ignored: const [])
        ..start();
      await run.add([
        for (var i = 0; i < count; i++)
          ScannedText(
            start: i * 5,
            end: i * 5 + 1,
            at: i * 5,
            box: (left: 0.25, top: 0.25, width: 0.5, height: 0.1),
            pictures: [_png],
            patches: const [],
          ),
      ]);
      run
        ..save(1)
        ..finish(count * 5);
    });
    final texts = DetectedTexts.load(library, video)!;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => read = await Navigator.push(
              context,
              MaterialPageRoute<Set<String>>(
                builder: (_) => ChooseTextScreen(
                  media: FakeMediaTools(),
                  recording: library.describe(video),
                  texts: texts,
                ),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return texts;
  }

  ZoomGridState grid(WidgetTester tester) =>
      tester.state<ZoomGridState>(find.byType(ZoomGrid));

  Set<int> left(DetectedTexts texts) {
    final now = DetectedTexts.load(library, video)!;
    return {
      for (final (i, text) in texts.texts.indexed)
        if (now.left.contains(text.id)) i,
    };
  }

  /// Spreads or closes two fingers around [at], from [from] to [to] apart.
  Future<(TestGesture, TestGesture)> pinch(
    WidgetTester tester,
    Offset at,
    double from,
    double to,
  ) async {
    final a = await tester.startGesture(at - Offset(from / 2, 0), pointer: 7);
    final b = await tester.startGesture(at + Offset(from / 2, 0), pointer: 8);
    for (var i = 1; i <= 10; i++) {
      final span = from + (to - from) * i / 10;
      await a.moveTo(at - Offset(span / 2, 0));
      await b.moveTo(at + Offset(span / 2, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    return (a, b);
  }

  testWidgets('all, none and single taps are saved and returned', (
    tester,
  ) async {
    final texts = await show(tester, 6);
    expect(find.text('Read 6 of 6'), findsOneWidget);
    await tester.tapAt(grid(tester).rectOf(1).center);
    await tester.pump();
    expect(find.text('Read 5 of 6'), findsOneWidget);
    expect(left(texts), {1});
    await tester.tap(find.text('None'));
    await tester.pump();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.tapAt(grid(tester).rectOf(4).center);
    await tester.pump();
    await tester.tap(find.text('Read 1 of 6'));
    await tester.pumpAndSettle();
    expect(read, {texts.texts[4].id});
  });

  testWidgets('holding and dragging chooses a run, and back again', (
    tester,
  ) async {
    final texts = await show(tester, 60);
    final tiles = grid(tester);
    final finger = await tester.startGesture(tiles.rectOf(1).center);
    await tester.pump(const Duration(milliseconds: 600));
    expect(haptics, ['hold']);
    expect(find.text('Read 59 of 60'), findsOneWidget);
    await finger.moveTo(tiles.rectOf(8).center);
    await tester.pump();
    expect(find.text('Read 52 of 60'), findsOneWidget);
    await finger.moveTo(tiles.rectOf(4).center);
    await tester.pump();
    expect(find.text('Read 56 of 60'), findsOneWidget);
    expect(haptics, [
      'hold',
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.selectionClick',
    ]);
    await finger.up();
    await tester.pumpAndSettle();
    expect(left(texts), {1, 2, 3, 4});

    // The other way, from one that is not chosen.
    final back = await tester.startGesture(tiles.rectOf(3).center);
    await tester.pump(const Duration(milliseconds: 600));
    await back.moveTo(tiles.rectOf(0).center);
    await tester.pump();
    await back.up();
    await tester.pumpAndSettle();
    expect(left(texts), {4});
  });

  testWidgets('a finger held at the bottom scrolls on', (tester) async {
    await show(tester, 300);
    final area = tester.getRect(find.byType(ZoomGrid));
    final finger = await tester.startGesture(grid(tester).rectOf(0).center);
    await tester.pump(const Duration(milliseconds: 600));
    await finger.moveTo(area.bottomCenter - const Offset(0, 10));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final scrolled = tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position
        .pixels;
    expect(scrolled, greaterThan(500));
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.textContaining('of 300'), findsOneWidget);
  });

  testWidgets('a pinch keeps the tile between the fingers', (tester) async {
    await show(tester, 1200);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).last);
    scroll.position.jumpTo(20000);
    await tester.pumpAndSettle();
    final tiles = grid(tester);
    const at = Offset(200, 400);
    final index = [
      for (var i = 0; i < 1200; i++)
        if (tiles.rectOf(i).contains(at)) i,
    ].single;

    var (a, b) = await pinch(tester, at, 240, 100);
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(tiles.columns, 6);
    expect(tiles.rectOf(index).top, lessThanOrEqualTo(at.dy));
    expect(tiles.rectOf(index).bottom, greaterThanOrEqualTo(at.dy));
    expect(find.text('Read 1200 of 1200'), findsOneWidget);

    final small = tiles.rectOf(index).center;
    (a, b) = await pinch(tester, small, 100, 320);
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(tiles.columns, 2);
    expect(tiles.rectOf(index).top, lessThanOrEqualTo(small.dy));
    expect(tiles.rectOf(index).bottom, greaterThanOrEqualTo(small.dy));

    // Too little for another size goes back.
    (a, b) = await pinch(tester, at, 200, 190);
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(tiles.columns, 2);
  });

  testWidgets('the size and place change without a jump', (tester) async {
    await show(tester, 900);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).last);
    scroll.position.jumpTo(9000);
    await tester.pumpAndSettle();
    final tiles = grid(tester);
    const at = Offset(200, 400);
    final index = [
      for (var i = 0; i < 900; i++)
        if (tiles.rectOf(i).contains(at)) i,
    ].single;
    Rect shown() {
      final box =
          find.byKey(ValueKey(index)).evaluate().last.renderObject!
              as RenderBox;
      return Rect.fromPoints(
        box.localToGlobal(Offset.zero),
        box.localToGlobal(box.size.bottomRight(Offset.zero)),
      );
    }

    var last = shown();
    void smooth() {
      final now = shown();
      expect((now.center - last.center).distance, lessThan(40));
      expect((now.width - last.width).abs(), lessThan(30));
      last = now;
    }

    final a = await tester.startGesture(at - const Offset(120, 0), pointer: 7);
    final b = await tester.startGesture(at + const Offset(120, 0), pointer: 8);
    await tester.pump();
    smooth();
    for (var span = 120.0; span > 50; span -= 4) {
      await a.moveTo(at - Offset(span, 0));
      await b.moveTo(at + Offset(span, 0));
      await tester.pump(const Duration(milliseconds: 16));
      smooth();
    }
    await a.up();
    await b.up();
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      smooth();
    }
    expect(tiles.columns, greaterThan(4));
  });

  testWidgets('the full picture ticks, and goes to the next', (tester) async {
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(pumpEventQueue);
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    final texts = await show(tester, 40);
    await tester.tap(find.byTooltip('Full picture').first);
    await settle();
    expect(find.text('1 of 40'), findsOneWidget);
    await tester.tap(find.text('Read this text'));
    await settle();
    expect(left(texts), {0});
    await tester.tap(find.byTooltip('Next'));
    await settle();
    expect(find.text('2 of 40'), findsOneWidget);
    await tester.pageBack();
    await settle();
    expect(find.text('Read 39 of 40'), findsOneWidget);
  });
}
