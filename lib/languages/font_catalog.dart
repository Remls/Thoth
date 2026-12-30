import 'dart:convert';

import 'package:flutter/services.dart';

class GoogleFont {
  const GoogleFont(this.family, this.scripts, this.bytes);

  factory GoogleFont.fromJson(Map<String, Object?> json) => GoogleFont(
    json['family'] as String,
    [for (final s in json['scripts'] as List) s as String],
    json['bytes'] as int,
  );

  final String family;

  /// Google Fonts subsets, such as `latin` or `thaana`.
  final List<String> scripts;

  final int bytes;
}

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

  Iterable<GoogleFont> get all => _byFamily.values;

  /// The families that cover [script], by name.
  List<GoogleFont> forScript(String script) {
    final subset = subsetOf(script);
    return [
      for (final f in _byFamily.values)
        if (f.scripts.contains(subset)) f,
    ];
  }
}

/// The bundled fonts besides the app's font, and their scripts.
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

/// The Google Fonts subset for [script], such as `thaana` for "Thaana".
String subsetOf(String script) {
  final name = script
      .replaceAll(RegExp(r'\s*\(.*\)'), '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '-');
  return _subsets[name] ?? name;
}
