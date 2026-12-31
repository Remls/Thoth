import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../jobs/job.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../library/notes.dart';
import '../library/recording_meta.dart';
import '../library/trash.dart';
import '../media/media_tools.dart';
import '../on_screen_text/ignored_area.dart';
import '../on_screen_text/screen_text.dart';
import '../recording/line_selection.dart';
import '../speakers/speakers.dart';
import '../subtitles/srt.dart';
import '../subtitles/transcript_edits.dart';
import '../ui/progress_text.dart';
import '../voice_over/carried_voice_overs.dart';
import '../voice_over/voice_over.dart';
import 'rechunk.dart';

/// One recording going into a combination.
class CombinePart {
  CombinePart({
    required this.file,
    required this.duration,
    required this.lang,
    required this.transcript,
    this.translations = const {},
    this.translationFurigana = const {},
    this.furigana,
    this.voiceOvers = const [],
    this.voices = const {},
    required this.names,
    required this.overrides,
    required this.hasSummary,
    this.notes = const [],
    this.tracks = const [],
    this.screenTexts = const [],
    this.ignoredAreas = const [],
    this.context = '',
  });

  factory CombinePart.load(Library library, File file, double duration) {
    List<Cue>? cues(Sidecar key) {
      final srt = library.sidecarFile(file, key);
      return srt.existsSync() ? parseSrt(srt.readAsStringSync()) : null;
    }

    final meta = readMeta(library, file);
    final voiceOvers = [
      for (final lang in library.translationLangs(file))
        if (library.voiceOverFile(file, lang).existsSync()) lang,
    ];
    return CombinePart(
      file: file,
      duration: duration,
      lang: meta.lang ?? defaultLang,
      transcript: cues(Sidecar.transcriptSrt),
      translations: {
        for (final lang in library.translationLangs(file))
          lang: parseSrt(
            library.translationFile(file, lang).readAsStringSync(),
          ),
      },
      translationFurigana: {
        for (final lang in library.translationLangs(file))
          if (library.translationFuriganaFile(file, lang).existsSync())
            lang: parseSrt(
              library.translationFuriganaFile(file, lang).readAsStringSync(),
            ),
      },
      furigana: cues(Sidecar.furigana),
      voiceOvers: voiceOvers,
      voices: {
        for (final lang in voiceOvers)
          for (final passage in voiceOverPassages(library, file, lang))
            passage.speaker: passage.voice,
        ...meta.voices,
      },
      names: meta.speakerNames,
      overrides: meta.speakerOverrides,
      hasSummary: library.summaryLangs(file).isNotEmpty,
      notes: meta.notes,
      tracks: meta.tracks,
      screenTexts: readScreenTexts(library, file),
      ignoredAreas: meta.ignoredAreas,
      context: meta.context,
    );
  }

  final File file;
  final double duration;
  final String lang;
  final List<Cue>? transcript;

  /// By language, English first.
  final Map<String, List<Cue>> translations;

  /// The translations with readings, by language.
  final Map<String, List<Cue>> translationFurigana;

  /// The transcript with readings.
  final List<Cue>? furigana;

  /// By language code, English first.
  final List<String> voiceOvers;

  /// The voice of each speaker, and any other the user chose.
  final Map<String, String> voices;
  final Map<String, String> names;
  final Map<String, String> overrides;

  final bool hasSummary;
  final List<Note> notes;

  /// The separate recordings this one was mixed from.
  final List<Track> tracks;

  final List<ScreenText> screenTexts;
  final List<IgnoredArea> ignoredAreas;

  final String context;

  String get name => p.basenameWithoutExtension(file.path);

  List<String> get speakers =>
      speakerLineCounts(transcript ?? const [], overrides).keys.toList();

  /// The first line [speaker] says.
  String? sampleLine(String speaker) {
    final cues = transcript ?? const <Cue>[];
    final line = firstSpeakerLines(cues, overrides)[speaker];
    return line == null ? null : cues[line.$1].items[line.$2].text;
  }
}

int _suffix(String stem) {
  final m = RegExp(r'_(\d+)$').firstMatch(stem);
  return m == null ? 0 : int.parse(m[1]!);
}

/// Families by name, and the pieces of each family by number.
int compareForCombining(File a, File b) {
  final x = p.basenameWithoutExtension(a.path);
  final y = p.basenameWithoutExtension(b.path);
  final byFamily = familyBase(x).compareTo(familyBase(y));
  if (byFamily != 0) return byFamily;
  final bySuffix = _suffix(x).compareTo(_suffix(y));
  return bySuffix != 0 ? bySuffix : x.compareTo(y);
}

enum CombineMode {
  /// One after another, with transcripts and translations merged.
  append,

  /// All from their start at once, as the tracks of one call.
  mix,
}

/// The extension of the recording [parts] combine into in [mode].
String combinedExtension(List<CombinePart> parts, CombineMode mode) =>
    mode == CombineMode.mix ? '.m4a' : p.extension(parts.first.file.path);

/// Why [parts] cannot be combined in [mode]. Empty when they can.
List<String> combineProblems(
  List<CombinePart> parts, {
  CombineMode mode = CombineMode.append,
}) {
  final problems = <String>[];
  if (parts.length < 2) {
    return ['Choose at least two recordings.'];
  }
  if (mode == CombineMode.mix) {
    return [
      if (parts.any(
        (part) => videoExts.contains(p.extension(part.file.path).toLowerCase()),
      ))
        'Mixing works with sound-only recordings.',
    ];
  }
  final extensions = {
    for (final part in parts) p.extension(part.file.path).toLowerCase(),
  };
  if (extensions.length > 1) {
    problems.add(
      'The recordings are in different formats (${extensions.join(', ')}). '
      'Only recordings of the same format can be joined.',
    );
  }
  final missing = [
    for (final part in parts)
      if (part.transcript == null) part.name,
  ];
  if (missing.isNotEmpty && missing.length < parts.length) {
    problems.add(
      'Some recordings have no transcript: ${missing.join(', ')}. '
      'Recordings can be joined when all of them have a transcript or none '
      'do.',
    );
  }
  if (missing.isEmpty) {
    final langs = {for (final part in parts) part.lang};
    if (langs.length > 1) {
      problems.add(
        'The transcripts are in different languages (${langs.join(', ')}).',
      );
    }
  }
  return problems;
}

bool hasTranscripts(List<CombinePart> parts) =>
    parts.every((part) => part.transcript != null);

/// English first, then by code.
List<String> _translationLangs(List<CombinePart> parts) {
  final langs = {for (final part in parts) ...part.translations.keys}.toList()
    ..sort((a, b) {
      if (a == englishLang) return -1;
      if (b == englishLang) return 1;
      return a.compareTo(b);
    });
  return langs;
}

/// For each language some but not all of [parts] are translated into, the parts
/// that lack it.
Map<String, List<String>> partsMissingTranslations(List<CombinePart> parts) {
  return {
    for (final lang in _translationLangs(parts))
      if (!parts.every((part) => part.translations.containsKey(lang)))
        lang: [
          for (final part in parts)
            if (!part.translations.containsKey(lang)) part.name,
        ],
  };
}

/// The languages every part is translated into.
List<String> mergedTranslationLangs(List<CombinePart> parts) => [
  if (hasTranscripts(parts))
    for (final lang in _translationLangs(parts))
      if (parts.every((part) => part.translations.containsKey(lang))) lang,
];

/// The parts' translations into [lang] as one.
List<Cue> mergeTranslation(
  List<CombinePart> parts,
  SpeakerMapping mapping,
  String lang,
) => mergeCues(parts, mapping, from: (part) => part.translations[lang]);

/// The parts' translations into [lang] with readings as one, or null unless
/// every part has them.
List<Cue>? mergeTranslationFurigana(
  List<CombinePart> parts,
  SpeakerMapping mapping,
  String lang,
) => parts.every((part) => part.translationFurigana.containsKey(lang))
    ? mergeCues(parts, mapping, from: (part) => part.translationFurigana[lang])
    : null;

/// The merged translations every part has a voice-over of.
List<String> joinedVoiceOverLangs(List<CombinePart> parts) => [
  for (final lang in mergedTranslationLangs(parts))
    if (parts.every((part) => part.voiceOvers.contains(lang))) lang,
];

/// For each merged translation some but not all of [parts] have a voice-over
/// of, the parts that lack it.
Map<String, List<String>> partsMissingVoiceOvers(List<CombinePart> parts) {
  final joined = joinedVoiceOverLangs(parts);
  return {
    for (final lang in mergedTranslationLangs(parts))
      if (!joined.contains(lang) &&
          parts.any((part) => part.voiceOvers.contains(lang)))
        lang: [
          for (final part in parts)
            if (!part.voiceOvers.contains(lang)) part.name,
        ],
  };
}

/// For each combined speaker, the first voice any part gives them.
Map<String, String> combinedVoices(
  List<CombinePart> parts,
  SpeakerMapping mapping,
) {
  final voices = <String, String>{};
  for (final (i, part) in parts.indexed) {
    for (final MapEntry(key: from, value: voice) in part.voices.entries) {
      voices.putIfAbsent(mapping[i][from] ?? from, () => voice);
    }
  }
  return voices;
}

/// The parts' context notes as one, each once.
String joinedContext(List<CombinePart> parts) => {
  for (final part in parts)
    if (part.context.isNotEmpty) part.context,
}.join('\n\n');

/// [codes] as "the English and Japanese translations".
String translationsPhrase(
  List<String> codes,
  String Function(String code) nameOf,
) => _languagesPhrase(codes, nameOf, 'translation');

/// [codes] as "the English and Japanese voice-overs".
String voiceOversPhrase(
  List<String> codes,
  String Function(String code) nameOf,
) => _languagesPhrase(codes, nameOf, 'voice-over');

String _languagesPhrase(
  List<String> codes,
  String Function(String code) nameOf,
  String what,
) {
  final names = [for (final code in codes) nameOf(code)];
  final listed = names.length < 2
      ? names.join()
      : '${names.take(names.length - 1).join(', ')} and ${names.last}';
  return 'the $listed $what${codes.length == 1 ? '' : 's'}';
}

/// Whether every part has readings.
bool mergesFurigana(List<CombinePart> parts) =>
    hasTranscripts(parts) && parts.every((part) => part.furigana != null);

/// The family base when every part belongs to one family, else the first
/// part's name marked as combined.
String defaultCombinedName(List<CombinePart> parts) {
  final bases = {for (final part in parts) familyBase(part.name)};
  return bases.length == 1 ? bases.single : '${parts.first.name} (combined)';
}

/// For each part, which combined speaker each of its speakers becomes.
typedef SpeakerMapping = List<Map<String, String>>;

String _key(String name) => name.trim().toLowerCase();

/// Matches speakers by custom name first, then by number. Two speakers of one
/// part never share a combined speaker: the second takes the lowest free
/// unnamed one, or a new number.
SpeakerMapping defaultSpeakerMapping(List<CombinePart> parts) {
  final combinedNames = <String, String?>{};
  final mapping = <Map<String, String>>[];
  for (final part in parts) {
    final map = <String, String>{};
    final claimed = <String>{};
    void assign(String speaker, String target) {
      combinedNames[target] ??= part.names[speaker];
      claimed.add(target);
      map[speaker] = target;
    }

    final rest = <String>[];
    for (final speaker in part.speakers) {
      final name = part.names[speaker];
      final match = name == null
          ? null
          : combinedNames.entries
                .where((e) => e.value != null && _key(e.value!) == _key(name))
                .map((e) => e.key)
                .firstOrNull;
      match == null ? rest.add(speaker) : assign(speaker, match);
    }
    for (final speaker in rest) {
      final named = part.names[speaker] != null;
      final ownNumberFits =
          !claimed.contains(speaker) &&
          !(named && combinedNames[speaker] != null);
      if (ownNumberFits) {
        assign(speaker, speaker);
        continue;
      }
      final free = combinedNames.entries
          .where((e) => e.value == null && !claimed.contains(e.key))
          .map((e) => e.key)
          .firstOrNull;
      assign(speaker, free ?? nextSpeakerId(combinedNames.keys));
    }
    mapping.add({for (final speaker in part.speakers) speaker: map[speaker]!});
  }
  return mapping;
}

/// For each combined speaker, the first name any part gives them.
Map<String, String> combinedSpeakerNames(
  List<CombinePart> parts,
  SpeakerMapping mapping,
) {
  final names = <String, String>{};
  for (final (i, part) in parts.indexed) {
    for (final MapEntry(key: from, value: to) in mapping[i].entries) {
      final name = part.names[from];
      if (name != null) names.putIfAbsent(to, () => name);
    }
  }
  return names;
}

/// Where each part starts, in seconds.
List<double> partOffsets(List<CombinePart> parts) {
  final offsets = <double>[];
  var at = 0.0;
  for (final part in parts) {
    offsets.add(at);
    at += part.duration;
  }
  return offsets;
}

/// The parts' notes, moved to their times in the combined recording.
List<Note> mergeNotes(List<CombinePart> parts) {
  final offsets = partOffsets(parts);
  return [
    for (final (n, part) in parts.indexed)
      for (final note in part.notes)
        note.copyWith(time: note.time + offsets[n]),
  ];
}

/// The parts' on-screen text, moved to its times in the combined recording.
/// Text that a split cut in two is one again.
List<ScreenText> mergeScreenTexts(List<CombinePart> parts) {
  final offsets = partOffsets(parts);
  final merged = <String, ScreenText>{};
  for (final (n, part) in parts.indexed) {
    for (final text in part.screenTexts) {
      final start = text.start + offsets[n];
      final end = text.end + offsets[n];
      final same = merged[text.id];
      if (same != null &&
          same.text == text.text &&
          (start - same.end).abs() < 0.2) {
        merged[text.id] = same.copyWith(end: end);
        continue;
      }
      var id = text.id;
      for (var i = 2; merged.containsKey(id); i++) {
        id = '${text.id}-$i';
      }
      merged[id] = text.copyWith(id: id, start: start, end: end);
    }
  }
  return merged.values.toList();
}

/// The parts' ignored areas, moved to their times in the combined recording.
List<IgnoredArea> mergeIgnoredAreas(List<CombinePart> parts) => joinAreas([
  for (final part in parts) (areas: part.ignoredAreas, duration: part.duration),
]);

/// The parts' tracks, moved to their part's start. Tracks with the same name
/// are joined.
List<Track> mergeTracks(List<CombinePart> parts) {
  final offsets = partOffsets(parts);
  final speech = <String, List<Span>>{};
  for (final (n, part) in parts.indexed) {
    for (final track in part.tracks) {
      (speech[track.name] ??= []).addAll([
        for (final s in track.speech)
          (start: s.start + offsets[n], end: s.end + offsets[n]),
      ]);
    }
  }
  return [
    for (final MapEntry(:key, :value) in speech.entries)
      Track(name: key, speech: joinSpans(value)),
  ];
}

/// [spans] in order, with those that touch or overlap joined.
List<Span> joinSpans(List<Span> spans) {
  final sorted = [...spans]..sort((a, b) => a.start.compareTo(b.start));
  final out = <Span>[];
  for (final s in sorted) {
    if (out.isNotEmpty && s.start <= out.last.end) {
      out.last = (start: out.last.start, end: max(out.last.end, s.end));
    } else {
      out.add(s);
    }
  }
  return out;
}

/// The stretches outside [silences], in [length] seconds. Those shorter than a
/// hundredth of a second are left out.
List<Span> speechAround(List<Silence> silences, double length) {
  final out = <Span>[];
  var at = 0.0;
  void add(double end) {
    if (end - at >= 0.01) out.add((start: at, end: end));
  }

  for (final s in silences) {
    add(min(s.start, length));
    at = max(at, min(s.end, length));
  }
  add(length);
  return out;
}

/// The tracks of a recording mixed from [parts]. A part with tracks of its own
/// brings those.
List<Track> mixedTracks(
  List<CombinePart> parts,
  List<List<Silence>> silences,
) => [
  for (final (n, part) in parts.indexed)
    if (part.tracks.isNotEmpty)
      ...part.tracks
    else
      Track(name: part.name, speech: speechAround(silences[n], part.duration)),
];

/// The parts' cues, shifted to each part's start, with speakers renumbered
/// through [mapping] and manual speaker changes written into the labels.
List<Cue> mergeCues(
  List<CombinePart> parts,
  SpeakerMapping mapping, {
  List<Cue>? Function(CombinePart part)? from,
}) {
  final offsets = partOffsets(parts);
  final merged = <Cue>[];
  for (final (n, part) in parts.indexed) {
    final cues = (from ?? (part) => part.transcript)(part)!;
    for (final (c, cue) in cues.indexed) {
      merged.add(
        Cue(cue.start + offsets[n], cue.end + offsets[n], [
          for (final (i, item) in cue.items.indexed)
            CueItem(
              mapping[n][part.overrides['$c:$i'] ?? item.speaker] ??
                  part.overrides['$c:$i'] ??
                  item.speaker,
              item.text,
            ),
        ]),
      );
    }
  }
  return merged;
}

/// What combining [parts] into [outputStem] will do, a statement per entry.
List<String> describeCombination(
  List<CombinePart> parts,
  SpeakerMapping mapping,
  String outputStem, {
  required String Function(String code) languageName,
  CombineMode mode = CombineMode.append,
}) {
  if (mode == CombineMode.mix) return _describeMix(parts, outputStem);
  final lines = <String>[];
  final ext = p.extension(parts.first.file.path);
  final offsets = partOffsets(parts);
  final total = offsets.last + parts.last.duration;
  lines.add(
    'Joins ${parts.length} recordings into "$outputStem$ext", '
    '${formatClock(total)} long, in this order: '
    '${[for (final (i, part) in parts.indexed) '${part.name} (starts at ${formatClock(offsets[i])})'].join(', ')}.',
  );
  if (hasTranscripts(parts)) {
    lines.add(
      'The transcripts are merged into one, with each part\'s timestamps '
      'shifted to where it starts.',
    );
    final merged = mergedTranslationLangs(parts);
    if (merged.isNotEmpty) {
      final what = translationsPhrase(merged, languageName);
      lines.add(
        '${what[0].toUpperCase()}${what.substring(1)} '
        '${merged.length == 1 ? 'is' : 'are'} merged the same way.',
      );
    }
    for (final MapEntry(key: lang, value: missing) in partsMissingTranslations(
      parts,
    ).entries) {
      final what = translationsPhrase([lang], languageName);
      lines.add(
        '${what[0].toUpperCase()}${what.substring(1)} is left out, because '
        '${missing.join(', ')} ${missing.length == 1 ? 'has' : 'have'} none. '
        'Translate the combined recording afterwards.',
      );
    }
    final voiced = joinedVoiceOverLangs(parts);
    if (voiced.isNotEmpty) {
      final what = voiceOversPhrase(voiced, languageName);
      lines.add(
        '${what[0].toUpperCase()}${what.substring(1)} '
        '${voiced.length == 1 ? 'is' : 'are'} joined too.',
      );
    }
    for (final MapEntry(key: lang, value: missing) in partsMissingVoiceOvers(
      parts,
    ).entries) {
      final what = voiceOversPhrase([lang], languageName);
      lines.add(
        '${what[0].toUpperCase()}${what.substring(1)} is left out, because '
        '${missing.join(', ')} ${missing.length == 1 ? 'has' : 'have'} none. '
        'Make a new one afterwards.',
      );
    }
    final names = combinedSpeakerNames(parts, mapping);
    final sources = <String, List<String>>{};
    for (final (i, part) in parts.indexed) {
      for (final MapEntry(key: from, value: to) in mapping[i].entries) {
        sources
            .putIfAbsent(to, () => [])
            .add('${speakerLabel(part.names, from)} in ${part.name}');
      }
    }
    for (final MapEntry(key: id, value: from) in sources.entries) {
      lines.add('${speakerLabel(names, id)} is ${from.join(', ')}.');
    }
    if (parts.any((part) => part.overrides.isNotEmpty)) {
      lines.add('Manual speaker changes are kept.');
    }
  } else {
    lines.add(
      parts.any((part) => part.screenTexts.isNotEmpty)
          ? 'None of the recordings has a transcript.'
          : 'None of the recordings has a transcript, so only the audio is '
                'joined.',
    );
  }
  if (parts.any((part) => part.screenTexts.isNotEmpty)) {
    lines.add('The on-screen text is kept, moved to its new times.');
  }
  final noteCount = parts.fold(0, (sum, part) => sum + part.notes.length);
  if (noteCount > 0) {
    lines.add(
      'Your $noteCount ${noteCount == 1 ? 'note is' : 'notes are'} kept, '
      'moved to ${noteCount == 1 ? 'its' : 'their'} new '
      '${noteCount == 1 ? 'time' : 'times'}.',
    );
  }
  if (parts.any((part) => part.context.isNotEmpty)) {
    lines.add('The context you wrote for the recordings is joined into one.');
  }
  final summaries = parts.where((part) => part.hasSummary).length;
  if (summaries > 0) {
    lines.add(
      'Summaries are not carried over ($summaries of the recordings '
      '${summaries == 1 ? 'has' : 'have'} one). Generate a new one '
      'afterwards.',
    );
  }
  lines.add(
    'The ${parts.length} originals move to the trash with everything '
    'attached to them. You can restore them from there.',
  );
  return lines;
}

/// What mixing [parts] into [outputStem] will do, a statement per entry.
List<String> _describeMix(List<CombinePart> parts, String outputStem) {
  final longest = parts.map((part) => part.duration).reduce(max);
  final lines = [
    'Mixes ${parts.length} recordings into "$outputStem.m4a", '
        '${formatClock(longest)} long. They all start at 0:00 and play at the '
        'same time.',
  ];
  if (parts.any(
    (part) =>
        part.transcript != null ||
        part.translations.isNotEmpty ||
        part.hasSummary,
  )) {
    final voiced = parts.any((part) => part.voiceOvers.isNotEmpty);
    lines.add(
      'Transcripts, translations${voiced ? ', voice-overs' : ''} and '
      'summaries are not carried over. Transcribe the mixed recording '
      'afterwards.',
    );
  }
  final noteCount = parts.fold(0, (sum, part) => sum + part.notes.length);
  if (noteCount > 0) {
    lines.add(
      'Your $noteCount ${noteCount == 1 ? 'note is' : 'notes are'} kept at '
      '${noteCount == 1 ? 'its' : 'their'} own '
      '${noteCount == 1 ? 'time' : 'times'}.',
    );
  }
  if (parts.any((part) => part.context.isNotEmpty)) {
    lines.add('The context you wrote for the recordings is joined into one.');
  }
  lines.add(
    'The ${parts.length} originals move to the trash with everything '
    'attached to them. You can restore them from there.',
  );
  return lines;
}

/// Joins or mixes [parts] into one recording named [outputStem]. The originals
/// go to the trash.
class CombineJob extends Job {
  CombineJob({
    required this.library,
    required this.parts,
    required this.mapping,
    required this.outputStem,
    required this.media,
    this.mode = CombineMode.append,
  }) {
    onCancel = () {
      media.cancel();
      _voiceOvers?.stop();
    };
  }

  final Library library;
  final List<CombinePart> parts;
  final SpeakerMapping mapping;
  final String outputStem;
  final MediaTools media;
  final CombineMode mode;

  CarriedVoiceOvers? _voiceOvers;

  File? result;

  @override
  Future<void> perform() async {
    final problems = combineProblems(parts, mode: mode);
    if (problems.isNotEmpty) throw JobFailure(problems.first);
    final String stem;
    try {
      stem = library.checkName(outputStem);
    } on LibraryException catch (e) {
      throw JobFailure(e.message);
    }
    final folder = parts.first.file.parent;
    final ext = combinedExtension(parts, mode);
    final ownStems = {for (final part in parts) part.name};
    if (!ownStems.contains(stem) && library.stemTaken(folder, stem)) {
      throw const JobFailure('A recording with that name already exists here');
    }

    final joined = File(p.join(folder.path, '.$stem.combine.tmp$ext'));
    final pictures = Directory(p.join(folder.path, '.$stem.combine.notes.tmp'));
    final voiceOvers = _voiceOvers = CarriedVoiceOvers(
      library: library,
      media: media,
      folder: Directory(p.join(folder.path, '.$stem.combine.voices.tmp')),
    );
    try {
      final mixing = mode == CombineMode.mix;
      final List<Track> tracks;
      if (mixing) {
        final longest = parts.map((part) => part.duration).reduce(max);
        final status = 'Mixing ${parts.length} recordings';
        setStatus(status, progress: 0);
        final silences = await media.mix(
          [for (final part in parts) part.file],
          joined,
          onTime: (seconds) => setStatus(
            status,
            done: longest > 0 ? clockOf(seconds, longest) : null,
            progress: longest > 0 ? (seconds / longest).clamp(0, 1) : null,
          ),
        );
        tracks = mixedTracks(parts, silences);
      } else {
        setStatus('Joining ${parts.length} recordings');
        await media.concat([for (final part in parts) part.file], joined);
        tracks = mergeTracks(parts);
      }

      final transcripts = !mixing && hasTranscripts(parts);
      final transcript = transcripts
          ? formatSrt(mergeCues(parts, mapping))
          : null;
      final translationLangs = transcripts
          ? mergedTranslationLangs(parts)
          : const <String>[];
      final translations = {
        for (final lang in translationLangs)
          lang: formatSrt(mergeTranslation(parts, mapping, lang)),
      };
      final translationFurigana = {
        for (final lang in translationLangs)
          if (mergeTranslationFurigana(parts, mapping, lang) case final cues?)
            lang: formatSrt(cues),
      };
      final context = joinedContext(parts);
      final furigana = transcripts && mergesFurigana(parts)
          ? formatSrt(mergeCues(parts, mapping, from: (p) => p.furigana))
          : null;
      final names = transcripts
          ? combinedSpeakerNames(parts, mapping)
          : const <String, String>{};
      final notes = mixing
          ? [for (final part in parts) ...part.notes]
          : mergeNotes(parts);
      for (final part in parts) {
        stageNoteImages(library, part.file, part.notes, pictures);
      }
      final voiced = mixing ? const <String>[] : joinedVoiceOverLangs(parts);
      if (voiced.isNotEmpty) {
        setStatus('Joining the voice-overs');
        await voiceOvers.join(parts, voiced);
        await voiceOvers.cut(0);
      }

      setStatus('Moving the originals to the trash');
      final originals = [for (final part in parts) part.file];
      final importedAt = earliestImport(library, originals);
      final source = sharedSource(library, originals);
      final trash = Trash(library);
      for (final part in parts) {
        trash.trashRecording(part.file);
      }

      final target = joined.renameSync(p.join(folder.path, '$stem$ext'));
      markImported(library, target, at: importedAt, source: source);
      void write(Sidecar key, String content) {
        library.sidecarFile(target, key)
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(content);
      }

      if (transcript != null) {
        write(Sidecar.transcriptSrt, transcript);
        write(Sidecar.transcriptTxt, srtToPlaintext(transcript));
      }
      for (final MapEntry(key: lang, value: srt) in translations.entries) {
        library.translationFile(target, lang).writeAsStringSync(srt);
      }
      for (final MapEntry(key: lang, value: srt)
          in translationFurigana.entries) {
        library.translationFuriganaFile(target, lang).writeAsStringSync(srt);
      }
      if (furigana != null) write(Sidecar.furigana, furigana);
      if (!mixing) writeScreenTexts(library, target, mergeScreenTexts(parts));
      updateMeta(
        library,
        target,
        (m) => m.copyWith(
          lang: transcript == null ? null : parts.first.lang,
          context: context,
          speakerNames: names,
          voices: transcripts ? combinedVoices(parts, mapping) : null,
          notes: notes,
          tracks: tracks,
          ignoredAreas: mixing ? null : mergeIgnoredAreas(parts),
        ),
      );
      voiceOvers.place(0, target);
      claimNoteImages(library, target, notes, pictures);
      result = target;
    } finally {
      if (joined.existsSync()) joined.deleteSync();
      if (pictures.existsSync()) pictures.deleteSync(recursive: true);
      voiceOvers.delete();
    }
  }
}
