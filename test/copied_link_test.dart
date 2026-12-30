import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/importing/copied_link.dart';
import 'package:thoth/settings/settings.dart';

import 'settings_test.dart' show MemorySecretStore;

class FakeLinkClipboard implements LinkClipboard {
  String? stamp;
  String? content;
  int reads = 0;
  VoidCallback? focused;

  @override
  Future<String?> linkStamp() async => stamp;

  @override
  Future<String?> text() async {
    reads++;
    return content;
  }

  @override
  void onFocus(VoidCallback callback) => focused = callback;
}

void main() {
  late FakeLinkClipboard clipboard;
  late Settings settings;
  late CopiedLinkOffer offer;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    settings = await Settings.load(prefs, MemorySecretStore());
    clipboard = FakeLinkClipboard();
    offer = CopiedLinkOffer(clipboard, settings);
  });

  test('offers a copied link without reading it', () async {
    await offer.check();
    expect(offer.available, isFalse);

    clipboard.stamp = '1';
    var changes = 0;
    offer.addListener(() => changes++);
    await offer.check();
    await offer.check();
    expect(offer.available, isTrue);
    expect(changes, 1);
    expect(clipboard.reads, 0);

    clipboard.stamp = null;
    await offer.check();
    expect(offer.available, isFalse);
  });

  test('looks again when the app takes the focus', () async {
    clipboard.stamp = '1';
    clipboard.focused!();
    await pumpEventQueue();
    expect(offer.available, isTrue);
  });

  test('a link turned down is not offered again, a new one is', () async {
    clipboard.stamp = '1';
    await offer.check();
    offer.dismiss();
    expect(offer.available, isFalse);
    await offer.check();
    expect(offer.available, isFalse);
    expect(clipboard.reads, 0);

    await CopiedLinkOffer(clipboard, settings).check();
    expect(settings.copiedLinkSeen, '1');

    clipboard.stamp = '2';
    await offer.check();
    expect(offer.available, isTrue);
  });

  test('taking the link reads it and ends the offer', () async {
    clipboard
      ..stamp = '1'
      ..content = 'https://example.com/v';
    await offer.check();
    expect(await offer.take(), 'https://example.com/v');
    expect(offer.available, isFalse);
    await offer.check();
    expect(offer.available, isFalse);
  });

  testWidgets('the pill imports and dismisses', (tester) async {
    final taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: CopiedLinkPill(
              onImport: () => taps.add('import'),
              onDismiss: () => taps.add('dismiss'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Import copied link'));
    await tester.tap(find.bySemanticsLabel('Dismiss'));
    expect(taps, ['import', 'dismiss']);
  });
}
