import 'dart:io';

import '../languages/languages.dart';
import '../library/library.dart';
import '../library/recording_meta.dart';
import '../speakers/speakers.dart';
import 'ruby.dart';
import 'srt.dart';

/// The transcript, or the translation into [lang].
class SubtitleTrack {
  const SubtitleTrack.transcript() : lang = null;
  const SubtitleTrack.translation(String this.lang);

  /// Null for the transcript.
  final String? lang;

  bool get isTranscript => lang == null;

  @override
  bool operator ==(Object other) =>
      other is SubtitleTrack && other.lang == lang;

  @override
  int get hashCode => lang.hashCode;
}

/// The transcript, then each translation in the order of [languages].
List<SubtitleTrack> subtitleTracks(
  Library library,
  File recording,
  LanguageList languages,
) => [
  if (library.sidecarFile(recording, Sidecar.transcriptSrt).existsSync())
    const SubtitleTrack.transcript(),
  for (final lang in languages.sorted(library.translationLangs(recording)))
    SubtitleTrack.translation(lang),
];

Language trackLanguage(
  SubtitleTrack track,
  Recording recording,
  LanguageList languages,
) => languages.resolve(track.lang ?? recording.lang);

String trackName(
  SubtitleTrack track,
  Recording recording,
  LanguageList languages,
) =>
    '${track.isTranscript ? 'Transcript' : 'Translation'} '
    '(${trackLanguage(track, recording, languages).name})';

/// [wanted] when it is one of [tracks], else the first of them.
SubtitleTrack? startingTrack(
  List<SubtitleTrack> tracks,
  SubtitleTrack? wanted,
) => tracks.contains(wanted) ? wanted : tracks.firstOrNull;

/// The cues of [track] after speaker moves, with furigana in ruby notation when
/// [readings] and it has them, cut by [splitLongCues] at [splitAt].
List<Cue> subtitleCues(
  Library library,
  File recording,
  SubtitleTrack track, {
  bool readings = false,
  required int? splitAt,
}) {
  List<Cue> shown(String srt) => subtitleCuesShown(
    parseSrt(srt),
    speakerOverrides: readMeta(library, recording).speakerOverrides,
    splitAt: splitAt,
  );
  final marked = readings ? readingsFile(library, recording, track) : null;
  if (marked != null && marked.existsSync()) {
    return shown(marked.readAsStringSync());
  }
  final file = track.isTranscript
      ? library.sidecarFile(recording, Sidecar.transcriptSrt)
      : library.translationFile(recording, track.lang!);
  if (!file.existsSync()) return const [];
  return shown(stripRuby(file.readAsStringSync()));
}

/// [track] with furigana, which exists only when it has readings.
File readingsFile(Library library, File recording, SubtitleTrack track) =>
    track.isTranscript
    ? library.sidecarFile(recording, Sidecar.furigana)
    : library.translationFuriganaFile(recording, track.lang!);

/// One line per item of [cue].
String subtitleText(Cue cue) => subtitleLines(cue).join('\n');

/// The text shown at [seconds], or null between cues.
String? subtitleAt(List<Cue> cues, double seconds) {
  final i = activeCueIndex(cues, seconds);
  return i < 0 ? null : subtitleText(cues[i]);
}

/// The lines of [cue] without speaker labels. When they come from more than one
/// speaker, each starts with a dash.
List<String> subtitleLines(Cue cue) {
  final shown = [
    for (final item in cue.items)
      if (item.text.trim().isNotEmpty) item,
  ];
  final dash = shown.map((i) => i.speaker).toSet().length > 1 ? '– ' : '';
  return [for (final item in shown) dash + item.text.trim()];
}

/// [cues] with [readings] where they match and speakers from
/// [speakerOverrides], keyed by "cueIndex:itemIndex", cut by [splitLongCues] at
/// [splitAt].
List<Cue> subtitleCuesShown(
  List<Cue> cues, {
  List<Cue>? readings,
  Map<String, String> speakerOverrides = const {},
  int? splitAt,
}) {
  String? readingAt(int i, int j, Cue cue) {
    if (readings == null || i >= readings.length) return null;
    final items = readings[i].items;
    return items.length == cue.items.length ? items[j].text.trim() : null;
  }

  final shown = [
    for (final (i, cue) in cues.indexed)
      Cue(cue.start, cue.end, [
        for (final (j, item) in cue.items.indexed)
          CueItem(
            speakerOfLine(cues, speakerOverrides, (i, j)),
            withReadings(item.text.trim(), readingAt(i, j, cue)) ?? item.text,
          ),
      ]),
  ];
  return splitAt == null ? shown : splitLongCues(shown, maxChars: splitAt);
}
