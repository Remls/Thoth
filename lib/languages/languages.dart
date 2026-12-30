import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../ui/theme.dart';

class Language {
  const Language({
    required this.code,
    required this.name,
    required this.script,
    this.rtl = false,
    this.textScale = 1.0,
    this.notes = '',
    this.splitLines = true,
    this.lineChars = defaultLineChars,
    this.font = appFontFamily,
  });

  /// A recording whose language code is missing from the list.
  Language.unknown(this.code)
    : name = 'Unknown language ($code)',
      script = '',
      rtl = false,
      textScale = 1.0,
      notes = '',
      splitLines = true,
      lineChars = lineCharsFor(code),
      font = appFontFamily;

  factory Language.fromJson(Map<String, Object?> json) {
    return Language(
      code: json['code'] as String,
      name: json['name'] as String,
      script: json['script'] as String,
      rtl: json['rtl'] as bool? ?? false,
      textScale: (json['textScale'] as num?)?.toDouble() ?? 1.0,
      notes: json['notes'] as String? ?? '',
      splitLines: json['splitLines'] as bool? ?? true,
      lineChars: switch (json['lineChars']) {
        final int chars when chars > 0 => chars,
        _ => lineCharsFor(json['code'] as String),
      },
      font: switch (json['font']) {
        final String font when font.isNotEmpty => font,
        _ => fontFor(json['code'] as String),
      },
    );
  }

  final String code;
  final String name;
  final String script;
  final bool rtl;

  /// Size multiplier for transcript text in this language's script.
  final double textScale;

  /// Points for the transcription prompt, one per line.
  final String notes;

  /// Whether subtitles cut lines longer than [lineChars].
  final bool splitLines;

  /// The most characters a subtitle line holds before it is cut, not
  /// counting combining marks.
  final int lineChars;

  /// The font family for text in this language.
  final String font;

  /// The line length subtitles are cut at, or null when they are not cut.
  int? get splitAt => splitLines ? lineChars : null;

  /// This language with [notes] in place of its own.
  Language withNotes(String notes) => Language(
    code: code,
    name: name,
    script: script,
    rtl: rtl,
    textScale: textScale,
    notes: notes,
    splitLines: splitLines,
    lineChars: lineChars,
    font: font,
  );

  Map<String, Object?> toJson() => {
    'code': code,
    'name': name,
    'script': script,
    'rtl': rtl,
    'textScale': textScale,
    'notes': notes,
    'splitLines': splitLines,
    'lineChars': lineChars,
    'font': font,
  };
}

/// The line length subtitles are cut at by default.
const defaultLineChars = 80;

/// The shortest line length a language can cut subtitles at.
const minLineChars = 10;

/// The longest line length a language can cut subtitles at.
const maxLineChars = 500;

/// The line length subtitles in [code] are cut at by default: 30 for
/// Chinese, Japanese and Korean, [defaultLineChars] for the rest.
int lineCharsFor(String code) =>
    const {'ja', 'ko', 'zh'}.contains(code) ? 30 : defaultLineChars;

/// The font [code] ships with, or the app's font.
String fontFor(String code) =>
    defaultLanguages.where((l) => l.code == code).firstOrNull?.font ??
    appFontFamily;

const defaultLang = 'dv';

/// The default language for translations and summaries.
const englishLang = 'en';

/// The language list's file name at the library root.
const languageListFile = '.languages.json';

/// Codes that cannot be removed from the list.
const fixedLangs = {'dv', 'en'};

/// Orders languages by name.
int compareLanguages(Language a, Language b) =>
    a.name.toLowerCase().compareTo(b.name.toLowerCase());

/// [all] in the order of [compareLanguages], with the languages in
/// [pinned] ahead of the rest.
List<Language> sortedLanguages(
  Iterable<Language> all, {
  Set<String> pinned = const {},
}) => [...all]
  ..sort((a, b) {
    final first =
        (pinned.contains(a.code) ? 0 : 1) - (pinned.contains(b.code) ? 0 : 1);
    return first != 0 ? first : compareLanguages(a, b);
  });

/// Why [language] cannot be removed from the list, a sentence a reason,
/// when [transcribeLang] and [translateLang] are the default languages for
/// transcripts and for translations. Empty when it can be.
List<String> lockReasons(
  Language language, {
  required String transcribeLang,
  required String translateLang,
}) => [
  if (language.code == englishLang)
    'English translations and summaries are stored differently from other '
        'languages.',
  if (language.code == defaultLang)
    '${language.name} is the default language for Thoth.',
  if (language.code == transcribeLang)
    '${language.name} is your default language for transcripts.',
  if (language.code == translateLang)
    '${language.name} is your default language for translations and '
        'summaries.',
];

final _codePattern = RegExp(r'^[a-z]{2,}$');

bool isValidLangCode(String code) => _codePattern.hasMatch(code);

final _rtlLetter = RegExp(
  r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF\u{10800}-\u{10FFF}\u{1E800}-\u{1EFFF}]',
  unicode: true,
);
final _letter = RegExp(r'\p{L}', unicode: true);

/// Whether [text] reads right to left in a view whose direction is [rtl]. A
/// line keeps the view's direction unless it has no letters in that
/// direction and some in the other.
bool lineIsRtl(String text, {required bool rtl}) {
  final hasRtl = _rtlLetter.hasMatch(text);
  final hasLtr = _letter.hasMatch(text.replaceAll(_rtlLetter, ''));
  return rtl ? hasRtl || !hasLtr : hasRtl && !hasLtr;
}

const defaultLanguages = [
  Language(
    code: 'dv',
    name: 'Dhivehi',
    script: 'Thaana',
    rtl: true,
    textScale: 1.15,
    font: 'Faruma',
    notes:
        'This audio is in DHIVEHI (also called Maldivian, ISO code: dv), the '
        'language of the Maldives. It is NOT Sinhala (Sri Lankan).\n'
        'Dhivehi uses the Thaana script (e.g. ދިވެހި, އަޅުގަނޑު, ވަރަށް, '
        'ހުރިހާ). Thaana letters look like ހ ށ ނ ރ ބ ޅ ކ އ ވ މ ފ ދ ތ ލ ގ ޏ ސ ޑ '
        'ޒ ޓ ޔ ޕ ޖ ޗ ޘ ޙ ޚ ޛ ޜ ޝ ޞ ޟ ޠ ޡ ޢ ޣ ޤ ޥ.\n'
        'Do NOT output Sinhala script (e.g. ක ග ට ද න ම ය ර ල ව ස හ ඈ ඉ උ එ ඔ '
        '— these are WRONG). If you produce Sinhala characters anywhere, you '
        'have made an error.\n'
        'Write each sentence in the register it was spoken in: formal speech '
        'as formal, colloquial speech as colloquial, with the same endings and '
        'forms the speaker used.',
  ),
  Language(
    code: 'ja',
    name: 'Japanese',
    script: 'Japanese (kanji + hiragana/katakana)',
    lineChars: 30,
    font: 'Noto Sans JP',
  ),
  Language(
    code: 'ko',
    name: 'Korean',
    script: 'Hangul',
    lineChars: 30,
    font: 'Noto Sans KR',
  ),
  Language(
    code: 'hi',
    name: 'Hindi',
    script: 'Devanagari',
    font: 'Noto Sans Devanagari',
  ),
  Language(code: 'en', name: 'English', script: 'Latin', font: 'Noto Sans'),
  Language(
    code: 'ar',
    name: 'Arabic',
    script: 'Arabic',
    rtl: true,
    font: 'Noto Naskh Arabic',
  ),
];

/// [language] with the direction, text size, notes, subtitle line settings
/// and font its code ships with. A language the app does not ship gets left
/// to right, normal size, no notes, [lineCharsFor] its code and the app's
/// font.
Language withDefaults(Language language) {
  final shipped = defaultLanguages
      .where((l) => l.code == language.code)
      .firstOrNull;
  return Language(
    code: language.code,
    name: language.name,
    script: language.script,
    rtl: shipped?.rtl ?? false,
    textScale: shipped?.textScale ?? 1.0,
    notes: shipped?.notes ?? '',
    splitLines: shipped?.splitLines ?? true,
    lineChars: shipped?.lineChars ?? lineCharsFor(language.code),
    font: fontFor(language.code),
  );
}

/// Whether [language] differs from [withDefaults] in anything but its name
/// and script.
bool hasCustomSettings(Language language) {
  final d = withDefaults(language);
  return language.rtl != d.rtl ||
      language.textScale != d.textScale ||
      language.notes.trim() != d.notes.trim() ||
      language.splitLines != d.splitLines ||
      language.lineChars != d.lineChars ||
      language.font != d.font;
}

/// The languages recordings can be transcribed in, kept in a file at the
/// library root. Holds [defaultLanguages] until first changed.
class LanguageList extends ChangeNotifier {
  LanguageList(Directory root)
    : _file = File(p.join(root.path, languageListFile)) {
    final raw = _file.existsSync() ? _file.readAsStringSync() : null;
    final read = raw == null ? null : _parse(raw);
    _all = read ?? List.of(defaultLanguages);
    if (read != null && _lacksSplitFields(raw!)) _save();
  }

  final File _file;
  late List<Language> _all;

  List<Language> get all => List.unmodifiable(_all);

  Language? operator [](String code) {
    for (final l in _all) {
      if (l.code == code) return l;
    }
    return null;
  }

  bool contains(String code) => this[code] != null;

  /// [codes] in the order of [compareLanguages].
  List<String> sorted(Iterable<String> codes) =>
      [...codes]..sort((a, b) => compareLanguages(resolve(a), resolve(b)));

  /// The entry for [code], or [Language.unknown] when it is not in the list.
  Language resolve(String code) => this[code] ?? Language.unknown(code);

  /// Adds [language], or replaces the entry with its code.
  void put(Language language) {
    final i = _all.indexWhere((l) => l.code == language.code);
    if (i < 0) {
      _all.add(language);
    } else {
      _all[i] = language;
    }
    _save();
  }

  void remove(String code) {
    if (fixedLangs.contains(code)) return;
    _all.removeWhere((l) => l.code == code);
    _save();
  }

  /// The entries for [codes] that the list has, as the JSON of a list file.
  String jsonFor(Iterable<String> codes) {
    final wanted = codes.toSet();
    return _encode([
      for (final l in _all)
        if (wanted.contains(l.code)) l,
    ]);
  }

  /// Adds the entries of the list file [json] that this list lacks. A list
  /// that has never been changed takes every incoming entry instead. Returns
  /// how many entries were added or replaced.
  int merge(String json) {
    final incoming = _parse(json, addFixed: false);
    if (incoming == null || incoming.isEmpty) return 0;
    final fresh = !_file.existsSync();
    var changed = 0;
    for (final l in incoming) {
      final i = _all.indexWhere((e) => e.code == l.code);
      if (i < 0) {
        _all.add(l);
        changed++;
      } else if (fresh) {
        _all[i] = l;
        changed++;
      }
    }
    if (changed > 0) _save();
    return changed;
  }

  /// Whether an entry of the list file [json] was saved before languages
  /// had subtitle line settings.
  static bool _lacksSplitFields(String json) {
    try {
      final data = jsonDecode(json);
      return data is List &&
          data.any(
            (e) =>
                e is Map &&
                (!e.containsKey('splitLines') || !e.containsKey('lineChars')),
          );
    } on Object {
      return false;
    }
  }

  static String _encode(List<Language> list) =>
      const JsonEncoder.withIndent('  ')
          .convert([for (final l in list) l.toJson()]);

  List<Language>? _parse(String json, {bool addFixed = true}) {
    try {
      final data = jsonDecode(json);
      if (data is! List) return null;
      final list = [
        for (final e in data) Language.fromJson(e as Map<String, Object?>),
      ];
      for (final code in addFixed ? fixedLangs : const <String>{}) {
        if (!list.any((l) => l.code == code)) {
          list.add(defaultLanguages.firstWhere((l) => l.code == code));
        }
      }
      return list;
    } on Object {
      return null;
    }
  }

  void _save() {
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(_encode(_all));
    notifyListeners();
  }
}

/// The language a [LanguageDropdown] over [languages] without [exclude]
/// shows for [value]: [value] when it is one of the choices, else the
/// default language, else the first choice, or null when there are none.
String? pickerLanguage(
  LanguageList languages,
  String? value, {
  Set<String> exclude = const {},
}) {
  final shown = [
    for (final l in languages.all)
      if (!exclude.contains(l.code)) l.code,
  ];
  if (shown.contains(value)) return value;
  if (shown.contains(defaultLang)) return defaultLang;
  return shown.firstOrNull;
}
