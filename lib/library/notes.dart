import 'dart:io';

import 'package:flutter/foundation.dart' show mergeSort;
import 'package:path/path.dart' as p;

import '../on_screen_text/screen_text.dart';
import '../subtitles/srt.dart';
import 'library.dart';
import 'recording_meta.dart';

/// [name] when it is a plain, visible file name, else null.
String? _plainName(String? name) =>
    name != null && p.basename(name) == name && !name.startsWith('.')
    ? name
    : null;

/// A remark the user attached to a moment in a recording.
class Note {
  const Note({
    required this.id,
    required this.time,
    required this.text,
    this.image,
  });

  /// Null when [json] lacks a string `id` or a numeric `time`.
  static Note? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final time = json['time'];
    final text = json['text'];
    final image = json['image'];
    if (id is! String || time is! num) return null;
    return Note(
      id: id,
      time: time.toDouble(),
      text: text is String ? text : '',
      image: _plainName(image is String ? image : null),
    );
  }

  final String id;

  /// In seconds.
  final double time;
  final String text;

  /// A file name inside the sidecar's notes folder.
  final String? image;

  Note copyWith({double? time, String? text}) => Note(
    id: id,
    time: time ?? this.time,
    text: text ?? this.text,
    image: image,
  );

  Note withImage(String? image) =>
      Note(id: id, time: time, text: text, image: image);

  Map<String, dynamic> toJson() => {
    'id': id,
    'time': time,
    'text': text,
    if (image != null) 'image': image,
  };
}

String newNoteId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

/// Ordered by time.
List<Note> readNotes(Library library, File recording) =>
    readMeta(library, recording).notes;

/// Without notes, the file is removed.
void writeNotes(Library library, File recording, List<Note> notes) =>
    updateMeta(library, recording, (m) => m.copyWith(notes: notes));

/// Cue indexes, [Note]s and [ScreenText]s in reading order. A note or on-screen
/// text comes after the cue it starts in.
List<Object> transcriptRows(
  List<Cue> cues,
  List<Note> notes, [
  List<ScreenText> texts = const [],
]) {
  final between = <(double, Object)>[
    for (final text in texts) (text.start, text),
    for (final note in notes) (note.time, note),
  ];
  mergeSort(between, compare: (a, b) => a.$1.compareTo(b.$1));
  final rows = <Object>[];
  var next = 0;
  for (final (i, cue) in cues.indexed) {
    while (next < between.length && between[next].$1 < cue.start) {
      rows.add(between[next++].$2);
    }
    rows.add(i);
  }
  rows.addAll([for (final (_, row) in between.skip(next)) row]);
  return rows;
}

/// A line of summary input, naming the note's picture "Picture [picture]". Null
/// when the note has nothing to say.
String? noteLine(Note note, {int? picture}) {
  final text = note.text.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();
  final at = formatClock(note.time);
  if (text.isEmpty) return picture == null ? null : '[Picture $picture at $at]';
  return picture == null
      ? '[Note at $at: $text]'
      : '[Note at $at, with Picture $picture: $text]';
}

/// A line of summary input with [text] and when it shows.
String screenTextLine(ScreenText text) =>
    '[On screen at ${formatClock(text.start)}: '
    '${text.text.replaceAll(RegExp(r'\s*\n\s*'), ' / ').trim()}]';

/// The folder inside a recording's sidecar that holds its notes' pictures.
Directory noteImagesDir(Library library, File recording) =>
    Directory(p.join(library.sidecarDir(recording).path, 'notes'));

/// Null when the picture's file does not exist.
File? noteImage(Library library, File recording, Note note) {
  final name = note.image;
  if (name == null) return null;
  final file = File(p.join(noteImagesDir(library, recording).path, name));
  return file.existsSync() ? file : null;
}

/// Copies [source] into the notes folder and returns its file name.
String storeNoteImage(
  Library library,
  File recording,
  File source,
  String noteId,
) {
  final ext = p.extension(source.path).toLowerCase();
  final name = '$noteId${ext.isEmpty ? '.jpg' : ext}';
  final dir = noteImagesDir(library, recording)..createSync(recursive: true);
  source.copySync(p.join(dir.path, name));
  return name;
}

void removeNoteImage(Library library, File recording, Note note) {
  noteImage(library, recording, note)?.deleteSync();
}

/// Copies the pictures of [notes] into [staging].
void stageNoteImages(
  Library library,
  File recording,
  List<Note> notes,
  Directory staging,
) {
  for (final note in notes) {
    final image = noteImage(library, recording, note);
    if (image == null) continue;
    staging.createSync(recursive: true);
    image.copySync(p.join(staging.path, note.image));
  }
}

/// Moves staged pictures into the notes folder of [recording].
void claimNoteImages(
  Library library,
  File recording,
  List<Note> notes,
  Directory staging,
) {
  for (final note in notes) {
    final name = note.image;
    if (name == null) continue;
    final staged = File(p.join(staging.path, name));
    if (!staged.existsSync()) continue;
    final dir = noteImagesDir(library, recording)..createSync(recursive: true);
    staged.renameSync(p.join(dir.path, name));
  }
}
