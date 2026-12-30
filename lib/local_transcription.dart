import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'job.dart';
import 'languages.dart';
import 'library.dart';
import 'local_models.dart';
import 'media_tools.dart';
import 'progress_text.dart';
import 'spoken_words.dart';
import 'srt.dart';
import 'tiny_asr.dart';
import 'transcript_edits.dart';
import 'transcription_job.dart';

/// Transcribes on the device with [model], downloading it first when [store]
/// does not have it. Its transcripts have no speakers or readings.
class LocalTranscriber implements Transcriber {
  const LocalTranscriber(
    this.store,
    this.model, {
    required this.media,
    this.recognizer = TinyAsr.new,
  });

  final LocalModelStore store;
  final LocalModel model;
  final MediaTools media;

  /// Makes what recognizes the speech in one recording.
  final SpeechRecognizer Function() recognizer;

  @override
  Future<void> transcribe(
    Job job, {
    required Library library,
    required File recording,
    required Language language,
    String? where,
  }) async {
    void status(String text, {double? progress}) =>
        job.setStatus(labelledStatus([?where], text), progress: progress);
    final dir = library.sidecarDir(recording);
    final audio = File(p.join(dir.path, '.speech.tmp.pcm'));
    job.resetOutput();
    try {
      await _download(job, status);
      await _decode(job, status, recording, audio);
      final words = await _recognize(
        job,
        status,
        audio,
        language,
        library.contextOf(recording),
      );
      if (words.isEmpty) throw const JobFailure('no speech found');
      writeTranscript(
        library,
        recording,
        language,
        formatSrt(cuesOf(words, maxChars: language.splitAt ?? defaultLineChars))
            .trim(),
      );
    } finally {
      job.onCancel = null;
      if (audio.existsSync()) audio.deleteSync();
      if (dir.existsSync() && dir.listSync().isEmpty) dir.deleteSync();
    }
  }

  Future<void> _download(Job job, StatusReport status) async {
    if (store.has(model)) return;
    final ours = !store.isDownloading(model);
    final cancelled = Completer<bool>();
    void report() {
      final received = store.received(model);
      status(
        'Downloading the model (${formatBytesOf(received, model.bytes)})',
        progress: received / model.bytes,
      );
    }

    report();
    store.addListener(report);
    job.onCancel = () {
      if (ours) store.cancel(model);
      cancelled.complete(false);
    };
    try {
      final done = await Future.any([store.download(model), cancelled.future]);
      _stopIfCancelled(job);
      if (!done) throw const JobFailure('the model was not downloaded');
    } finally {
      store.removeListener(report);
    }
  }

  Future<void> _decode(
    Job job,
    StatusReport status,
    File recording,
    File audio,
  ) async {
    status('Preparing the audio');
    if ((await media.streams(recording))?.audio == null) {
      throw const JobFailure('this recording has no sound to transcribe');
    }
    final total = await media.duration(recording);
    _stopIfCancelled(job);
    final throttle = Throttle();
    audio.parent.createSync(recursive: true);
    job.onCancel = media.cancel;
    await media.decodeForRecognition(
      recording,
      audio,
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
    _stopIfCancelled(job);
  }

  Future<List<SpokenWord>> _recognize(
    Job job,
    StatusReport status,
    File audio,
    Language language,
    String context,
  ) async {
    final total = audio.lengthSync() / 2 / speechSampleRate;
    final words = <SpokenWord>[];
    final throttle = Throttle();
    final recognizer = this.recognizer();
    status('Transcribing on this device');
    job.onCancel = recognizer.stop;
    await recognizer.recognize(
      audio,
      model: store.fileOf(model),
      finder: store.fileOf(store.finder),
      language: language.code,
      context: context,
      onHeard: (heard, seconds) {
        if (heard.isNotEmpty) {
          final spaced = words.isNotEmpty && !heard.first.joined;
          words.addAll(heard);
          job.appendOutput('${spaced ? ' ' : ''}${textOf(heard)}');
        }
        if (!throttle.ready) return;
        final at = seconds.clamp(0.0, total);
        status(
          'Transcribing on this device '
          '(${formatClock(at)} of ${formatClock(total)})',
          progress: total == 0 ? null : at / total,
        );
      },
    );
    _stopIfCancelled(job);
    return words;
  }
}

void _stopIfCancelled(Job job) {
  if (job.isCancelled) throw const JobFailure('cancelled');
}
