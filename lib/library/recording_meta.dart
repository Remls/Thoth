import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../languages/languages.dart';
import 'library.dart';
import 'notes.dart';

/// The `version` this app writes to `metadata.json`.
const metaVersion = 1;

/// A recording's `metadata.json`:
///
/// ```json
/// {
///   "version": 1,
///   "lang": "ja",
///   "context": "A note about the recording for the model",
///   "speakerNames": {"1": "Name"},
///   "speakerOverrides": {"3:0": "2"},
///   "notes": [{"id": "abc", "time": 12.5, "text": "…", "image": "abc.jpg"}],
///   "tracks": [{"name": "1-name", "speech": [[0, 5.2], [20, 25.75]]}],
///   "nameSuggestions": {
///     "2": {"name": "Name", "confidence": "likely", "reason": "…", "time": 4}
///   },
///   "nameHintHidden": true,
///   "trackNamesHidden": true,
///   "voices": {"1": "Kore"}
/// }
/// ```
///
/// - `version`: the format version, an integer. Written as [metaVersion], or
///   the version read when that is higher.
/// - `lang`: the transcript's language code. Absent when unknown.
/// - `context`: the user's note about the recording. Absent when empty.
/// - `speakerNames`: speaker number to the name the user gave it.
/// - `speakerOverrides`: `"<cue>:<line>"` to the speaker number the user
///   moved that line to.
/// - `notes`: the notes in the recording, ordered by time.
/// - `tracks`: the separate recordings this one was mixed from. Each has the
///   `name` of its file without the extension, and the `speech` between its
///   silences as `[start, end]` pairs in seconds, ordered by start and
///   written to the hundredth.
/// - `nameSuggestions`: speaker number to the name a model suggested for it,
///   with its `confidence` (`sure`, `likely` or `guess`), the `reason` it
///   gave, and the `time` in seconds of the line that shows it.
/// - `nameHintHidden`: whether the user turned down the offer to suggest
///   names for this recording.
/// - `trackNamesHidden`: whether the user closed the bar offering track names
///   as speaker names.
/// - `voices`: speaker number to the voice the user chose for it in
///   voice-overs. The empty key is for lines without a speaker.
/// - `importedAt`: when the recording came into the library, as an ISO time
///   in UTC to the second.
/// - `importedFrom`: the web link the recording was downloaded from.
///
/// Every key is optional, and empty values are left out. A missing file, an
/// unparseable one, or a key of the wrong type reads as the default. A map
/// entry that is not a string, a note without a string `id` and numeric
/// `time`, a track without a nonempty string `name`, a speech pair that is
/// not two numbers with the end after the start, a name suggestion without
/// a nonempty string `name`, an invalid `lang` and an `importedAt` that is
/// not an ISO time and an `importedFrom` that is not an http or https link are
/// dropped. Keys this app does not know are
/// kept as they are.
class RecordingMeta {
  const RecordingMeta({
    this.version = metaVersion,
    this.lang,
    this.context = '',
    this.speakerNames = const {},
    this.speakerOverrides = const {},
    this.notes = const [],
    this.tracks = const [],
    this.nameSuggestions = const {},
    this.nameHintHidden = false,
    this.trackNamesHidden = false,
    this.voices = const {},
    this.importedAt,
    this.importedFrom,
    this.unknown = const {},
  });

  factory RecordingMeta.fromJson(Object? json) {
    if (json is! Map) return const RecordingMeta();
    final version = json['version'];
    final lang = json['lang'];
    final context = json['context'];
    final notes = json['notes'];
    final tracks = json['tracks'];
    final suggestions = json['nameSuggestions'];
    final importedAt = json['importedAt'];
    final importedFrom = json['importedFrom'];
    return RecordingMeta(
      version: version is int ? max(version, metaVersion) : metaVersion,
      lang: lang is String && isValidLangCode(lang) ? lang : null,
      context: context is String ? context.trim() : '',
      speakerNames: _stringMap(json['speakerNames']),
      speakerOverrides: _stringMap(json['speakerOverrides']),
      notes: _sorted([
        if (notes is List)
          for (final entry in notes) ?Note.tryParse(entry),
      ]),
      tracks: [
        if (tracks is List)
          for (final entry in tracks) ?Track.tryParse(entry),
      ],
      nameSuggestions: {
        if (suggestions is Map)
          for (final MapEntry(:key, :value) in suggestions.entries)
            if (key is String) key: ?NameSuggestion.tryParse(value),
      },
      nameHintHidden: json['nameHintHidden'] == true,
      trackNamesHidden: json['trackNamesHidden'] == true,
      voices: _stringMap(json['voices']),
      importedAt: importedAt is String
          ? DateTime.tryParse(importedAt)?.toUtc()
          : null,
      importedFrom: importedFrom is String && isWebLink(importedFrom)
          ? importedFrom
          : null,
      unknown: {
        for (final MapEntry(:key, :value) in json.entries)
          if (key is String && !_known.contains(key)) key: value,
      },
    );
  }

  static const _known = {
    'version',
    'lang',
    'context',
    'speakerNames',
    'speakerOverrides',
    'notes',
    'tracks',
    'nameSuggestions',
    'nameHintHidden',
    'trackNamesHidden',
    'voices',
    'importedAt',
    'importedFrom',
  };

  final int version;
  final String? lang;
  final String context;
  final Map<String, String> speakerNames;
  final Map<String, String> speakerOverrides;
  final List<Note> notes;
  final List<Track> tracks;
  final Map<String, NameSuggestion> nameSuggestions;
  final bool nameHintHidden;
  final bool trackNamesHidden;
  final Map<String, String> voices;
  final DateTime? importedAt;
  final String? importedFrom;

  /// Keys from the file this app does not read, with their values.
  final Map<String, Object?> unknown;

  /// Whether there is nothing to store.
  bool get isEmpty =>
      lang == null &&
      context.isEmpty &&
      speakerNames.isEmpty &&
      speakerOverrides.isEmpty &&
      notes.isEmpty &&
      tracks.isEmpty &&
      nameSuggestions.isEmpty &&
      !nameHintHidden &&
      !trackNamesHidden &&
      voices.isEmpty &&
      importedAt == null &&
      importedFrom == null &&
      unknown.isEmpty;

  RecordingMeta copyWith({
    String? lang,
    String? context,
    Map<String, String>? speakerNames,
    Map<String, String>? speakerOverrides,
    List<Note>? notes,
    List<Track>? tracks,
    Map<String, NameSuggestion>? nameSuggestions,
    bool? nameHintHidden,
    bool? trackNamesHidden,
    Map<String, String>? voices,
    DateTime? importedAt,
    String? importedFrom,
  }) => RecordingMeta(
    version: version,
    lang: lang ?? this.lang,
    context: context?.trim() ?? this.context,
    speakerNames: speakerNames ?? this.speakerNames,
    speakerOverrides: speakerOverrides ?? this.speakerOverrides,
    notes: notes == null ? this.notes : _sorted(notes),
    tracks: tracks ?? this.tracks,
    nameSuggestions: nameSuggestions ?? this.nameSuggestions,
    nameHintHidden: nameHintHidden ?? this.nameHintHidden,
    trackNamesHidden: trackNamesHidden ?? this.trackNamesHidden,
    voices: voices ?? this.voices,
    importedAt: importedAt ?? this.importedAt,
    importedFrom: importedFrom ?? this.importedFrom,
    unknown: unknown,
  );

  Map<String, Object?> toJson() => {
    ...unknown,
    'version': version,
    'lang': ?lang,
    if (context.isNotEmpty) 'context': context,
    if (speakerNames.isNotEmpty) 'speakerNames': speakerNames,
    if (speakerOverrides.isNotEmpty) 'speakerOverrides': speakerOverrides,
    if (notes.isNotEmpty) 'notes': [for (final note in notes) note.toJson()],
    if (tracks.isNotEmpty)
      'tracks': [for (final track in tracks) track.toJson()],
    if (nameSuggestions.isNotEmpty)
      'nameSuggestions': {
        for (final MapEntry(:key, :value) in nameSuggestions.entries)
          key: value.toJson(),
      },
    if (nameHintHidden) 'nameHintHidden': true,
    if (trackNamesHidden) 'trackNamesHidden': true,
    if (voices.isNotEmpty) 'voices': voices,
    if (importedAt case final at?) 'importedAt': isoSeconds(at),
    'importedFrom': ?importedFrom,
  };
}

/// [time] as an ISO time in UTC to the second.
String isoSeconds(DateTime time) {
  final utc = time.toUtc();
  return DateTime.utc(
    utc.year,
    utc.month,
    utc.day,
    utc.hour,
    utc.minute,
    utc.second,
  ).toIso8601String().replaceFirst('.000Z', 'Z');
}

/// How sure a model is of a name it suggested.
enum Confidence {
  sure,
  likely,
  guess;

  /// The confidence called [name], or [guess] for any other value.
  static Confidence parse(Object? name) =>
      values.where((c) => c.name == name).firstOrNull ?? guess;
}

/// A name a model suggested for a speaker.
class NameSuggestion {
  const NameSuggestion({
    required this.name,
    this.confidence = Confidence.guess,
    this.reason = '',
    this.time,
  });

  /// The suggestion [json] describes, or null when it lacks a nonempty
  /// string `name`.
  static NameSuggestion? tryParse(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    final reason = json['reason'];
    final time = json['time'];
    if (name is! String || name.trim().isEmpty) return null;
    return NameSuggestion(
      name: name.trim(),
      confidence: Confidence.parse(json['confidence']),
      reason: reason is String ? reason.trim() : '',
      time: time is num && time >= 0 ? time.toDouble() : null,
    );
  }

  final String name;
  final Confidence confidence;
  final String reason;

  /// When the line that shows the name starts, in seconds.
  final double? time;

  Map<String, Object?> toJson() => {
    'name': name,
    'confidence': confidence.name,
    if (reason.isNotEmpty) 'reason': reason,
    if (time case final t?) 'time': _rounded(t),
  };
}

/// A stretch of a recording, in seconds from its start.
typedef Span = ({double start, double end});

/// One of the separate recordings a mixed recording was made from.
class Track {
  const Track({required this.name, this.speech = const []});

  /// The track [json] describes, or null when it lacks a nonempty string
  /// `name`. Speech pairs that are not two numbers with the end after the
  /// start are dropped.
  static Track? tryParse(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    final speech = json['speech'];
    if (name is! String || name.isEmpty) return null;
    return Track(
      name: name,
      speech: [
        if (speech is List)
          for (final pair in speech)
            if (pair case [num start, num end] when end > start)
              (start: start.toDouble(), end: end.toDouble()),
      ]..sort((a, b) => a.start.compareTo(b.start)),
    );
  }

  /// The track's file name without the extension.
  final String name;

  /// When the track has sound above its silences, ordered by start.
  final List<Span> speech;

  Map<String, Object?> toJson() => {
    'name': name,
    if (speech.isNotEmpty)
      'speech': [
        for (final s in speech) [_rounded(s.start), _rounded(s.end)],
      ],
  };
}

/// [seconds] to the hundredth, as an integer when it is whole.
num _rounded(double seconds) {
  final r = (seconds * 100).round() / 100;
  return r == r.roundToDouble() ? r.round() : r;
}

Map<String, String> _stringMap(Object? json) => {
  if (json is Map)
    for (final MapEntry(:key, :value) in json.entries)
      if (key is String && value is String) key: value,
};

List<Note> _sorted(List<Note> notes) =>
    [...notes]..sort((a, b) => a.time.compareTo(b.time));

/// [recording]'s metadata, or the defaults when it has none or it cannot be
/// read.
RecordingMeta readMeta(Library library, File recording) =>
    _read(library.sidecarFile(recording, Sidecar.metadata));

/// Applies [change] to [recording]'s metadata and stores the result,
/// removing the file when nothing is left. Returns the stored metadata.
RecordingMeta updateMeta(
  Library library,
  File recording,
  RecordingMeta Function(RecordingMeta meta) change,
) {
  final file = library.sidecarFile(recording, Sidecar.metadata);
  final next = change(_read(file));
  _write(file, next);
  return next;
}

/// When [recording] came into the library: its `importedAt`, else when the
/// file was last modified.
DateTime importedAtOf(Library library, File recording) =>
    readMeta(library, recording).importedAt ??
    recording.lastModifiedSync().toUtc();

/// The earliest [importedAtOf] among [recordings].
DateTime earliestImport(Library library, Iterable<File> recordings) =>
    [for (final file in recordings) importedAtOf(library, file)]
        .reduce((a, b) => a.isBefore(b) ? a : b);

/// The link every one of [recordings] was downloaded from, or null when
/// they do not all share one.
String? sharedImportLink(Library library, Iterable<File> recordings) {
  final links = {
    for (final file in recordings) readMeta(library, file).importedFrom,
  };
  return links.length == 1 ? links.single : null;
}

/// Records [at], or now, as when [recording] came into the library, and
/// [from] as the link it was downloaded from.
void markImported(
  Library library,
  File recording, {
  DateTime? at,
  String? from,
}) => updateMeta(
  library,
  recording,
  (m) => m.copyWith(importedAt: at ?? DateTime.now(), importedFrom: from),
);

/// Whether [text] is an http or https link.
bool isWebLink(String text) {
  final uri = Uri.tryParse(text);
  return uri != null &&
      (uri.isScheme('http') || uri.isScheme('https')) &&
      uri.host.isNotEmpty;
}

RecordingMeta _read(File file) {
  if (!file.existsSync()) return const RecordingMeta();
  try {
    return RecordingMeta.fromJson(jsonDecode(file.readAsStringSync()));
  } on FormatException {
    return const RecordingMeta();
  } on FileSystemException {
    return const RecordingMeta();
  }
}

void _write(File file, RecordingMeta meta) {
  if (meta.isEmpty) {
    if (file.existsSync()) file.deleteSync();
    return;
  }
  file.parent.createSync(recursive: true);
  final partial = File(p.join(file.parent.path, '.metadata.tmp.json'))
    ..writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(meta.toJson())}\n',
    );
  partial.renameSync(file.path);
}

/// The files older versions kept in a sidecar folder in place of
/// `metadata.json`.
const _legacyFiles = {
  'lang',
  'context.txt',
  'speakers.json',
  'speaker-overrides.json',
  'notes.json',
};

/// Moves the values of [_legacyFiles] in every sidecar folder under [root]
/// into that folder's `metadata.json`, then deletes those files. A value
/// `metadata.json` already has is kept. Unreadable files are deleted with
/// nothing moved.
void migrateSidecars(String root) {
  final dir = Directory(root);
  if (!dir.existsSync()) return;
  final folders = <String>{
    for (final entity in dir.listSync(recursive: true, followLinks: false))
      if (entity is File &&
          _legacyFiles.contains(p.basename(entity.path)) &&
          p.basename(entity.parent.path).startsWith('.'))
        entity.parent.path,
  };
  for (final folder in folders) {
    _migrateFolder(folder);
  }
  _fillImportedAt(Library(dir));
}

/// Gives each recording in [library] without an `importedAt` the time its
/// file was last modified.
void _fillImportedAt(Library library) {
  final root = library.root;
  final dirs = [
    root,
    for (final entity in root.listSync())
      if (entity is Directory && !p.basename(entity.path).startsWith('.'))
        entity,
  ];
  for (final dir in dirs) {
    for (final file in dir.listSync().whereType<File>()) {
      final name = p.basename(file.path);
      if (name.startsWith('.') || !library.isMediaName(name)) continue;
      if (readMeta(library, file).importedAt != null) continue;
      markImported(library, file, at: file.lastModifiedSync());
    }
  }
}

void _migrateFolder(String folder) {
  File legacy(String name) => File(p.join(folder, name));
  String? text(String name) {
    final file = legacy(name);
    if (!file.existsSync()) return null;
    try {
      return file.readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  Object? json(String name) {
    final content = text(name);
    if (content == null) return null;
    try {
      return jsonDecode(content);
    } on FormatException {
      return null;
    }
  }

  final old = RecordingMeta.fromJson({
    'lang': text('lang')?.trim(),
    'context': text('context.txt'),
    'speakerNames': json('speakers.json'),
    'speakerOverrides': json('speaker-overrides.json'),
    'notes': json('notes.json'),
  });
  final file = File(p.join(folder, Sidecar.metadata.fileName));
  final current = _read(file);
  _write(
    file,
    current.copyWith(
      lang: current.lang ?? old.lang,
      context: current.context.isEmpty ? old.context : null,
      speakerNames: current.speakerNames.isEmpty ? old.speakerNames : null,
      speakerOverrides: current.speakerOverrides.isEmpty
          ? old.speakerOverrides
          : null,
      notes: current.notes.isEmpty ? old.notes : null,
    ),
  );
  for (final name in _legacyFiles) {
    final file = legacy(name);
    if (file.existsSync()) file.deleteSync();
  }
}
