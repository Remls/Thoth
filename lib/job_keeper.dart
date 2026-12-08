import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'job.dart';
import 'progress_text.dart';
import 'session.dart';
import 'srt.dart';

/// The system service that keeps the app working while it is not on screen.
abstract class BackgroundKeeper {
  /// Starts or updates the ongoing notification with a line per job in
  /// [lines].
  Future<void> keepAlive(List<String> lines);

  /// Ends the ongoing notification.
  Future<void> release();

  /// Posts a one-off notification that a job has ended.
  Future<void> announce(String title, String text);
}

class AndroidBackgroundKeeper implements BackgroundKeeper {
  const AndroidBackgroundKeeper();

  static const _channel = MethodChannel('thoth/jobs');

  @override
  Future<void> keepAlive(List<String> lines) =>
      _channel.invokeMethod('keepAlive', {'lines': lines});

  @override
  Future<void> release() => _channel.invokeMethod('release');

  @override
  Future<void> announce(String title, String text) =>
      _channel.invokeMethod('announce', {'title': title, 'text': text});
}

const _labels = {
  JobKind.transcribe: 'Transcription',
  JobKind.translate: 'Translation',
  JobKind.summary: 'Summary',
  JobKind.folderFlat: 'Folder summary',
  JobKind.folderHierarchical: 'Folder summary',
  JobKind.rechunk: 'Split',
  JobKind.combine: 'Combine',
  JobKind.video: 'Video',
  JobKind.craigImport: 'Craig import',
};

/// What a finished model job did, for its message.
const _done = {
  JobKind.transcribe: 'Transcribed',
  JobKind.translate: 'Translated',
  JobKind.summary: 'Summarized',
  JobKind.folderFlat: 'Summarized',
  JobKind.folderHierarchical: 'Summarized',
};

/// Holds the background service for as long as any job runs, mirrors each
/// job's status into its notification, and announces jobs that end. A
/// failure always gets a notification. A finished job gets one while the
/// app is off screen, else a message through [_showMessage].
class JobKeeper {
  JobKeeper(this._keeper, {required this._isOnScreen, this._showMessage});

  final BackgroundKeeper _keeper;
  final bool Function() _isOnScreen;
  final void Function(String text)? _showMessage;
  final _running = <Job, (JobKind, String)>{};
  String? _shown;

  void attach(Session session) {
    session.onJobStarted = _started;
    session.onJobFinished = _finished;
  }

  @visibleForTesting
  void debugStarted(JobKind kind, String target, Job job) =>
      _started(kind, target, job);

  @visibleForTesting
  void debugFinished(JobKind kind, String target, Job job) =>
      _finished(kind, target, job);

  List<String> get _lines => [
    for (final MapEntry(key: job, value: (kind, target)) in _running.entries)
      [
        '${_labels[kind]}, ${p.basenameWithoutExtension(target)}',
        if ((job.thought ?? job.status).isNotEmpty) job.thought ?? job.status,
      ].join(': '),
  ];

  void _refresh() {
    if (_running.isEmpty) return;
    final lines = _lines;
    final shown = lines.join('\n');
    if (shown == _shown) return;
    _shown = shown;
    _keeper.keepAlive(lines);
  }

  void _started(JobKind kind, String target, Job job) {
    _running[job] = (kind, target);
    job.addListener(_refresh);
    _refresh();
  }

  void _finished(JobKind kind, String target, Job job) {
    job.removeListener(_refresh);
    _running.remove(job);
    if (_running.isEmpty) {
      _shown = null;
      _keeper.release();
    } else {
      _refresh();
    }
    if (job.state == JobState.cancelled) return;
    final name = p.basenameWithoutExtension(target);
    if (job.state != JobState.done) {
      _keeper.announce(
        '${_labels[kind]} failed',
        '$name: ${_capped(job.error ?? '')}',
      );
      return;
    }
    final verb = _done[kind];
    final took = job.took;
    final detail = [
      if (took != null) formatClock(took.inSeconds.toDouble()),
      if (job.tokens > 0) '${formatCompact(job.tokens)} tokens',
    ].join(', ');
    if (_isOnScreen()) {
      if (verb != null && detail.isNotEmpty) {
        _showMessage?.call('$verb $name in $detail');
      }
      return;
    }
    _keeper.announce(
      '${_labels[kind]} finished',
      verb != null && detail.isNotEmpty ? '$name, $detail' : name,
    );
  }
}

/// The longest failure reason a notification shows, in characters.
const maxFailureReason = 300;

String _capped(String text) {
  final chars = text.characters;
  if (chars.length <= maxFailureReason) return text;
  return '${chars.take(maxFailureReason).toString().trimRight()}…';
}
