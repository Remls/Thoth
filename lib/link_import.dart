import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'craig.dart';
import 'craig_import.dart';
import 'job.dart';
import 'library.dart';
import 'recording_meta.dart';
import 'srt.dart';
import 'video_downloader.dart';

/// A link that has been checked and can be imported.
sealed class CheckedLink {
  const CheckedLink();

  /// The extension of the recording the import makes.
  String get ext;

  /// The name offered for the recording.
  String get suggestedName;

  /// What the link holds, in a few words.
  String get description;
}

/// A Craig recording.
final class CraigCheckedLink extends CheckedLink {
  const CraigCheckedLink(this.link, this.info);

  final CraigLink link;
  final CraigInfo info;

  @override
  String get ext => craigImportExt;

  @override
  String get suggestedName => craigRecordingName(info.startTime);

  @override
  String get description {
    final tracks = '${info.tracks} ${info.tracks == 1 ? 'track' : 'tracks'}';
    final length = info.duration;
    return length == null ? tracks : '$tracks, ${formatClock(length)}';
  }
}

/// A video or sound on a site yt-dlp can download from.
final class VideoLink extends CheckedLink {
  const VideoLink(this.url, this.info);

  final String url;
  final VideoInfo info;

  @override
  String get ext {
    final ext = '.${info.ext ?? ''}'.toLowerCase();
    return audioExts.contains(ext) || videoExts.contains(ext) ? ext : '.mp4';
  }

  @override
  String get suggestedName => videoRecordingName(info.title);

  @override
  String get description {
    final kind = audioExts.contains(ext) ? 'audio' : 'video';
    final site = info.site;
    final what = site == null || site.isEmpty
        ? '${kind[0].toUpperCase()}${kind.substring(1)}'
        : '${_siteNames[site] ?? site} $kind';
    final length = info.duration;
    return length == null
        ? what
        : '$what, ${formatClock(length.inMilliseconds / 1000)}';
  }
}

/// Site names that yt-dlp spells differently from the site.
const _siteNames = {'Youtube': 'YouTube'};

final _webLink = RegExp(r'https?://\S+', caseSensitive: false);

/// The first web link in [text], or null when it has none.
String? findWebLink(String text) => _webLink.firstMatch(text)?.group(0);

/// The name offered for a Craig recording that began at [start].
String craigRecordingName(DateTime? start) {
  if (start == null) return 'Craig recording';
  String two(int v) => v.toString().padLeft(2, '0');
  return 'Craig ${start.year}-${two(start.month)}-${two(start.day)} '
      '${two(start.hour)}.${two(start.minute)}';
}

final _unsafe = RegExp(r'[/\\:*?"<>|\x00-\x1f]');

/// The longest name offered for a downloaded recording, in characters.
const _nameMax = 80;

/// The name offered for a downloaded recording titled [title]: the title
/// without the characters a file name cannot hold or start with.
String videoRecordingName(String? title) {
  var name = (title ?? '')
      .replaceAll(_unsafe, ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceFirst(RegExp(r'^[.\s]+'), '');
  if (name.runes.length > _nameMax) {
    name = String.fromCharCodes(name.runes.take(_nameMax)).trimRight();
  }
  return name.isEmpty ? 'Video' : name;
}

/// Imports the recording at a link into [folder] as [outputStem].
abstract class LinkImportJob extends Job {
  LinkImportJob({
    required this.library,
    required this.folder,
    required this.outputStem,
    super.clientFactory,
  });

  final Library library;
  final Directory folder;
  final String outputStem;

  /// The imported recording, once the job is done.
  File? result;

  /// The name checked against [library], or a failure when it is taken or
  /// cannot be used. Makes [folder].
  String checkedStem() {
    final String stem;
    try {
      stem = library.checkName(outputStem);
    } on LibraryException catch (e) {
      throw JobFailure(e.message);
    }
    folder.createSync(recursive: true);
    if (library.stemTaken(folder, stem)) {
      throw const JobFailure('A recording with that name already exists here');
    }
    return stem;
  }
}

/// Downloads the video or sound at [url] with yt-dlp into [folder] as
/// [outputStem].
class VideoImportJob extends LinkImportJob {
  VideoImportJob({
    required super.library,
    required this.url,
    required super.folder,
    required super.outputStem,
    required this.downloader,
  }) {
    onCancel = () => unawaited(downloader.cancel(_id).catchError((_) {}));
  }

  final String url;
  final VideoDownloader downloader;

  late final _id = 'download-${identityHashCode(this)}';

  @override
  Future<void> perform() async {
    final stem = checkedStem();
    final dir = Directory(p.join(folder.path, '.$stem.download.tmp'));
    try {
      setStatus('Starting yt-dlp');
      final File file;
      try {
        file = await downloader.download(
          url,
          dir,
          id: _id,
          onLine: (line) {
            if (downloaderStage(line) case final stage?) {
              setStatus(stage, progress: progress);
            }
          },
          onProgress: (value) => setStatus(
            '${(value * 100).floor()}% downloaded',
            progress: value,
          ),
        );
      } on DownloadFailure catch (e) {
        if (e.cancelled || isCancelled) throw const JobFailure('cancelled');
        throw JobFailure(e.message);
      }
      if (isCancelled) throw const JobFailure('cancelled');
      final ext = p.extension(file.path).toLowerCase();
      if (!audioExts.contains(ext) && !videoExts.contains(ext)) {
        throw JobFailure('The app cannot open the downloaded $ext file');
      }
      if (library.stemTaken(folder, stem)) {
        throw const JobFailure(
          'A recording with that name already exists here',
        );
      }
      final target = file.renameSync(p.join(folder.path, '$stem$ext'));
      markImported(library, target, from: url);
      result = target;
    } finally {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  }
}
