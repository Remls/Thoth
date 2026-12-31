import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../jobs/job.dart';
import '../library/library.dart';
import '../library/recording_meta.dart';
import '../media/media_tools.dart';
import '../subtitles/srt.dart';
import '../ui/progress_text.dart';
import 'detected_texts.dart';
import 'ignored_area.dart';
import 'text_finder.dart';
import 'text_scan.dart';

/// The longest video that is looked through in one go, in seconds.
const _longestWhole = 15 * 60;

/// About how long the parts of a longer video are, in seconds.
const _partLength = 10 * 60;

/// Detects the text shown in a video on the device, without reading it. A long
/// video is done in parts, each saved as it finishes so a failed run can carry
/// on.
class DetectTextJob extends Job {
  DetectTextJob({
    required this.library,
    required this.recording,
    required this.media,
    required this.finder,
  });

  final Library library;
  final File recording;
  final MediaTools media;
  final TextFinder finder;

  /// How many texts were detected. Those that look the same count once.
  int count = 0;

  @override
  Future<void> perform() async {
    final total = await media.duration(recording) ?? 0;
    final ignored = readMeta(library, recording).ignoredAreas;
    final parts = total > _longestWhole ? (total / _partLength).round() : 1;
    final length = total / parts;
    final oldParts = File(
      p.join(library.sidecarDir(recording).path, '.onscreen.parts.tmp.json'),
    );
    if (oldParts.existsSync()) oldParts.deleteSync();
    final texts = DetectingTexts(
      library,
      recording,
      parts: parts,
      ignored: [for (final area in ignored) area.toJson()],
    );
    for (var part = texts.start(); part < parts; part++) {
      setParts(part, parts);
      await texts.add(
        await _scan(
          part * length,
          length,
          ignored,
          placeOf('part', part + 1, parts),
        ),
      );
      _throwIfCancelled();
      texts.save(part + 1);
    }
    clearParts();
    texts.finish(total);
    count = texts.count;
  }

  Future<List<ScannedText>> _scan(
    double from,
    double length,
    List<IgnoredArea> ignored,
    String? part,
  ) async {
    void report(double seconds) => setStatus(
      'Detecting text',
      where: [part],
      done: length > 0 ? clockOf(seconds, length) : formatClock(seconds),
      progress: length > 0 ? min(1, seconds / length) : null,
    );

    final isPart = part != null;
    report(0);
    return scanWith(
      this,
      TextScan(media, finder),
      (scan) => scan.scan(
        recording,
        from: from,
        length: isPart ? length : null,
        isPart: isPart,
        ignored: ignored,
        onProgress: report,
        onTiming: () => setStatus('Working out when text shows', where: [part]),
        onCut: (cut, total) => setStatus(
          'Cutting out text',
          where: [part],
          done: countOf(cut, total),
          progress: cut / total,
        ),
      ),
    );
  }

  void _throwIfCancelled() {
    if (isCancelled) throw const JobFailure('cancelled');
  }
}

/// What [look] finds with [scan], in the order it shows. Cancelling [job] stops
/// it.
Future<List<ScannedText>> scanWith(
  Job job,
  TextScan scan,
  Future<List<ScannedText>> Function(TextScan scan) look,
) async {
  job.onCancel = scan.stop;
  try {
    if (job.isCancelled) throw const JobFailure('cancelled');
    return [...await look(scan)]..sort((a, b) => a.start.compareTo(b.start));
  } finally {
    job.onCancel = null;
  }
}
