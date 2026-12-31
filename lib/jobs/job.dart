import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../ui/progress_text.dart';

enum JobState { running, done, failed, cancelled }

/// How often listeners hear of streamed output.
const _outputEvery = Duration(milliseconds: 200);

/// A failure whose message is shown to the user as is.
class JobFailure implements Exception {
  const JobFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A recording without speech.
class NoSpeechFailure extends JobFailure {
  const NoSpeechFailure(super.message);
}

/// The start of a model's [reply] in quotes, on one line.
String quotedReply(String reply) {
  final text = reply.trim().replaceAll(RegExp(r'\s+'), ' ');
  return '"${text.length > 300 ? '${text.substring(0, 300)}…' : text}"';
}

/// The failure for a [reply] that has no subtitles. [where] names the part of
/// the job.
JobFailure noSubtitlesIn(String reply, {String? where}) {
  final problem = 'the model replied without subtitles: ${quotedReply(reply)}';
  return JobFailure(
    where == null ? problem : statusLine(problem, where: [where]),
  );
}

/// Takes how much of a task is done from 0 to 1, what it is doing, and how much
/// of that is done.
typedef TaskReport = void Function(double fraction, String text, String done);

/// A task that reports how far it is, and keeps its [result].
class TaskJob<T> extends Job {
  TaskJob(this._task);

  final Future<T> Function(TaskReport report) _task;

  late final T result;

  (Object, StackTrace)? failure;

  @override
  Future<void> perform() async {
    try {
      result = await _task(
        (fraction, text, done) =>
            setStatus(text, done: done, progress: fraction),
      );
    } catch (e, trace) {
      failure = (e, trace);
      rethrow;
    }
  }
}

abstract class Job extends ChangeNotifier {
  Job({http.Client Function()? clientFactory})
    : clientFactory = clientFactory ?? http.Client.new;

  final http.Client Function() clientFactory;

  JobState state = JobState.running;
  String status = '';

  /// From 0 to 1, or null when it is not known.
  double? progress;

  /// Null when the job has no parts.
  PartCount? partCount;

  /// From 0 to 1 for the job with all its parts, or null when [progress] is.
  double? get overall => switch ((progress, partCount)) {
    (final progress?, (:final done, :final total, of: _)) => min(
      1,
      (done + progress) / total,
    ),
    (final progress, _) => progress,
  };

  var _text = '';
  var _where = const <String?>[];
  String? _done;

  /// [status] after the [step] the job is. With [showPercent], one that does
  /// not say how much is done has [progress] in percent.
  String statusIn({String? step, bool showPercent = false}) => statusLine(
    _text,
    where: [step, ..._where],
    done:
        _done ??
        switch (progress) {
          final progress? when showPercent && _text.isNotEmpty => percentOf(
            progress,
          ),
          _ => null,
        },
  );

  String? error;

  /// Whether it failed because the recording has no speech.
  bool hasNoSpeech = false;

  /// The model text streamed in the current phase.
  final output = StringBuffer();

  /// The heading of the model's latest thought, or null while it is not
  /// thinking.
  String? thought;

  /// Used by the model calls that have ended.
  int tokens = 0;

  DateTime? startedAt;

  Duration? took;

  /// Stops work that is not an HTTP request.
  void Function()? onCancel;

  final _clients = <http.Client>[];
  Timer? _outputTimer;
  bool _cancelled = false;

  /// A client that [cancel] closes, aborting its requests.
  http.Client openClient() {
    if (_cancelled) throw const JobFailure('cancelled');
    final client = clientFactory();
    _clients.add(client);
    return client;
  }

  bool get isCancelled => _cancelled;

  void cancel() {
    if (state != JobState.running) return;
    _cancelled = true;
    for (final client in _clients) {
      client.close();
    }
    onCancel?.call();
  }

  /// Shows [text], [where] it is and how much of it is [done], as
  /// [statusLine] does.
  void setStatus(
    String text, {
    List<String?> where = const [],
    String? done,
    double? progress,
  }) {
    _text = text;
    _where = where;
    _done = done;
    status = statusIn();
    this.progress = progress;
    thought = null;
    notifyListeners();
  }

  /// A single part counts as none. [of] is what one part is.
  void setParts(int done, int total, {String of = 'part'}) =>
      partCount = total > 1 ? (done: done, total: total, of: of) : null;

  void clearParts() => partCount = null;

  void setThought(String heading) {
    if (heading == thought || output.isNotEmpty) return;
    thought = heading;
    notifyListeners();
  }

  void addTokens(int count) => tokens += count;

  void resetOutput() {
    output.clear();
    notifyListeners();
  }

  /// Listeners hear of new output at most every [_outputEvery].
  void appendOutput(String chunk, {double? progress}) {
    output.write(chunk);
    this.progress = progress ?? this.progress;
    thought = null;
    _outputTimer ??= Timer(_outputEvery, () {
      _outputTimer = null;
      notifyListeners();
    });
  }

  Future<void> run() async {
    startedAt = DateTime.now();
    try {
      await perform();
      _finish(JobState.done);
    } catch (e) {
      if (_cancelled) {
        _finish(JobState.cancelled);
      } else {
        hasNoSpeech = e is NoSpeechFailure;
        _finish(
          JobState.failed,
          e is http.ClientException
              ? 'Network error. Check the internet connection.'
              : '$e',
        );
      }
    } finally {
      for (final client in _clients) {
        client.close();
      }
    }
  }

  @protected
  Future<void> perform();

  void _finish(JobState result, [String? message]) {
    _outputTimer?.cancel();
    _outputTimer = null;
    state = result;
    error = message;
    thought = null;
    took = startedAt == null ? null : DateTime.now().difference(startedAt!);
    status = switch (result) {
      JobState.done => 'Done',
      JobState.cancelled => 'Cancelled',
      _ => message ?? '',
    };
    notifyListeners();
  }
}
