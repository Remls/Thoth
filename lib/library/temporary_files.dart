import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'library.dart';

/// The saved parts of an unfinished transcription.
const transcriptPartsFile = '.transcript.parts.tmp.json';

final _keptCopies = {
  Sidecar.playbackVideo.fileName,
  Sidecar.playbackSound.fileName,
  Sidecar.transcriptionAudio.fileName,
  Sidecar.transcriptionAudioInfo.fileName,
};

bool _isTmpName(String name) => name.startsWith('.') && name.contains('.tmp');

/// Whether [name] is that of the saved parts of an unfinished job.
bool _isPartsName(String name) =>
    name.startsWith('.') && name.contains('.parts.tmp');

/// Whether [path] is a temporary file in a sidecar folder, or a copy that is
/// made again when needed.
bool isWorkingFile(String path) {
  final name = p.basename(path);
  final folder = p.basename(p.dirname(path));
  return folder.startsWith('.') &&
      (_keptCopies.contains(name) ||
          name.startsWith('.partial-') ||
          _isTmpName(name) ||
          _isTmpName(folder));
}

/// Whether [entity] can be deleted to free space. The saved parts of
/// unfinished jobs are kept.
bool _isTemporary(FileSystemEntity entity) {
  final name = p.basename(entity.path);
  if (_isPartsName(name)) return false;
  if (_isPartsName(p.basename(p.dirname(entity.path)))) return false;
  return entity is Directory
      ? _isTmpName(name)
      : isWorkingFile(entity.path) || _isTmpName(name);
}

/// The temporary files in the library at [root] and in [cache], except those in
/// [keep], and their size in bytes.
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

Future<({List<String> paths, int bytes})> scanTemporaryFiles(
  String root,
  String cache, {
  Set<String> keep = const {},
}) => Isolate.run(() => findTemporaryFiles(root, cache, keep: keep));

/// Skips files that are gone or cannot be deleted.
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

/// In bytes.
Future<int> folderSize(String path) =>
    Isolate.run(() => _sizeOf(Directory(path)));
