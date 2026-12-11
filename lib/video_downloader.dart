import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// A video's details as the site gives them.
typedef VideoInfo = ({String? title, Duration? duration});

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
  /// The details of the video at [url].
  Future<VideoInfo> info(String url);

  /// Downloads the video at [url] into [dir], reporting [onProgress] from 0
  /// to 1, and returns the file. [id] names the download for [cancel].
  Future<File> download(
    String url,
    Directory dir, {
    required String id,
    void Function(double progress)? onProgress,
  });

  /// Stops the download named [id].
  Future<void> cancel(String id);

  /// The version of yt-dlp in use.
  Future<String> version();

  /// Installs the latest yt-dlp, and returns its version, or null when the
  /// one in use is the latest.
  Future<String?> update();
}

class AndroidVideoDownloader implements VideoDownloader {
  static const _channel = MethodChannel('thoth/ytdlp');
  final _progress = <String, void Function(double)>{};
  bool _listening = false;

  void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'progress') return;
      final args = call.arguments as Map;
      _progress[args['id']]?.call((args['progress'] as num).toDouble());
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
  Future<VideoInfo> info(String url) async {
    final info = await _call<Map>('info', {'url': url}) ?? const {};
    final seconds = info['duration'] as int? ?? 0;
    return (
      title: info['title'] as String?,
      duration: seconds > 0 ? Duration(seconds: seconds) : null,
    );
  }

  @override
  Future<File> download(
    String url,
    Directory dir, {
    required String id,
    void Function(double progress)? onProgress,
  }) async {
    _listen();
    if (onProgress != null) _progress[id] = onProgress;
    try {
      final path = await _call<String>('download', {
        'url': url,
        'dir': dir.path,
        'id': id,
      });
      return File(path!);
    } finally {
      _progress.remove(id);
    }
  }

  @override
  Future<void> cancel(String id) => _call<void>('cancel', {'id': id});

  @override
  Future<String> version() async => await _call<String>('version') ?? '';

  @override
  Future<String?> update() => _call<String>('update');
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
