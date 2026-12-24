import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'library.dart';

/// The saved parts of an unfinished transcription, in a sidecar folder.
const transcriptPartsFile = '.transcript.parts.tmp.json';

/// The names of copies in a sidecar folder that are made again when needed.
final _keptCopies = {
  Sidecar.playbackVideo.fileName,
  Sidecar.playbackSound.fileName,
  Sidecar.transcriptionAudio.fileName,
  Sidecar.transcriptionAudioInfo.fileName,
};

/// The saved speech of an unfinished voice-over, in a sidecar folder.
final _voiceOverParts = RegExp(r'^\.voiceover\.\w+\.parts\.tmp\.');

bool _isTmpName(String name) => name.startsWith('.') && name.contains('.tmp');

/// Whether [path] is a working file in a sidecar folder: a copy made again
/// when needed, one being made, or a job's temporary file.
bool isWorkingFile(String path) {
  final name = p.basename(path);
  return p.basename(p.dirname(path)).startsWith('.') &&
      (_keptCopies.contains(name) ||
          name.startsWith('.partial-') ||
          _isTmpName(name));
}

/// Whether [entity] can be deleted to free space. The saved parts of
/// unfinished jobs are kept.
bool _isTemporary(FileSystemEntity entity) {
  final name = p.basename(entity.path);
  if (name == transcriptPartsFile || _voiceOverParts.hasMatch(name)) {
    return false;
  }
  return entity is Directory
      ? _isTmpName(name)
      : isWorkingFile(entity.path) || _isTmpName(name);
}

/// The temporary files under the library at [root] and in the app's cache
/// folder [cache], other than those in [keep], and their size in bytes.
({List<String> paths, int bytes}) findTemporaryFiles(
  String root,
  String cache, {
  Set<String> keep = const {},
}) {
  final found = <FileSystemEntity>[];
  final rootDir = Directory(root);
  if (rootDir.existsSync()) {
    final taken = <String>[];
    for (final e in rootDir.listSync(recursive: true)) {
      if (taken.any((dir) => p.isWithin(dir, e.path))) continue;
      if (!_isTemporary(e) || keep.contains(e.path)) continue;
      found.add(e);
      if (e is Directory) taken.add(e.path);
    }
  }
  void addCache(Directory dir) {
    for (final e in dir.listSync()) {
      if (keep.contains(e.path)) continue;
      if (e is Directory && keep.any((k) => p.isWithin(e.path, k))) {
        addCache(e);
      } else {
        found.add(e);
      }
    }
  }

  final cacheDir = Directory(cache);
  if (cacheDir.existsSync()) addCache(cacheDir);
  return (
    paths: [for (final e in found) e.path],
    bytes: found.fold(0, (sum, e) => sum + _sizeOf(e)),
  );
}

int _sizeOf(FileSystemEntity entity) {
  try {
    if (entity is File) return entity.lengthSync();
    if (entity is Directory) {
      return entity
          .listSync(recursive: true)
          .whereType<File>()
          .fold(0, (sum, f) => sum + f.lengthSync());
    }
  } on FileSystemException {
    return 0;
  }
  return 0;
}

/// [findTemporaryFiles] on a background isolate.
Future<({List<String> paths, int bytes})> scanTemporaryFiles(
  String root,
  String cache, {
  Set<String> keep = const {},
}) => Isolate.run(() => findTemporaryFiles(root, cache, keep: keep));

/// Deletes [paths], skipping any that are gone or cannot be deleted.
Future<void> deleteTemporaryFiles(List<String> paths) => Isolate.run(() {
  for (final path in paths) {
    try {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        Directory(path).deleteSync(recursive: true);
      } else if (type != FileSystemEntityType.notFound) {
        File(path).deleteSync();
      }
    } on FileSystemException {
      continue;
    }
  }
});

/// The size in bytes of every file under [path], on a background isolate.
Future<int> folderSize(String path) =>
    Isolate.run(() => _sizeOf(Directory(path)));
