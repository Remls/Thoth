import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../ai/ai_client.dart';
import '../ai/gemini.dart';
import '../ai/prompts.dart';
import '../ai/writing_progress.dart';
import '../editing/rechunk.dart';
import '../jobs/job.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../library/temporary_files.dart';
import '../media/media_tools.dart';
import '../subtitles/ruby.dart';
import '../subtitles/srt.dart';
import '../ui/progress_text.dart';
import 'transcription_job.dart';

/// Transcribes with a Gemini [model]: upload, then streamed generation. Long
/// audio is cut into parts that are uploaded and transcribed one after
/// another, each saved as it finishes so a failed run can carry on later.
/// The parts are counted on the job only when it is not part of a larger
/// one.
class GeminiTranscriber implements Transcriber {
  const GeminiTranscriber({
    required this.apiKey,
    required this.model,
    required this.media,
    this.pollInterval = const Duration(seconds: 2),
    this.retryDelays = const [Duration(seconds: 3), Duration(seconds: 10)],
  });

  final String apiKey;
  final String model;
  final MediaTools media;
  final Duration pollInterval;

  /// How long to wait before each new try of a part that failed in a way
  /// that may pass.
  final List<Duration> retryDelays;

  @override
  Future<void> transcribe(
    Job job, {
    required Library library,
    required File recording,
    required Language language,
    String? where,
  }) async => _GeminiRun(
    this,
    job,
    library: library,
    recording: recording,
    language: language,
    where: where,
  ).run();
}

/// The audio formats Gemini takes as they are.
const _mimeTypes = {
  '.mp3': 'audio/mpeg',
  '.m4a': 'audio/mp4',
  '.m4b': 'audio/mp4',
  '.ogg': 'audio/ogg',
  '.opus': 'audio/ogg',
  '.wav': 'audio/wav',
  '.flac': 'audio/flac',
  '.aac': 'audio/aac',
};

/// The highest bitrate, in bits per second, that is uploaded as it is.
const uploadAsIsBitrate = 32000;

/// The start of each part, in seconds, that [total] seconds of audio is
/// transcribed in. Audio up to [chunkMaxMinutes] long is one part. Longer
/// audio is cut about every [chunkTargetMinutes], each cut moved to the
/// middle of the longest of [silences] within a minute of it.
List<double> planParts(double total, List<Silence> silences) {
  const target = chunkTargetMinutes * 60.0;
  const max = chunkMaxMinutes * 60.0;
  if (total <= max) return const [0];
  final count = planChunkCount(total, target, max);
  return [0, for (var i = 1; i < count; i++) _cutNear(i * target, silences)];
}

double _cutNear(double mark, List<Silence> silences) {
  Silence? best;
  for (final s in silences) {
    if (((s.start + s.end) / 2 - mark).abs() > 60) continue;
    if (best == null || s.end - s.start > best.end - best.start) best = s;
  }
  return best == null ? mark : (best.start + best.end) / 2;
}

/// One transcription of [recording] by [transcriber], within [job].
class _GeminiRun {
  _GeminiRun(
    this.transcriber,
    this.job, {
    required this.library,
    required this.recording,
    required this.language,
    required this.where,
  }) : gemini = GeminiClient(
         apiKey: transcriber.apiKey,
         client: job.openClient(),
       );

  final GeminiTranscriber transcriber;
  final Job job;
  final Library library;
  final File recording;
  final Language language;
  final String? where;
  final GeminiClient gemini;

  MediaTools get media => transcriber.media;

  late final dir = library.sidecarDir(recording);

  /// Shows [text] as the job's status, after [part] when given.
  void _status(String text, {double? progress, String? part}) =>
      job.setStatus(labelledStatus([?where, ?part], text), progress: progress);

  Future<void> run() async {
    try {
      final (file: audio, :silences) = await _audioToUpload();
      final (:starts, :total) = await _planParts(audio, silences);
      final saved = _SavedParts(
        File(p.join(dir.path, transcriptPartsFile)),
        recording,
        language.code,
        starts,
      );
      final String srt;
      if (starts.length > 1) {
        srt = await _transcribeParts(audio, starts, total!, saved);
      } else {
        if (where == null) job.setParts(0, 1);
        srt = joinSrtParts([
          await _transcribe(
            audio,
            prompt: buildTranscriptionPrompt(language),
            seconds: total ?? 0,
          ),
        ], starts);
      }
      if (srt.isEmpty) throw const JobFailure('empty response from Gemini');
      writeTranscript(library, recording, language, srt);
      if (starts.length > 1) saved.clear();
    } finally {
      if (dir.existsSync() && dir.listSync().isEmpty) dir.deleteSync();
    }
  }

  /// Runs [work] on [media], stopping it when the job is cancelled.
  Future<T> _stoppable<T>(Future<T> Function() work) async {
    job.onCancel = media.cancel;
    try {
      return await work();
    } finally {
      job.onCancel = null;
    }
  }

  /// The file to upload: the recording itself when Gemini takes its format
  /// and its bitrate is at most [uploadAsIsBitrate], else its sound prepared
  /// by [media], with the silences found while preparing it. The prepared
  /// sound is kept in the sidecar folder and used again while the recording
  /// is unchanged.
  Future<({File file, List<Silence>? silences})> _audioToUpload() async {
    final prepared = library.sidecarFile(recording, Sidecar.transcriptionAudio);
    final info = library.sidecarFile(recording, Sidecar.transcriptionAudioInfo);
    if (_keptSilences(info, prepared, recording) case final silences?) {
      return (file: prepared, silences: silences);
    }
    if (_mimeTypes.containsKey(_extension(recording))) {
      final bitrate = await media.bitrate(recording);
      if (bitrate != null && bitrate <= uploadAsIsBitrate) {
        return (file: recording, silences: null);
      }
    }
    job.resetOutput();
    _status('Preparing the audio');
    if ((await media.streams(recording))?.audio == null) {
      throw const JobFailure('this recording has no sound to transcribe');
    }
    final total = await media.duration(recording);
    prepared.parent.createSync(recursive: true);
    final partial = File(
      p.join(prepared.parent.path, '.partial-${p.basename(prepared.path)}'),
    );
    final List<Silence> silences;
    try {
      silences = await _stoppable(
        () => media.prepareForTranscription(
          recording,
          partial,
          onTime: preparingAudio(total, _status),
        ),
      );
      partial.renameSync(prepared.path);
    } finally {
      if (partial.existsSync()) partial.deleteSync();
    }
    info.writeAsStringSync(
      jsonEncode({
        'source': _sourceStamp(recording),
        'silences': [
          for (final s in silences) [s.start, s.end],
        ],
      }),
    );
    return (file: prepared, silences: silences);
  }

  /// The part starts for [audio], from its length and its [silences], found
  /// here when not given, and that length. The length is null only when it
  /// is not known, and then there is one part.
  Future<({List<double> starts, double? total})> _planParts(
    File audio,
    List<Silence>? silences,
  ) async {
    final total = await media.duration(audio);
    if (total == null || total <= chunkMaxMinutes * 60) {
      return (starts: const [0.0], total: total);
    }
    if (silences == null) _status('Finding pauses to cut at');
    final pauses =
        silences ??
        await _stoppable<List<Silence>>(() => media.silences(audio));
    return (starts: planParts(total, pauses), total: total);
  }

  /// Transcribes [audio], [total] seconds long, in the parts that begin at
  /// [starts], carrying on after the ones in [saved].
  Future<String> _transcribeParts(
    File audio,
    List<double> starts,
    double total,
    _SavedParts saved,
  ) async {
    final prompt = buildTranscriptionPrompt(language);
    final parts = <String>[];
    for (final part in saved.load()) {
      parts.add(labelledPart(part, parts));
    }
    final piece = File(
      p.join(dir.path, '.upload.part.tmp${_extension(audio)}'),
    );
    dir.createSync(recursive: true);
    try {
      for (var i = parts.length; i < starts.length; i++) {
        if (where == null) job.setParts(i, starts.length);
        final length = i + 1 < starts.length ? starts[i + 1] - starts[i] : null;
        await _stoppable(
          () => media.split(audio, piece, start: starts[i], length: length),
        );
        final plain = [for (final part in parts) stripRuby(part)];
        final part = await _transcribe(
          piece,
          prompt: forPart(
            prompt,
            part: i + 1,
            parts: starts.length,
            previous: plain.isEmpty ? '' : _lastLines(plain.last, 10),
            speakers: speakerSamples(plain),
          ),
          seconds: length ?? total - starts[i],
          part: 'Part ${i + 1} of ${starts.length}',
        );
        parts.add(labelledPart(part, parts));
        saved.save(parts);
      }
    } finally {
      if (piece.existsSync()) piece.deleteSync();
    }
    return withoutLoneSpeaker(joinSrtParts(parts, starts));
  }

  /// The cleaned SRT of [file], readings included, written with [prompt].
  /// [seconds] is how long [file] is, or 0 when that is not known. [part]
  /// names the part of the recording it is, if any. Tries again after each
  /// of the transcriber's delays when it fails in a way that may pass.
  Future<String> _transcribe(
    File file, {
    required String prompt,
    required double seconds,
    String? part,
  }) async {
    final full = withBackground(
      prompt,
      title: p.basenameWithoutExtension(recording.path),
      note: library.contextOf(recording),
    );
    for (final delay in transcriber.retryDelays) {
      try {
        return await _tryTranscribe(file, full, seconds, part);
      } on Object catch (e) {
        if (job.isCancelled || !_passing(e)) rethrow;
        _status('Trying again in ${delay.inSeconds} s', part: part);
        await Future<void>.delayed(delay);
        if (job.isCancelled) rethrow;
      }
    }
    return _tryTranscribe(file, full, seconds, part);
  }

  Future<String> _tryTranscribe(
    File file,
    String prompt,
    double seconds,
    String? part,
  ) async {
    GeminiFile? remote;
    try {
      final size = await file.length();
      _status('Uploading ${formatBytesOf(0, size)}', part: part);
      job.resetOutput();
      final throttle = Throttle();
      remote = await gemini.upload(
        file,
        _mimeTypes[_extension(file)]!,
        onProgress: (fraction) {
          if (!throttle.ready) return;
          _status(
            'Uploading ${formatBytesOf((fraction * size).round(), size)}',
            progress: fraction,
            part: part,
          );
        },
      );
      _status('Waiting for Gemini to process the file', part: part);
      remote = await gemini.waitUntilActive(
        remote,
        interval: transcriber.pollInterval,
      );

      _status('Writing with ${transcriber.model}', part: part);
      final writing = WritingProgress.ofAudio(seconds);
      await for (final chunk in gemini.generateStream(
        model: transcriber.model,
        prompt: prompt,
        file: remote,
        onThought: job.setThought,
        onTokens: job.addTokens,
      )) {
        job.appendOutput(chunk, progress: writing.add(chunk));
      }
      final reply = job.output.toString();
      final srt = cleanModelSrt(reply);
      if (srt.isNotEmpty && parseSrt(srt).isEmpty) {
        throw noSubtitlesIn(reply, where: part);
      }
      return srt;
    } finally {
      if (remote != null) unawaited(_deleteRemote(remote.name));
    }
  }

  /// Deletes an uploaded file with a client of its own, since the job closes
  /// its clients when it ends.
  Future<void> _deleteRemote(String name) async {
    final client = job.clientFactory();
    try {
      await GeminiClient(
        apiKey: transcriber.apiKey,
        client: client,
      ).deleteFile(name);
    } catch (_) {
      // The Files API expires uploads on its own.
    } finally {
      client.close();
    }
  }
}

String _extension(File file) => p.extension(file.path).toLowerCase();

/// [recording]'s size and modified time.
String _sourceStamp(File recording) {
  final stat = recording.statSync();
  return '${stat.size} ${stat.modified.millisecondsSinceEpoch}';
}

/// The silences saved in [info] when [prepared] was made from [recording]
/// as it is now, or null.
List<Silence>? _keptSilences(File info, File prepared, File recording) {
  if (!info.existsSync() || !prepared.existsSync()) return null;
  try {
    final kept = jsonDecode(info.readAsStringSync()) as Map;
    if (kept['source'] != _sourceStamp(recording)) return null;
    return [
      for (final s in (kept['silences'] as List).cast<List>())
        (start: (s[0] as num).toDouble(), end: (s[1] as num).toDouble()),
    ];
  } on Object {
    return null;
  }
}

/// The last [count] text lines of [srt].
String _lastLines(String srt, int count) {
  final lines = srtToPlaintext(srt).trim().split('\n');
  return lines.skip(lines.length > count ? lines.length - count : 0).join('\n');
}

/// The finished parts of [recording]'s transcription in [language], saved
/// in [file] so a run that fails partway can carry on from the first part
/// still to do. They only count for the same recording cut at the same
/// [starts].
class _SavedParts {
  _SavedParts(this.file, this.recording, this.language, this.starts);

  final File file;
  final File recording;
  final String language;
  final List<double> starts;

  String get _source => _sourceStamp(recording);

  List<String> load() {
    if (!file.existsSync()) return [];
    try {
      final saved = jsonDecode(file.readAsStringSync()) as Map;
      final cuts = (saved['starts'] as List).cast<num>();
      final same =
          saved['source'] == _source &&
          saved['language'] == language &&
          cuts.length == starts.length &&
          [
            for (var i = 0; i < cuts.length; i++)
              (cuts[i] - starts[i]).abs() < 0.01,
          ].every((match) => match);
      return same ? (saved['parts'] as List).cast<String>() : [];
    } on Object {
      return [];
    }
  }

  void save(List<String> parts) => file.writeAsStringSync(
    jsonEncode({
      'source': _source,
      'language': language,
      'starts': starts,
      'parts': parts,
    }),
  );

  void clear() {
    if (file.existsSync()) file.deleteSync();
  }
}

/// Whether [error] is worth trying again: a dropped connection, the API
/// being busy, or a server error.
bool _passing(Object error) =>
    error is http.ClientException ||
    error is SocketException ||
    error is TimeoutException ||
    error is AiException &&
        (error.statusCode == 429 || (error.statusCode ?? 0) >= 500);
