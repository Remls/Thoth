import 'dart:io';

import 'package:path/path.dart' as p;

import '../jobs/job.dart';
import '../library/library.dart';
import '../library/notes.dart';
import '../library/recording_meta.dart';
import '../media/media_tools.dart';
import '../ui/progress_text.dart';
import '../voice_over/carried_voice_overs.dart';
import 'combine.dart';
import 'rechunk.dart';
import 'trim.dart';

/// What trimming [recording] to [range] will do, a statement per entry.
List<String> describeTrim(
  Recording recording,
  TrimRange range, {
  required SplitCarry carry,
  bool trashOriginal = false,
  required String Function(String code) languageName,
}) {
  final (:start, :length) = range.clip;
  final carried = carriedPhrase(
    carry,
    notes: notesBetween(carry.notes, start, start + length).length,
    languageName: languageName,
  );
  return [
    'Saves ${formatTime(range.end - range.start)} of "${recording.name}" as a '
        'new recording in the same folder.',
    if (carried != null)
      '${carried.text} ${carried.plural ? 'are' : 'is'} cut to match.',
    if (carry.context.isNotEmpty)
      'It keeps the context you wrote for the recording.',
    if (carry.summaries > 0)
      'The summary is not carried over. Generate a new one afterwards.',
    trashOriginal
        ? 'The original moves to the trash. You can restore it from there.'
        : 'The original stays as it is.',
  ];
}

/// Saves [range] of [recording] as a new recording named [outputStem].
class TrimJob extends Job {
  TrimJob({
    required this.library,
    required this.recording,
    required this.range,
    required this.outputStem,
    required this.media,
  }) {
    onCancel = () {
      media.cancel();
      _voiceOvers?.stop();
    };
  }

  final Library library;
  final Recording recording;
  final TrimRange range;
  final String outputStem;
  final MediaTools media;

  CarriedVoiceOvers? _voiceOvers;

  File? result;

  @override
  Future<void> perform() async {
    final file = recording.file;
    final folder = file.parent;
    final String stem;
    try {
      stem = library.checkName(outputStem);
    } on LibraryException catch (e) {
      throw JobFailure(e.message);
    }
    if (library.stemTaken(folder, stem)) {
      throw const JobFailure('a recording with that name already exists here');
    }
    final part = CombinePart.load(library, file, range.total / 1000);
    final carry = SplitCarry.of([part]);
    final ext = trimmedExtension(file, picture: recording.isVideo);
    final out = File(p.join(folder.path, '.$stem.trim.tmp$ext'));
    final pictures = Directory(p.join(folder.path, '.$stem.trim.notes.tmp'));
    final voiceOvers = _voiceOvers = CarriedVoiceOvers(
      library: library,
      media: media,
      folder: Directory(p.join(folder.path, '.$stem.trim.voices.tmp')),
    );
    try {
      stageNoteImages(library, file, part.notes, pictures);
      setStatus('Trimming');
      await media.trim(
        file,
        out,
        clip: range.clip,
        picture: recording.isVideo,
        onProgress: (done) => setStatus(
          'Trimming',
          done: clockOf(done * range.clip.length, range.clip.length),
          progress: done,
        ),
        onRetry: () => setStatus('Trimming', progress: 0),
      );
      final (:start, :length) = range.clip;
      if (carry.voiceOvers.isNotEmpty) {
        setStatus('Cutting the voice-overs');
        await voiceOvers.join([part], carry.voiceOvers);
        await voiceOvers.cut(0, start: start, end: start + length);
      }
      final trimmed = out.renameSync(p.join(folder.path, '$stem$ext'));
      writeCarried(
        library,
        trimmed,
        carry,
        start: start,
        end: start + length,
        pictures: pictures,
        cut: (cues) => trimCues(cues, range),
      );
      voiceOvers.place(0, trimmed);
      markImported(
        library,
        trimmed,
        at: importedAtOf(library, file),
        source: sharedSource(library, [file]),
      );
      result = trimmed;
    } finally {
      if (out.existsSync()) out.deleteSync();
      if (pictures.existsSync()) pictures.deleteSync(recursive: true);
      voiceOvers.delete();
    }
  }
}
