import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/settings/provider_screen.dart';
import 'package:thoth/settings/settings.dart';

import 'settings_test.dart' show MemorySecretStore;

void main() {
  testWidgets(
    'the API key is pasted into an empty field and copied from a filled one',
    (tester) async {
      final copied = <Object?>[];
      const channel = MethodChannel('thoth/clipboard');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        copied.add(call.arguments);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? {'text': ' example-key\n'}
            : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      SharedPreferences.setMockInitialValues({});
      final settings = await Settings.load(
        await SharedPreferences.getInstance(),
        MemorySecretStore(),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ProviderScreen(settings: settings, provider: .openai),
        ),
      );
      expect(find.byTooltip('Copy'), findsNothing);
      expect(find.byTooltip('Show'), findsNothing);

      await tester.tap(find.byTooltip('Paste'));
      await tester.pumpAndSettle();
      expect(settings.key(.openai), 'example-key');
      expect(find.byTooltip('Paste'), findsNothing);

      await tester.tap(find.byTooltip('Copy'));
      await tester.pump();
      expect(copied, [
        {'text': 'example-key', 'secret': true},
      ]);

      bool hidden() =>
          tester.widget<TextField>(find.byType(TextField)).obscureText;
      expect(hidden(), isTrue);
      await tester.tap(find.byTooltip('Show'));
      await tester.pump();
      expect(hidden(), isFalse);

      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      expect(find.byTooltip('Hide'), findsNothing);
      await tester.tap(find.byTooltip('Paste'));
      await tester.pumpAndSettle();
      expect(hidden(), isTrue);
      expect(find.byTooltip('Show'), findsOneWidget);
    },
  );
}
