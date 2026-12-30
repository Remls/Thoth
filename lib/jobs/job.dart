import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

enum JobState { running, done, failed, cancelled }

/// How often listeners hear of a job's new output while it streams.
const _outputEvery = Duration(milliseconds: 200);

/// A failure whose message is shown to the user as is.
class JobFailure implements Exception {
  const JobFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The start of a model's [reply] in quotes, on one line.
String quotedReply(String reply) {
  final text = reply.trim().replaceAll(RegExp(r'\s+'), ' ');
  return '"${text.length > 300 ? '${text.substring(0, 300)}…' : text}"';
}

/// The failure for a model [reply] that has no subtitles in it, quoting its
/// start. [where] names the part of the job it came from, when set.
JobFailure noSubtitlesIn(String reply, {String? where}) {
  final prefix = where == null ? '' : '$where: ';
  return JobFailure(
    '${prefix}the model replied without subtitles: ${quotedReply(reply)}',
  );
}

/// Runs a task that reports how far it has got as a fraction and a line of
/// text, and keeps its [result].
class TaskJob<T> extends Job {
  TaskJob(this._task);

  final Future<T> Function(void Function(double fraction, String text) report)
  _task;

  late final T result;

  /// What the task threw, if it failed.
  (Object, StackTrace)? failure;

  @override
  Future<void> perform() async {
    try {
      result = await _task(
        (fraction, text) => setStatus(text, progress: fraction),
      );
    } catch (e, trace) {
      failure = (e, trace);
      rethrow;
    }
  }
}

/// A cancellable unit of API work with a status line and streamed output.
abstract class Job extends ChangeNotifier {
  Job({http.Client Function()? clientFactory})
    : clientFactory = clientFactory ?? http.Client.new;

  final http.Client Function() clientFactory;

  JobState state = JobState.running;
  String status = '';

  /// How far along what [status] names is, from 0 to 1, or null when it is
  /// not known.
  double? progress;

  /// How many of the job's parts are done, or null when it has no parts.
  ({int done, int total})? partCount;
  String? error;

  /// The model text streamed so far in the current phase.
  final output = StringBuffer();

  /// The heading of the latest summary of the model's thinking, while it
  /// thinks before writing, else null.
  String? thought;

  /// Tokens used by the model calls that have ended.
  int tokens = 0;

  /// When [run] started, or null before it.
  DateTime? startedAt;

  /// How long [run] took, once it has ended.
  Duration? took;

  /// Stops work that is not an HTTP request when the job is cancelled.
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

  /// Shows [value] as the status, with [progress] when it is known.
  void setStatus(String value, {double? progress}) {
    status = value;
    this.progress = progress;
    thought = null;
    notifyListeners();
  }

  /// Sets how many of [total] parts are done, shown with the next status. A
  /// single part counts as none.
  void setParts(int done, int total) =>
      partCount = total > 1 ? (done: done, total: total) : null;

  /// Shows [heading] as what the model is thinking about.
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

  /// Adds [chunk] to [output], with [progress] when it is known. Listeners
  /// hear of new output at most every [_outputEvery], so a fast stream does
  /// not rebuild them on every chunk.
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
