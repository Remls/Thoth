import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/languages/font_catalog.dart';
import 'package:thoth/languages/font_store.dart';
import 'package:thoth/languages/languages.dart';

void main() {
  final catalog = FontCatalog.parse(
    File('assets/google_fonts.json').readAsStringSync(),
  );

  test('script names map to Google Fonts subsets', () {
    expect(subsetOf('Thaana'), 'thaana');
    expect(subsetOf('Japanese (kanji + hiragana/katakana)'), 'japanese');
    expect(subsetOf('Hangul'), 'korean');
    expect(subsetOf('Simplified Chinese characters'), 'chinese-simplified');
    expect(subsetOf('Canadian Aboriginal'), 'canadian-aboriginal');
  });

  test('each shipped font that is not bundled covers its language', () {
    for (final language in defaultLanguages) {
      if (bundledFonts.contains(language.font)) continue;
      final font = catalog[language.font];
      expect(font, isNotNull, reason: language.font);
      expect(
        catalog.forScript(language.script),
        contains(font),
        reason: language.code,
      );
      expect(font!.bytes, greaterThan(0));
    }
  });

  test('fonts are listed for a script', () {
    expect(
      [for (final f in catalog.forScript('Thaana')) f.family],
      ['Noto Sans Thaana'],
    );
    expect(catalog.forScript('Hangul').length, greaterThan(10));
    expect(catalog.forScript('Klingon'), isEmpty);
  });

  test('every script in the language table has fonts', () {
    final scripts = {
      for (final e in jsonDecode(
        File('assets/languages.json').readAsStringSync(),
      ) as List)
        (e as Map)['script'] as String,
    };
    final missing = [
      for (final s in scripts)
        if (catalog.forScript(s).isEmpty) s,
    ];
    expect(missing, isEmpty);
  });
}
