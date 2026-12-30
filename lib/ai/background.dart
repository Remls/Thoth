import 'dart:io';

import 'package:path/path.dart' as p;

import '../library/library.dart';
import '../library/recording_meta.dart';
import 'prompts.dart';

/// [prompt] after what is known about [recording]: its file name, the user's
/// note, and the title and description of the video it is from.
String aboutRecording(String prompt, Library library, File recording) {
  final meta = readMeta(library, recording);
  return withBackground(
    prompt,
    title: p.basenameWithoutExtension(recording.path),
    note: meta.context,
    originalTitle: meta.originalTitle,
    description: meta.description,
  );
}
