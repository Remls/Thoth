import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../jobs/job.dart';
import '../library/library.dart';
import '../ui/progress_text.dart';
import 'import_plan.dart';
import 'link_import.dart';

/// How far one step of an [ImportRun] has got.
enum StepStatus { waiting, running, done, failed, skipped }

/// The download of a recording, [download], and the steps of an
/// [ImportPlan] being worked through on it.
class ImportRun {
  ImportRun(this.relPath, this.plan, {this.download, this.named = true})
    : steps = [if (download != null) downloadStep, ...plan.steps] {
    states.addAll([for (final _ in steps) .waiting]);
  }

  /// The recording's path in the library, or the path it is downloaded to.
  String relPath;
  final ImportPlan plan;

  /// The link the recording is downloaded from, when it is.
  final CheckedLink? download;

  /// Whether the user gave the recording its name.
  final bool named;

  /// The name the recording will get once it is downloaded, when that is
  /// not the one in [relPath].
  String? title;

  /// What the recording is called.
  String get name => title ?? p.basenameWithoutExtension(relPath);
  final List<PlanStep> steps;

  /// The state of each of [steps].
  final List<StepStatus> states = [];

  /// The folder the download made for the recording, until it is
  /// downloaded.
  Directory? madeFolder;

  /// Why the failed step failed.
  String? error;

  int? _first(StepStatus state) {
    final i = states.indexOf(state);
    return i < 0 ? null : i;
  }

  /// The index of the step that failed, while the run waits on the user.
  int? get failedAt => _first(.failed);

  /// The index of the step running now.
  int? get runningAt => _first(.running);

  /// The index of the next step to run.
  int? get nextAt => _first(.waiting);

  /// Whether nothing is left to run or to decide.
  bool get ended => failedAt == null && runningAt == null && nextAt == null;

  /// Whether the recording has yet to be downloaded.
  bool get downloading => download != null && states.first != .done;

  /// Whether the step running now is the download.
  bool get _downloadRunning => downloading && states.first == .running;
}

/// The first step of an [ImportRun] that downloads its recording.
const downloadStep = PlanStep(.download, '');

/// Runs the steps chosen at import, one at a time across all recordings.
/// Downloads start at once, alongside the other steps. A run whose step
/// fails waits until it is retried, skipped or stopped, and the other runs
/// carry on. Whatever a run finished stays with its recording.
class ImportRuns extends ChangeNotifier {
  ImportRuns({
    required this._recordingAt,
    required this._startStep,
    required this._jobOf,
    required this._startDownload,
    this._onFailed,
  });

  /// The recording at a path in the library, or null when it is gone.
  final Recording? Function(String relPath) _recordingAt;

  /// Starts a step's job. Returns a message instead when it cannot start.
  final String? Function(Recording recording, ImportRun run, PlanStep step)
  _startStep;

  /// The job [_startStep] started for a step.
  final Job? Function(Recording recording, PlanStep step) _jobOf;

  /// Starts downloading a run's recording to its path.
  final LinkImportJob Function(ImportRun run) _startDownload;

  /// Called when a step of a run fails.
  final void Function(ImportRun run, int index)? _onFailed;

  final _runs = <ImportRun>[];
  final _downloads = <ImportRun, LinkImportJob>{};

  /// The runs that have not ended, oldest first.
  List<ImportRun> get all => List.unmodifiable(_runs);

  /// The runs whose recordings have yet to be downloaded, oldest first.
  List<ImportRun> get downloading => [
    for (final run in _runs)
      if (run.downloading) run,
  ];

  /// The run on the recording at [relPath], if any.
  ImportRun? of(String relPath) =>
      _runs.where((run) => run.relPath == relPath).firstOrNull;

  /// The job working on [run]'s step at [index], when it is running.
  Job? jobOf(ImportRun run, int index) {
    if (run.states[index] != .running) return null;
    if (run.steps[index].kind == .download) return _downloads[run];
    final recording = _recordingAt(run.relPath);
    return recording == null ? null : _jobOf(recording, run.steps[index]);
  }

  /// Starts working through [plan] on the recording at [relPath], in place
  /// of a run on it that is waiting on the user. Does nothing when [plan]
  /// has no steps or a step is running on the recording.
  void add(String relPath, ImportPlan plan) {
    if (plan.isEmpty) return;
    final current = of(relPath);
    if (current != null) {
      if (current.runningAt != null) return;
      _runs.remove(current);
    }
    _runs.add(ImportRun(relPath, plan));
    notifyListeners();
    _pump();
  }

  /// Starts downloading [link] to [relPath], then working through [plan]
  /// on it. [named] is whether the user gave the recording its name. Returns
  /// the download.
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

  /// Moves the runs on the recording at [from], or on the recordings in the
  /// folder at [from], to [to]. Drops them when [to] is null.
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

  /// Runs [run]'s failed step again.
  void retry(ImportRun run) {
    final failed = run.failedAt;
    if (failed == null || !_runs.contains(run)) return;
    run.states[failed] = .waiting;
    run.error = null;
    notifyListeners();
    _pump();
  }

  /// Gives up on [run]'s failed step and on the steps that need what it
  /// would have made, then carries on with the rest.
  void skip(ImportRun run) {
    final failed = run.failedAt;
    if (failed == null || !_runs.contains(run)) return;
    run.states[failed] = .skipped;
    run.error = null;
    for (var i = failed + 1; i < run.steps.length; i++) {
      if (dependsOn(run.steps[i], run.steps[failed])) {
        run.states[i] = .skipped;
      }
    }
    if (run.ended) _drop(run);
    notifyListeners();
    _pump();
  }

  /// Forgets [run]. A folder made for a download that never came is removed
  /// when it is empty, or left to another download going into it.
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

  /// Drops [run]'s remaining steps. A step that is running finishes, and a
  /// step that is cancelled ends the run the same way. A download that is
  /// running stays in the run until it ends.
  void stop(ImportRun run) {
    if (!_runs.contains(run)) return;
    if (run._downloadRunning) {
      for (var i = 1; i < run.steps.length; i++) {
        run.states[i] = .skipped;
      }
    } else {
      _drop(run);
    }
    notifyListeners();
    _pump();
  }

  /// Starts every waiting download, then the next waiting step unless a
  /// step other than a download is running.
  void _pump() {
    for (final run in [..._runs]) {
      if (run.downloading && run.states.first == .waiting) _download(run);
    }
    if (_runs.any((run) => run.runningAt != null && !run._downloadRunning)) {
      return;
    }
    for (final run in _runs) {
      if (run.failedAt != null || run.runningAt != null) continue;
      final next = run.nextAt;
      if (next == null) continue;
      _begin(run, next);
      return;
    }
  }

  void _download(ImportRun run) {
    run.states.first = .running;
    run.error = null;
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
    run.states[index] = .running;
    notifyListeners();
    final step = run.steps[index];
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
      if (job.state == .cancelled) return stop(run);
      _end(run, index, job.state == .done ? null : job.error ?? 'Failed');
    }

    job.addListener(ended);
    ended();
  }

  /// Records that [run]'s step at [index] ended, with [error] when it did
  /// not finish, and moves on.
  void _end(ImportRun run, int index, String? error) {
    if (_runs.contains(run)) {
      run.states[index] = error == null ? .done : .failed;
      run.error = error;
      if (run.ended) _runs.remove(run);
      notifyListeners();
      if (error != null) _onFailed?.call(run, index);
    }
    _pump();
  }
}

/// What [step] is called in a list of steps while it is in [state], given
/// the name of its [language].
String stepLabel(PlanStep step, StepStatus state, String language) =>
    switch ((step.kind, state)) {
      (.download, .done) => 'Downloaded',
      (.download, .running) => 'Downloading',
      (.download, _) => 'Download',
      (.transcribe, .done) => 'Transcribed in $language',
      (.transcribe, .running) => 'Transcribing in $language',
      (.transcribe, _) => 'Transcribe in $language',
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

/// Which of [run]'s steps it is on, as "2 of 4": the step that failed, is
/// running, or is next.
String runPosition(ImportRun run) {
  final total = run.steps.length;
  final at = run.failedAt ?? run.runningAt ?? run.nextAt ?? total - 1;
  return '${at + 1} of $total';
}

/// Where [run] has got to, as one line: the step running, with its
/// [parts], [progress] and the [size] downloaded when known, or the step
/// failed, or the step it waits to start. [languageOf] names a language code.
String runStatus(
  ImportRun run,
  String Function(String code) languageOf, {
  double? progress,
  ({int done, int total})? parts,
  String? size,
}) {
  final total = run.steps.length;
  if (run.failedAt case final failed?) {
    return 'Step ${failed + 1} of $total failed';
  }
  if (run.runningAt case final running?) {
    final step = run.steps[running];
    final label = stepLabel(step, .running, languageOf(step.lang));
    final detail = progressDetail(progress, parts: parts, size: size);
    return 'Step ${running + 1} of $total: '
        '${label[0].toLowerCase()}${label.substring(1)}$detail';
  }
  final next = run.nextAt ?? total - 1;
  return 'Step ${next + 1} of $total waiting';
}
