import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:thoth/export/video_part.dart';
import 'package:thoth/importing/video_downloader.dart';
import 'package:thoth/importing/video_quality.dart';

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
      formats: const [],
      saved: null,
    ),
    this.failure,
    this.hold,
    this.lines = const ['[example] 1: Downloading webpage'],
    this.installed = '2026.01.01',
    this.latest,
    this.steps = const [0.5, 1],
    this.lastLines = const [],
  });

  VideoInfo details;
  DownloadFailure? failure;
  Completer<void>? hold;
  List<String> lines;
  String installed;

  /// The version [update] installs, or null when [installed] is the latest.
  String? latest;
  final calls = <String>[];

  /// The quality of each download.
  final qualities = <QualityChoice>[];

  /// Whether a download from saved details fails, after reporting the
  /// progress in [stalled].
  bool savedStale = false;
  List<double> stalled = const [];

  /// The progress a download reports, all but the last before [hold].
  List<double> steps;

  /// What a download prints after its last progress.
  List<String> lastLines;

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
    String? saved,
    QualityChoice quality = .p480,
    VideoPart? part,
    void Function(double progress)? onProgress,
    void Function(String line)? onLine,
  }) async {
    calls.add(
      part == null ? 'download $url' : 'download $url ${downloadSection(part)}',
    );
    qualities.add(quality);
    if (saved != null) calls.add('from $saved');
    if (saved != null && savedStale) {
      stalled.forEach(onProgress ?? (_) {});
      throw const DownloadFailure('HTTP Error 403: Forbidden');
    }
    lines.forEach(onLine ?? (_) {});
    steps.take(steps.length - 1).forEach(onProgress ?? (_) {});
    await hold?.future;
    if (_cancelled.remove(id)) {
      throw const DownloadFailure('Cancelled', cancelled: true);
    }
    if (failure case final failure?) throw failure;
    onProgress?.call(steps.last);
    lastLines.forEach(onLine ?? (_) {});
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

  /// What [signIn] resolves to.
  bool signInWorks = true;

  /// The hosts the last [writeCookies] wrote, or null after [signOutAll].
  List<String>? written;
  bool hasImport = false;

  @override
  Future<bool> signIn(String url) async {
    calls.add('signIn $url');
    return signInWorks;
  }

  @override
  Future<void> writeCookies(List<String> hosts) async => written = hosts;

  @override
  Future<void> signOut(String host) async => calls.add('signOut $host');

  @override
  Future<void> signOutAll() async {
    written = null;
    hasImport = false;
  }

  @override
  Future<bool> importCookies(String path) async => hasImport = true;

  @override
  Future<void> forgetImport() async => hasImport = false;

  @override
  Future<String?> update() async {
    final next = latest;
    if (next != null) installed = next;
    latest = null;
    return next;
  }
}
