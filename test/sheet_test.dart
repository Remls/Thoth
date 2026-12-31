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
}
