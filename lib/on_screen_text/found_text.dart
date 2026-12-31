import 'dart:convert';
import 'dart:math';

import '../subtitles/srt.dart';
import 'screen_text.dart';
import 'text_tracker.dart';

/// The texts in a model's [reply] with JSON like `screenTextPrompt` asks for,
/// by their numbers from 1 to [count]. Empty for pictures without text. Null
/// when [reply] is not the JSON asked for.
Map<int, String>? parseScreenTexts(String reply, int count) {
  final text = stripCodeFence(reply);
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end < start) return null;
  final Object? json;
  try {
    json = jsonDecode(text.substring(start, end + 1));
  } on FormatException {
    return null;
  }
  if (json is! Map || json['texts'] is! List) return null;
  return {
    for (final entry in json['texts'] as List)
      if (entry case {'number': final Object number, 'text': final String text})
        if (int.tryParse('$number') case final n? when n >= 1 && n <= count)
          n: text.trim(),
  };
}

/// The longest gap between two finds of the same text that are one text, in
/// seconds.
const joinGap = 2.0;

/// [texts], ordered by start, with finds of the same text joined when they
/// follow each other closely. The place is that of the longest find.
List<ScreenText> joinSameText(List<ScreenText> texts) {
  final out = <ScreenText>[];
  final longest = <double>[];
  for (final text in texts) {
    final length = text.end - text.start;
    final letters = _letters(text.text);
    final same = out.lastIndexWhere(
      (o) =>
          text.start - o.end <= joinGap &&
          (o.text == text.text ||
              letters.isNotEmpty && _letters(o.text) == letters),
    );
    if (same < 0) {
      out.add(text);
      longest.add(length);
      continue;
    }
    final before = out[same];
    out[same] = ScreenText(
      id: before.id,
      start: before.start,
      end: max(before.end, text.end),
      text: before.text,
      box: length > longest[same] ? text.box : before.box,
    );
    longest[same] = max(longest[same], length);
  }
  return out;
}

/// [texts] without those that [stored] already has at the same time.
List<ScreenText> withoutStored(
  List<ScreenText> texts,
  List<ScreenText> stored,
) => [
  for (final text in texts)
    if (!stored.any(
      (s) =>
          s.start <= text.end &&
          s.end >= text.start &&
          (s.text == text.text || _letters(s.text) == _letters(text.text)),
    ))
      text,
];

/// The shortest video that text can be shown for most of, in seconds.
const _longEnough = 60;

/// How often text comes back at least to count as lasting from [_returnShare].
const _returns = 5;

/// The share of a video that text that keeps coming back can show for.
const _returnShare = 0.3;

/// The share of a line that is left at least when parts of it are covered.
const _uncovered = 0.5;

/// The fewest letters that show that a line is part of another one.
const _enoughOfLine = 4;

/// [texts] without the lines that show for most of a video of [length]
/// seconds, such as a banner, going by all the times they show. A text whose
/// translations have other lines than it stays whole unless all of it goes.
List<ScreenText> withoutLasting(List<ScreenText> texts, double length) {
  final shown = <String, List<(double, double)>>{};
  final covered = <(List<String>, (double, double))>[];
  for (final text in texts) {
    for (final line in {...text.text.split('\n')}) {
      final parts = _partsOf(line);
      if (parts.isEmpty) continue;
      final time = (text.start, text.end);
      if (line.contains(_coveredMark)) {
        covered.add((parts, time));
      } else {
        (shown[parts.single] ??= []).add(time);
      }
    }
  }
  final lasting = {
    for (final MapEntry(key: line, value: times) in shown.entries)
      if ([
            ...times,
            for (final (parts, time) in covered)
              if (_isMostOf(parts, line)) time,
          ]
          case final all when isLasting(all, length))
        line,
  };
  if (lasting.isEmpty) return texts;
  return [for (final text in texts) ?_without(lasting, text)];
}

/// [text] without its [lasting] lines, or null when nothing else is left.
ScreenText? _without(Set<String> lasting, ScreenText text) {
  final lines = text.text.split('\n');
  bool isLasting(String line) {
    final parts = _partsOf(line);
    return line.contains(_coveredMark)
        ? lasting.any((whole) => _isMostOf(parts, whole))
        : lasting.contains(parts.join());
  }

  bool isPartOfLasting(String line) {
    final letters = _letters(line);
    return (line.contains(_coveredMark) || _weight(letters) >= _enoughOfLine) &&
        lasting.any(
          (whole) => _editsWithin(letters, whole) <= letters.length * _differs,
        );
  }

  if (!lines.any(isLasting)) return text;
  final kept = {
    for (final (i, line) in lines.indexed)
      if (_letters(line).isNotEmpty &&
          !isLasting(line) &&
          !isPartOfLasting(line))
        i,
  };
  if (kept.isEmpty) return null;
  String cut(String of) => [
    for (final (i, line) in of.split('\n').indexed)
      if (kept.contains(i)) line,
  ].join('\n');
  final translations = text.translations;
  if (translations.values.any((t) => t.split('\n').length != lines.length)) {
    return text;
  }
  return text.copyWith(
    text: cut(text.text),
    translations: translations.map((lang, t) => MapEntry(lang, cut(t))),
  );
}

/// What stands for letters that are covered.
const _coveredMark = '…';

/// The letters of [line] between its covered parts.
List<String> _partsOf(String line) => [
  for (final part in line.split(_coveredMark))
    if (_letters(part) case final letters when letters.isNotEmpty) letters,
];

/// Whether [parts] are in [line] in this order and are enough of it.
bool _isMostOf(List<String> parts, String line) {
  var from = 0;
  for (final part in parts) {
    final at = line.indexOf(part, from);
    if (at < 0) return false;
    from = at + part.length;
  }
  return parts.join().length >= line.length * _uncovered;
}

/// Whether text that shows at [times] shows for much of a video of [length]
/// seconds.
bool isLasting(List<(double, double)> times, double length) {
  if (length <= _longEnough) return false;
  final share = _lengthOf([...times]) / length;
  return share > mostOfVideo ||
      times.length >= _returns && share > _returnShare;
}

/// How long [times] are together, in seconds, where they overlap only once.
double _lengthOf(List<(double, double)> times) {
  var length = 0.0;
  var until = double.negativeInfinity;
  for (final (start, end) in times..sort((a, b) => a.$1.compareTo(b.$1))) {
    length += max(0, end - max(start, until));
    until = max(until, end);
  }
  return length;
}

/// How far speech can be from the text that repeats it, in seconds.
const _speechNear = 2.0;

/// The share of letters that can differ between a text and what it repeats.
const _differs = 0.25;

/// The fewest letters that show on their own that text repeats speech.
const _enoughLetters = 12;

/// The share of a spoken line that a text repeating it has at least.
const _wholeLine = 0.8;

/// The share of the speech that the subtitles in a picture repeat at least.
const _subtitledSpeech = 0.5;

/// [texts] without those that repeat the speech in [cues], such as subtitles
/// that are part of the picture. In a video without such subtitles only texts
/// that repeat whole lines go, and a name that is also spoken stays.
List<ScreenText> withoutSpeech(List<ScreenText> texts, List<Cue> cues) {
  if (cues.isEmpty) return texts;
  final spoken = {
    for (final text in texts)
      if (_isSpoken(text, cues)) text,
  };
  final long = [
    for (final text in texts)
      if (_weight(_letters(text.text)) >= _enoughLetters) text,
  ];
  final repeats = [...long.where(spoken.contains)];
  final subtitled =
      repeats.length >= 2 &&
      repeats.length * 2 > long.length &&
      _coversSpeech(repeats, cues);
  final gone = subtitled
      ? spoken
      : repeats.where((text) => _isWholeLine(text, cues)).toSet();
  return [
    for (final text in texts)
      if (!gone.contains(text)) text,
  ];
}

String _lettersOf(Cue cue) =>
    [for (final item in cue.items) _letters(item.text)].join();

/// Whether [texts] have much of what is said while they show.
bool _coversSpeech(List<ScreenText> texts, List<Cue> cues) {
  var said = 0;
  for (final cue in cues) {
    if (texts.any((text) => text.start < cue.end && text.end > cue.start)) {
      said += _lettersOf(cue).length;
    }
  }
  final shown = texts.fold(0, (sum, text) => sum + _letters(text.text).length);
  return shown >= said * _subtitledSpeech;
}

/// Whether [text] has nearly all of one or more lines in a row, and shows only
/// around the time they are said.
bool _isWholeLine(ScreenText text, List<Cue> cues) {
  final letters = _letters(text.text);
  final longest = letters.length / _wholeLine;
  for (final (first, cue) in cues.indexed) {
    if (cue.start > text.start + _speechNear) break;
    if (cue.end < text.start - _speechNear) continue;
    var said = '';
    for (final line in cues.skip(first)) {
      said += _lettersOf(line);
      if (said.length > longest) break;
      if (line.end + _speechNear >= text.end &&
          _editsWithin(letters, said) <= letters.length * _differs) {
        return true;
      }
    }
  }
  return false;
}

bool _isSpoken(ScreenText text, List<Cue> cues) {
  final letters = _letters(text.text);
  if (letters.isEmpty) return false;
  final speech = StringBuffer();
  for (final cue in cues) {
    if (cue.end < text.start - _speechNear) continue;
    if (cue.start > text.end + _speechNear) continue;
    speech.write(_lettersOf(cue));
  }
  return _editsWithin(letters, speech.toString()) <= letters.length * _differs;
}

/// The fewest edits that turn [text] into some part of [longer].
int _editsWithin(String text, String longer) {
  final from = text.runes.toList();
  final to = longer.runes.toList();
  var row = List.filled(to.length + 1, 0);
  for (var i = 1; i <= from.length; i++) {
    final next = List.filled(to.length + 1, i);
    for (var j = 1; j <= to.length; j++) {
      next[j] = min(
        row[j - 1] + (from[i - 1] == to[j - 1] ? 0 : 1),
        min(row[j], next[j - 1]) + 1,
      );
    }
    row = next;
  }
  return row.reduce(min);
}

final _notLetter = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);
final _wide = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]');

/// [text] in lower case, without spaces and punctuation.
String _letters(String text) => text.toLowerCase().replaceAll(_notLetter, '');

/// The length of [letters], where one of Chinese, Japanese or Korean counts as
/// two.
int _weight(String letters) =>
    letters.length + _wide.allMatches(letters).length;
