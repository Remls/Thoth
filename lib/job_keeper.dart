import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'job.dart';
import 'progress_text.dart';
import 'session.dart';
import 'srt.dart';

/// A running job as its notification shows it: what it does and to which
/// recording, its status, and what the model is thinking about, if anything.
typedef JobNote = ({String title, String status, String? thought});

/// The system service that keeps the app working while it is not on screen.
abstract class BackgroundKeeper {
  /// Starts or updates the ongoing notification with [jobs].
  Future<void> keepAlive(List<JobNote> jobs);

  /// Ends the ongoing notification.
  Future<void> release();

  /// Posts a one-off notification that a job has ended.
  Future<void> announce(String title, String text);
}

class AndroidBackgroundKeeper implements BackgroundKeeper {
  const AndroidBackgroundKeeper();

  static const _channel = MethodChannel('thoth/jobs');

  @override
  Future<void> keepAlive(List<JobNote> jobs) =>
      _channel.invokeMethod('keepAlive', {
        'titles': [for (final job in jobs) job.title],
        'statuses': [for (final job in jobs) job.status],
        'thoughts': [for (final job in jobs) job.thought ?? ''],
      });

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
  JobKind.speakerNames: 'Speaker names',
};

/// What a running job does, before its recording's name, given the language
/// it works in.
String _doing(JobKind kind, String? language) => switch (kind) {
  JobKind.transcribe => 'Transcribing $language',
  JobKind.translate => 'Translating into $language',
  JobKind.summary => 'Summarizing in $language',
  JobKind.folderFlat || JobKind.folderHierarchical => 'Summarizing folder',
  JobKind.rechunk => 'Splitting',
  JobKind.combine => 'Combining',
  JobKind.video => 'Making a video',
  JobKind.craigImport => 'Importing from Craig',
  JobKind.speakerNames => 'Suggesting speaker names',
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
  final _running = <Job, String>{};
  List<JobNote>? _shown;

  void attach(Session session) {
    session.onJobStarted = _started;
    session.onJobFinished = _finished;
  }

  @visibleForTesting
  void debugStarted(JobKind kind, String target, Job job, {String? language}) =>
      _started(kind, target, job, language: language);

  @visibleForTesting
  void debugFinished(JobKind kind, String target, Job job) =>
      _finished(kind, target, job);

  List<JobNote> get _notes => [
    for (final MapEntry(key: job, value: title) in _running.entries)
      (title: title, status: job.status, thought: job.thought),
  ];

  void _refresh() {
    if (_running.isEmpty) return;
    final notes = _notes;
    if (listEquals(notes, _shown)) return;
    _shown = notes;
    _keeper.keepAlive(notes);
  }

  void _started(JobKind kind, String target, Job job, {String? language}) {
    _running[job] =
        '${_doing(kind, language)}: ${p.basenameWithoutExtension(target)}';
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
