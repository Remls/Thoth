import '../subtitles/srt.dart';

/// Orders speaker ids by number.
int compareSpeakers(String a, String b) {
  final x = int.tryParse(a);
  final y = int.tryParse(b);
  return x != null && y != null ? x.compareTo(y) : a.compareTo(b);
}

/// The name of speaker [id] in [names], or "Speaker" and its number.
String speakerLabel(Map<String, String> names, String id) =>
    names[id] ?? 'Speaker $id';

/// The speaker of [line] in [cues], after [overrides].
String? speakerOfLine(
  List<Cue> cues,
  Map<String, String> overrides,
  LineRef line,
) {
  final (c, i) = line;
  return overrides['$c:$i'] ?? cues[c].items[i].speaker;
}

/// How many lines each speaker has, in the order of [compareSpeakers].
Map<String, int> speakerLineCounts(
  List<Cue> cues,
  Map<String, String> overrides,
) {
  final counts = <String, int>{};
  for (final line in allLines(cues)) {
    final speaker = speakerOfLine(cues, overrides, line);
    if (speaker != null) counts[speaker] = (counts[speaker] ?? 0) + 1;
  }
  return {
    for (final id in counts.keys.toList()..sort(compareSpeakers))
      id: counts[id]!,
  };
}

/// The id for a speaker that is not in [existing]: one above the highest.
String nextSpeakerId(Iterable<String> existing) {
  var highest = 0;
  for (final id in existing) {
    final n = int.tryParse(id) ?? 0;
    if (n > highest) highest = n;
  }
  return '${highest + 1}';
}
