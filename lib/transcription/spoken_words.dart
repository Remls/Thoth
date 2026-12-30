import 'dart:math';

import '../subtitles/srt.dart';

/// A word, or a character of one, heard from [start] to [end] seconds.
class SpokenWord {
  const SpokenWord(this.text, this.start, this.end, {this.joined = false});

  final String text;
  final double start;
  final double end;

  /// Whether it follows the word before it without a space.
  final bool joined;
}

/// The text of [words].
String textOf(Iterable<SpokenWord> words) {
  final out = StringBuffer();
  for (final word in words) {
    if (out.isNotEmpty && !word.joined) out.write(' ');
    out.write(word.text);
  }
  return out.toString();
}

/// The silence, in seconds, that ends a subtitle.
const _pause = 1.0;

/// The silence, in seconds, that sets a short sentence apart from the next.
const _shortPause = 0.5;

/// The shortest time, in seconds, a subtitle shows for when nothing follows
/// it sooner.
const _shortest = 1.0;

final _sentenceEnd = RegExp(r'[.!?。！？؟۔।።։။]["”’)」』]*$');

final _onlyMarks = RegExp(r'^[.!?。！？؟۔।።։။]+$');

/// [words] with each sentence mark heard on its own put on the word before
/// it, or left out when that one ends a sentence already.
List<SpokenWord> _withMarksJoined(List<SpokenWord> words) {
  final out = <SpokenWord>[];
  for (final word in words) {
    if (!_onlyMarks.hasMatch(word.text)) {
      out.add(word);
    } else if (out.isNotEmpty && !_sentenceEnd.hasMatch(out.last.text)) {
      out.add(SpokenWord(word.text, word.start, word.end, joined: true));
    }
  }
  return out;
}

/// Subtitles for [heard]: one a sentence, or one a stretch between pauses,
/// cut where longer than [maxChars]. A very short sentence shares a subtitle
/// with the one said right after it.
List<Cue> cuesOf(List<SpokenWord> heard, {required int maxChars}) {
  final words = _withMarksJoined(heard);
  final cues = <Cue>[];
  var from = 0;
  for (var i = 0; i < words.length; i++) {
    final last = i == words.length - 1;
    if (!last) {
      final gap = words[i + 1].start - words[i].end;
      final ended =
          _sentenceEnd.hasMatch(words[i].text) &&
          (gap >= _shortPause ||
              textLength(textOf(words.sublist(from, i + 1))) >= maxChars / 4);
      if (gap < _pause && !ended) continue;
    }
    cues.addAll(_cut(words.sublist(from, i + 1), maxChars));
    from = i + 1;
  }
  for (final (i, cue) in cues.indexed) {
    final next = i + 1 < cues.length ? cues[i + 1].start : double.infinity;
    cue.end = max(cue.end, min(cue.start + _shortest, next));
  }
  return cues;
}

/// [words] as subtitles of at most [maxChars] characters where possible.
List<Cue> _cut(List<SpokenWord> words, int maxChars) {
  final text = textOf(words);
  final wordAt = <int>[];
  for (final (i, word) in words.indexed) {
    if (i > 0 && !word.joined) wordAt.add(i);
    wordAt.addAll(List.filled(word.text.length, i));
  }
  final cues = <Cue>[];
  var offset = 0;
  for (final piece in splitText(text, maxChars)) {
    final start = text.indexOf(piece, offset);
    offset = start + piece.length;
    cues.add(
      Cue(words[wordAt[start]].start, words[wordAt[offset - 1]].end, [
        CueItem(null, piece),
      ]),
    );
  }
  return cues;
}
