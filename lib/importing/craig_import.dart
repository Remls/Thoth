import 'dart:io';
import 'dart:math';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../editing/combine.dart';
import '../jobs/job.dart';
import '../library/library.dart';
import '../library/recording_meta.dart';
import '../media/media_tools.dart';
import '../subtitles/srt.dart';
import 'craig.dart';
import 'link_import.dart';

final _trackNumber = RegExp(r'^(\d+)-');

/// The extension of a recording imported from Craig.
const craigImportExt = '.opus';

/// Extracts the sound files at the top of the zip at [zip] into [into], in
/// order of the track number that starts their names. Other entries are
/// skipped.
List<File> extractCraigTracks(File zip, Directory into) {
  into.createSync(recursive: true);
  final input = InputFileStream(zip.path);
  final out = <File>[];
  try {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(input);
    } catch (_) {
      throw const JobFailure('The download from Craig is not a zip');
    }
    for (final entry in archive) {
      final name = entry.name;
      if (!entry.isFile || name.contains('/') || name.contains(r'\')) continue;
      if (!audioExts.contains(p.extension(name).toLowerCase())) continue;
      final file = File(p.join(into.path, name));
      final output = OutputFileStream(file.path);
      try {
        entry.writeContent(output);
      } finally {
        output.closeSync();
      }
      out.add(file);
    }
  } finally {
    input.closeSync();
  }
  int number(File f) =>
      int.tryParse(
        _trackNumber.firstMatch(p.basename(f.path))?.group(1) ?? '',
      ) ??
      0;
  return out..sort((a, b) => number(a).compareTo(number(b)));
}

/// Downloads the separate tracks of the Craig recording at [link] and mixes
/// them into `<outputStem>.opus` in [folder] as speech, with each track's
/// speech times.
class CraigImportJob extends LinkImportJob {
  CraigImportJob({
    required super.library,
    required this.link,
    required super.folder,
    required super.outputStem,
    required this.media,
    super.clientFactory,
    this.poll = const Duration(seconds: 5),
  }) {
    onCancel = media.cancel;
  }

  final CraigLink link;
  final MediaTools media;

  /// How often Craig is asked whether the tracks are ready.
  final Duration poll;

  @override
  Future<void> perform() async {
    final stem = checkedStem();

    final zip = File(p.join(folder.path, '.$stem.craig.tmp.zip'));
    final tracksDir = Directory(p.join(folder.path, '.$stem.craig.tmp'));
    final mixed = File(p.join(folder.path, '.$stem.craig.tmp$craigImportExt'));
    try {
      final CraigInfo info;
      setParts(0, 3);
      try {
        info = await fetchCraigTracks(
          CraigClient(openClient()),
          link,
          zip,
          poll: poll,
          cancelled: () => isCancelled,
          onStatus: (status, progress) => setStatus(status, progress: progress),
        );
      } on CraigException catch (e) {
        throw JobFailure(e.message);
      }

      setParts(1, 3);
      setStatus('Unpacking the tracks');
      final files = extractCraigTracks(zip, tracksDir);
      zip.deleteSync();
      if (files.isEmpty) {
        throw const JobFailure('The download from Craig has no tracks');
      }
      final lengths = [
        for (final f in files) await media.duration(f) ?? info.duration ?? 0,
      ];
      final longest = lengths.reduce(max);

      final status = files.length == 1
          ? 'Converting the track'
          : 'Mixing ${files.length} tracks';
      setParts(2, 3);
      setStatus(status, progress: 0);
      final silences = await media.mix(
        files,
        mixed,
        speech: true,
        onTime: (seconds) => setStatus(
          longest > 0
              ? '$status (${formatClock(min(seconds, longest))} of '
                    '${formatClock(longest)})'
              : status,
          progress: longest > 0 ? (seconds / longest).clamp(0, 1) : null,
        ),
      );

      final target = mixed.renameSync(
        p.join(folder.path, '$stem$craigImportExt'),
      );
      updateMeta(
        library,
        target,
        (m) => m.copyWith(
          importedAt: DateTime.now(),
          importedFrom: craigUrl(link),
          tracks: [
            for (final (i, f) in files.indexed)
              Track(
                name: p.basenameWithoutExtension(f.path),
                speech: speechAround(silences[i], lengths[i]),
              ),
          ],
        ),
      );
      result = target;
    } on CraigCancelled {
      throw const JobFailure('cancelled');
    } finally {
      for (final f in [zip, mixed]) {
        if (f.existsSync()) f.deleteSync();
      }
      if (tracksDir.existsSync()) tracksDir.deleteSync(recursive: true);
    }
  }
}
