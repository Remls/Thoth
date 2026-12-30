import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../library/library.dart';
import '../subtitles/ruby.dart';
import '../subtitles/srt.dart';

/// How many lines one request translates.
const linesPerPart = 400;

/// The share of a part's lines that a cut can be from its mark.
const _cutReach = 0.12;

/// The fewest cues that are cut in two.
const _fewestCut = 20;

final _blankLines = RegExp(r'\n\s*\n+');

/// An SRT file as text that can be cut between cues.
class SrtBlocks {
  SrtBlocks(String srt)
    : _blocks = [
        for (final block in srt.replaceAll('\r', '').split(_blankLines))
          if (parseSrt(block).isNotEmpty) block.trim(),
      ] {
    cues = [for (final block in _blocks) parseSrt(block).single];
  }

  final List<String> _blocks;
  late final List<Cue> cues;

  int get length => _blocks.length;

  /// The cues from [start] up to [end].
  String between(int start, int end) =>
      '${_blocks.sublist(start, end).join('\n\n')}\n';

  /// The cues that start from [from] up to [to] seconds.
  String during(double from, double to) => [
    for (final (i, cue) in cues.indexed)
      if (cue.start >= from && cue.start < to) _blocks[i],
  ].join('\n\n');

  int _linesIn(int start, int end) => cues
      .sublist(start, end)
      .fold(0, (sum, cue) => sum + max(1, cue.items.length));

  /// The cues from [start] in parts of about [linesPerPart] lines, each as its
  /// first cue and the one after its last.
  List<(int, int)> partsFrom(int start) {
    final lines = _linesIn(start, length);
    final count = max(1, (lines / linesPerPart).ceil());
    return _cut(start, length, count);
  }

  /// The [part] in two halves, or null when it is too short.
  List<(int, int)>? halvesOf((int, int) part) {
    final (start, end) = part;
    return end - start < _fewestCut ? null : _cut(start, end, 2);
  }

  /// The cues from [start] up to [end] in [count] parts, cut at the longest
  /// pause near each mark.
  List<(int, int)> _cut(int start, int end, int count) {
    final total = _linesIn(start, end);
    final marks = [for (var i = 1; i < count; i++) total * i / count];
    final reach = total / count * _cutReach;
    final best = <int?>[for (final _ in marks) null];
    final pauses = [for (final _ in marks) double.negativeInfinity];
    final nearest = [for (final _ in marks) start + 1];
    final distances = [for (final _ in marks) double.infinity];
    var before = 0;
    for (var at = start + 1; at < end; at++) {
      before += max(1, cues[at - 1].items.length);
      final pause = cues[at].start - cues[at - 1].end;
      for (final (i, mark) in marks.indexed) {
        final distance = (before - mark).abs();
        if (distance < distances[i]) {
          distances[i] = distance;
          nearest[i] = at;
        }
        if (distance <= reach && pause > pauses[i]) {
          pauses[i] = pause;
          best[i] = at;
        }
      }
    }
    final cuts = <int>{
      start,
      for (final i in marks.indexed.map((mark) => mark.$1))
        best[i] ?? nearest[i],
      end,
    }.toList()..sort();
    return [for (var i = 1; i < cuts.length; i++) (cuts[i - 1], cuts[i])];
  }
}

/// The last [count] text lines of [srt], without readings.
String lastLinesOf(String srt, int count) {
  final lines = srtToPlaintext(stripRuby(srt)).trim().split('\n');
  return lines.skip(max(0, lines.length - count)).join('\n');
}

/// A finished part of a translation: the cue after its last, its subtitles, and
/// its on-screen texts by id.
typedef TranslatedPart = ({int end, String srt, Map<String, String> texts});

/// The finished parts of a translation of [recording] into [lang], saved in its
/// sidecar folder. They count only for the same [source].
class SavedTranslation {
  SavedTranslation(
    Library library,
    File recording,
    String lang,
    List<String> source,
  ) : _file = File(
        p.join(
          library.sidecarDir(recording).path,
          '.translation.$lang.parts.tmp.json',
        ),
      ),
      _source = '${sha256.convert(utf8.encode(jsonEncode(source)))}';

  final File _file;
  final String _source;

  List<TranslatedPart> load() {
    if (!_file.existsSync()) return [];
    try {
      final saved = jsonDecode(_file.readAsStringSync()) as Map;
      if (saved['source'] != _source) return [];
      return [
        for (final part in (saved['parts'] as List).cast<Map>())
          (
            end: part['end'] as int,
            srt: part['srt'] as String,
            texts: (part['texts'] as Map).cast<String, String>(),
          ),
      ];
    } on Object {
      return [];
    }
  }

  void save(List<TranslatedPart> parts) => _file.writeAsStringSync(
    jsonEncode({
      'source': _source,
      'parts': [
        for (final part in parts)
          {'end': part.end, 'srt': part.srt, 'texts': part.texts},
      ],
    }),
  );

  void clear() {
    if (_file.existsSync()) _file.deleteSync();
  }
}
