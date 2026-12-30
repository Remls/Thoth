import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show
        AppLifecycleListener,
        AppLifecycleState,
        StringCharacters,
        WidgetsBinding;
import 'package:path/path.dart' as p;

import '../importing/link_import.dart';
import '../session.dart';
import '../settings/updates.dart';
import '../subtitles/srt.dart';
import '../ui/progress_text.dart';
import 'job.dart';
import 'notification_taps.dart';

/// Whether the app is on screen and in use.
bool get appOnScreen =>
    WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

/// Completes when the app is on screen, at once if it already is.
Future<void> untilOnScreen() {
  if (appOnScreen) return Future.value();
  final resumed = Completer<void>();
  late final AppLifecycleListener listener;
  listener = AppLifecycleListener(
    onResume: () {
      listener.dispose();
      resumed.complete();
    },
  );
  return resumed.future;
}

/// A running job as its notification shows it: what it does and to which
/// recording, its status, what the model is thinking about, if anything,
/// and how far along it is in whole percent, when that is known.
typedef JobNote = ({
  String title,
  String status,
  String? thought,
  int? percent,
});

/// The system service that keeps the app working while it is not on screen.
abstract class BackgroundKeeper {
  /// Starts or updates the ongoing notification with [jobs].
  Future<void> keepAlive(List<JobNote> jobs);

  /// Ends the ongoing notification.
  Future<void> release();

  /// Posts a one-off notification that a job has ended. Tapping it opens
  /// [open], a [recordingTap] or an [installTap], or else just the app.
  Future<void> announce(String title, String text, {String? open});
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
        'percents': [for (final job in jobs) job.percent ?? -1],
      });

  @override
  Future<void> release() => _channel.invokeMethod('release');

  @override
  Future<void> announce(String title, String text, {String? open}) => _channel
      .invokeMethod('announce', {'title': title, 'text': text, 'open': open});
}

const _labels = {
  JobKind.transcribe: 'Transcription',
  JobKind.translate: 'Translation',
  JobKind.summary: 'Summary',
  JobKind.voiceOver: 'Voice-over',
  JobKind.folderFlat: 'Folder summary',
  JobKind.folderHierarchical: 'Folder summary',
  JobKind.rechunk: 'Split',
  JobKind.combine: 'Combine',
  JobKind.trim: 'Trim',
  JobKind.video: 'Video',
  JobKind.linkImport: 'Link import',
  JobKind.speakerNames: 'Speaker names',
  JobKind.localModel: 'Model download',
  JobKind.appUpdate: 'Update download',
  JobKind.backup: 'Backup',
  JobKind.restore: 'Restore',
};

/// Whether a job of [kind] works on one recording, named by its target.
bool _onRecording(JobKind kind) => switch (kind) {
  .folderFlat || .folderHierarchical || .combine => false,
  _ => !_isForApp(kind),
};

/// Whether a job of [kind] works on no recording or folder. Its target is the
/// name of what it downloads, makes or restores.
bool _isForApp(JobKind kind) => switch (kind) {
  .localModel || .appUpdate || .backup || .restore => true,
  _ => false,
};

/// What a running job does, before its recording's name, given the language
/// it works in.
String jobDoing(JobKind kind, String? language) => switch (kind) {
  JobKind.transcribe => 'Transcribing $language',
  JobKind.translate => 'Translating into $language',
  JobKind.summary => 'Summarizing in $language',
  JobKind.voiceOver => 'Making a voice-over in $language',
  JobKind.folderFlat || JobKind.folderHierarchical => 'Summarizing folder',
  JobKind.rechunk => 'Splitting',
  JobKind.combine => 'Combining',
  JobKind.trim => 'Trimming',
  JobKind.video => 'Making a video',
  JobKind.linkImport => 'Downloading',
  JobKind.speakerNames => 'Suggesting speaker names',
  JobKind.localModel => 'Downloading model',
  JobKind.appUpdate => 'Downloading',
  JobKind.backup => 'Creating backup',
  JobKind.restore => 'Restoring backup',
};

/// What a finished model job did, in the [language] it worked in when
/// known, as the heading of its message.
String? _did(JobKind kind, String? language) {
  final verb = switch (kind) {
    .transcribe => 'Transcribed',
    .translate => 'Translated',
    .summary || .folderFlat || .folderHierarchical => 'Summarized',
    .voiceOver => 'Voiced over',
    .linkImport => 'Imported',
    _ => null,
  };
  if (verb == null || language == null) return verb;
  return '$verb ${kind == .translate ? 'into' : 'in'} $language';
}

/// What [job]'s recording, folder or download at [target] is called.
String _nameOf(JobKind kind, String target, Job job) => _isForApp(kind)
    ? target
    : p.basenameWithoutExtension(switch (job) {
        LinkImportJob(:final result?) => result.path,
        LinkImportJob(:final title?) => '$title.',
        _ => target,
      });

/// Holds the background service for as long as any job runs, mirrors each
/// job's status into its notification, and announces jobs that end. A
/// failure always gets a notification. A finished job gets one while the
/// app is off screen, else a message through [_showMessage]. Downloads for
/// the app itself and backups are announced only while it is off screen.
class JobKeeper {
  JobKeeper(
    this._keeper, {
    required this._isOnScreen,
    this._showMessage,
    this._stepOf,
  });

  final BackgroundKeeper _keeper;
  final bool Function() _isOnScreen;

  /// Shows a finished job's message, with the [recording] it worked on.
  final void Function(String heading, String detail, String? recording)?
  _showMessage;

  /// Which of the steps chosen at import a job starting on a recording is,
  /// as "2 of 4", or null when it is not one of them.
  final String? Function(String target)? _stepOf;
  final _running = <Job, String Function()>{};
  final _languages = <Job, String?>{};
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
      (
        title: title(),
        status: job.status,
        thought: job.thought,
        percent: switch (job.progress) {
          final progress? => (progress * 100).floor().clamp(0, 100),
          null => null,
        },
      ),
  ];

  void _refresh() {
    if (_running.isEmpty) return;
    final notes = _notes;
    if (listEquals(notes, _shown)) return;
    _shown = notes;
    _keeper.keepAlive(notes);
  }

  void _started(JobKind kind, String target, Job job, {String? language}) {
    final step = _stepOf?.call(target);
    _running[job] = () =>
        '${jobDoing(kind, language)}: ${_nameOf(kind, target, job)}'
        '${step == null ? '' : ' (step $step)'}';
    _languages[job] = language;
    job.addListener(_refresh);
    _refresh();
  }

  void _finished(JobKind kind, String target, Job job) {
    job.removeListener(_refresh);
    _running.remove(job);
    final language = _languages.remove(job);
    if (_running.isEmpty) {
      _shown = null;
      _keeper.release();
    } else {
      _refresh();
    }
    if (job.state == JobState.cancelled) return;
    if (_isForApp(kind) && _isOnScreen()) return;
    final name = _nameOf(kind, target, job);
    final recording = switch (job) {
      LinkImportJob(:final result?, :final library) =>
        p.split(p.relative(result.path, from: library.root.path)).join('/'),
      _ => _onRecording(kind) ? target : null,
    };
    final open = recording == null ? null : '$recordingTap$recording';
    if (job.state != JobState.done) {
      _keeper.announce(
        '${_labels[kind]} failed',
        '$name: ${_capped(job.error ?? '')}',
        open: open,
      );
      return;
    }
    if (job case UpdateDownloadJob(:final apk?)) {
      _keeper.announce(
        '$name is ready',
        'Tap to install',
        open: '$installTap${p.basename(apk.path)}',
      );
      return;
    }
    if (kind == .backup) {
      _keeper.announce('Backup is ready', 'Tap to save $name');
      return;
    }
    final verb = _did(kind, language);
    final took = job.took;
    final detail = [
      if (took != null) formatClock(took.inSeconds.toDouble()),
      if (job.tokens > 0) '${formatCompact(job.tokens)} tokens',
    ].join(', ');
    if (_isOnScreen()) {
      if (verb != null && detail.isNotEmpty) {
        _showMessage?.call(verb, '$name, $detail', recording);
      }
      return;
    }
    _keeper.announce(
      '${_labels[kind]} finished',
      verb != null && detail.isNotEmpty ? '$name, $detail' : name,
      open: open,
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
