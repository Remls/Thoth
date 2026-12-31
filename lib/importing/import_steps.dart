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

  String? error;

  int? _first(StepStatus state) {
    final i = states.indexOf(state);
    return i < 0 ? null : i;
  }

  int? get failedAt => _first(.failed);

  int? get runningAt => _first(.running);

  int? get nextAt => _first(.waiting);

  /// Whether nothing is left to run or decide.
  bool get ended => failedAt == null && runningAt == null && nextAt == null;

  /// Skips what cannot run without step [index].
  void _skipAfter(int index) {
    final kind = steps[index].kind;
    final withoutText =
        kind == .screenText &&
        [
          for (final (i, step) in steps.indexed)
            if (step.kind == .transcribe) states[i],
        ].every((state) => state != .done);
    final screenText = steps.any((step) => step.kind == .screenText);
    for (var i = index + 1; i < steps.length; i++) {
      final fromScreenText =
          kind == .transcribe &&
          screenText &&
          (steps[i].kind == .translate || steps[i].kind == .summarize);
      if (withoutText || dependsOn(steps[i], steps[index]) && !fromScreenText) {
        states[i] = .skipped;
      }
    }
  }

  bool get downloading => download != null && states.first != .done;

  bool get _downloadRunning => downloading && states.first == .running;
}

/// The step that downloads a recording.
const downloadStep = PlanStep(.download, '');

/// Runs import steps, one at a time across all recordings. Downloads start at
/// once. A failed step holds its run until it is retried, skipped or stopped.
class ImportRuns extends ChangeNotifier {
  ImportRuns({
    required this._recordingAt,
    required this._startStep,
    required this._jobOf,
    required this._startDownload,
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

  /// Runs [run]'s failed step again.
  void retry(ImportRun run) {
    final failed = run.failedAt;
    if (failed == null || !_runs.contains(run)) return;
    run.states[failed] = .waiting;
    run.error = null;
    notifyListeners();
    _pump();
  }

  /// Skips the failed step and the steps that need what it would have made.
  void skip(ImportRun run) {
    final failed = run.failedAt;
    if (failed == null || !_runs.contains(run)) return;
    run.states[failed] = .skipped;
    run.error = null;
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

  /// Drops the remaining steps. A running step or download is left to end.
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

  /// Starts every waiting download, and the next waiting step when none is
  /// running.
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
      if (job.state == .cancelled) return stop(run);
      if (job.hasNoSpeech &&
          step.kind == .transcribe &&
          run.steps.any((step) => step.kind == .screenText)) {
        return _pass(run, index);
      }
      if (step.kind == .screenText &&
          job.state == .done &&
          _recordingAt(run.relPath)?.hasText == false) {
        return _end(
          run,
          index,
          run.plan.transcribe
              ? 'No speech or on-screen text detected'
              : 'No on-screen text detected',
        );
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
      run.error = error;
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

/// The step it is on, as "2 of 4".
String runPosition(ImportRun run) {
  final total = run.steps.length;
  final at = run.failedAt ?? run.runningAt ?? run.nextAt ?? total - 1;
  return '${at + 1} of $total';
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
