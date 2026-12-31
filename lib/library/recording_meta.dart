import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../languages/languages.dart';
import '../on_screen_text/ignored_area.dart';
import 'library.dart';
import 'notes.dart';

/// The `version` this app writes to `metadata.json`.
const metaVersion = 1;

/// A recording's `metadata.json`. Every key is optional and empty values are
/// left out. What cannot be read is the default, and keys the app does not know
/// are kept.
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
    this.ignoredAreas = const [],
    this.importedAt,
    this.importedFrom,
    this.originalTitle,
    this.description = '',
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
    final ignoredAreas = json['ignoredAreas'];
    final importedAt = json['importedAt'];
    final importedFrom = json['importedFrom'];
    final originalTitle = json['originalTitle'];
    final description = json['description'];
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
      ignoredAreas: [
        if (ignoredAreas is List)
          for (final entry in ignoredAreas) ?IgnoredArea.tryParse(entry),
      ],
      importedAt: importedAt is String
          ? DateTime.tryParse(importedAt)?.toUtc()
          : null,
      importedFrom: importedFrom is String && isWebLink(importedFrom)
          ? importedFrom
          : null,
      originalTitle: originalTitle is String ? _filled(originalTitle) : null,
      description: description is String ? description.trim() : '',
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
    'ignoredAreas',
    'importedAt',
    'importedFrom',
    'originalTitle',
    'description',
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
  final List<IgnoredArea> ignoredAreas;
  final DateTime? importedAt;
  final String? importedFrom;

  /// The title of the video on its site.
  final String? originalTitle;

  /// What the uploader wrote about the video.
  final String description;

  /// Keys the app does not know, with their values.
  final Map<String, Object?> unknown;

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
      ignoredAreas.isEmpty &&
      importedAt == null &&
      importedFrom == null &&
      originalTitle == null &&
      description.isEmpty &&
      unknown.isEmpty;

  /// An empty [originalTitle] removes it.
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
    List<IgnoredArea>? ignoredAreas,
    DateTime? importedAt,
    String? importedFrom,
    String? originalTitle,
    String? description,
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
    ignoredAreas: ignoredAreas ?? this.ignoredAreas,
    importedAt: importedAt ?? this.importedAt,
    importedFrom: importedFrom ?? this.importedFrom,
    originalTitle: originalTitle == null
        ? this.originalTitle
        : _filled(originalTitle),
    description: description?.trim() ?? this.description,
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
    if (ignoredAreas.isNotEmpty)
      'ignoredAreas': [for (final area in ignoredAreas) area.toJson()],
    if (importedAt case final at?) 'importedAt': isoSeconds(at),
    'importedFrom': ?importedFrom,
    'originalTitle': ?originalTitle,
    if (description.isNotEmpty) 'description': description,
  };
}

/// [text] trimmed, or null when nothing is left.
String? _filled(String? text) {
  final trimmed = text?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

/// In UTC to the second.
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

  /// [guess] for any other value.
  static Confidence parse(Object? name) =>
      values.where((c) => c.name == name).firstOrNull ?? guess;
}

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

  /// Null when [json] lacks a name. Bad speech pairs are dropped.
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

  final String name;

  /// The stretches with sound above silence, ordered by start.
  final List<Span> speech;

  Map<String, Object?> toJson() => {
    'name': name,
    if (speech.isNotEmpty)
      'speech': [
        for (final s in speech) [_rounded(s.start), _rounded(s.end)],
      ],
  };
}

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

/// [recording]'s metadata. It is the defaults when there is none or it cannot
/// be read.
RecordingMeta readMeta(Library library, File recording) =>
    _read(library.sidecarFile(recording, Sidecar.metadata));

/// Applies [change] to [recording]'s metadata and stores it. The file is
/// removed when nothing is left.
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

/// When [recording] was imported, else when the file was last modified.
DateTime importedAtOf(Library library, File recording) =>
    readMeta(library, recording).importedAt ??
    recording.lastModifiedSync().toUtc();

DateTime earliestImport(Library library, Iterable<File> recordings) =>
    [for (final file in recordings) importedAtOf(library, file)]
        .reduce((a, b) => a.isBefore(b) ? a : b);

/// The video a recording was downloaded from.
typedef ImportSource = ({String? link, String? title, String description});

/// The link and title all of [recordings] share, each null when they do not,
/// and their different descriptions, joined.
ImportSource sharedSource(Library library, Iterable<File> recordings) {
  final metas = [for (final file in recordings) readMeta(library, file)];
  String? shared(String? Function(RecordingMeta) of) {
    final values = metas.map(of).toSet();
    return values.length == 1 ? values.single : null;
  }

  return (
    link: shared((m) => m.importedFrom),
    title: shared((m) => m.originalTitle),
    description: {
      for (final meta in metas)
        if (meta.description.isNotEmpty) meta.description,
    }.join('\n\n'),
  );
}

/// Stores [at], or now, as the import time, and [source] as where it is from.
void markImported(
  Library library,
  File recording, {
  DateTime? at,
  ImportSource? source,
}) => updateMeta(
  library,
  recording,
  (m) => m.copyWith(
    importedAt: at ?? DateTime.now(),
    importedFrom: source?.link,
    originalTitle: source?.title,
    description: source?.description,
  ),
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

const _legacyFiles = {
  'lang',
  'context.txt',
  'speakers.json',
  'speaker-overrides.json',
  'notes.json',
};

/// Moves the values of [_legacyFiles] under [root] into `metadata.json` and
/// deletes those files. Values `metadata.json` already has are kept, and what
/// cannot be read is dropped.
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

/// Gives each recording without an `importedAt` the file's last-modified time.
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
