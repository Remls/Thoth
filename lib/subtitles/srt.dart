import 'ruby.dart';

class CueItem {
  const CueItem(this.speaker, this.text);

  final String? speaker;
  final String text;
}

class Cue {
  Cue(this.start, this.end, this.items);

  final double start;
  double end;
  final List<CueItem> items;
}

final _parseTs = RegExp(r'^(\d+):(\d+):(\d+)[,.](\d+)$');
final _speakerLine = RegExp(r'^Speaker\s+(\d+)\s*:\s*(.*)$');
final _digitsOnly = RegExp(r'^\d+$');

double _tsToSeconds(String s) {
  final m = _parseTs.firstMatch(s);
  if (m == null) return 0;
  return int.parse(m[1]!) * 3600 +
      int.parse(m[2]!) * 60 +
      int.parse(m[3]!) +
      int.parse(m[4]!) / 1000;
}

/// Parses SRT text into cues. A cue whose end is not after its start gets its
/// end clamped to min(start + 5s, next cue's start).
List<Cue> parseSrt(String text) {
  final out = <Cue>[];
  for (final block in text.replaceAll('\r', '').split(RegExp(r'\n\s*\n+'))) {
    final lines = block
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final tsIdx = lines.indexWhere((l) => l.contains('-->'));
    if (tsIdx < 0) continue;
    final parts = lines[tsIdx].split('-->');
    if (parts.length != 2) continue;
    final items = <CueItem>[];
    for (final ln in lines.skip(tsIdx + 1)) {
      final m = _speakerLine.firstMatch(ln);
      items.add(m != null ? CueItem(m[1], m[2]!) : CueItem(null, ln));
    }
    out.add(
      Cue(_tsToSeconds(parts[0].trim()), _tsToSeconds(parts[1].trim()), items),
    );
  }
  for (var i = 0; i < out.length; i++) {
    if (out[i].end <= out[i].start) {
      var cand = out[i].start + 5;
      if (i + 1 < out.length && out[i + 1].start > out[i].start) {
        cand = cand < out[i + 1].start ? cand : out[i + 1].start;
      }
      out[i].end = cand;
    }
  }
  return out;
}

/// A line of a transcript: its cue and its place in the cue.
typedef LineRef = (int, int);

/// Every line of [cues], in reading order.
List<LineRef> allLines(List<Cue> cues) => [
  for (final (c, cue) in cues.indexed)
    for (var i = 0; i < cue.items.length; i++) (c, i),
];

/// Index of the shortest cue containing [t], or -1.
int activeCueIndex(List<Cue> cues, double t) {
  var idx = -1;
  var bestDur = double.infinity;
  for (var i = 0; i < cues.length; i++) {
    final c = cues[i];
    if (c.start <= t && t < c.end) {
      final dur = c.end - c.start;
      if (dur < bestDur) {
        bestDur = dur;
        idx = i;
      }
    }
  }
  return idx;
}

/// Formats seconds as m:ss, or h:mm:ss from one hour up.
String formatClock(double seconds) {
  if (!seconds.isFinite) return '';
  final total = seconds.floor();
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = (total % 60).toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$s';
  return '$m:$s';
}

String stripCodeFence(String text) {
  final t = text.trim();
  if (!t.startsWith('```')) return t;
  final lines = t.split('\n').sublist(1);
  if (lines.isNotEmpty && lines.last.trim().startsWith('```')) {
    lines.removeLast();
  }
  return lines.join('\n').trim();
}

final _tsFull = RegExp(r'^(\d{2}):(\d{2}):(\d{2}),(\d{3})$');
final _tsMsColon = RegExp(r'^(\d{2}):(\d{2}):(\d{3})$');
final _tsMsComma = RegExp(r'^(\d{2}):(\d{2}),(\d{3})$');
final _tsPair = RegExp(r'^(.+?)\s*-->\s*(.+?)\s*$', multiLine: true);

String _normalizeTs(String raw) {
  final ts = raw.trim();
  if (_tsFull.hasMatch(ts)) return ts;
  for (final pat in [_tsMsColon, _tsMsComma]) {
    final m = pat.firstMatch(ts);
    if (m != null) return '00:${m[1]}:${m[2]},${m[3]}';
  }
  return ts;
}

/// Rewrites MM:SS,mmm and MM:SS:mmm timestamps as HH:MM:SS,mmm.
String normalizeSrtTimestamps(String srt) {
  return srt.replaceAllMapped(
    _tsPair,
    (m) => '${_normalizeTs(m[1]!)} --> ${_normalizeTs(m[2]!)}',
  );
}

final _cueTs = RegExp(
  r'^(\d{2}):(\d{2}):(\d{2}),(\d{3})\s*-->\s*(\d{2}):(\d{2}):(\d{2}),(\d{3})\s*$',
  multiLine: true,
);

int _tsToMs(RegExpMatch m, int from) {
  return ((int.parse(m[from]!) * 60 + int.parse(m[from + 1]!)) * 60 +
              int.parse(m[from + 2]!)) *
          1000 +
      int.parse(m[from + 3]!);
}

/// [seconds] as an SRT timestamp.
String srtTime(double seconds) => _msToTs((seconds * 1000).round());

String _msToTs(int ms) {
  String pad(int v, int w) => v.toString().padLeft(w, '0');
  final h = ms ~/ 3600000;
  final m = (ms % 3600000) ~/ 60000;
  final s = (ms % 60000) ~/ 1000;
  return '${pad(h, 2)}:${pad(m, 2)}:${pad(s, 2)},${pad(ms % 1000, 3)}';
}

/// Rewrites cues whose end is not after their start, clamping the end to
/// min(start + 5s, next cue's start). Expects normalized timestamps.
String fixBackwardTimestamps(String srt) {
  final matches = _cueTs.allMatches(srt).toList();
  if (matches.isEmpty) return srt;
  final starts = [for (final m in matches) _tsToMs(m, 1)];
  final ends = [for (final m in matches) _tsToMs(m, 5)];
  for (var i = matches.length - 1; i >= 0; i--) {
    if (ends[i] > starts[i]) continue;
    var cand = starts[i] + 5000;
    if (i + 1 < starts.length && starts[i + 1] > starts[i]) {
      cand = cand < starts[i + 1] ? cand : starts[i + 1];
    }
    srt = srt.replaceRange(
      matches[i].start,
      matches[i].end,
      '${_msToTs(starts[i])} --> ${_msToTs(cand)}',
    );
  }
  return srt;
}

final _speakerInline = RegExp(r'Speaker\s+(\d+)\s*:\s*');

/// Splits a text line carrying several "Speaker N:" labels into one line per
/// speaker turn.
String splitInlineSpeakers(String srt) {
  final out = <String>[];
  for (final line in srt.split('\n')) {
    final s = line.trim();
    if (s.isEmpty || _digitsOnly.hasMatch(s) || s.contains('-->')) {
      out.add(line);
      continue;
    }
    final matches = _speakerInline.allMatches(line).toList();
    if (matches.length <= 1) {
      out.add(line);
      continue;
    }
    final prefix = line.substring(0, matches.first.start).trimRight();
    if (prefix.isNotEmpty) out.add(prefix);
    for (var i = 0; i < matches.length; i++) {
      final end = i + 1 < matches.length ? matches[i + 1].start : line.length;
      final seg = line.substring(matches[i].start, end).trimRight();
      if (seg.isNotEmpty) out.add(seg);
    }
  }
  return out.join('\n');
}

/// [srts] as one SRT, each part's cues shifted by its start in [starts],
/// in seconds, and all numbered from 1. Blocks without a timestamp line are
/// dropped. Expects normalized timestamps.
String joinSrtParts(List<String> srts, List<double> starts) {
  final blocks = <String>[];
  for (final (i, srt) in srts.indexed) {
    final offset = (starts[i] * 1000).round();
    for (final block in srt.replaceAll('\r', '').split(RegExp(r'\n\s*\n+'))) {
      final lines = block.trim().split('\n');
      final at = lines.indexWhere((l) => _cueTs.hasMatch(l.trim()));
      if (at < 0) continue;
      final m = _cueTs.firstMatch(lines[at].trim())!;
      blocks.add(
        [
          '${blocks.length + 1}',
          '${_msToTs(_tsToMs(m, 1) + offset)} --> '
              '${_msToTs(_tsToMs(m, 5) + offset)}',
          ...lines.skip(at + 1),
        ].join('\n'),
      );
    }
  }
  return blocks.join('\n\n');
}

/// [srt] with each text line of its cues passed through [change]. Lines left
/// empty are dropped.
String _mapText(String srt, String Function(String line) change) {
  final out = <String>[];
  var inText = false;
  for (final line in srt.split('\n')) {
    if (inText && line.trim().isNotEmpty) {
      final changed = change(line.trim());
      if (changed.isNotEmpty) out.add(changed);
      continue;
    }
    inText = line.contains('-->');
    out.add(line);
  }
  return out.join('\n');
}

final _soundOnly = RegExp(r'^\[[^\]]*\]$');

/// [srt], one part of a transcript, with every line given to the speaker who
/// spoke last in [before], the parts ahead of it, or to speaker 1. Lines that
/// only name a sound in square brackets stay as they are, and so does a part
/// that has any speaker labels.
String labelledPart(String srt, List<String> before) {
  Iterable<String> speakersIn(String part) => [
    for (final cue in parseSrt(part))
      for (final item in cue.items) ?item.speaker,
  ];
  if (speakersIn(srt).isNotEmpty) return srt;
  final last = before.expand(speakersIn).lastOrNull ?? '1';
  return _mapText(
    srt,
    (line) => _soundOnly.hasMatch(line) ? line : 'Speaker $last: $line',
  );
}

/// [srt] without speaker labels when one speaker has every line, else as it
/// is. Lines that only name a sound need no speaker.
String withoutLoneSpeaker(String srt) {
  final cues = parseSrt(srt);
  final speakers = {
    for (final cue in cues)
      for (final item in cue.items) ?item.speaker,
  };
  final allSpoken = cues.every(
    (cue) =>
        cue.items.any((item) => item.speaker != null) ||
        cue.items.every((item) => _soundOnly.hasMatch(item.text)),
  );
  if (speakers.length != 1 || !allSpoken) return srt;
  return _mapText(srt, (line) => _speakerLine.firstMatch(line)?[2] ?? line);
}

/// The longest lines each speaker has in [srts], at most [count] each and in
/// the order they were said, by speaker number. Longer lines are cut at
/// [length] characters.
Map<String, List<String>> speakerSamples(
  List<String> srts, {
  int count = 2,
  int length = 120,
}) {
  final said = <String, List<String>>{};
  for (final srt in srts) {
    for (final cue in parseSrt(srt)) {
      for (final item in cue.items) {
        final speaker = item.speaker;
        if (speaker == null || item.text.trim().isEmpty) continue;
        said.putIfAbsent(speaker, () => []).add(item.text.trim());
      }
    }
  }
  final order = said.keys.toList()
    ..sort((a, b) => int.parse(a).compareTo(int.parse(b)));
  return {
    for (final speaker in order)
      speaker: [
        for (final (_, text)
            in (said[speaker]!.indexed.toList()
                  ..sort((a, b) => b.$2.length.compareTo(a.$2.length)))
                .take(count)
                .toList()
              ..sort((a, b) => a.$1.compareTo(b.$1)))
          text.runes.length > length
              ? '${String.fromCharCodes(text.runes.take(length))}…'
              : text,
      ],
  };
}

/// The cue text lines of an SRT, without numbers or timestamps.
String srtToPlaintext(String srt) {
  final out = <String>[];
  for (final line in srt.split('\n')) {
    final s = line.trim();
    if (s.isEmpty || _digitsOnly.hasMatch(s) || s.contains('-->')) continue;
    out.add(s);
  }
  return '${out.join('\n')}\n';
}

/// The cleanup applied to a model's raw SRT output before it is stored.
String cleanModelSrt(String raw) {
  return splitInlineSpeakers(
    fixBackwardTimestamps(normalizeSrtTimestamps(stripCodeFence(raw))),
  );
}

final _sentenceEnd = RegExp(r'(?:[.!?]+["”’)」』]*(?=\s)|[。！？؟]+["”’)」』]*)\s*');
final _clauseEnd = RegExp(r'(?:[,;:]+(?=\s)|[，、；：،]+)\s*');
final _digit = RegExp(r'\p{Nd}', unicode: true);
final _numberMark = RegExp(r'[.,:]');
final _space = RegExp(r'\s+');
final _kanji = RegExp(r'[㐀-䶿一-鿿豈-﫿々〆ヶ]');

final _mark = RegExp(r'\p{M}', unicode: true);

/// Whether the UTF-16 code unit [unit] adds no character of its own: a
/// combining mark, or the second half of a surrogate pair.
bool _joins(String unit) {
  final code = unit.codeUnitAt(0);
  return (code >= 0xDC00 && code <= 0xDFFF) || _mark.hasMatch(unit);
}

/// Whether position [p] of [text] is inside a number: between two digits,
/// or beside a point, comma or colon that has a digit on each side.
bool _inNumber(String text, int p) {
  bool digit(int i) => i >= 0 && i < text.length && _digit.hasMatch(text[i]);
  bool mark(int i) =>
      i >= 0 && i < text.length && _numberMark.hasMatch(text[i]);
  if (digit(p - 1) && digit(p)) return true;
  if (digit(p - 2) && mark(p - 1) && digit(p)) return true;
  return digit(p - 1) && mark(p) && digit(p + 1);
}

/// How many characters [text] has, not counting combining marks.
int textLength(String text) {
  var length = 0;
  for (var i = 0; i < text.length; i++) {
    if (!_joins(text[i])) length++;
  }
  return length;
}

/// [cues] with every cue longer than [maxChars] cut into pieces of at most
/// that length where possible, one speaker turn or less each. Combining
/// marks and readings in ruby notation are not counted, and readings are
/// kept whole. Each piece gets a share of its cue's time in proportion to
/// its length.
List<Cue> splitLongCues(List<Cue> cues, {required int maxChars}) {
  int widthOf(String text) => textLength(stripRuby(text).trim());
  final out = <Cue>[];
  for (final cue in cues) {
    final width = cue.items.fold(0, (sum, i) => sum + widthOf(i.text));
    if (width <= maxChars) {
      out.add(cue);
      continue;
    }
    final pieces = [
      for (final item in cue.items)
        for (final text in splitText(item.text.trim(), maxChars))
          CueItem(item.speaker, text),
    ];
    final widths = [for (final p in pieces) widthOf(p.text)];
    final total = widths.fold(0, (sum, w) => sum + w);
    final span = cue.end - cue.start;
    var at = cue.start;
    var done = 0.0;
    for (final (i, piece) in pieces.indexed) {
      done += widths[i];
      final end = i == pieces.length - 1 || total == 0
          ? cue.end
          : cue.start + span * done / total;
      out.add(Cue(at, end, [piece]));
      at = end;
    }
  }
  return out;
}

/// [text] cut into pieces of at most [maxChars] characters where possible,
/// each cut at the sentence end, clause break or space nearest the middle,
/// in that order of preference, and nearest the middle when there is none.
/// A full stop, comma or other Latin mark counts only with a space after
/// it. Never cuts through a reading's base, inside a number, between two
/// kanji, or before a combining mark.
List<String> splitText(String text, int maxChars) {
  final segments = parseRuby(text);
  final plain = segments.map((s) => s.base).join();
  if (textLength(plain) <= maxChars) return [text];
  final inBase = List.filled(plain.length + 1, false);
  var offset = 0;
  for (final s in segments) {
    if (s.reading != null) {
      for (var p = offset + 1; p < offset + s.base.length; p++) {
        inBase[p] = true;
      }
    }
    offset += s.base.length;
  }
  bool allowed(int p) =>
      p > 0 &&
      p < plain.length &&
      !inBase[p] &&
      !_joins(plain[p]) &&
      !_inNumber(plain, p) &&
      !(_kanji.hasMatch(plain[p - 1]) && _kanji.hasMatch(plain[p]));
  final before = [0];
  for (var p = 0; p < plain.length; p++) {
    before.add(before.last + (_joins(plain[p]) ? 0 : 1));
  }
  final middle = before.last / 2;
  double distance(int p) => (before[p] - middle).abs();
  int? cut;
  for (final pattern in [_sentenceEnd, _clauseEnd, _space]) {
    for (final m in pattern.allMatches(plain)) {
      if (!allowed(m.end) || distance(m.end) > before.last / 4) continue;
      if (cut == null || distance(m.end) < distance(cut)) cut = m.end;
    }
    if (cut != null) break;
  }
  if (cut == null) {
    for (var p = 1; p < plain.length; p++) {
      if (allowed(p) && (cut == null || distance(p) < distance(cut))) cut = p;
    }
  }
  if (cut == null) return [text];
  final first = _rubyText(segments, 0, cut).trim();
  final rest = _rubyText(segments, cut, plain.length).trim();
  if (first.isEmpty || rest.isEmpty) return [text];
  return [...splitText(first, maxChars), ...splitText(rest, maxChars)];
}

/// The part of [segments] from [from] to [to] in their plain text, in ruby
/// notation. Neither end falls inside a reading's base.
String _rubyText(List<RubySegment> segments, int from, int to) {
  final out = StringBuffer();
  var offset = 0;
  for (final s in segments) {
    final end = offset + s.base.length;
    if (end > from && offset < to) {
      if (s.reading != null) {
        out.write('｜${s.base}《${s.reading}》');
      } else {
        out.write(
          s.base.substring(
            (from - offset).clamp(0, s.base.length),
            (to - offset).clamp(0, s.base.length),
          ),
        );
      }
    }
    offset = end;
  }
  return out.toString();
}
