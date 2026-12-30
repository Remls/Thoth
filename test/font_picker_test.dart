import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/languages/font_catalog.dart';
import 'package:thoth/languages/font_picker.dart';
import 'package:thoth/languages/font_store.dart';
import 'package:thoth/languages/language_editor.dart';
import 'package:thoth/languages/language_lookup.dart';
import 'package:thoth/languages/languages.dart';
import 'package:thoth/ui/sheet.dart';

import 'languages_fixture.dart';

final _catalog = FontCatalog(const [
  GoogleFont('Noto Sans', ['latin', 'devanagari'], 600000),
  GoogleFont('Noto Sans Thaana', ['latin', 'thaana'], 90000),
  GoogleFont('Noto Sans JP', ['japanese', 'latin'], 11402224),
  GoogleFont('Noto Serif JP', ['japanese', 'latin'], 13000000),
  GoogleFont('Roboto', ['latin'], 300000),
]);

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('fonts'));
  tearDown(() => root.deleteSync(recursive: true));

  Future<String?> pick(
    WidgetTester tester,
    Language language, {
    String? current,
    String? tap,
  }) async {
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await showFontPicker(
              context,
              language: language,
              current: current ?? language.font,
              sample: language.name,
              catalog: _catalog,
              fonts: FontStore(),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    if (tap != null) {
      await tester.tap(find.text(tap));
      await tester.pumpAndSettle();
    }
    return picked;
  }

  testWidgets('a script lists the app font, bundled fonts and its own', (
    tester,
  ) async {
    await pick(tester, shipped('dv'));
    expect(find.text('Font for Dhivehi'), findsOneWidget);
    expect(find.text('App font, bundled'), findsOneWidget);
    expect(find.text('Default, bundled'), findsOneWidget);
    expect(find.text('Noto Sans Thaana'), findsOneWidget);
    expect(find.text('87.9 KB'), findsOneWidget);
    expect(find.text('Roboto'), findsNothing);
    final titles = [
      for (final e in find.byType(SheetOption).evaluate())
        (e.widget as SheetOption).title,
    ];
    expect(titles, ['Faruma', 'Noto Sans', 'Noto Sans Thaana']);
  });

  testWidgets('picking a font returns it', (tester) async {
    expect(
      await pick(tester, shipped('ja'), tap: 'Noto Serif JP'),
      'Noto Serif JP',
    );
    expect(await pick(tester, shipped('ja'), tap: 'Noto Sans'), 'Noto Sans');
  });

  testWidgets('a font with no subset lists every font from the app font', (
    tester,
  ) async {
    const invented = Language(
      code: 'xx',
      name: 'Invented',
      script: 'Made up',
      font: 'Noto Sans',
    );
    await pick(tester, invented);
    expect(find.textContaining('every font is shown'), findsOneWidget);
    expect(find.text('Default, app font, bundled'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'robo');
    await tester.pump();
    expect(find.text('Roboto'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'serif');
    await tester.pump();
    expect(find.text('Roboto'), findsNothing);
    expect(find.text('Noto Serif JP'), findsOneWidget);
  });

  testWidgets('the editor keeps a picked font and resets it', (tester) async {
    final list = LanguageList(root);
    Language? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => saved = await Navigator.push<Language>(
              context,
              MaterialPageRoute(
                builder: (_) => LanguageEditor(
                  languages: list,
                  lookup: LanguageLookup(
                    catalog: Future.value(LanguageCatalog([])),
                    askGemini: (_) => throw const LookupException('offline'),
                    fontCatalog: Future.value(_catalog),
                  ),
                  existing: list['ja'],
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Font'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Noto Sans JP'), findsOneWidget);
    await tester.tap(find.text('Font'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Noto Serif JP'));
    await tester.pumpAndSettle();
    expect(find.text('Noto Serif JP'), findsOneWidget);

    final reset = find.text('Reset to default');
    await tester.scrollUntilVisible(
      reset,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(find.text('Noto Sans JP'), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved!.font, 'Noto Sans JP');
  });

  testWidgets('a new language takes the font of its code', (tester) async {
    final list = LanguageList(root);
    await tester.pumpWidget(
      MaterialApp(
        home: LanguageEditor(
          languages: list,
          lookup: LanguageLookup(
            catalog: Future.value(LanguageCatalog([])),
            askGemini: (_) => throw const LookupException('offline'),
            fontCatalog: Future.value(_catalog),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Noto Sans'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Code'), 'ko');
    await tester.pump();
    expect(find.text('Noto Sans KR'), findsOneWidget);
  });
}
