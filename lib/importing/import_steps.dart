import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../jobs/job.dart';
import '../library/library.dart';
import '../on_screen_text/detect_text_job.dart';
import '../ui/progress_text.dart';
import 'import_plan.dart';
import 'link_import.dart';

/// How far one step of an [ImportRun] has got.
enum StepStatus { waiting, running, done, failed, skipped }

/// An [ImportPlan] being worked through on a recording, after its [download]
/// when it comes from a link.
class ImportRun {
  ImportRun(this.relPath, this.plan, {this.download, this.named = true})
    : steps = [if (download != null) downloadStep, ...plan.steps] {
    states.addAll([for (final _ in steps) .waiting]);
  }

  /// The recording's path in the library, or the one it is downloaded to.
  String relPath;
  final ImportPlan plan;

  final CheckedLink? download;

  final bool named;

  /// The name the recording will get, when that is not the one in [relPath].
  String? title;

  String get name => title ?? p.basenameWithoutExtension(relPath);
  final List<PlanStep> steps;

  final List<StepStatus> states = [];

  /// Until the recording is downloaded.
  Directory? madeFolder;

  final _errors = <int, String>{};

  /// Whether no speech was found.
  bool _silent = false;

  /// Whether no on-screen text was detected.
  bool _textless = false;

  /// Why the step at [index] failed.
  String? errorAt(int index) => _errors[index];

  /// Why the step at [failedAt] failed.
  String? get error => _errors[failedAt];

  bool _detects(int index) => steps[index].kind == .screenText;

  /// The first step in [state], where the one that detects comes last.
  int? _first(StepStatus state) =>
      _firstOf(state, detecting: false) ?? _firstOf(state, detecting: true);

  int? _firstOf(StepStatus state, {required bool detecting}) {
    final i = states.indexed
        .where((s) => s.$2 == state && _detects(s.$1) == detecting)
        .firstOrNull;
    return i?.$1;
  }

  int? get failedAt => _first(.failed);

  int? get runningAt => _first(.running);

  int? get nextAt => _first(.waiting);

  /// The running step that detects on-screen text, or the other one.
  int? runningOf({required bool detecting}) =>
      _firstOf(.running, detecting: detecting);

  int get runningCount => states.where((state) => state == .running).length;

  /// Whether nothing is left to run or decide.
  bool get ended => failedAt == null && runningAt == null && nextAt == null;

  /// Skips what cannot run without step [index].
  void _skipAfter(int index) {
    for (var i = index + 1; i < steps.length; i++) {
      if (dependsOn(steps[i], steps[index])) states[i] = .skipped;
    }
  }

  bool get downloading => download != null && states.first != .done;
}

/// The step that downloads a recording.
const downloadStep = PlanStep(.download, '');

/// Runs import steps, one at a time across all recordings. One recording's
/// on-screen text is detected beside them, except while another step transcribes
/// on the device. Downloads start at once. A failed step holds the steps after
/// it until it is retried, skipped or stopped.
class ImportRuns extends ChangeNotifier {
  ImportRuns({
    required this._recordingAt,
    required this._startStep,
    required this._jobOf,
    required this._startDownload,
    required this._isLocal,
    this._onFailed,
  });

  final Recording? Function(String relPath) _recordingAt;

  /// Returns a message when the job cannot start.
  final String? Function(Recording recording, ImportRun run, PlanStep step)
  _startStep;

  /// The job [_startStep] started for a step.
  final Job? Function(Recording recording, PlanStep step) _jobOf;

  /// Starts downloading a run's recording to its path.
  final LinkImportJob Function(ImportRun run) _startDownload;

  /// Whether a step works the device as hard as detecting does.
  final bool Function(ImportRun run, PlanStep step) _isLocal;

  /// Called when a step of a run fails.
  final void Function(ImportRun run, int index)? _onFailed;

  final _runs = <ImportRun>[];
  final _downloads = <ImportRun, LinkImportJob>{};

  List<ImportRun> get all => List.unmodifiable(_runs);

  /// The runs whose recordings have yet to be downloaded, oldest first.
  List<ImportRun> get downloading => [
    for (final run in _runs)
      if (run.downloading) run,
  ];

  ImportRun? of(String relPath) =>
      _runs.where((run) => run.relPath == relPath).firstOrNull;

  /// The job of [run]'s step at [index], when it is running.
  Job? jobOf(ImportRun run, int index) {
    if (run.states[index] != .running) return null;
    if (run.steps[index].kind == .download) return _downloads[run];
    final recording = _recordingAt(run.relPath);
    return recording == null ? null : _jobOf(recording, run.steps[index]);
  }

  /// Works through [plan] on the recording at [relPath], replacing a run that
  /// is waiting on the user. Does nothing while a step is running on it.
  void add(String relPath, ImportPlan plan) {
    final isVideo = videoExts.contains(p.extension(relPath).toLowerCase());
    final suited = isVideo ? plan : plan.copyWith(screenText: false);
    if (suited.isEmpty) return;
    final current = of(relPath);
    if (current != null) {
      if (current.runningAt != null) return;
      _runs.remove(current);
    }
    _runs.add(ImportRun(relPath, suited));
    notifyListeners();
    _pump();
  }

  /// Downloads [link] to [relPath], then works through [plan] on it.
  LinkImportJob addDownload(
    String relPath,
    CheckedLink link,
    ImportPlan plan, {
    bool named = true,
  }) {
    final run = ImportRun(relPath, plan, download: link, named: named);
    _runs.add(run);
    notifyListeners();
    _pump();
    return _downloads[run]!;
  }

  /// Moves runs at or under [from] to [to], or drops them when [to] is null.
  void moved(String from, String? to) {
    final inside = '$from/';
    var changed = false;
    for (final run in [..._runs]) {
      final String rest;
      if (run.relPath == from) {
        rest = '';
      } else if (run.relPath.startsWith(inside)) {
        rest = run.relPath.substring(from.length);
      } else {
        continue;
      }
      changed = true;
      if (to == null) {
        _runs.remove(run);
      } else {
        run.relPath = '$to$rest';
      }
    }
    if (!changed) return;
    notifyListeners();
    _pump();
  }

  /// Runs the failed step of [run] again, or the one at [index].
  void retry(ImportRun run, [int? index]) {
    final failed = index ?? run.failedAt;
    if (failed == null || !_runs.contains(run)) return;
    if (run.states[failed] != .failed) return;
    run.states[failed] = .waiting;
    run._errors.remove(failed);
    notifyListeners();
    _pump();
  }

  /// Skips the failed step and the steps that need what it would have made.
  void skip(ImportRun run) {
    final failed = run.failedAt;
    if (failed == null || !_runs.contains(run)) return;
    run.states[failed] = .skipped;
    run._errors.remove(failed);
    run._skipAfter(failed);
    if (run.ended) _drop(run);
    notifyListeners();
    _pump();
  }

  /// Forgets [run], and removes a folder made for its download when it is empty
  /// and no other download is going into it.
  void _drop(ImportRun run) {
    _runs.remove(run);
    final made = run.madeFolder;
    if (made == null) return;
    final folder = p.dirname(run.relPath);
    for (final other in downloading) {
      if (p.dirname(other.relPath) != folder) continue;
      other.madeFolder ??= made;
      return;
    }
    if (made.existsSync() && made.listSync().isEmpty) made.deleteSync();
  }

  /// Drops the remaining steps. Running steps are left to end.
  void stop(ImportRun run) {
    if (!_runs.contains(run)) return;
    run._errors.clear();
    for (final (i, state) in run.states.indexed) {
      if (state == .waiting || state == .failed) run.states[i] = .skipped;
    }
    if (run.ended) _drop(run);
    notifyListeners();
    _pump();
  }

  /// The run whose on-screen text is being detected, or the one with another
  /// step running.
  ImportRun? _busy({required bool detecting}) => _runs
      .where(
        (run) => switch (run.runningOf(detecting: detecting)) {
          final at? => run.steps[at].kind != .download,
          null => false,
        },
      )
      .firstOrNull;

  /// The step of [run] that could run now if no other run were in the way.
  int? _ready(ImportRun run, {required bool detecting}) {
    if (run.downloading) return null;
    if (run._firstOf(.failed, detecting: detecting) != null) return null;
    if (run._firstOf(.running, detecting: detecting) != null) return null;
    return run._firstOf(.waiting, detecting: detecting);
  }

  /// The run that the step of [run] at [index] waits for, which can be [run]
  /// itself. Null when it is not its turn yet.
  ImportRun? blockerOf(ImportRun run, int index) {
    final detecting = run._detects(index);
    if (_ready(run, detecting: detecting) != index) return null;
    if (_busy(detecting: detecting) case final busy?) return busy;
    final other = _busy(detecting: !detecting);
    if (other == null) return null;
    final local = detecting
        ? _isLocal(other, other.steps[other.runningOf(detecting: false)!])
        : _isLocal(run, run.steps[index]);
    return local ? other : null;
  }

  /// Starts every waiting download, and what can run of the other steps.
  void _pump() {
    for (final run in [..._runs]) {
      if (run.downloading && run.states.first == .waiting) _download(run);
    }
    for (final detecting in [false, true]) {
      for (final run in _runs) {
        final next = _ready(run, detecting: detecting);
        if (next == null || blockerOf(run, next) != null) continue;
        _begin(run, next);
        break;
      }
    }
  }

  void _download(ImportRun run) {
    run.states.first = .running;
    final job = _startDownload(run);
    _downloads[run] = job;
    notifyListeners();
    void ended() {
      if (job.title != run.title) {
        run.title = job.title;
        notifyListeners();
      }
      if (job.state == .running) return;
      job.removeListener(ended);
      _downloads.remove(run);
      run.madeFolder ??= job.madeFolder;
      if (job.state == .cancelled) {
        if (_runs.contains(run)) {
          _drop(run);
          notifyListeners();
        }
        _pump();
        return;
      }
      if (job.result case final file?) {
        run.title = null;
        run.madeFolder = null;
        run.relPath = p
            .split(p.relative(file.path, from: job.library.root.path))
            .join('/');
      }
      _end(run, 0, job.state == .done ? null : job.error ?? 'Failed');
    }

    job.addListener(ended);
    ended();
  }

  void _begin(ImportRun run, int index) {
    final recording = _recordingAt(run.relPath);
    if (recording == null) return stop(run);
    final step = run.steps[index];
    if (step.kind == .screenText && !recording.isVideo) {
      return _pass(run, index);
    }
    run.states[index] = .running;
    notifyListeners();
    final problem = _startStep(recording, run, step);
    if (problem != null) {
      _end(run, index, problem);
      return;
    }
    final job = _jobOf(recording, step);
    if (job == null) {
      _end(run, index, 'The step could not start');
      return;
    }
    void ended() {
      if (job.state == .running) return;
      job.removeListener(ended);
      if (job.state == .cancelled) {
        if (step.kind != .screenText) {
          run.states[index] = .skipped;
          return stop(run);
        }
        return _pass(run, index);
      }
      if (step.kind == .transcribe) run._silent = job.hasNoSpeech;
      if (job case DetectTextJob(state: .done, :final count)) {
        run._textless =
            count == 0 && _recordingAt(run.relPath)?.hasText == false;
      }
      if (run._silent && run._textless) {
        return _end(run, index, 'No speech or on-screen text detected');
      }
      if (run._textless && !run.plan.transcribe) {
        return _end(run, index, 'No on-screen text detected');
      }
      if (run._silent && step.kind == .transcribe && run.plan.screenText) {
        return _pass(run, index);
      }
      _end(run, index, job.state == .done ? null : job.error ?? 'Failed');
    }

    job.addListener(ended);
    ended();
  }

  /// Goes on without the step at [index], which has nothing to work on.
  void _pass(ImportRun run, int index) {
    if (_runs.contains(run)) {
      run.states[index] = .skipped;
      run._skipAfter(index);
      if (run.ended) _drop(run);
      notifyListeners();
    }
    _pump();
  }

  /// Records that a step ended, with [error] when it did not finish.
  void _end(ImportRun run, int index, String? error) {
    if (_runs.contains(run)) {
      run.states[index] = error == null ? .done : .failed;
      if (error != null) run._errors[index] = error;
      if (run.ended) _runs.remove(run);
      notifyListeners();
      if (error != null) _onFailed?.call(run, index);
    }
    _pump();
  }
}

/// [step] in a list of steps, for its [state].
String stepLabel(PlanStep step, StepStatus state, String language) =>
    switch ((step.kind, state)) {
      (.download, .done) => 'Downloaded',
      (.download, .running) => 'Downloading',
      (.download, _) => 'Download',
      (.transcribe, .done) => 'Transcribed in $language',
      (.transcribe, .running) => 'Transcribing in $language',
      (.transcribe, _) => 'Transcribe in $language',
      (.screenText, .done) => 'Detected on-screen text',
      (.screenText, .running) => 'Detecting on-screen text',
      (.screenText, _) => 'Auto-detect on-screen text',
      (.translate, .done) => 'Translated into $language',
      (.translate, .running) => 'Translating into $language',
      (.translate, _) => 'Translate into $language',
      (.voiceOver, .done) => 'Made a voice-over in $language',
      (.voiceOver, .running) => 'Making a voice-over in $language',
      (.voiceOver, _) => 'Make a voice-over in $language',
      (.summarize, .done) => 'Summarized in $language',
      (.summarize, .running) => 'Summarizing in $language',
      (.summarize, _) => 'Summarize in $language',
    };

/// The step it is on, as "2 of 4", or "Waiting" while other runs are in the
/// way.
String runPosition(ImportRun run) {
  final at = run.failedAt ?? run.runningAt;
  return at == null ? 'Waiting' : '${at + 1} of ${run.steps.length}';
}

/// What the step of [run] at [index] waits for, when it is its turn.
String? waitingFor(ImportRuns runs, ImportRun run, int index) {
  final blocker = runs.blockerOf(run, index);
  if (blocker == null) return null;
  if (blocker != run) return 'Waiting for ${blocker.name}';
  return run.steps[index].kind == .screenText
      ? 'Waiting for the transcript'
      : 'Waiting for on-screen text';
}

/// The step at [index] in [run], as "step 2 of 4", or null when it is the only
/// one.
String? stepName(ImportRun run, int index) =>
    placeOf('step', index + 1, run.steps.length);

/// The heading for a failure of the step at [index] in [run].
String stepFailed(ImportRun run, int index) =>
    statusLine('${stepName(run, index) ?? 'import'} failed');

/// Where [run] has got to, as one line.
String runStatus(
  ImportRun run,
  String Function(String code) languageOf, {
  double? progress,
  PartCount? parts,
  String? size,
}) {
  if (run.failedAt case final failed?) {
    return stepFailed(run, failed);
  }
  if (run.runningAt case final running?) {
    final step = run.steps[running];
    final label = stepLabel(step, .running, languageOf(step.lang));
    return jobLine(
      label,
      step: stepName(run, running),
      parts: parts,
      progress: progress,
      size: size,
    );
  }
  final next = run.nextAt ?? run.steps.length - 1;
  return statusLine('${stepName(run, next) ?? ''} waiting'.trim());
}
