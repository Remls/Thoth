import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../editing/combine.dart';
import '../jobs/job.dart';
import '../library/library.dart';
import '../media/media_tools.dart';
import 'speech.dart';
import 'voice_over.dart';

/// The voice-overs of recordings joined end to end, and the parts cut from
/// them for new recordings. Its files are in [folder] until [delete].
class CarriedVoiceOvers {
  CarriedVoiceOvers({
    required this.library,
    required this.media,
    required this.folder,
  });

  final Library library;
  final MediaTools media;
  final Directory folder;

  final _joined = <String, _Joined>{};
  final _cuts = <(String, int), _Joined>{};
  bool _stopped = false;

  /// Stops the join or cut being made.
  void stop() => _stopped = true;

  File _file(String name) => File(p.join(folder.path, name));

  /// Joins the voice-overs of [parts] in each of [langs].
  Future<void> join(List<CombinePart> parts, List<String> langs) async {
    if (langs.isEmpty) return;
    folder.createSync(recursive: true);
    final offsets = partOffsets(parts);
    for (final lang in langs) {
      final whole = _file('$lang.pcm');
      final piece = _file('$lang.piece.pcm');
      final passages = <SpokenPassage>[];
      var known = true;
      String? model;
      for (final (i, part) in parts.indexed) {
        await media.decodeSpeech(library.voiceOverFile(part.file, lang), piece);
        await _copy(
          piece,
          whole,
          from: 0,
          length: _bytes(offsets[i] + part.duration) - _bytes(offsets[i]),
        );
        piece.deleteSync();
        final spoken = readVoiceOver(library, part.file, lang);
        model ??= voiceOverModel(library, part.file, lang);
        if (spoken == null) known = false;
        passages.addAll([
          for (final s in spoken ?? const <SpokenPassage>[])
            s.moved(offsets[i]),
        ]);
      }
      _joined[lang] = (
        file: whole,
        passages: known ? passages : null,
        model: model,
      );
    }
  }

  /// Makes the voice-overs of the recording numbered [index], which has the
  /// stretch from [start] to [end] seconds. A null [end] runs to the end.
  Future<void> cut(int index, {double start = 0, double? end}) async {
    for (final MapEntry(key: lang, value: whole) in _joined.entries) {
      final from = _bytes(start);
      final all = whole.file.lengthSync();
      final to = end == null ? all : math.min(_bytes(end), all);
      final piece = _file('$lang.$index.pcm');
      await _copy(whole.file, piece, from: from, length: to - from);
      final encoded = _file('$lang.$index.m4a');
      await media.encodeSpeech(piece, encoded);
      piece.deleteSync();
      final length = (to - from) / 2 / speechRate;
      _cuts[(lang, index)] = (
        file: encoded,
        passages: whole.passages == null
            ? null
            : [
                for (final s in whole.passages!)
                  s.moved(-start, within: length),
              ],
        model: whole.model,
      );
    }
  }

  /// Gives [recording] the voice-overs made for [index]. Its translations
  /// and voices are already written. A voice-over whose translation has no
  /// lines is left out.
  void place(int index, File recording) {
    for (final MapEntry(key: (lang, i), value: cut) in _cuts.entries) {
      if (i != index ||
          !library.translationFile(recording, lang).existsSync()) {
        continue;
      }
      cut.file.renameSync(library.voiceOverFile(recording, lang).path);
      final heard = cut.passages;
      if (heard == null) continue;
      writeVoiceOverInfo(
        library,
        recording,
        lang,
        model: cut.model,
        passages: spokenIn(
          voiceOverPassages(
            library,
            recording,
            lang,
            breaks: [for (final s in heard) s.start],
          ),
          heard,
        ),
      );
    }
  }

  void delete() {
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  }

  static int _bytes(double seconds) => (seconds * speechRate).round() * 2;

  /// Adds [length] bytes from [from] in [input] to the end of [output]. What
  /// [input] is short of is silence.
  Future<void> _copy(
    File input,
    File output, {
    required int from,
    required int length,
  }) async {
    final source = await input.open();
    final target = await output.open(mode: FileMode.append);
    try {
      await source.setPosition(from);
      final full = await target.length() + length;
      final buffer = Uint8List(1 << 20);
      var left = length;
      while (left > 0) {
        if (_stopped) throw const JobFailure('cancelled');
        final read = await source.readInto(
          buffer,
          0,
          math.min(left, buffer.length),
        );
        if (read <= 0) break;
        await target.writeFrom(buffer, 0, read);
        left -= read;
      }
      if (await target.length() < full) await target.truncate(full);
    } finally {
      await source.close();
      await target.close();
    }
  }
}

/// Speech in [file], what it says when that is known, and the model that
/// spoke it.
typedef _Joined = ({File file, List<SpokenPassage>? passages, String? model});

/// How [passages], cut from a recording that says [heard], are spoken. Both
/// are timed from the start of the cut. A passage that lost lines or sound
/// is marked as cut, and one with no sound left is out.
List<SpokenPassage> spokenIn(
  List<Passage> passages,
  List<SpokenPassage> heard,
) {
  final left = [...heard];
  final out = <SpokenPassage>[];
  for (final passage in passages) {
    final i = left.lastIndexWhere(
      (s) =>
          s.start <= passage.start + 0.01 &&
          s.voice == passage.voice &&
          s.text.contains(passage.text),
    );
    if (i < 0) continue;
    final s = left.removeAt(i);
    if (s.length <= 0) continue;
    out.add(
      SpokenPassage(
        start: passage.start,
        at: s.at,
        length: s.length,
        speed: s.speed,
        voice: s.voice,
        text: passage.text,
        cut: s.cut || s.text != passage.text,
      ),
    );
  }
  return out;
}
