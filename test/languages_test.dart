import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/ai/prompts.dart';
import 'package:thoth/languages/font_store.dart';
import 'package:thoth/languages/language_editor.dart';
import 'package:thoth/languages/language_lookup.dart';
import 'package:thoth/languages/language_picker.dart';
import 'package:thoth/languages/languages.dart';
import 'package:thoth/languages/languages_screen.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/recording/context_field.dart';
import 'package:thoth/settings/settings.dart';
import 'package:thoth/ui/theme.dart';

import 'languages_fixture.dart';
import 'settings_test.dart' show MemorySecretStore;

/// Settings with [transcribe] and [translate] as the default languages.
Future<Settings> settingsWith({String? transcribe, String? translate}) async {
  SharedPreferences.setMockInitialValues({
    'transcribeLang': ?transcribe,
    'translateLang': ?translate,
  });
  return Settings.load(
    await SharedPreferences.getInstance(),
    MemorySecretStore(),
  );
}

const _tamil = Language(code: 'ta', name: 'Tamil', script: 'Tamil');

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('languages_test'));
  tearDown(() => root.deleteSync(recursive: true));

  test('the list starts with the shipped languages and keeps changes', () {
    final list = LanguageList(root);
    expect(
      [for (final l in list.all) l.code],
      ['dv', 'ja', 'ko', 'hi', 'en', 'ar'],
    );
    expect(File(p.join(root.path, '.languages.json')).existsSync(), isFalse);

    list.put(_tamil);
    list.put(
      const Language(
        code: 'ko',
        name: 'Korean',
        script: 'Hangul',
        textScale: 1.3,
      ),
    );
    list.remove('hi');
    list.remove('en');

    final reloaded = LanguageList(root);
    expect(
      [for (final l in reloaded.all) l.code],
      ['dv', 'ja', 'ko', 'en', 'ar', 'ta'],
    );
    expect(reloaded['ko']!.textScale, 1.3);
    expect(reloaded['ta']!.name, 'Tamil');
    expect(reloaded.resolve('xx').name, 'Unknown language (xx)');
    expect(reloaded.resolve('xx').rtl, isFalse);
  });

  test('a list file without the fixed languages gets them back', () {
    File(
      p.join(root.path, '.languages.json'),
    ).writeAsStringSync('[{"code": "ta", "name": "Tamil", "script": "Tamil"}]');
    expect(
      [for (final l in LanguageList(root).all) l.code],
      ['ta', 'dv', 'en'],
    );
  });

  test('languages split subtitle lines at their own length', () {
    Language shippedIn(String code) =>
        defaultLanguages.firstWhere((l) => l.code == code);
    expect(shippedIn('dv').splitAt, 80);
    expect(shippedIn('ja').splitAt, 30);
    expect(shippedIn('ko').splitAt, 30);
    expect((shippedIn('ar').rtl, shippedIn('ar').splitAt), (true, 80));
    expect(Language.unknown('zh').splitAt, 30);
    expect(Language.unknown('fr').splitAt, 80);
    expect(
      Language.fromJson(const {
        'code': 'fr',
        'name': 'French',
        'script': 'Latin',
        'splitLines': false,
        'lineChars': 50,
      }).splitAt,
      isNull,
    );
  });

  test('an old list file gets subtitle line settings when loaded', () {
    final file = File(p.join(root.path, '.languages.json'))
      ..writeAsStringSync(
        '[{"code": "dv", "name": "Dhivehi", "script": "Thaana"},'
        ' {"code": "ja", "name": "Japanese", "script": "Japanese"},'
        ' {"code": "en", "name": "English", "script": "Latin"}]',
      );
    final list = LanguageList(root);
    expect(
      [for (final l in list.all) (l.code, l.splitLines, l.lineChars)],
      [('dv', true, 80), ('ja', true, 30), ('en', true, 80)],
    );
    final saved = jsonDecode(file.readAsStringSync()) as List;
    expect(
      [for (final e in saved) ((e as Map)['splitLines'], e['lineChars'])],
      [(true, 80), (true, 30), (true, 80)],
    );
  });

  test('an unreadable list file is left as it is', () {
    final file = File(p.join(root.path, '.languages.json'))
      ..writeAsStringSync('not json');
    expect(LanguageList(root).all.length, defaultLanguages.length);
    expect(file.readAsStringSync(), 'not json');
  });

  test('merging adds missing entries, or takes all on an unchanged list', () {
    const incoming =
        '[{"code": "ta", "name": "Tamil", "script": "Tamil"}, '
        '{"code": "ko", "name": "Korean (theirs)", "script": "Hangul"}]';
    final fresh = LanguageList(root);
    expect(fresh.merge(incoming), 2);
    expect(fresh['ko']!.name, 'Korean (theirs)');

    root.deleteSync(recursive: true);
    root.createSync();
    final changed = LanguageList(root)..remove('hi');
    expect(changed.merge(incoming), 1);
    expect(changed['ko']!.name, 'Korean');
    expect(changed['ta']!.name, 'Tamil');
    expect(changed.merge('not json'), 0);

    final picked = LanguageList(root).jsonFor(['ta', 'xx']);
    expect(
      [for (final l in jsonDecode(picked) as List) (l as Map)['code']],
      ['ta'],
    );
  });

  test('a line flips direction only without letters in the view direction', () {
    expect(lineIsRtl('ދިވެހި', rtl: true), isTrue);
    expect(lineIsRtl('Shipping ދިވެހި cost', rtl: true), isTrue);
    expect(lineIsRtl("Okay, I'll send it today.", rtl: true), isFalse);
    expect(lineIsRtl('12:30 ...', rtl: true), isTrue);
    expect(lineIsRtl('first line', rtl: false), isFalse);
    expect(lineIsRtl('مرحبا', rtl: false), isTrue);
    expect(lineIsRtl('hello مرحبا', rtl: false), isFalse);
    expect(lineIsRtl('12:30', rtl: false), isFalse);
  });

  test('codes are two or more lowercase letters', () {
    expect(isValidLangCode('ta'), isTrue);
    expect(isValidLangCode('fil'), isTrue);
    for (final code in ['t', 'TA', 'ta1', 'zh-hant', '']) {
      expect(isValidLangCode(code), isFalse, reason: code);
    }
  });

  test('notes replace the plain language line in the prompt', () {
    final plain = buildTranscriptionPrompt(_tamil);
    expect(
      plain,
      contains(
        'LANGUAGE NOTE:\n- This audio is primarily in '
        'Tamil, written in Tamil.\n',
      ),
    );
    final noted = buildTranscriptionPrompt(
      const Language(
        code: 'ta',
        name: 'Tamil',
        script: 'Tamil',
        notes: 'It is not Malayalam.\n\n  Use Tamil script only. ',
      ),
    );
    expect(
      noted,
      contains(
        'CRITICAL LANGUAGE NOTE:\n- It is not Malayalam.\n'
        '- Use Tamil script only.\n- Speakers also mix in English',
      ),
    );
    expect(
      buildTranscriptionPrompt(shipped('dv')),
      File('test/fixtures/prompt_dv.txt').readAsStringSync(),
    );
  });

  testWidgets('the picker adds a language and selects it', (tester) async {
    final list = LanguageList(root);
    var value = 'dv';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => LanguageDropdown(
              languages: list,
              lookup: LanguageLookup(
                catalog: Future.value(LanguageCatalog([])),
                askGemini: (_) => throw const LookupException('offline'),
              ),
              value: value,
              onChanged: (code) => setState(() => value = code),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Dhivehi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add language…').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Enter the language name'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Tamil');
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Code'), 'ja');
    await tester.pump();
    expect(find.text('Already used by Japanese'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Code'), 'ta');
    await tester.enterText(find.widgetWithText(TextField, 'Script'), 'Tamil');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(value, 'ta');
    expect(list['ta']!.name, 'Tamil');
    expect(find.text('Tamil'), findsOneWidget);
  });

  test('the picker language is the value only when it is a choice', () {
    final list = LanguageList(root);
    expect(pickerLanguage(list, 'ko'), 'ko');
    expect(pickerLanguage(list, 'xx'), 'dv');
    expect(pickerLanguage(list, 'en', exclude: {'en'}), 'dv');
    expect(pickerLanguage(list, 'en', exclude: {'en', 'dv'}), 'ja');
    expect(pickerLanguage(list, null), 'dv');
  });

  testWidgets('a context field links to the language notes once typed in', (
    tester,
  ) async {
    final list = LanguageList(root);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ContextField(
            initialText: '',
            onChanged: (_) {},
            notesLink: LanguageNotesLink(
              languages: list,
              lookup: LanguageLookup(
                catalog: Future.value(LanguageCatalog([])),
                askGemini: (_) => throw const LookupException('offline'),
              ),
              language: list['ja']!,
              noun: 'translation',
            ),
          ),
        ),
      ),
    );
    final link = find.textContaining('every Japanese translation');
    expect(link, findsNothing);

    await tester.enterText(find.byType(TextField), 'A term');
    await tester.pump();
    expect(link, findsOneWidget);

    await tester.tapOnText(find.textRange.ofSubstring('language settings'));
    await tester.pumpAndSettle();
    expect(find.text('Edit language'), findsOneWidget);
  });

  testWidgets('the list shows each font and a failed download', (tester) async {
    final dir = Directory(p.join(root.path, 'fonts'));
    final fonts = FontStore(
      dir: dir,
      client: () => MockClient((_) async => http.Response('', 503)),
    );
    final list = LanguageList(root);
    await fonts.ready('Noto Sans JP');
    await tester.pumpWidget(
      MaterialApp(
        home: LanguagesScreen(
          languages: list,
          lookup: LanguageLookup(
            catalog: Future.value(LanguageCatalog([])),
            askGemini: (_) => throw const LookupException('offline'),
          ),
          library: Library(Directory(p.join(root.path, 'lib'))..createSync()),
          settings: await settingsWith(),
          fonts: fonts,
        ),
      ),
    );
    expect(find.textContaining('Thaana, Faruma'), findsOneWidget);
    expect(
      find.textContaining('Noto Sans JP\nFont not downloaded'),
      findsOneWidget,
    );
    expect(find.byTooltip('Download font again'), findsOneWidget);
  });

  testWidgets('languages with changed settings can be reset', (tester) async {
    final list = LanguageList(root)
      ..put(shipped('dv').withNotes('Custom'))
      ..put(shipped('ja').withNotes('Custom'))
      ..put(_tamil.withNotes('Custom'));
    final library = Library(Directory(p.join(root.path, 'lib'))..createSync());
    await tester.pumpWidget(
      MaterialApp(
        home: LanguagesScreen(
          languages: list,
          lookup: LanguageLookup(
            catalog: Future.value(LanguageCatalog([])),
            askGemini: (_) => throw const LookupException('offline'),
          ),
          library: library,
          settings: await settingsWith(),
          fonts: FontStore(),
        ),
      ),
    );
    final reset = find.byIcon(Symbols.restore_page);
    expect(reset, findsNWidgets(3));

    Future<void> resetFirst(String title) async {
      await tester.ensureVisible(reset.first);
      await tester.pumpAndSettle();
      await tester.tap(reset.first);
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
    }

    await resetFirst('Reset Dhivehi to default?');
    expect(list['dv']!.notes, shipped('dv').notes);
    expect(list['dv']!.name, 'Dhivehi');
    expect(reset, findsNWidgets(2));
    await resetFirst('Reset Japanese to default?');
    expect(list['ja']!.notes, '');
    await resetFirst('Reset Tamil to default?');
    expect(list['ta']!.notes, '');
    expect(reset, findsNothing);
  });

  test('pinned languages come first, each group by name', () {
    final list = LanguageList(root)..put(_tamil);
    expect(
      [
        for (final l in sortedLanguages(list.all, pinned: {'dv', 'en', 'ko'}))
          l.code,
      ],
      ['dv', 'en', 'ko', 'ar', 'hi', 'ja', 'ta'],
    );
  });

  test('locked languages give every reason that applies', () {
    final list = LanguageList(root);
    List<String> reasons(String code, String transcribe, String translate) =>
        lockReasons(
          list[code]!,
          transcribeLang: transcribe,
          translateLang: translate,
        );
    expect(reasons('en', 'dv', 'en'), [
      'English translations and summaries are stored differently from other '
          'languages.',
      'English is your default language for translations and summaries.',
    ]);
    expect(reasons('dv', 'dv', 'en'), [
      'Dhivehi is the default language for Thoth.',
      'Dhivehi is your default language for transcripts.',
    ]);
    expect(reasons('ja', 'ja', 'ja'), [
      'Japanese is your default language for transcripts.',
      'Japanese is your default language for translations and summaries.',
    ]);
    expect(reasons('ko', 'dv', 'en'), isEmpty);
  });

  testWidgets('removing a fixed language explains why it cannot be', (
    tester,
  ) async {
    final list = LanguageList(root);
    await tester.pumpWidget(
      MaterialApp(
        home: LanguagesScreen(
          languages: list,
          lookup: LanguageLookup(
            catalog: Future.value(LanguageCatalog([])),
            askGemini: (_) => throw const LookupException('offline'),
          ),
          library: Library(Directory(p.join(root.path, 'lib'))..createSync()),
          settings: await settingsWith(translate: 'ja'),
          fonts: FontStore(),
        ),
      ),
    );
    expect(
      [
        for (final t in tester.widgetList<ListTile>(find.byType(ListTile)))
          (t.title! as Text).data,
      ].take(3),
      ['Dhivehi', 'English', 'Japanese'],
    );
    await tester.tap(find.byIcon(Symbols.delete).at(2));
    await tester.pumpAndSettle();
    expect(find.text('Japanese cannot be removed'), findsOneWidget);
    expect(
      find.text(
        'Japanese is your default language for translations and summaries.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(list.contains('ja'), isTrue);
    await tester.tap(find.byIcon(Symbols.delete).at(1));
    await tester.pumpAndSettle();
    expect(find.text('English cannot be removed'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(list.contains('en'), isTrue);
  });

  testWidgets('the editor puts back the default notes', (tester) async {
    final list = LanguageList(root)..put(shipped('dv').withNotes('Custom'));
    await tester.pumpWidget(
      MaterialApp(
        home: LanguageEditor(
          languages: list,
          lookup: LanguageLookup(
            catalog: Future.value(LanguageCatalog([])),
            askGemini: (_) => throw const LookupException('offline'),
          ),
          existing: list['dv'],
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('Reset to default'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Reset to default'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset to default'));
    await tester.pump();
    expect(find.text('Reset to default'), findsNothing);
    expect(find.text(shipped('dv').notes), findsOneWidget);
  });

  test('each language has a font, read from older files too', () {
    expect(
      [for (final l in defaultLanguages) l.font],
      [
        'Faruma',
        'Noto Sans JP',
        'Noto Sans KR',
        'Noto Sans Devanagari',
        'Noto Sans',
        'Noto Naskh Arabic',
      ],
    );
    expect(Language.unknown('fr').font, 'Noto Sans');
    const french = Language(code: 'fr', name: 'French', script: 'Latin');
    expect(hasCustomSettings(french), isFalse);
    expect(
      Language.fromJson({...french.toJson(), 'font': ''}).font,
      'Noto Sans',
    );
    final old = {'code': 'dv', 'name': 'Dhivehi', 'script': 'Thaana'};
    expect(Language.fromJson(old).font, 'Faruma');
    expect(
      Language.fromJson({...old, 'font': 'Noto Sans Thaana'}).font,
      'Noto Sans Thaana',
    );
    expect(
      hasCustomSettings(
        Language.fromJson({...shipped('dv').toJson(), 'font': 'Other'}),
      ),
      isTrue,
    );
  });

  test('fallback fonts start with the app font and follow the list', () {
    expect(fontsOf(defaultLanguages), [
      'Noto Sans',
      'Faruma',
      'Noto Sans JP',
      'Noto Sans KR',
      'Noto Sans Devanagari',
      'Noto Naskh Arabic',
    ]);
    expect(
      fontsOf([
        const Language(code: 'fr', name: 'French', script: 'Latin'),
        shipped('ar'),
      ]),
      ['Noto Sans', 'Noto Naskh Arabic'],
    );
  });

  test('defaults come from the shipped entry, or plain ones', () {
    final hebrew = const Language(
      code: 'he',
      name: 'Hebrew',
      script: 'Hebrew',
      rtl: true,
      textScale: 1.15,
      notes: 'Mine',
      splitLines: false,
      lineChars: 40,
    );
    expect(hasCustomSettings(hebrew), isTrue);
    final reset = withDefaults(hebrew);
    expect(
      (
        reset.name,
        reset.rtl,
        reset.textScale,
        reset.notes,
        reset.splitLines,
        reset.lineChars,
        reset.font,
      ),
      ('Hebrew', false, 1.0, '', true, 80, 'Noto Sans'),
    );
    expect(hasCustomSettings(reset), isFalse);
    expect(hasCustomSettings(shipped('ja')), isFalse);
    expect(
      hasCustomSettings(
        Language.fromJson({...shipped('ja').toJson(), 'lineChars': 40}),
      ),
      isTrue,
    );
  });

  testWidgets('the editor sets and checks the line length', (tester) async {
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
    final chars = find.widgetWithText(TextField, 'Characters per line');
    await tester.scrollUntilVisible(
      chars,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('30'), findsOneWidget);
    expect(find.text('Reset to default'), findsNothing);

    await tester.enterText(chars, '5');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Enter a number from 10 to 500'), findsOneWidget);

    await tester.enterText(chars, '42');
    await tester.pump();
    expect(find.text('Reset to default'), findsOneWidget);
    await tester.ensureVisible(find.text('Split long lines'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Split long lines'));
    await tester.pump();
    expect(chars, findsNothing);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect((saved!.splitLines, saved!.lineChars), (false, 42));
  });

  test('languages sort by name', () {
    final list = LanguageList(root);
    expect(list.sorted(['zz', 'ko', 'ar', 'en', 'hi', 'dv']), [
      'ar',
      'dv',
      'en',
      'hi',
      'ko',
      'zz',
    ]);
  });
}
