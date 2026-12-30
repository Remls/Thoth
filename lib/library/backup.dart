import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../languages/languages.dart';
import '../subtitles/srt.dart';
import 'library.dart';
import 'recording_meta.dart';
import 'temporary_files.dart';
import 'trash.dart';

const _trashDir = '.trash';
const _macResourceDir = '__MACOSX';
const _ignoredNames = {'.DS_Store', '.gitkeep'};

/// The folder a zip of the whole library wraps its entries in.
const _wrapperDir = 'audios';

/// Deflate level for text sidecars. Media is stored without compression.
const _textLevel = 6;

enum RestoreMode { merge, replace }

class RestoreResult {
  const RestoreResult({
    required this.added,
    required this.skipped,
    required this.repaired,
    this.languages,
  });

  final int added;

  final int skipped;

  /// SRT files whose timestamps or speaker lines were repaired.
  final int repaired;

  /// The zip's language list, which is merged rather than restored.
  final String? languages;
}

class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Bytes handled so far of a task's total.
typedef ByteProgress = void Function(int done, int total);

/// Reports through [onProgress] once per whole percent.
class _Progress {
  _Progress(this.total, this.onProgress);

  final int total;
  final ByteProgress onProgress;
  int _done = 0;
  int _lastPercent = -1;

  void add(int amount) {
    _done += amount;
    final percent = total == 0 ? 100 : (_done * 100 ~/ total).clamp(0, 100);
    if (percent == _lastPercent) return;
    _lastPercent = percent;
    onProgress(_done, total);
  }

  void finish() => onProgress(total, total);
}

/// Writes [filePaths] into a zip, named relative to [basePath]. [languages]
/// becomes the zip's language list file.
void createArchive(
  String basePath,
  List<String> filePaths,
  String zipPath,
  ByteProgress onProgress, {
  String? languages,
}) {
  final files = [for (final path in filePaths) File(path)]
    ..sort((a, b) => a.path.compareTo(b.path));
  final library = Library(Directory(basePath));
  final progress = _Progress(
    files.fold(0, (sum, f) => sum + f.lengthSync()),
    onProgress,
  );
  final encoder = ZipFileEncoder()..create(zipPath);
  try {
    for (final f in files) {
      final name = p.split(p.relative(f.path, from: basePath)).join('/');
      encoder.addFileSync(
        f,
        name,
        library.isMediaName(name) ? ZipFileEncoder.store : _textLevel,
      );
      progress.add(f.lengthSync());
    }
    if (languages != null) {
      encoder.addArchiveFile(ArchiveFile.string(languageListFile, languages));
    }
  } finally {
    encoder.closeSync();
  }
  progress.finish();
}

List<String> _filesUnder(Directory dir) {
  if (!dir.existsSync()) return [];
  return [
    for (final f in dir.listSync(recursive: true).whereType<File>())
      if (!_ignoredNames.contains(p.basename(f.path)) && !isWorkingFile(f.path))
        f.path,
  ];
}

/// Leaves out the trash.
void createBackup(String rootPath, String zipPath, ByteProgress onProgress) {
  final root = Directory(rootPath)..createSync(recursive: true);
  final files = [
    for (final path in _filesUnder(root))
      if (p.split(p.relative(path, from: root.path)).first != _trashDir) path,
  ];
  createArchive(root.path, files, zipPath, onProgress);
}

/// [recording] and every file in its sidecar folder.
List<String> recordingArchiveFiles(Library library, File recording) {
  return [recording.path, ..._filesUnder(library.sidecarDir(recording))];
}

/// Laid out as a loose recording of a backup.
void createRecordingZip(
  String rootPath,
  String recordingPath,
  String zipPath,
  ByteProgress onProgress, {
  String? languages,
}) {
  final recording = File(recordingPath);
  createArchive(
    recording.parent.path,
    recordingArchiveFiles(Library(Directory(rootPath)), recording),
    zipPath,
    onProgress,
    languages: languages,
  );
}

/// Each recording sits in the folder it has in the library.
void createRecordingsZip(
  String rootPath,
  List<String> recordingPaths,
  String zipPath,
  ByteProgress onProgress, {
  String? languages,
}) {
  final library = Library(Directory(rootPath));
  createArchive(
    rootPath,
    [
      for (final path in recordingPaths)
        ...recordingArchiveFiles(library, File(path)),
    ],
    zipPath,
    onProgress,
    languages: languages,
  );
}

/// Every entry sits under the folder's name.
void createFolderZip(
  String folderPath,
  String zipPath,
  ByteProgress onProgress, {
  String? languages,
}) {
  final folder = Directory(folderPath);
  createArchive(
    folder.parent.path,
    _filesUnder(folder),
    zipPath,
    onProgress,
    languages: languages,
  );
}

/// Where [name] is restored to, or null when it is not library content or lands
/// outside the library.
List<String>? _entryParts(String name) {
  final parts = name
      .split(RegExp(r'[/\\]'))
      .where((s) => s.isNotEmpty)
      .toList();
  if (parts.isEmpty || parts.contains('..') || parts.contains('.')) return null;
  if (parts.first == _macResourceDir || parts.first == _trashDir) return null;
  if (_ignoredNames.contains(parts.last)) return null;
  return parts;
}

/// Every folder and loose recording.
void _trashEverything(Library library) {
  final trash = Trash(library);
  for (final section in library.scan()) {
    final folder = section.folder;
    if (folder != null) {
      trash.trashFolder(folder);
    } else {
      for (final recording in section.recordings) {
        trash.trashRecording(recording.file);
      }
    }
  }
}

/// Repairs timestamps, backward cues and inline speakers. The original is kept
/// as `.srt.bak`. Returns whether the file changed.
bool repairSrtFile(File srt) {
  final original = srt.readAsStringSync();
  final repaired = splitInlineSpeakers(
    fixBackwardTimestamps(normalizeSrtTimestamps(original)),
  );
  if (repaired == original) return false;
  final backup = File('${srt.path}.bak');
  if (!backup.existsSync()) backup.writeAsStringSync(original);
  srt.writeAsStringSync(repaired);
  return true;
}

/// Opens the zip at [zipPath] and passes its restorable entries to [use].
T _withEntries<T>(
  String zipPath,
  T Function(List<(ArchiveFile, List<String>)> entries) use,
) {
  final input = InputFileStream(zipPath);
  try {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(input);
    } catch (_) {
      throw const BackupException('This file is not a zip backup');
    }
    final entries = <(ArchiveFile, List<String>)>[];
    for (final entry in archive) {
      if (!entry.isFile) continue;
      final parts = _entryParts(entry.name);
      if (parts != null) entries.add((entry, parts));
    }
    if (entries.isEmpty) {
      throw const BackupException('This backup has no files to restore');
    }
    return use(entries);
  } finally {
    input.closeSync();
  }
}

bool _isLanguageList(List<String> parts) =>
    parts.length == 1 && parts.first == languageListFile;

bool _isWrapped(List<(ArchiveFile, List<String>)> entries) => entries.every(
  (e) =>
      _isLanguageList(e.$2) || (e.$2.length > 1 && e.$2.first == _wrapperDir),
);

/// Whether every file in the zip is inside one folder named `audios`: the whole
/// library, or a shared folder of that name.
bool hasWrapperFolder(String zipPath) => _withEntries(zipPath, _isWrapped);

/// Merging keeps files the library already has. Replacing moves the current
/// library to the trash first. [unwrap] drops a top-level `audios` folder from
/// the paths.
RestoreResult restoreBackup(
  String zipPath,
  String rootPath,
  RestoreMode mode,
  ByteProgress onProgress, {
  required bool unwrap,
}) {
  return _withEntries(zipPath, (entries) {
    final wrapped = unwrap && _isWrapped(entries);

    final root = Directory(rootPath)..createSync(recursive: true);
    if (mode == RestoreMode.replace) _trashEverything(Library(root));

    final progress = _Progress(
      entries.fold(0, (sum, e) => sum + e.$1.size),
      onProgress,
    );
    var added = 0;
    var skipped = 0;
    var repaired = 0;
    String? languages;
    for (final (entry, parts) in entries) {
      final placed = wrapped && !_isLanguageList(parts)
          ? parts.skip(1).toList()
          : parts;
      if (placed.first == _trashDir || placed.first == _macResourceDir) {
        progress.add(entry.size);
        continue;
      }
      if (_isLanguageList(placed)) {
        languages = utf8.decode(entry.content, allowMalformed: true);
        progress.add(entry.size);
        continue;
      }
      final target = File(p.joinAll([root.path, ...placed]));
      if (target.existsSync()) {
        skipped++;
      } else {
        target.parent.createSync(recursive: true);
        final output = OutputFileStream(target.path);
        try {
          entry.writeContent(output);
        } finally {
          output.closeSync();
        }
        target.setLastModifiedSync(entry.lastModDateTime);
        added++;
        if (p.extension(target.path) == '.srt' && repairSrtFile(target)) {
          repaired++;
        }
      }
      progress.add(entry.size);
    }
    migrateSidecars(root.path);
    progress.finish();
    return RestoreResult(
      added: added,
      skipped: skipped,
      repaired: repaired,
      languages: languages,
    );
  });
}

Future<T> runWithProgress<T>(
  T Function(ByteProgress report) task,
  ByteProgress onProgress,
) async {
  final port = ReceivePort();
  port.listen((message) {
    if (message case (int done, int total)) onProgress(done, total);
  });
  try {
    return await _runApart(task, port.sendPort);
  } finally {
    port.close();
  }
}

Future<T> _runApart<T>(T Function(ByteProgress report) task, SendPort send) =>
    Isolate.run(() => task((done, total) => send.send((done, total))));

Future<void> createBackupInBackground(
  String rootPath,
  String zipPath,
  ByteProgress onProgress,
) {
  return runWithProgress(
    (report) => createBackup(rootPath, zipPath, report),
    onProgress,
  );
}

Future<void> createRecordingZipInBackground(
  String rootPath,
  String recordingPath,
  String zipPath,
  ByteProgress onProgress, {
  String? languages,
}) {
  return runWithProgress(
    (report) => createRecordingZip(
      rootPath,
      recordingPath,
      zipPath,
      report,
      languages: languages,
    ),
    onProgress,
  );
}

Future<void> createRecordingsZipInBackground(
  String rootPath,
  List<String> recordingPaths,
  String zipPath,
  ByteProgress onProgress, {
  String? languages,
}) {
  return runWithProgress(
    (report) => createRecordingsZip(
      rootPath,
      recordingPaths,
      zipPath,
      report,
      languages: languages,
    ),
    onProgress,
  );
}

Future<void> createFolderZipInBackground(
  String folderPath,
  String zipPath,
  ByteProgress onProgress, {
  String? languages,
}) {
  return runWithProgress(
    (report) =>
        createFolderZip(folderPath, zipPath, report, languages: languages),
    onProgress,
  );
}

Future<RestoreResult> restoreBackupInBackground(
  String zipPath,
  String rootPath,
  RestoreMode mode,
  ByteProgress onProgress, {
  required bool unwrap,
}) {
  return runWithProgress(
    (report) => restoreBackup(zipPath, rootPath, mode, report, unwrap: unwrap),
    onProgress,
  );
}

Future<bool> hasWrapperFolderInBackground(String zipPath) {
  return Isolate.run(() => hasWrapperFolder(zipPath));
}

String backupFileName(DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'thoth-backup-${now.year}-${two(now.month)}-${two(now.day)}.zip';
}
