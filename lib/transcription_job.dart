import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'gemini.dart';
import 'job.dart';
import 'languages.dart';
import 'library.dart';
import 'recording_meta.dart';
import 'media_tools.dart';
import 'progress_text.dart';
import 'prompts.dart';
import 'rechunk.dart';
import 'ruby.dart';
import 'srt.dart';
import 'temporary_files.dart';
import 'writing_progress.dart';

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

/// The file to upload for [recording]: the recording itself when Gemini
/// takes its format and its bitrate is at most [uploadAsIsBitrate], else
/// its sound prepared by [media], with the silences found while preparing
/// it. The prepared sound is kept in [recording]'s sidecar folder and used
/// again while the recording is unchanged.
Future<({File file, List<Silence>? silences})> _uploadAudio(
  Job job,
  _Status status,
  Library library,
  File recording,
  MediaTools? media,
) async {
  final takenAsIs = _mimeTypes.containsKey(
    p.extension(recording.path).toLowerCase(),
  );
  if (media == null) {
    if (takenAsIs) return (file: recording, silences: null);
    throw const JobFailure('this file needs audio extraction');
  }
  final prepared = library.sidecarFile(recording, Sidecar.transcriptionAudio);
  final info = library.sidecarFile(recording, Sidecar.transcriptionAudioInfo);
  if (_keptSilences(info, prepared, recording) case final silences?) {
    return (file: prepared, silences: silences);
  }
  if (takenAsIs) {
    final bitrate = await media.bitrate(recording);
    if (bitrate != null && bitrate <= uploadAsIsBitrate) {
      return (file: recording, silences: null);
    }
  }
  job.resetOutput();
  status('Preparing the audio');
  if ((await media.streams(recording))?.audio == null) {
    throw const JobFailure('this recording has no sound to transcribe');
  }
  final total = await media.duration(recording);
  final throttle = Throttle();
  prepared.parent.createSync(recursive: true);
  final partial = File(
    p.join(prepared.parent.path, '.partial-${p.basename(prepared.path)}'),
  );
  job.onCancel = media.cancel;
  final List<Silence> silences;
  try {
    silences = await media.prepareForTranscription(
      recording,
      partial,
      onTime: total == null || total <= 0
          ? null
          : (seconds) {
              if (!throttle.ready) return;
              final at = seconds.clamp(0.0, total);
              status(
                'Preparing the audio '
                '(${formatClock(at)} of ${formatClock(total)})',
                progress: at / total,
              );
            },
    );
    partial.renameSync(prepared.path);
  } finally {
    job.onCancel = null;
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

/// The part starts for [audio], from its length and its [silences], found
/// here when not given, and that length when it is known.
Future<({List<double> starts, double? total})> _partStarts(
  Job job,
  _Status status,
  File audio,
  MediaTools? media,
  List<Silence>? silences,
) async {
  if (media == null) return (starts: const [0.0], total: null);
  final total = await media.duration(audio);
  if (total == null || total <= chunkMaxMinutes * 60) {
    return (starts: const [0.0], total: total);
  }
  if (silences != null) {
    return (starts: planParts(total, silences), total: total);
  }
  status('Finding pauses to cut at');
  job.onCancel = media.cancel;
  try {
    return (
      starts: planParts(total, await media.silences(audio)),
      total: total,
    );
  } finally {
    job.onCancel = null;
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
    error is GeminiException &&
        (error.statusCode == 429 || (error.statusCode ?? 0) >= 500);

/// Shows a status line, with how far along the job is when known.
typedef _Status = void Function(String text, {double? progress});

/// [text] after [labels], each followed by a colon, with its first letter
/// lowered when there are labels.
String _labelled(List<String> labels, String text) => labels.isEmpty
    ? text
    : '${labels.join(': ')}: ${text[0].toLowerCase()}${text.substring(1)}';

/// Runs [attempt], trying again after each of [delays] when it fails in a
/// way that may pass, unless [job] is cancelled. [status] reports the wait.
Future<T> _withRetries<T>(
  Job job,
  List<Duration> delays,
  void Function(String) status,
  Future<T> Function() attempt,
) async {
  for (var i = 0; ; i++) {
    try {
      return await attempt();
    } on Object catch (e) {
      if (i >= delays.length || job.isCancelled || !_passing(e)) rethrow;
      status('Trying again in ${delays[i].inSeconds} s');
      await Future<void>.delayed(delays[i]);
      if (job.isCancelled) rethrow;
    }
  }
}

/// Transcribes [recording] within [job]: upload, streamed generation, then
/// the transcript, plain text and language sidecars. Long audio is cut into
/// parts that are uploaded and transcribed one after another, each saved
/// as it finishes so a failed run can carry on later. A part that fails
/// in a way that may pass is tried again after each of [retryDelays].
/// [where] names the recording within a larger job, ahead of each status.
/// The parts are counted on [job] only without it.
Future<void> transcribeRecording(
  Job job, {
  required Library library,
  required File recording,
  required Language language,
  required String apiKey,
  required String model,
  MediaTools? media,
  String? where,
  Duration pollInterval = const Duration(seconds: 2),
  List<Duration> retryDelays = const [
    Duration(seconds: 3),
    Duration(seconds: 10),
  ],
}) async {
  final dir = library.sidecarDir(recording);
  File? piece;
  final gemini = GeminiClient(apiKey: apiKey, client: job.openClient());
  _Status labelled(String? part) =>
      (text, {progress}) =>
          job.setStatus(_labelled([?where, ?part], text), progress: progress);
  try {
    final upload = await _uploadAudio(
      job,
      labelled(null),
      library,
      recording,
      media,
    );
    final audio = upload.file;
    final ext = p.extension(audio.path).toLowerCase();
    final mimeType = _mimeTypes[ext]!;
    final (:starts, :total) = await _partStarts(
      job,
      labelled(null),
      audio,
      media,
      upload.silences,
    );
    String background(String prompt) => withBackground(
      prompt,
      title: p.basenameWithoutExtension(recording.path),
      note: library.contextOf(recording),
    );
    final prompt = buildTranscriptionPrompt(language);
    final saved = starts.length > 1
        ? _SavedParts(
            File(p.join(dir.path, transcriptPartsFile)),
            recording,
            language.code,
            starts,
          )
        : null;
    final parts = <String>[];
    for (final part in saved?.load() ?? const <String>[]) {
      parts.add(labelledPart(part, parts));
    }
    for (var i = parts.length; i < starts.length; i++) {
      if (where == null) job.setParts(i, starts.length);
      var file = audio;
      if (starts.length > 1) {
        dir.createSync(recursive: true);
        piece = File(p.join(dir.path, '.upload.part.tmp$ext'));
        job.onCancel = media!.cancel;
        try {
          await media.split(
            audio,
            piece,
            start: starts[i],
            length: i + 1 < starts.length ? starts[i + 1] - starts[i] : null,
          );
        } finally {
          job.onCancel = null;
        }
        file = piece;
      }
      final part = starts.length == 1 ? null : (i + 1, starts.length);
      final status = labelled(
        part == null ? null : 'Part ${part.$1} of ${part.$2}',
      );
      parts.add(
        await _withRetries(
          job,
          retryDelays,
          status,
          () => _transcribePart(
            job,
            status,
            gemini,
            apiKey: apiKey,
            file: file,
            mimeType: mimeType,
            model: model,
            language: language,
            prompt: background(
              starts.length == 1
                  ? prompt
                  : forPart(
                      prompt,
                      part: i + 1,
                      parts: starts.length,
                      previous: i == 0
                          ? ''
                          : _lastLines(stripRuby(parts.last), 10),
                      speakers: speakerSamples([
                        for (final part in parts) stripRuby(part),
                      ]),
                    ),
            ),
            part: part,
            seconds: i + 1 < starts.length
                ? starts[i + 1] - starts[i]
                : (total ?? 0) - starts[i],
            pollInterval: pollInterval,
          ),
        ),
      );
      if (starts.length > 1) {
        parts.add(labelledPart(parts.removeLast(), parts));
      }
      saved?.save(parts);
    }

    final joined = joinSrtParts(parts, starts);
    final withReadings = starts.length > 1
        ? withoutLoneSpeaker(joined)
        : joined;
    final srt = stripRuby(withReadings);
    if (srt.isEmpty) throw const JobFailure('empty response from Gemini');
    dir.createSync(recursive: true);
    final furigana = library.sidecarFile(recording, Sidecar.furigana);
    if (hasRuby(withReadings)) {
      furigana.writeAsStringSync('$withReadings\n');
    } else if (furigana.existsSync()) {
      furigana.deleteSync();
    }
    library
        .sidecarFile(recording, Sidecar.transcriptSrt)
        .writeAsStringSync('$srt\n');
    library
        .sidecarFile(recording, Sidecar.transcriptTxt)
        .writeAsStringSync(srtToPlaintext(srt));
    updateMeta(library, recording, (m) => m.copyWith(lang: language.code));
    saved?.clear();
  } finally {
    if (piece != null && piece.existsSync()) piece.deleteSync();
    if (dir.existsSync() && dir.listSync().isEmpty) dir.deleteSync();
  }
}

/// Uploads [file], transcribes it with [prompt] and returns the cleaned SRT,
/// readings included. [part] is this part's number from 1 and the count,
/// when the audio is cut into parts. [seconds] is how long [file] is, or
/// not above zero when that is not known.
Future<String> _transcribePart(
  Job job,
  _Status report,
  GeminiClient gemini, {
  required String apiKey,
  required File file,
  required String mimeType,
  required String model,
  required Language language,
  required String prompt,
  required (int, int)? part,
  required double seconds,
  required Duration pollInterval,
}) async {
  GeminiFile? remote;
  try {
    final size = await file.length();
    report('Uploading ${formatBytesOf(0, size)}');
    job.resetOutput();
    final throttle = Throttle();
    remote = await gemini.upload(
      file,
      mimeType,
      onProgress: (fraction) {
        if (!throttle.ready) return;
        report(
          'Uploading ${formatBytesOf((fraction * size).round(), size)}',
          progress: fraction,
        );
      },
    );
    report('Waiting for Gemini to process the file');
    remote = await gemini.waitUntilActive(remote, interval: pollInterval);

    report('Writing with $model');
    final writing = WritingProgress.ofAudio(seconds);
    await for (final chunk in gemini.generateStream(
      model: model,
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
      throw noSubtitlesIn(
        reply,
        where: part == null ? null : 'Part ${part.$1} of ${part.$2}',
      );
    }
    return srt;
  } finally {
    if (remote != null) unawaited(_deleteRemote(job, apiKey, remote.name));
  }
}

Future<void> _deleteRemote(Job job, String apiKey, String name) async {
  final client = job.clientFactory();
  try {
    await GeminiClient(apiKey: apiKey, client: client).deleteFile(name);
  } catch (_) {
    // The Files API expires uploads on its own.
  } finally {
    client.close();
  }
}

class TranscriptionJob extends Job {
  TranscriptionJob({
    required this.library,
    required this.recording,
    required this.language,
    required this.apiKey,
    required this.model,
    this.media,
    super.clientFactory,
    this.pollInterval = const Duration(seconds: 2),
    this.retryDelays = const [Duration(seconds: 3), Duration(seconds: 10)],
  });

  final Library library;
  final Recording recording;
  final Language language;
  final String apiKey;
  final String model;
  final MediaTools? media;
  final Duration pollInterval;

  /// How long to wait before each new try of a part that failed in a way
  /// that may pass.
  final List<Duration> retryDelays;

  @override
  Future<void> perform() => transcribeRecording(
    this,
    library: library,
    recording: recording.file,
    language: language,
    apiKey: apiKey,
    model: model,
    media: media,
    pollInterval: pollInterval,
    retryDelays: retryDelays,
  );
}
