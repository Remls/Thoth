import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../jobs/job.dart';
import '../library/library.dart';
import '../library/notes.dart';
import '../library/recording_meta.dart';
import '../library/trash.dart';
import '../media/media_tools.dart';
import '../subtitles/srt.dart';
import '../subtitles/transcript_edits.dart';
import '../voice_over/carried_voice_overs.dart';
import 'combine.dart';

final _familyStem = RegExp(r'^(.+?)(_\d+)?$');

/// The stem of [stem]'s family: the stem without a trailing `_<digits>`.
String familyBase(String stem) => _familyStem.firstMatch(stem)?[1] ?? stem;

/// The files next to [recording] with the same extension whose stem is the
/// family base or the base plus `_<n>`, in order. The unsuffixed file comes
/// first.
List<File> familyMembers(File recording) {
  final ext = p.extension(recording.path).toLowerCase();
  final base = familyBase(p.basenameWithoutExtension(recording.path));
  final suffixed = RegExp('^${RegExp.escape(base)}_(\\d+)\$');
  final found = <(int, File)>[];
  for (final f in recording.parent.listSync().whereType<File>()) {
    if (p.extension(f.path).toLowerCase() != ext) continue;
    final stem = p.basenameWithoutExtension(f.path);
    if (stem == base) {
      found.add((0, f));
    } else {
      final m = suffixed.firstMatch(stem);
      if (m != null) found.add((int.parse(m[1]!), f));
    }
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, f) in found) f];
}

/// The usual length of a chunk, in minutes.
const chunkTargetMinutes = 10;

/// The longest a chunk may be, in minutes.
const chunkMaxMinutes = 15;

/// How many chunks of [target] seconds a recording of [total] seconds is cut
/// into. A final piece shorter than [max] minus [target] is merged into the
/// chunk before it, so the last chunk is at most [max] long.
int planChunkCount(double total, double target, double max) {
  var count = (total.floor() / target.floor()).ceil();
  if (count < 1) count = 1;
  final last = total - (count - 1) * target;
  if (last < max - target && count > 1) count--;
  return count;
}

/// Why a family of [total] seconds cannot be split with these settings, or
/// null when it can.
String? splitProblem(double total, double target, double max) {
  if (!(target > 0 && target < max)) {
    return 'The target must be above zero and below the max.';
  }
  if (total <= max) {
    return 'Nothing to split: the total (${formatClock(total)}) is not above '
        'the max (${formatClock(max)}).';
  }
  return null;
}

/// The most chunks [describeSplit] names one by one.
const _listedChunks = 6;

/// What a split carries from the originals into the chunks: the family's
/// transcripts, translations, voice-overs, notes and tracks as if the
/// recordings were already joined end to end.
class SplitCarry {
  SplitCarry._({
    required this.problems,
    required this.transcript,
    required this.translations,
    required this.translationFurigana,
    required this.furigana,
    required this.missingTranslations,
    required this.voiceOvers,
    required this.missingVoiceOvers,
    required this.voices,
    required this.context,
    required this.notes,
    required this.tracks,
    required this.names,
    required this.lang,
    required this.summaries,
  });

  factory SplitCarry.of(List<CombinePart> parts) {
    final problems = parts.length > 1 ? combineProblems(parts) : <String>[];
    final ok = problems.isEmpty;
    final mapping = defaultSpeakerMapping(parts);
    final transcribed = ok && hasTranscripts(parts);
    return SplitCarry._(
      problems: problems,
      transcript: transcribed ? mergeCues(parts, mapping) : null,
      translations: {
        if (ok)
          for (final lang in mergedTranslationLangs(parts))
            lang: mergeTranslation(parts, mapping, lang),
      },
      translationFurigana: {
        if (ok)
          for (final lang in mergedTranslationLangs(parts))
            lang: ?mergeTranslationFurigana(parts, mapping, lang),
      },
      furigana: ok && mergesFurigana(parts)
          ? mergeCues(parts, mapping, from: (p) => p.furigana)
          : null,
      missingTranslations: transcribed
          ? partsMissingTranslations(parts)
          : const {},
      voiceOvers: ok ? joinedVoiceOverLangs(parts) : const [],
      missingVoiceOvers: ok ? partsMissingVoiceOvers(parts) : const {},
      voices: transcribed ? combinedVoices(parts, mapping) : const {},
      context: joinedContext(parts),
      notes: mergeNotes(parts),
      tracks: mergeTracks(parts),
      names: transcribed ? combinedSpeakerNames(parts, mapping) : const {},
      lang: parts.first.lang,
      summaries: parts.where((part) => part.hasSummary).length,
    );
  }

  /// The reasons the family cannot be joined. Empty when it can.
  final List<String> problems;
  final List<Cue>? transcript;

  /// The translations by language, English first.
  final Map<String, List<Cue>> translations;

  /// The carried translations that have readings, with them, by language.
  final Map<String, List<Cue>> translationFurigana;

  /// The transcript with readings, when every recording has them.
  final List<Cue>? furigana;

  /// For each translation that is not carried, the recordings that lack it.
  final Map<String, List<String>> missingTranslations;

  /// The languages of the carried voice-overs, English first.
  final List<String> voiceOvers;

  /// For each voice-over that is not carried, the recordings that lack it.
  final Map<String, List<String>> missingVoiceOvers;

  /// The voice of each speaker.
  final Map<String, String> voices;

  /// The recordings' notes about themselves for the model, joined.
  final String context;
  final List<Note> notes;
  final List<Track> tracks;
  final Map<String, String> names;
  final String lang;

  /// How many of the recordings have a summary.
  final int summaries;
}

/// The cues that start in the stretch from [start] to [end] seconds, with
/// times counted from [start]. A null [end] runs to the last cue.
List<Cue> cuesBetween(List<Cue> cues, double start, double? end) => [
  for (final cue in cues)
    if (cue.start >= start && (end == null || cue.start < end))
      Cue(cue.start - start, cue.end - start, cue.items),
];

/// The notes in the stretch from [start] to [end] seconds, with times counted
/// from [start].
List<Note> notesBetween(List<Note> notes, double start, double? end) => [
  for (final note in notes)
    if (note.time >= start && (end == null || note.time < end))
      note.copyWith(time: note.time - start),
];

/// [tracks] cut to the stretch from [start] to [end] seconds, with times
/// counted from [start]. A null [end] runs to the end of each track.
List<Track> tracksBetween(List<Track> tracks, double start, double? end) => [
  for (final track in tracks)
    Track(
      name: track.name,
      speech: [
        for (final s in track.speech)
          if (s.end > start && (end == null || s.start < end))
            (
              start: max(s.start, start) - start,
              end: (end == null ? s.end : min(s.end, end)) - start,
            ),
      ],
    ),
];

String _listed(List<String> items) => items.length < 2
    ? items.join()
    : '${items.take(items.length - 1).join(', ')} and ${items.last}';

/// What [carry] brings along, with [notes] of its notes, as the start of a
/// sentence, or null when it brings nothing. [languageName] gives a
/// language's name from its code.
({String text, bool plural})? carriedPhrase(
  SplitCarry carry, {
  required int notes,
  required String Function(String code) languageName,
}) {
  final carried = [
    if (carry.transcript != null) 'the transcript',
    if (carry.translations.isNotEmpty)
      translationsPhrase(carry.translations.keys.toList(), languageName),
    if (carry.voiceOvers.isNotEmpty)
      voiceOversPhrase(carry.voiceOvers, languageName),
    if (notes > 0) 'your $notes ${notes == 1 ? 'note' : 'notes'}',
  ];
  if (carried.isEmpty) return null;
  final text = _listed(carried);
  return (
    text: '${text[0].toUpperCase()}${text.substring(1)}',
    plural: carried.length > 1 || text.endsWith('notes'),
  );
}

/// A plain account of what splitting will do, one statement per entry.
/// [members] are the family's recordings with their lengths in seconds.
/// [languageName] gives a language's name from its code.
List<String> describeSplit(
  List<(String, double)> members,
  String base,
  String ext,
  double target,
  double max, {
  required SplitCarry carry,
  required String Function(String code) languageName,
}) {
  final total = members.fold(0.0, (sum, m) => sum + m.$2);
  final count = planChunkCount(total, target, max);
  final lines = <String>[];
  if (members.length > 1) {
    lines.add(
      'Joins ${members.length} recordings first, ${formatClock(total)} in '
      'total: ${[for (final (name, s) in members) '$name (${formatClock(s)})'].join(', ')}.',
    );
  }
  final last = total - (count - 1) * target;
  final source = members.length > 1 ? 'that' : '"${members.single.$1}$ext"';
  if (count <= _listedChunks) {
    final chunks = [
      for (var i = 0; i < count; i++)
        '${base}_${i + 1}$ext (${formatClock(i < count - 1 ? target : last)})',
    ];
    lines.add('Cuts $source into $count chunks: ${chunks.join(', ')}.');
  } else {
    lines.add(
      'Cuts $source into $count chunks, ${base}_1$ext to ${base}_$count$ext. '
      'Each is ${formatClock(target)} long and the last is '
      '${formatClock(last)}.',
    );
  }
  final carried = carriedPhrase(
    carry,
    notes: carry.notes.length,
    languageName: languageName,
  );
  if (carried != null) {
    lines.add(
      '${carried.text} ${carried.plural ? 'are' : 'is'} cut at the same points '
      'and kept with the chunks. A line that runs across a cut stays in the '
      'chunk where it starts.',
    );
  }
  for (final (what, missing) in [
    for (final MapEntry(:key, :value) in carry.missingTranslations.entries)
      (translationsPhrase([key], languageName), value),
    for (final MapEntry(:key, :value) in carry.missingVoiceOvers.entries)
      (voiceOversPhrase([key], languageName), value),
  ]) {
    lines.add(
      '${what[0].toUpperCase()}${what.substring(1)} is left out, because '
      '${missing.join(', ')} ${missing.length == 1 ? 'has' : 'have'} none.',
    );
  }
  if (carry.context.isNotEmpty) {
    lines.add('Each chunk keeps the context you wrote for the recording.');
  }
  if (carry.summaries > 0) {
    lines.add(
      'Summaries are not carried over (${carry.summaries} of the recordings '
      '${carry.summaries == 1 ? 'has' : 'have'} one). Generate new ones '
      'afterwards.',
    );
  }
  lines.add(
    '${members.length == 1 ? 'The original moves' : 'The ${members.length} originals move'} '
    'to the trash. You can restore ${members.length == 1 ? 'it' : 'them'} from there.',
  );
  return lines;
}

/// Joins a recording's family and cuts it into even chunks named
/// `<base>_1`, `<base>_2` and so on. Transcripts, translations, voice-overs,
/// notes and tracks are cut at the same points. The originals go to the
/// trash.
class RechunkJob extends Job {
  RechunkJob({
    required this.library,
    required this.recording,
    required this.targetSeconds,
    required this.maxSeconds,
    required this.media,
  }) {
    onCancel = () {
      media.cancel();
      _voiceOvers?.stop();
    };
  }

  final Library library;
  final File recording;
  final double targetSeconds;
  final double maxSeconds;
  final MediaTools media;

  CarriedVoiceOvers? _voiceOvers;

  /// The chunks written, once the job is done.
  List<File> chunks = const [];

  @override
  Future<void> perform() async {
    if (!(targetSeconds > 0 && targetSeconds < maxSeconds)) {
      throw const JobFailure('the target must be above zero and below the max');
    }
    final members = familyMembers(recording);
    final parts = [
      for (final m in members)
        CombinePart.load(library, m, await media.duration(m) ?? 0),
    ];
    final total = parts.fold(0.0, (sum, part) => sum + part.duration);
    if (total <= maxSeconds) {
      throw JobFailure(
        'the recordings total ${(total / 60).toStringAsFixed(1)} min, '
        'which is not above the max',
      );
    }
    final carry = SplitCarry.of(parts);
    if (carry.problems.isNotEmpty) throw JobFailure(carry.problems.first);

    final folder = recording.parent;
    final ext = p.extension(recording.path);
    final base = familyBase(p.basenameWithoutExtension(recording.path));
    File temp(String label) =>
        File(p.join(folder.path, '.$base.$label.tmp$ext'));

    final merged = temp('merge');
    final pieces = <File>[];
    final pictures = Directory(p.join(folder.path, '.$base.split.notes.tmp'));
    final voiceOvers = _voiceOvers = CarriedVoiceOvers(
      library: library,
      media: media,
      folder: Directory(p.join(folder.path, '.$base.split.voices.tmp')),
    );
    try {
      for (final part in parts) {
        stageNoteImages(library, part.file, part.notes, pictures);
      }
      File joined = members.first;
      if (members.length > 1) {
        setStatus('Joining ${members.length} recordings');
        await media.concat(members, merged);
        joined = merged;
      }
      final combined = await media.duration(joined) ?? total;
      final count = planChunkCount(combined, targetSeconds, maxSeconds);
      double start(int i) => i * targetSeconds;
      double? length(int i) => i < count - 1 ? targetSeconds : null;
      for (var i = 0; i < count; i++) {
        setParts(i, count);
        setStatus('Cutting chunk ${i + 1} of $count');
        final piece = temp('split${i + 1}');
        pieces.add(piece);
        await media.split(joined, piece, start: start(i), length: length(i));
      }

      if (carry.voiceOvers.isNotEmpty) {
        setStatus('Cutting the voice-overs');
        await voiceOvers.join(parts, carry.voiceOvers);
        for (var i = 0; i < count; i++) {
          final end = i < count - 1 ? start(i + 1) : null;
          await voiceOvers.cut(i, start: start(i), end: end);
        }
      }

      setParts(count, count);
      setStatus('Moving the originals to the trash');
      final importedAt = earliestImport(library, members);
      final importedFrom = sharedImportLink(library, members);
      final trash = Trash(library);
      for (final m in members) {
        trash.trashRecording(m);
      }
      chunks = [
        for (final (i, piece) in pieces.indexed)
          piece.renameSync(p.join(folder.path, '${base}_${i + 1}$ext')),
      ];
      pieces.clear();
      for (final (i, chunk) in chunks.indexed) {
        final end = i < count - 1 ? start(i + 1) : null;
        writeCarried(
          library,
          chunk,
          carry,
          start: start(i),
          end: end,
          pictures: pictures,
          cut: (cues) => cuesBetween(cues, start(i), end),
        );
        voiceOvers.place(i, chunk);
        markImported(library, chunk, at: importedAt, from: importedFrom);
      }
    } finally {
      for (final f in [merged, ...pieces]) {
        if (f.existsSync()) f.deleteSync();
      }
      if (pictures.existsSync()) pictures.deleteSync(recursive: true);
      voiceOvers.delete();
    }
  }
}

/// Writes the part of [carry] between [start] and [end] seconds next to
/// [recording], with its lines cut by [cut] and its note images taken from
/// [pictures]. A null [end] runs to the end.
void writeCarried(
  Library library,
  File recording,
  SplitCarry carry, {
  required double start,
  required double? end,
  required Directory pictures,
  required List<Cue> Function(List<Cue> cues) cut,
}) {
  void writeTo(File file, List<Cue> cues) => file
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(formatSrt(cues));

  final transcript = cut(carry.transcript ?? const []);
  if (transcript.isNotEmpty) {
    final srt = library.sidecarFile(recording, Sidecar.transcriptSrt);
    writeTo(srt, transcript);
    library
        .sidecarFile(recording, Sidecar.transcriptTxt)
        .writeAsStringSync(srtToPlaintext(formatSrt(transcript)));
  }
  for (final MapEntry(key: lang, value: cues) in carry.translations.entries) {
    final translation = cut(cues);
    if (translation.isNotEmpty) {
      writeTo(library.translationFile(recording, lang), translation);
    }
  }
  for (final MapEntry(key: lang, value: cues)
      in carry.translationFurigana.entries) {
    final readings = cut(cues);
    if (readings.isNotEmpty) {
      writeTo(library.translationFuriganaFile(recording, lang), readings);
    }
  }
  final furigana = cut(carry.furigana ?? const []);
  if (furigana.isNotEmpty) {
    writeTo(library.sidecarFile(recording, Sidecar.furigana), furigana);
  }
  final notes = notesBetween(carry.notes, start, end);
  updateMeta(
    library,
    recording,
    (m) => m.copyWith(
      lang: transcript.isEmpty ? null : carry.lang,
      context: carry.context,
      speakerNames: transcript.isEmpty ? null : carry.names,
      voices: transcript.isEmpty ? null : carry.voices,
      notes: notes,
      tracks: tracksBetween(carry.tracks, start, end),
    ),
  );
  claimNoteImages(library, recording, notes, pictures);
}
