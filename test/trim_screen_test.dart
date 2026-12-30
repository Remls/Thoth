import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/editing/trim.dart';
import 'package:thoth/editing/trim_screen.dart';
import 'package:thoth/languages/languages.dart';
import 'package:thoth/subtitles/srt.dart';

import 'fake_media_tools.dart';
import 'fake_playback.dart';

Cue line(double start, double end, String text) =>
    Cue(start, end, [CueItem(null, text)]);

void main() {
  final lines = [
    line(0, 4, 'one'),
    line(4, 9.009, 'two'),
    line(9.009, 16.5, 'three'),
    line(16.5, 24, 'four'),
  ];

  Future<(FakePlayback, List<TrimRange?>)> open(
    WidgetTester tester, {
    List<TrimLines>? tracks,
    bool picture = false,
  }) async {
    final player = FakePlayback();
    final popped = <TrimRange?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => popped.add(
                await Navigator.push<TrimRange>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => TrimScreen(
                      file: File('a.mp3'),
                      initial: TrimRange.whole(24),
                      tracks:
                          tracks ??
                          [
                            (
                              name: 'Transcript',
                              lines: lines,
                              language: Language.unknown('en'),
                            ),
                            (
                              name: 'Translation',
                              lines: [line(1, 2, 'uno')],
                              language: Language.unknown('es'),
                            ),
                          ],
                      media: FakeMediaTools(),
                      player: player,
                      picture: picture,
                    ),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return (player, popped);
  }

  String field(WidgetTester tester, String label) => tester
      .widget<TextField>(find.widgetWithText(TextField, label))
      .controller!
      .text;

  testWidgets('tapping a first and last line sets the times', (tester) async {
    final (_, popped) = await open(tester);
    await tester.tap(find.text('two'));
    await tester.pump();
    expect(field(tester, 'Start'), '0:04.000');
    expect(field(tester, 'End'), '0:09.009');
    await tester.tap(find.text('three'));
    await tester.pump();
    expect(field(tester, 'End'), '0:16.500');
    expect(find.text('0:12.5'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(popped.single, TrimRange(4000, 16500, 24000));
  });

  testWidgets('typing a time updates the length', (tester) async {
    await open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Start'), '05300');
    await tester.pump();
    expect(field(tester, 'Start'), '0:05.300');
    expect(find.text('0:18.7'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('0:18.7'), findsOneWidget);
  });

  testWidgets('Done applies a time still being typed', (tester) async {
    final (player, popped) = await open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Start'), '05300');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(popped.single, TrimRange(5300, 24000, 24000));
    expect(player.playing, isFalse);
  });

  testWidgets('Done waits for a wrong time to be fixed', (tester) async {
    final (_, popped) = await open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'End'), '175000');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Seconds over 59'), findsOneWidget);
    expect(popped, isEmpty);
  });

  testWidgets('a time with seconds over 59 is not applied', (tester) async {
    await open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'End'), '175000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('Seconds over 59'), findsOneWidget);
    expect(field(tester, 'End'), '1:75.000');
    expect(find.text('0:24.0'), findsWidgets);

    final plus = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Symbols.add).last,
    );
    expect(plus.onPressed, isNull);

    await tester.enterText(find.widgetWithText(TextField, 'End'), '01750');
    await tester.pump();
    expect(find.text('Seconds over 59'), findsNothing);
  });

  testWidgets('a nudge while typing steps from the typed time', (tester) async {
    await open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Start'), '5337');
    await tester.pump();
    await tester.tap(find.byTooltip('Start forward a tenth'));
    await tester.pump();
    expect(field(tester, 'Start'), '0:05.400');
    expect(find.text('0:18.6'), findsWidgets);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(field(tester, 'Start'), '0:05.400');
  });

  testWidgets('an emptied time field goes back to its time', (tester) async {
    await open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'End'), '');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(field(tester, 'End'), '0:24.000');
  });

  testWidgets('nudges play around the marker once they stop', (tester) async {
    final (player, _) = await open(tester);
    await tester.tap(find.byTooltip('End back a tenth'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('End back a tenth'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(field(tester, 'End'), '0:23.800');
    expect(player.playing, isFalse);
    await tester.pump(const Duration(milliseconds: 400));
    expect(player.playing, isTrue);
    expect(player.position, const Duration(milliseconds: 22800));
  });

  testWidgets('picking lines plays the range and stops at its end', (
    tester,
  ) async {
    final (player, _) = await open(tester);
    await tester.tap(find.text('two'));
    await tester.pump();
    expect(player.position, const Duration(seconds: 4));
    expect(player.playing, isTrue);
    expect(find.byIcon(Symbols.stop), findsOneWidget);
    await player.seek(const Duration(milliseconds: 9200));
    await tester.pump();
    expect(player.playing, isFalse);
    expect(find.byIcon(Symbols.play_arrow), findsOneWidget);
  });

  testWidgets('tapping the timeline plays from there, markers stay', (
    tester,
  ) async {
    final (player, _) = await open(tester);
    final timeline = find.byWidgetPredicate(
      (w) => w is SizedBox && w.height == 96,
    );
    await tester.tapAt(tester.getCenter(timeline));
    await tester.pump();
    expect(player.position, const Duration(seconds: 12));
    expect(player.playing, isTrue);
    expect(field(tester, 'Start'), '0:00.000');
    expect(field(tester, 'End'), '0:24.000');
  });

  testWidgets('the lines picker switches to another track', (tester) async {
    await open(tester);
    await tester.tap(find.text('Transcript'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Translation').last);
    await tester.pumpAndSettle();
    expect(find.text('uno'), findsOneWidget);
    expect(find.text('one'), findsNothing);
  });

  testWidgets('says so when there are no lines', (tester) async {
    await open(tester, tracks: const []);
    expect(find.text('No transcript or translation'), findsOneWidget);
  });

  testWidgets('dragging the playhead pauses, letting go plays from there', (
    tester,
  ) async {
    final (player, _) = await open(tester);
    final timeline = find.byWidgetPredicate(
      (w) => w is SizedBox && w.height == 96,
    );
    final box = tester.getRect(timeline);
    await tester.tapAt(box.centerLeft + const Offset(10, -20));
    await tester.pump();
    expect(player.playing, isTrue);
    final drag = await tester.startGesture(box.center - const Offset(0, 20));
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(player.playing, isFalse);
    await drag.moveBy(const Offset(40, 0));
    await drag.up();
    await tester.pump();
    expect(player.playing, isTrue);
    expect(player.position.inMilliseconds, greaterThan(12000));
  });

  testWidgets('a button jumps back to the playhead line', (tester) async {
    final many = [for (var i = 0; i < 200; i++) line(i * 2, i * 2 + 2, 'L$i')];
    await open(
      tester,
      tracks: [
        (name: 'Transcript', lines: many, language: Language.unknown('en')),
      ],
    );
    expect(find.text('Jump to playhead'), findsNothing);

    await tester.drag(find.text('L3'), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(find.text('L0'), findsNothing);
    expect(find.text('Jump to playhead'), findsOneWidget);

    await tester.tap(find.text('Jump to playhead'));
    await tester.pumpAndSettle();
    expect(find.text('L0'), findsOneWidget);
    expect(find.text('Jump to playhead'), findsNothing);
  });

  testWidgets('the picture follows the playhead while it is dragged', (
    tester,
  ) async {
    final (player, _) = await open(tester, picture: true);
    final timeline = find.byWidgetPredicate(
      (w) => w is SizedBox && w.height == 96,
    );
    final box = tester.getRect(timeline);
    final drag = await tester.startGesture(box.center - const Offset(0, 20));
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(player.playing, isFalse);
    final first = player.position;
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(player.position, greaterThan(first));
    await drag.up();
    await tester.pump();
  });

  testWidgets('pinching zooms the timeline and Zoom out shows it all', (
    tester,
  ) async {
    await open(tester);
    expect(find.byTooltip('Zoom out'), findsNothing);
    final timeline = find.byWidgetPredicate(
      (w) => w is SizedBox && w.height == 96,
    );
    final box = tester.getRect(timeline);
    final left = await tester.startGesture(
      box.center - const Offset(20, 0),
      pointer: 7,
    );
    final right = await tester.startGesture(
      box.center + const Offset(20, 0),
      pointer: 8,
    );
    await left.moveBy(const Offset(-60, 0));
    await right.moveBy(const Offset(60, 0));
    await tester.pump();
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Zoom out'), findsOneWidget);
    expect(find.text('0:24.0'), findsOneWidget);

    await tester.tap(find.byTooltip('Zoom out'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Zoom out'), findsNothing);
    expect(find.text('0:24.0'), findsNWidgets(2));
  });
}
