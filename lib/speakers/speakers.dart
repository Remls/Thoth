import '../subtitles/srt.dart';

int compareSpeakers(String a, String b) {
  final x = int.tryParse(a);
  final y = int.tryParse(b);
  return x != null && y != null ? x.compareTo(y) : a.compareTo(b);
}

/// The name in [names], or "Speaker" and the number.
String speakerLabel(Map<String, String> names, String id) =>
    names[id] ?? 'Speaker $id';

/// The speaker of [line], after [overrides].
String? speakerOfLine(
  List<Cue> cues,
  Map<String, String> overrides,
  LineRef line,
) {
  final (c, i) = line;
  return overrides['$c:$i'] ?? cues[c].items[i].speaker;
}

/// In the order of [compareSpeakers].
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

/// One above the highest id in [existing].
String nextSpeakerId(Iterable<String> existing) {
  var highest = 0;
  for (final id in existing) {
    final n = int.tryParse(id) ?? 0;
    if (n > highest) highest = n;
  }
  return '${highest + 1}';
}
