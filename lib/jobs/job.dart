import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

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
  final prefix = where == null ? '' : '$where: ';
  return JobFailure(
    '${prefix}the model replied without subtitles: ${quotedReply(reply)}',
  );
}

/// A task that reports a fraction and a line of text, and keeps its [result].
class TaskJob<T> extends Job {
  TaskJob(this._task);

  final Future<T> Function(void Function(double fraction, String text) report)
  _task;

  late final T result;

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

abstract class Job extends ChangeNotifier {
  Job({http.Client Function()? clientFactory})
    : clientFactory = clientFactory ?? http.Client.new;

  final http.Client Function() clientFactory;

  JobState state = JobState.running;
  String status = '';

  /// From 0 to 1, or null when it is not known.
  double? progress;

  /// Null when the job has no parts.
  ({int done, int total})? partCount;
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

  void setStatus(String value, {double? progress}) {
    status = value;
    this.progress = progress;
    thought = null;
    notifyListeners();
  }

  /// A single part counts as none.
  void setParts(int done, int total) =>
      partCount = total > 1 ? (done: done, total: total) : null;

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
