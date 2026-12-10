import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'job.dart';
import 'library.dart';
import 'prompts.dart';
import 'recording_meta.dart';
import 'speaker_match.dart';
import 'srt.dart';
import 'text_generator.dart';
import 'transcript_edits.dart';

/// The speakers of [cues] a model can suggest names for: those with lines
/// that have no name and no track name.
List<String> speakersToName(List<Cue> cues, RecordingMeta meta) {
  final tracks = unnamedSuggestions(cues, meta);
  return [
    for (final s in speakerLineCounts(cues, meta.speakerOverrides).keys)
      if (!meta.speakerNames.containsKey(s) && !tracks.containsKey(s)) s,
  ];
}

/// The input for [speakerNamesPrompt]: the speakers in [names], the names
/// already given, and [cues] as timed lines with speaker moves applied.
String speakerNamesInput(
  List<Cue> cues,
  RecordingMeta meta,
  List<String> names,
) {
  final lines = [
    'Speakers to name: ${names.map((s) => 'Speaker $s').join(', ')}',
    if (meta.speakerNames.isNotEmpty) ...[
      'Names already known:',
      for (final MapEntry(:key, :value) in meta.speakerNames.entries)
        '- Speaker $key: $value',
    ],
    '',
    'Transcript:',
  ];
  for (var c = 0; c < cues.length; c++) {
    final time = formatClock(cues[c].start);
    for (var i = 0; i < cues[c].items.length; i++) {
      final speaker = effectiveSpeaker(cues, meta.speakerOverrides, c, i);
      final text = cues[c].items[i].text;
      lines.add(
        speaker == null ? '[$time] $text' : '[$time] Speaker $speaker: $text',
      );
    }
  }
  return lines.join('\n');
}

/// The suggestions in a model's [reply] to [speakerNamesPrompt], for the
/// speakers in [asked] only. Null when the reply is not the JSON asked for.
Map<String, NameSuggestion>? parseSpeakerNames(
  String reply,
  Iterable<String> asked,
) {
  final text = stripCodeFence(reply);
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end < start) return null;
  final Object? json;
  try {
    json = jsonDecode(text.substring(start, end + 1));
  } on FormatException {
    return null;
  }
  if (json is! Map || json['speakers'] is! List) return null;
  final wanted = asked.toSet();
  final result = <String, NameSuggestion>{};
  for (final entry in json['speakers'] as List) {
    if (entry is! Map) continue;
    final speaker = '${entry['speaker']}'
        .replaceFirst(RegExp(r'^\s*speaker\s*', caseSensitive: false), '')
        .trim();
    if (!wanted.contains(speaker)) continue;
    final suggestion = NameSuggestion.tryParse({
      ...entry,
      'time': _seconds(entry['time']),
    });
    if (suggestion != null) result[speaker] = suggestion;
  }
  return result;
}

/// [value] as seconds: a number, or a clock time such as `1:05` or
/// `1:02:05`. Null for anything else.
double? _seconds(Object? value) {
  if (value is num) return value.toDouble();
  if (value is! String) return null;
  final parts = value.trim().split(':');
  if (parts.length < 2 || parts.length > 3) return null;
  var total = 0.0;
  for (final part in parts) {
    final n = double.tryParse(part);
    if (n == null || n < 0) return null;
    total = total * 60 + n;
  }
  return total;
}

/// Asks a model for names for the unnamed speakers of a recording's
/// transcript and stores them in its metadata.
class SpeakerNamesJob extends Job {
  SpeakerNamesJob({
    required this.library,
    required this.recording,
    required this.generator,
    super.clientFactory,
  });

  final Library library;
  final File recording;
  final TextGenerator generator;

  /// The suggestions found, once the job is done.
  Map<String, NameSuggestion> found = const {};

  @override
  Future<void> perform() async {
    final srt = library.sidecarFile(recording, Sidecar.transcriptSrt);
    if (!srt.existsSync()) throw const JobFailure('no transcript yet');
    final cues = parseSrt(srt.readAsStringSync());
    final meta = readMeta(library, recording);
    final asked = speakersToName(cues, meta);
    if (asked.isEmpty) throw const JobFailure('every speaker has a name');
    setStatus('Suggesting names with ${generator.model}');
    final reply = StringBuffer();
    await for (final chunk in generator.generate(
      openClient(),
      prompt: withBackground(
        speakerNamesPrompt,
        title: p.basenameWithoutExtension(recording.path),
        note: meta.context,
      ),
      input: speakerNamesInput(cues, meta, asked),
      onThought: setThought,
      onTokens: addTokens,
    )) {
      reply.write(chunk);
    }
    final names = parseSpeakerNames(reply.toString(), asked);
    if (names == null) {
      final quoted = reply.toString().trim().replaceAll(RegExp(r'\s+'), ' ');
      throw JobFailure(
        'the model replied without names: "'
        '${quoted.length > 300 ? '${quoted.substring(0, 300)}…' : quoted}"',
      );
    }
    found = names;
    updateMeta(
      library,
      recording,
      (m) => m.copyWith(
        nameSuggestions: {
          for (final MapEntry(:key, :value) in m.nameSuggestions.entries)
            if (!asked.contains(key)) key: value,
          ...names,
        },
      ),
    );
  }
}
