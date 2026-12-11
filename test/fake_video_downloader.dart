import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:thoth/video_downloader.dart';

/// A [VideoDownloader] that prints [lines], then writes a small file in
/// place of a download, or fails with [failure]. A check or a download waits
/// for [hold] when it is set.
class FakeVideoDownloader implements VideoDownloader {
  FakeVideoDownloader({
    this.details = (
      title: 'Clip',
      duration: const Duration(seconds: 42),
      ext: 'mp4',
      site: 'Example',
    ),
    this.failure,
    this.hold,
    this.lines = const ['[example] 1: Downloading webpage'],
    this.installed = '2026.01.01',
    this.latest,
  });

  VideoInfo details;
  DownloadFailure? failure;
  Completer<void>? hold;
  List<String> lines;
  String installed;

  /// The version [update] installs, or null when [installed] is the latest.
  String? latest;
  final calls = <String>[];

  @override
  Future<VideoInfo> info(
    String url, {
    required String id,
    void Function(String line)? onLine,
  }) async {
    calls.add('info $url');
    lines.forEach(onLine ?? (_) {});
    await hold?.future;
    if (_cancelled.remove(id)) {
      throw const DownloadFailure('Cancelled', cancelled: true);
    }
    if (failure case final failure?) throw failure;
    return details;
  }

  @override
  Future<File> download(
    String url,
    Directory dir, {
    required String id,
    void Function(double progress)? onProgress,
    void Function(String line)? onLine,
  }) async {
    calls.add('download $url');
    lines.forEach(onLine ?? (_) {});
    onProgress?.call(0.5);
    await hold?.future;
    if (_cancelled.remove(id)) {
      throw const DownloadFailure('Cancelled', cancelled: true);
    }
    if (failure case final failure?) throw failure;
    onProgress?.call(1);
    dir.createSync(recursive: true);
    return File(p.join(dir.path, 'video.${details.ext ?? 'mp4'}'))
      ..writeAsStringSync('video');
  }

  @override
  Future<void> cancel(String id) async {
    calls.add('cancel');
    _cancelled.add(id);
    if (hold case final hold? when !hold.isCompleted) hold.complete();
  }

  final _cancelled = <String>{};

  @override
  Future<String> version() async => installed;

  @override
  bool busy = false;

  @override
  Future<String?> update() async {
    final next = latest;
    if (next != null) installed = next;
    latest = null;
    return next;
  }
}
