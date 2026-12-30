import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../library/library.dart';
import '../media/media_tools.dart';
import 'craig_import.dart';
import 'import_plan.dart';
import 'import_steps.dart';
import 'link_import.dart';
import 'video_downloader.dart';

/// Imports recordings from links, and says which names new recordings can
/// have.
class LinkImports {
  LinkImports({
    required this._library,
    required this._runs,
    required this._media,
    required this._downloader,
    required this._httpClient,
  });

  final Library _library;
  final ImportRuns _runs;
  final MediaTools _media;
  final VideoDownloader _downloader;
  final http.Client Function() _httpClient;

  /// Why a new recording cannot go into [folder] as [stem], or null when it
  /// can.
  String? newNameProblem(Directory folder, String stem) {
    final String name;
    try {
      name = _library.checkName(stem);
    } on LibraryException catch (e) {
      return e.message;
    }
    if (_library.stemTaken(folder, name)) {
      return 'A recording with that name already exists here';
    }
    final inFolder = p.relative(folder.path, from: _library.root.path);
    if (_runs.downloading.any(
      (run) =>
          p.dirname(run.relPath) == inFolder &&
          p.basenameWithoutExtension(run.relPath) == name,
    )) {
      return 'A recording with that name is already being imported here';
    }
    return null;
  }

  /// [stem], or the first of "stem (2)", "stem (3)" and so on that a
  /// recording from a link can be imported into [folder] as. [stem] itself
  /// when it is not a usable name.
  String freeName(Directory folder, String stem) {
    try {
      _library.checkName(stem);
    } on LibraryException {
      return stem;
    }
    if (newNameProblem(folder, stem) == null) return stem;
    for (var n = 2; ; n++) {
      final candidate = '$stem ($n)';
      if (newNameProblem(folder, candidate) == null) return candidate;
    }
  }

  /// Starts importing the recording at [link] into [folder] as
  /// [outputStem], then working through [plan] on it. When it is not
  /// [named] and [link] is still being read, the name gives way to the one
  /// from the link. Returns the download.
  LinkImportJob start(
    CheckedLink link,
    Directory folder,
    String outputStem, {
    ImportPlan plan = const ImportPlan(),
    bool named = true,
  }) {
    final planned = p.join(folder.path, '${outputStem.trim()}${link.ext}');
    return _runs.addDownload(
      p.split(p.relative(planned, from: _library.root.path)).join('/'),
      link,
      plan,
      named: named,
    );
  }

  /// The job that downloads [run]'s recording to its path.
  LinkImportJob jobFor(ImportRun run) {
    final path = p.join(_library.root.path, run.relPath);
    final folder = Directory(p.dirname(path));
    final stem = p.basenameWithoutExtension(path);
    return switch (run.download!) {
      CraigCheckedLink(:final link) => CraigImportJob(
        library: _library,
        link: link,
        folder: folder,
        outputStem: stem,
        media: _media.fresh(),
        clientFactory: _httpClient,
      ),
      ReadingLink(:final read, :final quality) => VideoImportJob(
        library: _library,
        url: read.url,
        read: read,
        quality: quality,
        named: run.named,
        folder: folder,
        outputStem: stem,
        downloader: _downloader,
      ),
      VideoLink(:final url, :final info, :final part, :final quality) =>
        VideoImportJob(
          library: _library,
          url: url,
          info: info,
          part: part,
          quality: quality,
          folder: folder,
          outputStem: stem,
          downloader: _downloader,
        ),
    };
  }
}
