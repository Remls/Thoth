import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'gemini.dart';
import 'job.dart';
import 'languages.dart';
import 'library.dart';
import 'media_tools.dart';
import 'prompts.dart';
import 'ruby.dart';
import 'srt.dart';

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
/// its sound written to [prepared] by [media].
Future<File> _uploadAudio(
  Job job,
  File recording,
  File prepared,
  MediaTools? media,
) async {
  final takenAsIs = _mimeTypes.containsKey(
    p.extension(recording.path).toLowerCase(),
  );
  if (media == null) {
    if (takenAsIs) return recording;
    throw const JobFailure('this file needs audio extraction');
  }
  if (takenAsIs) {
    final bitrate = await media.bitrate(recording);
    if (bitrate != null && bitrate <= uploadAsIsBitrate) return recording;
  }
  job.resetOutput();
  job.setStatus('Preparing the audio');
  prepared.parent.createSync(recursive: true);
  job.onCancel = media.cancel;
  try {
    await media.prepareForTranscription(recording, prepared);
  } finally {
    job.onCancel = null;
  }
  return prepared;
}

/// Transcribes [recording] within [job]: upload, streamed generation, then
/// the transcript, plain text and language sidecars.
Future<void> transcribeRecording(
  Job job, {
  required Library library,
  required File recording,
  required Language language,
  required String apiKey,
  required String model,
  MediaTools? media,
  Duration pollInterval = const Duration(seconds: 2),
}) async {
  final prepared = File(
    p.join(library.sidecarDir(recording).path, '.upload.tmp.opus'),
  );
  final gemini = GeminiClient(apiKey: apiKey, client: job.openClient());
  GeminiFile? remote;
  try {
    final audio = await _uploadAudio(job, recording, prepared, media);
    final mimeType = _mimeTypes[p.extension(audio.path).toLowerCase()]!;
    final megabytes = (await audio.length() / 1e6).toStringAsFixed(1);
    job.resetOutput();
    job.setStatus('Uploading $megabytes MB');
    var lastPercent = -1;
    remote = await gemini.upload(
      audio,
      mimeType,
      onProgress: (fraction) {
        final percent = (fraction * 100).floor();
        if (percent == lastPercent) return;
        lastPercent = percent;
        job.setStatus('Uploading $megabytes MB ($percent%)');
      },
    );
    job.setStatus('Waiting for Gemini to process the file');
    remote = await gemini.waitUntilActive(remote, interval: pollInterval);

    job.setStatus('Transcribing ${language.name} with $model');
    final chunks = gemini.generateStream(
      model: model,
      prompt: withBackground(
        buildTranscriptionPrompt(language),
        title: p.basenameWithoutExtension(recording.path),
        note: library.contextOf(recording),
      ),
      file: remote,
    );
    await for (final chunk in chunks) {
      job.appendOutput(chunk);
    }

    final withReadings = cleanModelSrt(job.output.toString());
    final srt = stripRuby(withReadings);
    if (srt.isEmpty) throw const JobFailure('empty response from Gemini');
    library.sidecarDir(recording).createSync(recursive: true);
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
    library
        .sidecarFile(recording, Sidecar.lang)
        .writeAsStringSync('${language.code}\n');
  } finally {
    if (prepared.existsSync()) prepared.deleteSync();
    final dir = prepared.parent;
    if (dir.existsSync() && dir.listSync().isEmpty) dir.deleteSync();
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
  });

  final Library library;
  final Recording recording;
  final Language language;
  final String apiKey;
  final String model;
  final MediaTools? media;
  final Duration pollInterval;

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
  );
}
