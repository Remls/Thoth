import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/recording/job_tab.dart';

void main() {
  Widget tabs({required bool running, bool still = false}) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: DefaultTabController(
        length: 2,
        child: Scaffold(
          body: TabBar(
            tabs: [
              const JobTab('Transcript', running: false),
              JobTab('Translation', running: running),
            ],
          ),
        ),
      ),
    ),
  );

  double opacity(WidgetTester tester) => tester
      .widget<FadeTransition>(
        find.descendant(
          of: find.byType(PulsingDot),
          matching: find.byType(FadeTransition),
        ),
      )
      .opacity
      .value;

  testWidgets('a running job puts a pulsing dot beside the tab name', (
    tester,
  ) async {
    await tester.pumpWidget(tabs(running: false));
    expect(find.byType(PulsingDot), findsNothing);
    final name = tester.getRect(find.text('Translation'));

    await tester.pumpWidget(tabs(running: true));
    expect(tester.getRect(find.text('Translation')), name);
    final dot = tester.getRect(find.byType(PulsingDot));
    expect(dot.left, greaterThan(name.right));
    expect(dot.center.dy, closeTo(name.center.dy, 0.5));

    final seen = <double>{};
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      seen.add(opacity(tester));
    }
    expect(seen.length, greaterThan(2));
  });

  testWidgets('the dot holds still when animations are off', (tester) async {
    await tester.pumpWidget(tabs(running: true, still: true));
    await tester.pump(const Duration(milliseconds: 300));
    expect(opacity(tester), 1);
  });
}
