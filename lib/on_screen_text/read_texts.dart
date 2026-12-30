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

/// Whether each of [patches] shows the same as one of [others].
bool showSameText(List<TextPatch> patches, List<TextPatch> others) =>
    patches.isNotEmpty && patches.every((patch) => others.any(patch.isSameAs));
