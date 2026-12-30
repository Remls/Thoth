import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/ui/sheet.dart';

void main() {
  Future<void> show(WidgetTester tester, Size size, {double left = 0}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.view.padding = FakeViewPadding(left: left);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showSheet<void>(
              context,
              builder: (_) => SheetBody(
                title: 'Title',
                switches: [
                  for (final label in ['One switch', 'Another'])
                    SheetSwitch(label: label, value: true, onChanged: (_) {}),
                ],
                children: const [SizedBox(height: 40)],
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a sheet leaves room only for a cutout that reaches it', (
    tester,
  ) async {
    await show(tester, const Size(900, 400), left: 50);
    expect(tester.getRect(find.byType(SheetBody)).left, 130);
    expect(tester.getRect(find.byType(SheetBody)).right, 770);
  });

  testWidgets('a sheet as wide as the screen clears the cutout', (
    tester,
  ) async {
    await show(tester, const Size(700, 400), left: 50);
    expect(tester.getRect(find.byType(SheetBody)).left, 50);
  });

  testWidgets('switches go below the title on a narrow sheet', (tester) async {
    double below() =>
        tester.getCenter(find.text('Another')).dy -
        tester.getCenter(find.text('Title')).dy;
    await show(tester, const Size(900, 400));
    expect(below().abs(), lessThan(4));
    await tester.pumpWidget(const SizedBox());
    await show(tester, const Size(400, 900));
    expect(below(), greaterThan(20));
  });
}
