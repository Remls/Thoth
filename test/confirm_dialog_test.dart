import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/ui/confirm_dialog.dart';

void main() {
  testWidgets('a destructive confirm button is in the error color', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final answer = confirmAction(
      context,
      title: 'Delete it?',
      body: 'This cannot be undone.',
      action: 'Delete',
      destructive: true,
    );
    await tester.pumpAndSettle();

    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(
      button.style!.backgroundColor!.resolve({}),
      Theme.of(context).colorScheme.error,
    );
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);
  });
}
