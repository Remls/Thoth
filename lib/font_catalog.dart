import 'dart:convert';

import 'package:flutter/services.dart';

/// A font family on Google Fonts.
class GoogleFont {
  const GoogleFont(this.family, this.scripts, this.bytes);

  factory GoogleFont.fromJson(Map<String, Object?> json) => GoogleFont(
    json['family'] as String,
    [for (final s in json['scripts'] as List) s as String],
    json['bytes'] as int,
  );

  final String family;

  /// The Google Fonts subsets it covers, such as `latin` or `thaana`.
  final List<String> scripts;

  /// The size of the files downloaded for it.
  final int bytes;
}

/// The Google Fonts families, from `assets/google_fonts.json`.
class FontCatalog {
  FontCatalog(List<GoogleFont> fonts)
    : _byFamily = {for (final f in fonts) f.family: f};

  factory FontCatalog.parse(String json) => FontCatalog([
    for (final e in jsonDecode(json) as List)
      GoogleFont.fromJson(e as Map<String, Object?>),
  ]);

  static Future<FontCatalog> load() async => FontCatalog.parse(
    await rootBundle.loadString('assets/google_fonts.json'),
  );

  final Map<String, GoogleFont> _byFamily;

  GoogleFont? operator [](String family) => _byFamily[family];

  /// Every family, by name.
  Iterable<GoogleFont> get all => _byFamily.values;

  /// The families that cover [script], a language's script name, by name.
  /// None when the script has no Google Fonts subset.
  List<GoogleFont> forScript(String script) {
    final subset = subsetOf(script);
    return [
      for (final f in _byFamily.values)
        if (f.scripts.contains(subset)) f,
    ];
  }
}

/// The bundled fonts other than the app's font, and the scripts they cover.
const bundledScriptFonts = {
  'Faruma': ['thaana'],
};

const _subsets = {
  'bangla': 'bengali',
  'hangul': 'korean',
  'hanifi': 'hanifi-rohingya',
  'n’ko': 'nko',
  'odia': 'oriya',
  'simplified-chinese-characters': 'chinese-simplified',
  'traditional-chinese-characters': 'chinese-traditional',
  'unified-canadian-aboriginal-syllabics': 'canadian-aboriginal',
};

/// The Google Fonts subset for a script name, such as `thaana` for
/// "Thaana" and `japanese` for "Japanese (kanji + hiragana/katakana)".
String subsetOf(String script) {
  final name = script
      .replaceAll(RegExp(r'\s*\(.*\)'), '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '-');
  return _subsets[name] ?? name;
}
