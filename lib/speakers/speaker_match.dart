import 'dart:math';

import '../library/recording_meta.dart';
import '../subtitles/srt.dart';
import 'speakers.dart';

/// The least overlap, in seconds, for a track to be suggested for a speaker.
const minSuggestionOverlap = 5.0;

/// For each speaker in [cues], the name of the track whose speech overlaps
/// their lines most, as the speakers read after [overrides]. A line's cue
/// time is shared evenly among the lines in that cue. Pairs are taken from
/// the largest overlap down, and each track goes to one speaker at most. A
/// track is suggested only when it holds at least half of the speaker's
/// overlap with all tracks, and at least [minSuggestionOverlap] seconds.
Map<String, String> suggestSpeakerNames(
  List<Cue> cues,
  Map<String, String> overrides,
  List<Track> tracks,
) {
  final overlap = <String, List<double>>{};
  for (var c = 0; c < cues.length; c++) {
    final cue = cues[c];
    final share = 1 / cue.items.length;
    for (var i = 0; i < cue.items.length; i++) {
      final speaker = speakerOfLine(cues, overrides, (c, i));
      if (speaker == null) continue;
      final sums = overlap[speaker] ??= List.filled(tracks.length, 0);
      for (final (t, track) in tracks.indexed) {
        sums[t] += _overlap(track.speech, cue.start, cue.end) * share;
      }
    }
  }

  final pairs = [
    for (final MapEntry(key: speaker, value: sums) in overlap.entries)
      for (final (t, seconds) in sums.indexed)
        if (seconds >= minSuggestionOverlap &&
            seconds * 2 >= sums.reduce((a, b) => a + b))
          (speaker: speaker, track: t, seconds: seconds),
  ]..sort((a, b) => b.seconds.compareTo(a.seconds));
  final out = <String, String>{};
  final taken = <int>{};
  for (final pair in pairs) {
    if (out.containsKey(pair.speaker) || taken.contains(pair.track)) continue;
    out[pair.speaker] = tracks[pair.track].name;
    taken.add(pair.track);
  }
  return out;
}

double _overlap(List<Span> speech, double start, double end) {
  var sum = 0.0;
  for (final s in speech) {
    if (s.start >= end) break;
    sum += max(0, min(s.end, end) - max(s.start, start));
  }
  return sum;
}

/// [suggestSpeakerNames] for the speakers [meta] has no name for, each
/// with its track's [trackDisplayName].
Map<String, String> unnamedSuggestions(List<Cue> cues, RecordingMeta meta) => {
  for (final MapEntry(:key, :value) in suggestSpeakerNames(
    cues,
    meta.speakerOverrides,
    meta.tracks,
  ).entries)
    if (!meta.speakerNames.containsKey(key)) key: trackDisplayName(value),
};

final _trackNumber = RegExp(r'^\d+-(?=.)');

/// [name] without a leading track number and dash.
String trackDisplayName(String name) => name.replaceFirst(_trackNumber, '');
