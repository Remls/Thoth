import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../library/library.dart';

/// A place in the picture, in fractions of its width and height.
typedef ScreenBox = ({double left, double top, double width, double height});

/// Text shown in a video from [start] to [end] seconds.
class ScreenText {
  const ScreenText({
    required this.id,
    required this.start,
    required this.end,
    required this.text,
    this.box,
    this.translations = const {},
    this.added = false,
  });

  /// Null when [json] lacks an id, times in order, or text.
  static ScreenText? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final start = json['start'];
    final end = json['end'];
    final text = json['text'];
    if (id is! String || start is! num || end is! num || text is! String) {
      return null;
    }
    if (end < start || text.trim().isEmpty) return null;
    return ScreenText(
      id: id,
      start: start.toDouble(),
      end: end.toDouble(),
      text: text.trim(),
      box: switch (json['box']) {
        [num left, num top, num width, num height] => (
          left: left.toDouble(),
          top: top.toDouble(),
          width: width.toDouble(),
          height: height.toDouble(),
        ),
        _ => null,
      },
      translations: switch (json['translations']) {
        final Map<String, Object?> stored => {
          for (final MapEntry(:key, :value) in stored.entries)
            if (value is String && value.trim().isNotEmpty) key: value.trim(),
        },
        _ => const {},
      },
      added: json['added'] == true,
    );
  }

  final String id;
  final double start;
  final double end;

  /// As it is written on screen.
  final String text;

  /// Null when it is not known.
  final ScreenBox? box;

  /// By language code.
  final Map<String, String> translations;

  /// Whether the user added it, from a frame or by typing it.
  final bool added;

  ScreenText copyWith({
    String? id,
    double? start,
    double? end,
    String? text,
    Map<String, String>? translations,
    bool? added,
  }) => ScreenText(
    id: id ?? this.id,
    start: start ?? this.start,
    end: end ?? this.end,
    text: text ?? this.text,
    box: box,
    translations: translations ?? this.translations,
    added: added ?? this.added,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'start': rounded(start, 100),
    'end': rounded(end, 100),
    'text': text,
    if (box case final b?)
      'box': [
        for (final side in [b.left, b.top, b.width, b.height])
          rounded(side, 1000),
      ],
    if (translations.isNotEmpty) 'translations': translations,
    if (added) 'added': true,
  };
}

/// [value] to the nearest of [parts] steps in one.
num rounded(double value, int parts) {
  final r = (value * parts).round() / parts;
  return r == r.roundToDouble() ? r.round() : r;
}

/// The on-screen text stored for [recording], ordered by start. Empty when
/// there is none or it cannot be read.
List<ScreenText> readScreenTexts(Library library, File recording) {
  final file = library.sidecarFile(recording, Sidecar.screenText);
  if (!file.existsSync()) return const [];
  try {
    final json = jsonDecode(file.readAsStringSync());
    final texts = json is Map ? json['texts'] : null;
    return _sorted([
      if (texts is List)
        for (final entry in texts) ?ScreenText.tryParse(entry),
    ]);
  } on FormatException {
    return const [];
  } on FileSystemException {
    return const [];
  }
}

/// [texts] cut to [start] to [end] seconds, timed from [start]. A null [end]
/// runs to the end. What is left for less than a tenth of a second is dropped.
List<ScreenText> screenTextsBetween(
  List<ScreenText> texts,
  double start,
  double? end,
) => [
  for (final text in texts)
    if ((max(text.start, start), min(text.end, end ?? text.end))
        case (final from, final to) when to - from >= 0.1)
      text.copyWith(start: from - start, end: to - start),
];

/// [texts] as they are in [lang], without those not translated into it.
List<ScreenText> textsIn(List<ScreenText> texts, String lang) => [
  for (final text in texts)
    if (text.translations[lang] case final translated?)
      text.copyWith(text: translated),
];

/// The languages any of [texts] is translated into, English first.
List<String> textTranslationLangs(List<ScreenText> texts) =>
    englishFirst({for (final text in texts) ...text.translations.keys});

/// Stores [translated], from ids to translations into [lang], for the texts
/// that still read as they do in [asked].
void saveTextTranslations(
  Library library,
  File recording,
  String lang,
  List<ScreenText> asked,
  Map<String, String> translated,
) {
  if (translated.isEmpty) return;
  final before = {for (final text in asked) text.id: text.text};
  writeScreenTexts(library, recording, [
    for (final text in readScreenTexts(library, recording))
      if (translated[text.id] case final translation?
          when before[text.id] == text.text)
        text.copyWith(translations: {...text.translations, lang: translation})
      else
        text,
  ]);
}

/// Removes the translations into [lang].
void deleteTextTranslations(Library library, File recording, String lang) {
  final texts = readScreenTexts(library, recording);
  if (!texts.any((text) => text.translations.containsKey(lang))) return;
  writeScreenTexts(library, recording, [
    for (final text in texts)
      text.copyWith(translations: {...text.translations}..remove(lang)),
  ]);
}

/// Without [texts], the file is removed.
void writeScreenTexts(Library library, File recording, List<ScreenText> texts) {
  final file = library.sidecarFile(recording, Sidecar.screenText);
  if (texts.isEmpty) {
    if (file.existsSync()) file.deleteSync();
    return;
  }
  file.parent.createSync(recursive: true);
  final json = {
    'version': 1,
    'texts': [for (final text in _sorted(texts)) text.toJson()],
  };
  File(p.join(file.parent.path, '.onscreen.tmp.json'))
    ..writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(json)}\n')
    ..renameSync(file.path);
}

List<ScreenText> _sorted(List<ScreenText> texts) => [...texts]
  ..sort((a, b) {
    final order = a.start.compareTo(b.start);
    return order != 0 ? order : a.end.compareTo(b.end);
  });
