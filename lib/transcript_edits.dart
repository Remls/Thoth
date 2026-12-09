import 'dart:io';

import 'library.dart';
import 'recording_meta.dart';
import 'srt.dart';

String _timestamp(double seconds) {
  final ms = (seconds * 1000).round();
  String pad(int v, int w) => v.toString().padLeft(w, '0');
  return '${pad(ms ~/ 3600000, 2)}:${pad(ms % 3600000 ~/ 60000, 2)}:'
      '${pad(ms % 60000 ~/ 1000, 2)},${pad(ms % 1000, 3)}';
}

/// [cues] as SRT text, numbered from 1.
String formatSrt(List<Cue> cues) {
  final out = StringBuffer();
  for (final (i, cue) in cues.indexed) {
    if (i > 0) out.writeln();
    out.writeln(i + 1);
    out.writeln('${_timestamp(cue.start)} --> ${_timestamp(cue.end)}');
    for (final item in cue.items) {
      out.writeln(
        item.speaker == null
            ? item.text
            : 'Speaker ${item.speaker}: ${item.text}',
      );
    }
  }
  return out.toString();
}

/// The speaker shown for line [item] of cue [cue]: a manual change when there
/// is one, else the SRT's own label.
String? effectiveSpeaker(
  List<Cue> cues,
  Map<String, String> overrides,
  int cue,
  int item,
) {
  return overrides['$cue:$item'] ?? cues[cue].items[item].speaker;
}

/// How many lines each speaker has, keyed by speaker id in numeric order.
Map<String, int> speakerLineCounts(
  List<Cue> cues,
  Map<String, String> overrides,
) {
  final counts = <String, int>{};
  for (var c = 0; c < cues.length; c++) {
    for (var i = 0; i < cues[c].items.length; i++) {
      final speaker = effectiveSpeaker(cues, overrides, c, i);
      if (speaker != null) counts[speaker] = (counts[speaker] ?? 0) + 1;
    }
  }
  final ids = counts.keys.toList()
    ..sort((a, b) {
      final x = int.tryParse(a);
      final y = int.tryParse(b);
      return x != null && y != null ? x.compareTo(y) : a.compareTo(b);
    });
  return {for (final id in ids) id: counts[id]!};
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

/// Edits to a recording's stored transcript, translations and speaker files.
class TranscriptEditor {
  TranscriptEditor(this.library, this.recording);

  final Library library;
  final File recording;

  List<Cue> _cues(Sidecar key) => _read(library.sidecarFile(recording, key));

  List<Cue> _read(File srt) => parseSrt(srt.readAsStringSync());

  Map<String, String> _overrides() => {
    ...readMeta(library, recording).speakerOverrides,
  };

  void _writeOverrides(Map<String, String> overrides) => updateMeta(
    library,
    recording,
    (m) => m.copyWith(speakerOverrides: overrides),
  );

  /// Replaces the text of line [item] of cue [cue] in the transcript, or in
  /// the translation into [translation] when given. Editing the transcript
  /// also refreshes its plain-text copy. The line loses its readings.
  void setText(int cue, int item, String rawText, {String? translation}) {
    final text = rawText.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();
    if (text.isEmpty) throw const LibraryException('Enter some text');
    final file = translation == null
        ? library.sidecarFile(recording, Sidecar.transcriptSrt)
        : library.translationFile(recording, translation);
    final cues = _read(file);
    final items = cues[cue].items;
    items[item] = CueItem(items[item].speaker, text);
    final srt = formatSrt(cues);
    file.writeAsStringSync(srt);
    if (translation == null) {
      library
          .sidecarFile(recording, Sidecar.transcriptTxt)
          .writeAsStringSync(srtToPlaintext(srt));
    }
    final furigana = translation == null
        ? library.sidecarFile(recording, Sidecar.furigana)
        : library.translationFuriganaFile(recording, translation);
    if (furigana.existsSync()) {
      final withReadings = _read(furigana);
      if (cue < withReadings.length && item < withReadings[cue].items.length) {
        final items = withReadings[cue].items;
        items[item] = CueItem(items[item].speaker, text);
        furigana.writeAsStringSync(formatSrt(withReadings));
      }
    }
  }

  /// Names [speaker] for this recording. An empty name removes it.
  void setSpeakerName(String speaker, String rawName) =>
      setSpeakerNames({speaker: rawName});

  /// Names each speaker in [rawNames] for this recording in one write. An
  /// empty name removes it.
  void setSpeakerNames(Map<String, String> rawNames) {
    final names = {...readMeta(library, recording).speakerNames};
    for (final MapEntry(key: speaker, value: rawName) in rawNames.entries) {
      final name = rawName.trim();
      if (name.isEmpty) {
        names.remove(speaker);
      } else {
        names[speaker] = name;
      }
    }
    updateMeta(library, recording, (m) => m.copyWith(speakerNames: names));
  }

  void _setOverride(
    List<Cue> cues,
    Map<String, String> overrides,
    int cue,
    int item,
    String speaker,
  ) {
    if (cues[cue].items[item].speaker == speaker) {
      overrides.remove('$cue:$item');
    } else {
      overrides['$cue:$item'] = speaker;
    }
  }

  /// Assigns line [item] of cue [cue] to [speaker].
  void setLineSpeaker(int cue, int item, String speaker) {
    final cues = _cues(Sidecar.transcriptSrt);
    final overrides = _overrides();
    _setOverride(cues, overrides, cue, item, speaker);
    _writeOverrides(overrides);
  }

  /// Assigns each of [lines], (cue, item) pairs, to [speaker].
  void setLinesSpeaker(Iterable<(int, int)> lines, String speaker) {
    final cues = _cues(Sidecar.transcriptSrt);
    final overrides = _overrides();
    for (final (cue, item) in lines) {
      _setOverride(cues, overrides, cue, item, speaker);
    }
    _writeOverrides(overrides);
  }

  /// Reassigns lines according to [mapping], from current speaker to new
  /// speaker, starting at line [fromItem] of cue [fromCue] and running to the
  /// end. Lines of speakers not in [mapping] are left alone.
  void remapSpeakers(
    Map<String, String> mapping, {
    int fromCue = 0,
    int fromItem = 0,
  }) {
    final cues = _cues(Sidecar.transcriptSrt);
    final overrides = _overrides();
    for (var c = fromCue; c < cues.length; c++) {
      for (var i = c == fromCue ? fromItem : 0; i < cues[c].items.length; i++) {
        final target = mapping[effectiveSpeaker(cues, overrides, c, i)];
        if (target != null) _setOverride(cues, overrides, c, i, target);
      }
    }
    _writeOverrides(overrides);
  }

  /// Gives every line of [a] to [b] and every line of [b] to [a].
  void swapSpeakers(String a, String b) => remapSpeakers({a: b, b: a});

  /// Gives every line of [from] to [into].
  void mergeSpeakers(String from, String into) => remapSpeakers({from: into});

  /// Drops every manual speaker change, back to the transcript's own labels.
  void resetSpeakerChanges() => _writeOverrides({});

  /// Times cue [cue] from [start] to [end] seconds in the transcript, every
  /// translation and the readings.
  void setCueTimes(int cue, double start, double end) {
    for (final file in [
      library.sidecarFile(recording, Sidecar.transcriptSrt),
      library.sidecarFile(recording, Sidecar.furigana),
      for (final lang in library.translationLangs(recording)) ...[
        library.translationFile(recording, lang),
        library.translationFuriganaFile(recording, lang),
      ],
    ]) {
      if (!file.existsSync()) continue;
      final cues = _read(file);
      if (cue >= cues.length) continue;
      cues[cue] = Cue(start, end, cues[cue].items);
      file.writeAsStringSync(formatSrt(cues));
    }
  }

  /// Removes [lines], each a (cue, item) pair, from the transcript, every
  /// translation and the readings. A cue left with no lines is removed.
  /// Manual speaker changes move with the lines that remain.
  void deleteLines(Iterable<(int, int)> lines) {
    final doomed = lines.toSet();
    if (doomed.isEmpty) return;
    final (transcript, moved) = _withoutLines(
      _cues(Sidecar.transcriptSrt),
      doomed,
    );
    final srt = formatSrt(transcript);
    library
        .sidecarFile(recording, Sidecar.transcriptSrt)
        .writeAsStringSync(srt);
    library
        .sidecarFile(recording, Sidecar.transcriptTxt)
        .writeAsStringSync(srtToPlaintext(srt));

    for (final file in [
      for (final lang in library.translationLangs(recording)) ...[
        library.translationFile(recording, lang),
        library.translationFuriganaFile(recording, lang),
      ],
      library.sidecarFile(recording, Sidecar.furigana),
    ]) {
      if (!file.existsSync()) continue;
      final (cues, _) = _withoutLines(_read(file), doomed);
      file.writeAsStringSync(formatSrt(cues));
    }

    final overrides = _overrides();
    _writeOverrides({
      for (final MapEntry(:key, :value) in overrides.entries)
        ?moved[key]: value,
    });
  }
}

/// [cues] without [doomed] lines, and where each remaining line moved, as
/// "cue:item" keys from old to new. Cues left empty are dropped.
(List<Cue>, Map<String, String>) _withoutLines(
  List<Cue> cues,
  Set<(int, int)> doomed,
) {
  final kept = <Cue>[];
  final moved = <String, String>{};
  for (final (c, cue) in cues.indexed) {
    final items = <CueItem>[];
    for (final (i, item) in cue.items.indexed) {
      if (doomed.contains((c, i))) continue;
      moved['$c:$i'] = '${kept.length}:${items.length}';
      items.add(item);
    }
    if (items.isNotEmpty) kept.add(Cue(cue.start, cue.end, items));
  }
  return (kept, moved);
}
