import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../library/library.dart';
import 'detected_texts.dart';
import 'text_patch.dart';

/// The texts of a video read so far, by what they look like.
class ReadTexts {
  ReadTexts();

  /// What [toJson] gave.
  ReadTexts.fromJson(List<Object?> json) {
    for (final entry in json) {
      final read = entry! as Map<String, Object?>;
      add([
        for (final patch in read['patches']! as List)
          TextPatch.fromJson(patch as Map<String, Object?>),
      ], read['text']! as String);
    }
  }

  final _texts = <(List<TextPatch>, String)>[];

  int get length => _texts.length;

  void add(List<TextPatch> patches, String text) => _texts.add((patches, text));

  /// What the text in [patches] says, or null when it is not read yet.
  String? of(List<TextPatch> patches) {
    for (final (read, text) in _texts) {
      if (showSameText(patches, read)) return text;
    }
    return null;
  }

  List<Object?> toJson() => [
    for (final (patches, text) in _texts)
      {
        'text': text,
        'patches': [for (final patch in patches) patch.toJson()],
      },
  ];
}

/// Where [SavedReadings] are kept for [recording].
File readingsFile(Library library, File recording) =>
    File(p.join(library.sidecarDir(recording).path, '.onscreen.read.tmp.json'));

/// The texts read in a video, saved in its sidecar folder. They count only for
/// the same video, [model] and [prompt].
class SavedReadings {
  SavedReadings(
    Library library,
    this.recording, {
    required this.model,
    required this.prompt,
  }) : _file = readingsFile(library, recording);

  final File recording;
  final String model;
  final String prompt;
  final File _file;

  /// Null when there are none.
  ReadTexts? load() {
    try {
      final saved = jsonDecode(_file.readAsStringSync()) as Map;
      if (saved['source'] == sourceStamp(recording) &&
          saved['model'] == model &&
          saved['prompt'] == prompt) {
        return .fromJson(saved['texts'] as List);
      }
    } on Object {
      // Reads them again.
    }
    return null;
  }

  void save(ReadTexts texts) {
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(
      jsonEncode({
        'source': sourceStamp(recording),
        'model': model,
        'prompt': prompt,
        'texts': texts.toJson(),
      }),
    );
  }
}

/// Deletes what was read in [recording].
void deleteReadings(Library library, File recording) {
  final file = readingsFile(library, recording);
  if (file.existsSync()) file.deleteSync();
}
