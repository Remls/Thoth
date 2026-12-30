import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../export/video_part.dart';
import 'video_quality.dart';

/// [saved] is the path of the file yt-dlp keeps the details in.
typedef VideoInfo = ({
  String? title,
  String? description,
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

abstract class VideoDownloader {
  /// The details of the video at [url]. [onLine] gets each line yt-dlp prints,
  /// and [id] names the call for [cancel].
  Future<VideoInfo> info(
    String url, {
    required String id,
    void Function(String line)? onLine,
  });

  /// Downloads [url] into [dir] in [quality], which is not automatic, or only
  /// [part] of it. [onProgress] runs from 0 to 1. With [saved], a file from
  /// [info], does not read the link again. [id] names the call for [cancel].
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

  Future<void> cancel(String id);

  Future<String> version();

  /// Returns the new version, or null when the one in use is the latest.
  Future<String?> update();

  bool get busy;

  /// Resolves to whether the user tapped Done and the site left cookies.
  Future<bool> signIn(String url);

  /// Writes the cookies of [hosts], then the imported file.
  Future<void> writeCookies(List<String> hosts);

  Future<void> signOut(String host);

  /// The imported file included.
  Future<void> signOutAll();

  /// Resolves to whether the file at [path] holds any cookies.
  Future<bool> importCookies(String path);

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
      description: info['description'] as String?,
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

/// How many files the download is made of, when [line] names their formats,
/// else null.
int? downloaderFiles(String line) =>
    _formats.firstMatch(line)?.group(1)!.split('+').length;

/// What [line] says yt-dlp is doing, or null when it says nothing to show.
String? downloaderStage(String line) {
  var stage = line.trim().replaceFirst(_tags, '');
  if (stage.startsWith("Writing '")) return null;
  stage = stage.replaceFirst(_itemId, '');
  if (stage.startsWith('Extracting URL')) return 'Extracting URL';
  if (_timeRanges.hasMatch(stage)) return 'Downloading the part';
  stage = stage.replaceFirst(_path, '').trim();
  return stage.isEmpty ? null : stage;
}

/// The last `ERROR:` line of [output] without its prefixes, else the last line.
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
