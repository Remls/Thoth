import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../export/video_part.dart';
import 'video_quality.dart';

/// A video's details as the site gives them: its [title], [duration], the
/// extension of the file a download makes, the [site]'s name, the
/// [formats] it has, and the path of the file yt-dlp [saved] them in.
typedef VideoInfo = ({
  String? title,
  Duration? duration,
  String? ext,
  String? site,
  List<VideoFormat> formats,
  String? saved,
});

/// Why yt-dlp could not do what it was asked.
class DownloadFailure implements Exception {
  const DownloadFailure(this.message, {this.cancelled = false});

  final String message;
  final bool cancelled;

  @override
  String toString() => message;
}

/// Downloads videos from links with yt-dlp.
abstract class VideoDownloader {
  /// The details of the video at [url], with each line yt-dlp prints passed
  /// to [onLine]. [id] names the call for [cancel].
  Future<VideoInfo> info(
    String url, {
    required String id,
    void Function(String line)? onLine,
  });

  /// Downloads the video at [url] into [dir] in [quality], which is not
  /// automatic, or only [part] of it, reporting [onProgress] from 0 to 1 and
  /// passing the other lines yt-dlp prints to [onLine], and returns the file.
  /// With [saved], a file [info] made for [url], downloads from it without
  /// reading the link again.
  /// [id] names the download for [cancel].
  Future<File> download(
    String url,
    Directory dir, {
    required String id,
    String? saved,
    QualityChoice quality = .p480,
    VideoPart? part,
    void Function(double progress)? onProgress,
    void Function(String line)? onLine,
  });

  /// Stops the call named [id].
  Future<void> cancel(String id);

  /// The version of yt-dlp in use.
  Future<String> version();

  /// Installs the latest yt-dlp, and returns its version, or null when the
  /// one in use is the latest.
  Future<String?> update();

  /// Whether a check or a download is running.
  bool get busy;

  /// Opens [url] for signing in. Resolves to whether the user tapped Done
  /// and the site left cookies.
  Future<bool> signIn(String url);

  /// Writes the cookies yt-dlp sends: those of [hosts], then the imported
  /// file.
  Future<void> writeCookies(List<String> hosts);

  /// Forgets the cookies of [host].
  Future<void> signOut(String host);

  /// Forgets every cookie, the imported file included.
  Future<void> signOutAll();

  /// Keeps a copy of the cookies file at [path]. Resolves to whether it
  /// holds any cookies.
  Future<bool> importCookies(String path);

  /// Forgets the imported cookies file.
  Future<void> forgetImport();
}

class AndroidVideoDownloader implements VideoDownloader {
  static const _channel = MethodChannel('thoth/ytdlp');
  final _progress = <String, void Function(double)>{};
  final _lines = <String, void Function(String)>{};
  bool _listening = false;
  int _running = 0;

  @override
  bool get busy => _running > 0;

  void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments as Map;
      switch (call.method) {
        case 'progress':
          _progress[args['id']]?.call((args['progress'] as num).toDouble());
        case 'line':
          _lines[args['id']]?.call(args['line'] as String);
      }
    });
  }

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw DownloadFailure(
        downloaderError(e.message ?? ''),
        cancelled: e.code == 'cancelled',
      );
    }
  }

  @override
  Future<VideoInfo> info(
    String url, {
    required String id,
    void Function(String line)? onLine,
  }) async {
    _listen();
    if (onLine != null) _lines[id] = onLine;
    final Map info;
    _running++;
    try {
      info =
          await _call<Map>('info', {
            'url': url,
            'id': id,
            'options': qualityOptions(.p480),
          }) ??
          const {};
    } finally {
      _running--;
      _lines.remove(id);
    }
    final seconds = (info['duration'] as num?)?.toDouble() ?? 0;
    return (
      title: info['title'] as String?,
      duration: seconds > 0
          ? Duration(milliseconds: (seconds * 1000).round())
          : null,
      ext: info['ext'] as String?,
      site: info['site'] as String?,
      formats: [
        for (final format in info['formats'] as List? ?? const [])
          VideoFormat.fromMap(format as Map),
      ],
      saved: info['saved'] as String?,
    );
  }

  @override
  Future<File> download(
    String url,
    Directory dir, {
    required String id,
    String? saved,
    QualityChoice quality = .p480,
    VideoPart? part,
    void Function(double progress)? onProgress,
    void Function(String line)? onLine,
  }) async {
    _listen();
    if (onProgress != null) _progress[id] = onProgress;
    if (onLine != null) _lines[id] = onLine;
    _running++;
    try {
      final path = await _call<String>('download', {
        'url': url,
        'dir': dir.path,
        'id': id,
        'saved': saved,
        'options': qualityOptions(quality),
        'section': part == null ? null : downloadSection(part),
      });
      return File(path!);
    } finally {
      _running--;
      _progress.remove(id);
      _lines.remove(id);
    }
  }

  @override
  Future<void> cancel(String id) => _call<void>('cancel', {'id': id});

  @override
  Future<String> version() async => await _call<String>('version') ?? '';

  @override
  Future<String?> update() => _call<String>('update');

  @override
  Future<bool> signIn(String url) async =>
      await _call<bool>('signIn', {'url': url}) ?? false;

  @override
  Future<void> writeCookies(List<String> hosts) =>
      _call<void>('writeCookies', {'hosts': hosts});

  @override
  Future<void> signOut(String host) => _call<void>('signOut', {'host': host});

  @override
  Future<void> signOutAll() => _call<void>('signOutAll');

  @override
  Future<bool> importCookies(String path) async =>
      await _call<bool>('importCookies', {'path': path}) ?? false;

  @override
  Future<void> forgetImport() => _call<void>('forgetImport');
}

final _tags = RegExp(r'^(\[[^\]]+\]\s*)+');
final _itemId = RegExp(r'^[^\s:]+:\s+');
final _path = RegExp(r'\s+"?/\S.*$');
final _timeRanges = RegExp(r'^Downloading \d+ time ranges');

final _formats = RegExp(r'Downloading 1 format\(s\): (\S+)');

/// How many files the download is made of, such as picture and sound, when
/// [line] is the one where yt-dlp names their formats, else null.
int? downloaderFiles(String line) =>
    _formats.firstMatch(line)?.group(1)!.split('+').length;

/// What a line yt-dlp printed says it is doing, without the site's tag, the
/// item's ID, a link or a file path, or null when the line says nothing to
/// show.
String? downloaderStage(String line) {
  var stage = line.trim().replaceFirst(_tags, '');
  if (stage.startsWith("Writing '")) return null;
  stage = stage.replaceFirst(_itemId, '');
  if (stage.startsWith('Extracting URL')) return 'Extracting URL';
  if (_timeRanges.hasMatch(stage)) return 'Downloading the part';
  stage = stage.replaceFirst(_path, '').trim();
  return stage.isEmpty ? null : stage;
}

/// The reason in yt-dlp's error output: its last `ERROR:` line without the
/// prefix or the extractor's name, else the last line.
String downloaderError(String output) {
  final lines = [
    for (final line in output.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  if (lines.isEmpty) return 'The download failed';
  final error = lines.lastWhere(
    (line) => line.startsWith('ERROR:'),
    orElse: () => lines.last,
  );
  return error
      .replaceFirst(RegExp(r'^ERROR:\s*'), '')
      .replaceFirst(RegExp(r'^\[[^\]]+\]\s*(\S+:\s*)?'), '');
}
