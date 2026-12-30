import 'dart:io';

import 'package:path/path.dart' as p;

import '../languages/languages.dart';
import '../on_screen_text/screen_text.dart';
import 'recording_meta.dart';

const audioExts = {
  '.mp3',
  '.m4a',
  '.m4b',
  '.ogg',
  '.opus',
  '.wav',
  '.flac',
  '.aac',
  '.amr',
  '.wma',
};
const videoExts = {
  '.mp4',
  '.mov',
  '.mkv',
  '.webm',
  '.avi',
  '.m4v',
  '.3gp',
  '.wmv',
  '.ts',
  '.mts',
};

/// The files kept in a recording's sidecar folder.
enum Sidecar {
  transcriptSrt('transcript.srt'),
  transcriptTxt('transcript.txt'),
  furigana('furigana.srt'),
  playbackVideo('playback.mkv'),
  playbackSound('playback.m4a'),
  transcriptionAudio('transcription.opus'),
  transcriptionAudioInfo('transcription.json'),
  metadata('metadata.json'),
  screenText('onscreen.json');

  const Sidecar(this.fileName);

  final String fileName;
}

class Recording {
  const Recording({
    required this.file,
    required this.relPath,
    required this.lang,
    required this.hasTranscript,
    this.hasScreenText = false,
    required this.translations,
    this.textTranslations = const [],
    required this.summaries,
    this.voiceOvers = const [],
    required this.size,
    required this.importedAt,
    this.importedFrom,
    this.hasDescription = false,
  });

  final File file;

  /// Path relative to the library root, with forward slashes.
  final String relPath;
  final String lang;
  final bool hasTranscript;
  final bool hasScreenText;

  /// The languages its transcript is translated into, English first.
  final List<String> translations;

  /// The languages its on-screen text is translated into, English first.
  final List<String> textTranslations;

  /// English first.
  final List<String> summaries;

  /// English first.
  final List<String> voiceOvers;

  /// In bytes.
  final int size;

  final DateTime importedAt;

  final String? importedFrom;

  /// Whether it has a description, or a title other than its name, from the
  /// site it was downloaded from.
  final bool hasDescription;

  /// The languages its transcript or on-screen text is translated into, English
  /// first.
  List<String> get translatedInto => textTranslations.isEmpty
      ? translations
      : englishFirst({...translations, ...textTranslations});

  bool get hasTranslation => translatedInto.isNotEmpty;

  /// Whether there is something to translate or summarize.
  bool get hasText => hasTranscript || hasScreenText;

  Set<String> get languages => {lang, ...translatedInto, ...summaries};
  bool get hasSummary => summaries.isNotEmpty;

  String get name => p.basenameWithoutExtension(file.path);
  bool get isVideo => videoExts.contains(p.extension(file.path).toLowerCase());
}

/// [langs] with English first, then by code.
List<String> englishFirst(Set<String> langs) => langs.toList()
  ..sort((a, b) {
    if (a == englishLang) return -1;
    if (b == englishLang) return 1;
    return a.compareTo(b);
  });

/// What recordings are ordered by within each folder.
enum LibrarySort {
  name(ascending: true),
  size(ascending: false),
  duration(ascending: false),
  imported(ascending: false);

  const LibrarySort({required this.ascending});

  /// Whether this order starts from the smallest value.
  final bool ascending;
}

/// [sections] with recordings ordered by [sort]. Equal values go A to Z by
/// path, and unknown durations go last.
List<LibrarySection> sortSections(
  List<LibrarySection> sections,
  LibrarySort sort, {
  required bool ascending,
  required double? Function(Recording recording) durationOf,
}) {
  int byName(Recording a, Recording b) {
    final order = a.relPath.toLowerCase().compareTo(b.relPath.toLowerCase());
    return order != 0 ? order : a.relPath.compareTo(b.relPath);
  }

  int compare(Recording a, Recording b) {
    final int order;
    switch (sort) {
      case LibrarySort.name:
        order = byName(a, b);
      case LibrarySort.size:
        order = a.size.compareTo(b.size);
      case LibrarySort.duration:
        final x = durationOf(a);
        final y = durationOf(b);
        if (x == null || y == null) {
          return x == y ? byName(a, b) : (x == null ? 1 : -1);
        }
        order = x.compareTo(y);
      case LibrarySort.imported:
        order = a.importedAt.compareTo(b.importedAt);
    }
    if (order != 0) return ascending ? order : -order;
    return byName(a, b);
  }

  return [
    for (final s in sections)
      LibrarySection(
        s.title,
        [...s.recordings]..sort(compare),
        folder: s.folder,
      ),
  ];
}

class LibrarySection {
  const LibrarySection(this.title, this.recordings, {this.folder});

  final String title;
  final List<Recording> recordings;

  final Directory? folder;

  /// In bytes.
  int get size => recordings.fold(0, (sum, r) => sum + r.size);
}

const looseSectionTitle = 'Other';

/// A library change that cannot be made, with a message for the user.
class LibraryException implements Exception {
  const LibraryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Recordings at the root or one folder deep, each with a hidden sidecar folder
/// `.<basename>/` next to it.
class Library {
  Library(this.root);

  final Directory root;

  Directory sidecarDir(File recording) {
    return Directory(
      p.join(
        recording.parent.path,
        '.${p.basenameWithoutExtension(recording.path)}',
      ),
    );
  }

  /// For mode "flat" or "hier".
  File folderSummaryFile(Directory folder, String mode) {
    return File(p.join(folder.path, '.summary-$mode.md'));
  }

  File sidecarFile(File recording, Sidecar key) {
    return File(p.join(sidecarDir(recording).path, key.fileName));
  }

  /// `translation.srt` for English, else `translation.<lang>.srt`.
  File translationFile(File recording, String lang) =>
      _langFile(recording, 'translation', '.srt', lang);

  /// With readings in Aozora ruby notation: `furigana.<lang>.srt`.
  File translationFuriganaFile(File recording, String lang) =>
      File(p.join(sidecarDir(recording).path, 'furigana.$lang.srt'));

  /// `summary.md` for English, else `summary.<lang>.md`.
  File summaryFile(File recording, String lang) =>
      _langFile(recording, 'summary', '.md', lang);

  /// `voiceover.m4a` for English, else `voiceover.<lang>.m4a`.
  File voiceOverFile(File recording, String lang) =>
      _langFile(recording, 'voiceover', '.m4a', lang);

  /// What the voice-over says and when.
  File voiceOverInfoFile(File recording, String lang) =>
      _langFile(recording, 'voiceover', '.json', lang);

  /// English first, then by code.
  List<String> translationLangs(File recording) =>
      _langsOf(recording, 'translation', '.srt');

  /// English first, then by code.
  List<String> voiceOverLangs(File recording) =>
      _langsOf(recording, 'voiceover', '.m4a');

  /// English first, then by code.
  List<String> summaryLangs(File recording) =>
      _langsOf(recording, 'summary', '.md');

  File _langFile(File recording, String stem, String ext, String lang) => File(
    p.join(
      sidecarDir(recording).path,
      lang == englishLang ? '$stem$ext' : '$stem.$lang$ext',
    ),
  );

  List<String> _langsOf(File recording, String stem, String ext) {
    final dir = sidecarDir(recording);
    if (!dir.existsSync()) return const [];
    final name = RegExp(
      '^${RegExp.escape(stem)}(?:\\.([a-z]{2,}))?${RegExp.escape(ext)}\$',
    );
    final langs = <String>{};
    for (final f in dir.listSync().whereType<File>()) {
      final m = name.firstMatch(p.basename(f.path));
      if (m != null) langs.add(m[1] ?? englishLang);
    }
    return englishFirst(langs);
  }

  String langOf(File recording) =>
      readMeta(this, recording).lang ?? defaultLang;

  String contextOf(File recording) => readMeta(this, recording).context;

  /// Removes the note when [text] is blank.
  void writeContext(File recording, String text) =>
      updateMeta(this, recording, (m) => m.copyWith(context: text));

  File? recordingAt(String relPath) {
    final f = File(p.joinAll([root.path, ...relPath.split('/')]));
    return f.existsSync() && _isMedia(f) ? f : null;
  }

  Recording describe(File file) {
    final meta = readMeta(this, file);
    final texts = readScreenTexts(this, file);
    final stem = p.basenameWithoutExtension(file.path);
    return Recording(
      file: file,
      relPath: p.split(p.relative(file.path, from: root.path)).join('/'),
      lang: meta.lang ?? defaultLang,
      importedAt: meta.importedAt ?? file.lastModifiedSync().toUtc(),
      importedFrom: meta.importedFrom,
      hasDescription:
          meta.description.isNotEmpty || (meta.originalTitle ?? stem) != stem,
      hasTranscript: sidecarFile(file, Sidecar.transcriptSrt).existsSync(),
      hasScreenText: texts.isNotEmpty,
      translations: translationLangs(file),
      textTranslations: textTranslationLangs(texts),
      summaries: summaryLangs(file),
      voiceOvers: voiceOverLangs(file),
      size: file.lengthSync(),
    );
  }

  /// Folders by name, then the loose files when there are any.
  List<LibrarySection> scan() {
    root.createSync(recursive: true);
    final sections = <LibrarySection>[];
    final top = _sorted(root);
    for (final dir in top.whereType<Directory>()) {
      if (p.basename(dir.path).startsWith('.')) continue;
      sections.add(
        LibrarySection(p.basename(dir.path), recordingsIn(dir), folder: dir),
      );
    }
    final loose = [
      for (final f in top.whereType<File>())
        if (_isMedia(f)) describe(f),
    ];
    if (loose.isNotEmpty) {
      sections.add(LibrarySection(looseSectionTitle, loose));
    }
    return sections;
  }

  List<Recording> recordingsIn(Directory dir) {
    return [
      for (final f in _sorted(dir).whereType<File>())
        if (_isMedia(f)) describe(f),
    ];
  }

  List<Directory> folders() {
    root.createSync(recursive: true);
    return [
      for (final dir in _sorted(root).whereType<Directory>())
        if (!p.basename(dir.path).startsWith('.')) dir,
    ];
  }

  /// [raw] trimmed. Throws when it is empty, hidden or contains a path
  /// separator.
  String checkName(String raw) {
    final name = raw.trim();
    if (name.isEmpty) throw const LibraryException('Enter a name');
    if (name.startsWith('.')) {
      throw const LibraryException('A name cannot start with a dot');
    }
    if (name.contains('/') || name.contains('\\')) {
      throw const LibraryException('A name cannot contain a slash');
    }
    return name;
  }

  /// Whether [dir] has a recording named [stem], with any extension, or its
  /// sidecar folder.
  bool stemTaken(Directory dir, String stem) {
    if (Directory(p.join(dir.path, '.$stem')).existsSync()) return true;
    if (!dir.existsSync()) return false;
    return dir.listSync().whereType<File>().any(
      (f) => _isMedia(f) && p.basenameWithoutExtension(f.path) == stem,
    );
  }

  /// [stem], or the first free of "stem (2)", "stem (3)" and so on.
  String freeStem(Directory dir, String stem) {
    if (!stemTaken(dir, stem)) return stem;
    for (var n = 2; ; n++) {
      final candidate = '$stem ($n)';
      if (!stemTaken(dir, candidate)) return candidate;
    }
  }

  /// The folder called [rawName], whether it exists or not.
  Directory folderCalled(String rawName) =>
      Directory(p.join(root.path, checkName(rawName)));

  Directory createFolder(String rawName) {
    final dir = folderCalled(rawName);
    if (dir.existsSync()) {
      throw const LibraryException('A folder with that name already exists');
    }
    return dir..createSync(recursive: true);
  }

  Directory renameFolder(Directory folder, String rawName) {
    final target = p.join(root.path, checkName(rawName));
    if (target == folder.path) return folder;
    if (Directory(target).existsSync()) {
      throw const LibraryException('A folder with that name already exists');
    }
    return folder.renameSync(target);
  }

  /// Copies [source] into [folder], or the root, under a free name. Makes the
  /// folder when it is missing, and removes it again when the copy fails.
  Future<File> importFile(
    File source,
    Directory? folder, {
    String? name,
  }) async {
    final fileName = name ?? p.basename(source.path);
    final ext = p.extension(fileName);
    if (!_isMediaExtension(ext)) {
      throw LibraryException('$fileName is not an audio or video file');
    }
    final dir = folder ?? root;
    final stem = freeStem(dir, checkName(p.basenameWithoutExtension(fileName)));
    final made = !dir.existsSync();
    dir.createSync(recursive: true);
    try {
      final copy = await source.copy(p.join(dir.path, '$stem$ext'));
      markImported(this, copy);
      return copy;
    } on FileSystemException {
      if (made && dir.listSync().isEmpty) dir.deleteSync();
      rethrow;
    }
  }

  /// Takes the sidecar folder along.
  File _relocate(File recording, Directory dir, String stem) {
    final sidecar = sidecarDir(recording);
    final target = File(
      p.join(dir.path, '$stem${p.extension(recording.path)}'),
    );
    dir.createSync(recursive: true);
    recording.renameSync(target.path);
    if (sidecar.existsSync()) sidecar.renameSync(sidecarDir(target).path);
    return target;
  }

  File renameRecording(File recording, String rawStem) {
    final stem = checkName(rawStem);
    if (stem == p.basenameWithoutExtension(recording.path)) return recording;
    if (stemTaken(recording.parent, stem)) {
      throw const LibraryException(
        'A recording with that name already exists here',
      );
    }
    return _relocate(recording, recording.parent, stem);
  }

  /// To the root when [folder] is null.
  File moveRecording(File recording, Directory? folder) {
    final dir = folder ?? root;
    if (dir.path == recording.parent.path) return recording;
    final stem = p.basenameWithoutExtension(recording.path);
    if (stemTaken(dir, stem)) {
      throw const LibraryException(
        'A recording with that name already exists there',
      );
    }
    return _relocate(recording, dir, stem);
  }

  /// Renames the recording when its name is taken in [dir].
  File relocateFreely(File recording, Directory dir) {
    final stem = p.basenameWithoutExtension(recording.path);
    return _relocate(recording, dir, freeStem(dir, stem));
  }

  List<FileSystemEntity> _sorted(Directory dir) {
    return dir.listSync()..sort((a, b) => a.path.compareTo(b.path));
  }

  /// Whether a file called [name] can be a recording.
  bool isMediaName(String name) => _isMediaExtension(p.extension(name));

  bool _isMediaExtension(String ext) {
    final lower = ext.toLowerCase();
    return audioExts.contains(lower) || videoExts.contains(lower);
  }

  bool _isMedia(File f) {
    if (p.basename(f.path).startsWith('.')) return false;
    return _isMediaExtension(p.extension(f.path));
  }
}

/// [recording]'s size and modified time.
String sourceStamp(File recording) {
  final stat = recording.statSync();
  return '${stat.size} ${stat.modified.millisecondsSinceEpoch}';
}
