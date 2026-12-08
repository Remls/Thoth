import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'languages.dart';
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
///   "notes": [{"id": "abc", "time": 12.5, "text": "…", "image": "abc.jpg"}]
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
///
/// Every key is optional, and empty values are left out. A missing file, an
/// unparseable one, or a key of the wrong type reads as the default. A map
/// entry that is not a string, a note without a string `id` and numeric
/// `time`, and an invalid `lang` are dropped. Keys this app does not know are
/// kept as they are.
class RecordingMeta {
  const RecordingMeta({
    this.version = metaVersion,
    this.lang,
    this.context = '',
    this.speakerNames = const {},
    this.speakerOverrides = const {},
    this.notes = const [],
    this.unknown = const {},
  });

  factory RecordingMeta.fromJson(Object? json) {
    if (json is! Map) return const RecordingMeta();
    final version = json['version'];
    final lang = json['lang'];
    final context = json['context'];
    final notes = json['notes'];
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
  };

  final int version;
  final String? lang;
  final String context;
  final Map<String, String> speakerNames;
  final Map<String, String> speakerOverrides;
  final List<Note> notes;

  /// Keys from the file this app does not read, with their values.
  final Map<String, Object?> unknown;

  /// Whether there is nothing to store.
  bool get isEmpty =>
      lang == null &&
      context.isEmpty &&
      speakerNames.isEmpty &&
      speakerOverrides.isEmpty &&
      notes.isEmpty &&
      unknown.isEmpty;

  RecordingMeta copyWith({
    String? lang,
    String? context,
    Map<String, String>? speakerNames,
    Map<String, String>? speakerOverrides,
    List<Note>? notes,
  }) => RecordingMeta(
    version: version,
    lang: lang ?? this.lang,
    context: context?.trim() ?? this.context,
    speakerNames: speakerNames ?? this.speakerNames,
    speakerOverrides: speakerOverrides ?? this.speakerOverrides,
    notes: notes == null ? this.notes : _sorted(notes),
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
  };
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
