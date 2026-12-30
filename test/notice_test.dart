import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/ui/notice.dart';

void main() {
  late Notices notices;

  setUp(() => notices = Notices());

  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => NoticeHost(notices: notices, child: child!),
      home: const Scaffold(body: Text('screen')),
    ),
  );

  testWidgets('a notice shows over the screen and leaves by itself', (
    tester,
  ) async {
    await show(tester);
    notices.show(const Notice('Restored alpha'));
    await tester.pump();
    expect(find.text('Restored alpha'), findsOneWidget);
    expect(find.text('screen'), findsOneWidget);

    await tester.pump(noticeDuration);
    expect(find.text('Restored alpha'), findsNothing);
    expect(notices.current, isNull);
  });

  testWidgets('a failure stays until it is dismissed', (tester) async {
    await show(tester);
    notices.show(
      const Notice('Summary failed', detail: 'Network error', failure: true),
    );
    await tester.pump();
    await tester.pump(noticeDuration * 3);
    expect(find.text('Summary failed'), findsOneWidget);
    expect(find.text('Network error'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Dismiss'));
    await tester.pump();
    expect(find.text('Summary failed'), findsNothing);
  });

  testWidgets('the action runs and takes the notice down', (tester) async {
    await show(tester);
    var undone = 0;
    notices.show(
      Notice(
        'Moved alpha to trash',
        action: (label: 'Undo', onPressed: () => undone++),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(undone, 1);
    expect(find.text('Moved alpha to trash'), findsNothing);
  });

  testWidgets('a new notice replaces the one showing', (tester) async {
    await show(tester);
    notices.show(const Notice('first'));
    await tester.pump();
    await tester.pump(noticeDuration ~/ 2);
    notices.show(const Notice('second'));
    await tester.pump();
    expect(find.text('first'), findsNothing);
    expect(find.text('second'), findsOneWidget);

    await tester.pump(noticeDuration ~/ 2);
    expect(find.text('second'), findsOneWidget);
    await tester.pump(noticeDuration ~/ 2);
    expect(find.text('second'), findsNothing);
  });

  test('dismissing an older notice leaves the current one up', () {
    const first = Notice('first');
    const second = Notice('second');
    notices
      ..show(first)
      ..show(second)
      ..dismiss(first);
    expect(notices.current, second);
    notices.dismiss();
    expect(notices.current, isNull);
  });

  testWidgets('a slow share shows a notice until its files are in', (
    tester,
  ) async {
    await show(tester);
    final receiving = ReceivingNotice(notices)..update(1);
    await tester.pump(const Duration(milliseconds: 300));
    receiving.update(0);
    await tester.pump(noticeDuration);
    expect(notices.current, isNull);

    receiving.update(2);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(noticeDuration * 2);
    expect(find.text('Receiving 2 files'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    receiving.update(0);
    await tester.pump();
    expect(find.text('Receiving 2 files'), findsNothing);
  });
}
