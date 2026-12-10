import 'package:material_ui/material_ui.dart';

import 'languages.dart';
import 'theme.dart';

final _letter = RegExp(r'\p{L}', unicode: true);
final _latin = RegExp(r'\p{Script=Latin}', unicode: true);

/// The stretches of [text] written in Latin letters, as start and end
/// offsets. Spaces, digits, marks and punctuation belong to the letters
/// before them, or to the first letter when they start the text.
List<(int, int)> latinRuns(String text) {
  final runs = <(int, int)>[];
  bool? latin;
  var start = 0;
  var i = 0;
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    if (_letter.hasMatch(char)) {
      final isLatin = _latin.hasMatch(char);
      if (latin == null) {
        latin = isLatin;
      } else if (isLatin != latin) {
        if (latin) runs.add((start, i));
        start = i;
        latin = isLatin;
      }
    }
    i += char.length;
  }
  if (latin == true) runs.add((start, text.length));
  return runs;
}

/// Whether text in [language] draws its Latin stretches in the app's font
/// rather than its own.
bool splitsLatin(Language? language) =>
    language != null &&
    language.font.isNotEmpty &&
    language.font != appFontFamily;

/// The Latin stretches of [text] in [language], or none when the language
/// keeps one font throughout.
List<(int, int)> latinRunsIn(String text, Language? language) =>
    splitsLatin(language) ? latinRuns(text) : const [];

const _latinStyle = TextStyle(fontFamily: appFontFamily);

/// [text], which starts at [offset] in its line, in [style], with the parts
/// inside [runs] (offsets into the line) in the app's font.
InlineSpan runSpan(
  String text,
  int offset,
  List<(int, int)> runs, {
  TextStyle? style,
}) {
  final end = offset + text.length;
  final children = <InlineSpan>[];
  var at = offset;
  for (final (start, stop) in runs) {
    final a = start.clamp(offset, end);
    final b = stop.clamp(offset, end);
    if (b <= a) continue;
    if (a > at) {
      children.add(TextSpan(text: text.substring(at - offset, a - offset)));
    }
    children.add(
      TextSpan(
        text: text.substring(a - offset, b - offset),
        style: _latinStyle,
      ),
    );
    at = b;
  }
  if (children.isEmpty) return TextSpan(text: text, style: style);
  if (at < end) children.add(TextSpan(text: text.substring(at - offset)));
  return TextSpan(style: style, children: children);
}

/// [text] in [language]'s font and [style], with its Latin stretches in the
/// app's font.
InlineSpan languageSpan(String text, Language? language, {TextStyle? style}) {
  final base = (style ?? const TextStyle()).merge(fontOf(language));
  return runSpan(text, 0, latinRunsIn(text, language), style: base);
}
