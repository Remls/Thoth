import 'dart:async';
import 'dart:io';

import '../jobs/job.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../library/recording_meta.dart';
import '../subtitles/ruby.dart';
import '../subtitles/srt.dart';
import '../ui/progress_text.dart';

/// Reports how much of a recording [total] seconds long has been prepared. A
/// null [total] is not known.
void Function(double seconds)? preparingAudio(
  double? total,
  StatusReport status,
) {
  if (total == null || total <= 0) return null;
  final throttle = Throttle();
  return (seconds) {
    if (!throttle.ready) return;
    final at = seconds.clamp(0.0, total);
    status(
      'Preparing the audio (${formatClock(at)} of ${formatClock(total)})',
      progress: at / total,
    );
  };
}

/// A status line, and how far along the job is when known.
typedef StatusReport = void Function(String text, {double? progress});

/// [text] after [labels], each followed by a colon.
String labelledStatus(List<String> labels, String text) => labels.isEmpty
    ? text
    : '${labels.join(': ')}: ${text[0].toLowerCase()}${text.substring(1)}';

abstract interface class Transcriber {
  /// Writes [recording]'s transcript, plain text and language. [where] names
  /// the recording within a larger job, ahead of each status.
  Future<void> transcribe(
    Job job, {
    required Library library,
    required File recording,
    required Language language,
    String? where,
  });
}

/// Saves [srt] as [recording]'s transcript, with its readings when it has them.
void writeTranscript(
  Library library,
  File recording,
  Language language,
  String srt,
) {
  library.sidecarDir(recording).createSync(recursive: true);
  final furigana = library.sidecarFile(recording, Sidecar.furigana);
  if (hasRuby(srt)) {
    furigana.writeAsStringSync('$srt\n');
  } else if (furigana.existsSync()) {
    furigana.deleteSync();
  }
  final plain = stripRuby(srt);
  library
      .sidecarFile(recording, Sidecar.transcriptSrt)
      .writeAsStringSync('$plain\n');
  library
      .sidecarFile(recording, Sidecar.transcriptTxt)
      .writeAsStringSync(srtToPlaintext(plain));
  updateMeta(library, recording, (m) => m.copyWith(lang: language.code));
}

class TranscriptionJob extends Job {
  TranscriptionJob({
    required this.library,
    required this.recording,
    required this.language,
    required this.transcriber,
    super.clientFactory,
  });

  final Library library;
  final Recording recording;
  final Language language;
  final Transcriber transcriber;

  @override
  Future<void> perform() => transcriber.transcribe(
    this,
    library: library,
    recording: recording.file,
    language: language,
  );
}
