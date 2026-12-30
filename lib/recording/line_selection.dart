import '../speakers/speakers.dart';
import '../subtitles/srt.dart';

/// The lines of [cues] not in [selected].
Set<LineRef> invertedLines(List<Cue> cues, Set<LineRef> selected) => {
  for (final line in allLines(cues))
    if (!selected.contains(line)) line,
};

/// The first line each speaker says in [cues], after [overrides].
Map<String, LineRef> firstSpeakerLines(
  List<Cue> cues,
  Map<String, String> overrides,
) => {
  for (final line in allLines(cues).reversed)
    ?speakerOfLine(cues, overrides, line): line,
};

/// Every line of [cues] said by a speaker of a line in [selected].
Set<LineRef> sameSpeakerLines(
  List<Cue> cues,
  Map<String, String> overrides,
  Set<LineRef> selected,
) {
  final speakers = {
    for (final line in selected) speakerOfLine(cues, overrides, line),
  };
  return {
    for (final line in allLines(cues))
      if (speakers.contains(speakerOfLine(cues, overrides, line))) line,
  };
}

/// Every line of [cues] from the first of [selected] to the last.
Set<LineRef> filledLines(List<Cue> cues, Set<LineRef> selected) {
  final lines = allLines(cues);
  final picked = [
    for (final (n, line) in lines.indexed)
      if (selected.contains(line)) n,
  ];
  if (picked.isEmpty) return {};
  return lines.sublist(picked.first, picked.last + 1).toSet();
}

/// Whether [selected] holds only lines that follow one another in [cues].
bool linesAreConsecutive(List<Cue> cues, Set<LineRef> selected) =>
    selected.isNotEmpty &&
    filledLines(cues, selected).length == selected.length;
