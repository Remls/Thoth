import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:thoth/video_downloader.dart';

/// A [VideoDownloader] that writes a small file in place of a download, or
/// fails with [failure].
class FakeVideoDownloader implements VideoDownloader {
  FakeVideoDownloader({
    this.details = (title: 'Clip', duration: const Duration(seconds: 42)),
    this.failure,
    this.installed = '2026.01.01',
    this.latest,
  });

  VideoInfo details;
  DownloadFailure? failure;
  String installed;

  /// The version [update] installs, or null when [installed] is the latest.
  String? latest;
  final calls = <String>[];

  @override
  Future<VideoInfo> info(String url) async {
    calls.add('info $url');
    if (failure case final failure?) throw failure;
    return details;
  }

  @override
  Future<File> download(
    String url,
    Directory dir, {
    required String id,
    void Function(double progress)? onProgress,
  }) async {
    calls.add('download $url');
    if (failure case final failure?) throw failure;
    onProgress?.call(0.5);
    onProgress?.call(1);
    dir.createSync(recursive: true);
    return File(p.join(dir.path, 'video.mp4'))..writeAsStringSync('video');
  }

  @override
  Future<void> cancel(String id) async => calls.add('cancel $id');

  @override
  Future<String> version() async => installed;

  @override
  Future<String?> update() async {
    final next = latest;
    if (next != null) installed = next;
    latest = null;
    return next;
  }
}
