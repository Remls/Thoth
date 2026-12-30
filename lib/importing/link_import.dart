import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../export/video_part.dart';
import '../jobs/job.dart';
import '../library/library.dart';
import '../library/recording_meta.dart';
import '../subtitles/srt.dart';
import '../ui/progress_text.dart';
import 'craig.dart';
import 'craig_import.dart';
import 'link_read.dart';
import 'video_downloader.dart';
import 'video_quality.dart';

/// A link that can be imported.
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
  const VideoLink(
    this.url,
    this.info, {
    this.part,
    this.quality = defaultQuality,
  });

  final String url;
  final VideoInfo info;

  /// The part of the video to import, or null for all of it.
  final VideoPart? part;

  final VideoQuality quality;

  /// Whether the link has a picture to choose the quality of.
  bool get hasPicture => info.formats.isEmpty
      ? !audioExts.contains(ext)
      : info.formats.any((format) => format.hasPicture);

  @override
  String get ext {
    if (quality.choice == .sound) {
      final sound = '.${pickVideo(info, .sound).soundExt ?? ''}';
      return audioExts.contains(sound) ? sound : '.m4a';
    }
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

/// A link whose details yt-dlp is still reading.
final class ReadingLink extends CheckedLink {
  const ReadingLink(this.read, {this.quality = defaultQuality});

  final LinkRead read;
  final VideoQuality quality;

  @override
  String get ext => quality.choice == .sound ? '.m4a' : '.mp4';

  /// The site's address, in place of the title.
  @override
  String get suggestedName {
    final host = Uri.tryParse(read.url)?.host ?? '';
    return videoRecordingName(host.replaceFirst(RegExp(r'^www\.'), ''));
  }

  @override
  String get description => suggestedName;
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

  /// The name the recording gets from its link, when that is read after the
  /// import starts.
  String? title;

  /// The imported recording, once the job is done.
  File? result;

  /// [folder] when this job made it.
  Directory? madeFolder;

  /// The name checked against [library], or a failure when it is taken or
  /// cannot be used. Makes [folder] when it is missing.
  String checkedStem() {
    final String stem;
    try {
      stem = library.checkName(outputStem);
    } on LibraryException catch (e) {
      throw JobFailure(e.message);
    }
    if (!folder.existsSync()) {
      folder.createSync(recursive: true);
      madeFolder = folder;
    }
    if (library.stemTaken(folder, stem)) {
      throw const JobFailure('A recording with that name already exists here');
    }
    return stem;
  }
}

/// Downloads the video or sound at [url], or only [part] of it, with
/// yt-dlp into [folder] as [outputStem], or as the next free name when
/// that one is taken by the time the download ends. Downloads from the
/// details yt-dlp saved with [info], and reads the link again when nothing
/// can be downloaded from them. With [read], waits for the details
/// it reads first, and names the recording after them unless it is [named].
class VideoImportJob extends LinkImportJob {
  VideoImportJob({
    required super.library,
    required this.url,
    required super.folder,
    required super.outputStem,
    required this.downloader,
    this.info,
    this.read,
    this.named = true,
    this.part,
    this.quality = defaultQuality,
    this.sizeEvery = const Duration(seconds: 1),
  }) {
    onCancel = () {
      read?.cancel();
      unawaited(downloader.cancel(_id).catchError((_) {}));
    };
  }

  final String url;
  final VideoInfo? info;
  final LinkRead? read;

  /// Whether the user gave the recording its name.
  final bool named;
  final VideoPart? part;

  final VideoQuality quality;

  /// How much of a part is downloaded so far, as text, once any is.
  String? downloaded;

  /// How often the size of a part's download is read.
  final Duration sizeEvery;
  final VideoDownloader downloader;

  late final _id = 'download-${identityHashCode(this)}';

  /// The details [read] reads, with what it is doing as the status.
  Future<VideoInfo> _detailsFrom(LinkRead read) async {
    void show() => setStatus(read.stage ?? 'Starting yt-dlp');
    final details = read.details();
    read.addListener(show);
    show();
    try {
      return await details;
    } on Object catch (e) {
      if (isCancelled || e is DownloadFailure && e.cancelled) {
        throw const JobFailure('cancelled');
      }
      throw JobFailure(read.problem ?? 'Could not read the link');
    } finally {
      read.removeListener(show);
    }
  }

  @override
  Future<void> perform() async {
    final stem = checkedStem();
    var info = this.info;
    if (read case final read?) {
      info = await _detailsFrom(read);
      if (isCancelled) throw const JobFailure('cancelled');
      if (!named) title = videoRecordingName(info.title);
    }
    final saved = info?.saved;
    final settled = settleQuality(quality, info, part);
    final partBytes = info == null
        ? null
        : pickVideo(info, settled, part).bytes;
    final dir = Directory(p.join(folder.path, '.$stem.download.tmp'));
    var files = 1;
    var fileAt = 0;
    var last = 0.0;
    Timer? sizes;
    if (part != null) {
      sizes = Timer.periodic(sizeEvery, (_) {
        if (!dir.existsSync()) return;
        var bytes = 0;
        for (final file in dir.listSync().whereType<File>()) {
          bytes += file.lengthSync();
        }
        if (bytes == 0) return;
        downloaded = formatBytes(bytes);
        final shown = partProgress(bytes, partBytes);
        setStatus(shown.status, progress: shown.progress);
      });
    }
    try {
      Future<File> download(String? saved) {
        setStatus('Starting yt-dlp');
        return downloader.download(
          url,
          dir,
          id: _id,
          saved: saved,
          quality: settled,
          part: part,
          onLine: (line) {
            if (part == null) {
              if (downloaderFiles(line) case final count?) {
                files = count;
                setParts(fileAt, files);
              }
            }
            if (downloaderStage(line) case final stage?) {
              if (part == null && last >= 1 && fileAt == files - 1) {
                setStatus('Finishing');
              } else {
                setStatus(stage, progress: progress);
              }
            }
          },
          onProgress: (value) {
            // Each file's progress starts again from zero.
            if (last - value > 0.5 && fileAt < files - 1) {
              setParts(++fileAt, files);
            }
            last = value;
            final percent = '${(value * 100).floor()}% downloaded';
            setStatus(
              files > 1 ? 'File ${fileAt + 1} of $files: $percent' : percent,
              progress: value,
            );
          },
        );
      }

      Future<File> downloadOrReread() async {
        try {
          return await download(saved);
        } on DownloadFailure catch (e) {
          final started = last > 0 || fileAt > 0 || downloaded != null;
          if (saved == null || started || e.cancelled || isCancelled) rethrow;
          if (dir.existsSync()) dir.deleteSync(recursive: true);
          return download(null);
        }
      }

      final File file;
      try {
        file = await downloadOrReread();
      } on DownloadFailure catch (e) {
        if (e.cancelled || isCancelled) throw const JobFailure('cancelled');
        throw JobFailure(e.message);
      }
      if (isCancelled) throw const JobFailure('cancelled');
      final ext = p.extension(file.path).toLowerCase();
      if (!audioExts.contains(ext) && !videoExts.contains(ext)) {
        throw JobFailure('The app cannot open the downloaded $ext file');
      }
      final free = library.freeStem(folder, title ?? stem);
      final target = file.renameSync(p.join(folder.path, '$free$ext'));
      markImported(library, target, from: url);
      result = target;
      if (saved case final path? when File(path).existsSync()) {
        File(path).deleteSync();
      }
    } finally {
      sizes?.cancel();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  }
}
