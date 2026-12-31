import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../ai/ai_client.dart';
import '../ai/prompts.dart';
import '../ai/text_generator.dart';
import '../ai/text_jobs.dart';
import '../jobs/job.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../library/recording_meta.dart';
import '../media/media_tools.dart';
import '../subtitles/srt.dart';
import '../ui/progress_text.dart';
import 'found_text.dart';
import 'ignored_area.dart';
import 'read_texts.dart';
import 'screen_text.dart';
import 'text_finder.dart';
import 'text_scan.dart';

/// How many pictures one request has at most.
const _picturesAtOnce = 20;

/// The most pixels of a picture that is sent at the lower resolution.
const _smallPicture = 512 * 512;

/// How far before and after a frame its text is followed, in seconds.
const _aroundFrame = 25.0;

/// The longest video that is looked through in one go, in seconds.
const _longestWhole = 15 * 60;

/// About how long the parts of a longer video are, in seconds.
const _partLength = 10 * 60;

/// Finds the text shown in a video, reads it with a model and stores it in
/// place of what was found before. Text the user added stays. A long video is done in parts, each saved
/// as it finishes so a failed run can carry on. What the model read is kept, so
/// another run sends only what is new. With [at], finds only the text
/// in the picture at that second, or in [area] of it, and adds what is not
/// stored yet. New text is then
/// translated into the languages the recording is translated into.
class FindTextJob extends Job {
  FindTextJob({
    required this.library,
    required this.recording,
    required this.media,
    required this.finder,
    required this.generator,
    required this.translator,
    required this.languages,
    this.at,
    this.area,
    this.fromScratch = false,
    this.retryDelays = const [Duration(seconds: 3), Duration(seconds: 10)],
    super.clientFactory,
  });

  final Library library;
  final File recording;
  final MediaTools media;
  final TextFinder finder;

  /// Reads the text.
  final TextGenerator generator;

  /// Translates the text. Null leaves it untranslated.
  final TextGenerator? translator;
  final LanguageList languages;

  /// In seconds.
  final double? at;

  /// The part of the picture at second [at] that is read as one text.
  final ScreenBox? area;

  /// Whether what earlier runs read is deleted first.
  final bool fromScratch;

  /// The waits before trying a request again.
  final List<Duration> retryDelays;

  /// What was stored by this job.
  List<ScreenText> found = const [];

  @override
  Future<void> perform() async {
    final into = library.describe(recording).translatedInto;
    await _find();
    if (found.isNotEmpty) await _translate(into);
  }

  /// Translates the new text into each of [langs]. Text that fails stays
  /// untranslated.
  Future<void> _translate(List<String> langs) async {
    final translator = this.translator;
    if (translator == null) return;
    for (final (done, lang) in langs.indexed) {
      setParts(done, langs.length, of: 'language');
      setStatus(
        'Translating on-screen text into ${languages.resolve(lang).name}',
        where: [placeOf('language', done + 1, langs.length)],
      );
      try {
        await translateScreenTexts(
          this,
          library,
          recording,
          translator,
          languages,
          to: lang,
          missing: true,
        );
      } on Object {
        if (isCancelled) rethrow;
      }
    }
  }

  Future<void> _find() async {
    final total = await media.duration(recording) ?? 0;
    if (at case final at?) {
      setStatus('Looking for text');
      final scanned = await _scanWith(
        (scan) => scan.scanAt(
          recording,
          at,
          around: _aroundFrame,
          box: area,
          onProgress: (seconds, total) => setStatus(
            'Working out when text shows',
            done: clockOf(seconds, total),
            progress: seconds / total,
          ),
        ),
      );
      final texts = [
        for (final text in await _textsOf(scanned, ReadTexts(), null))
          if (total > text.start && total < text.end)
            text.copyWith(end: total)
          else
            text,
      ];
      final stored = readScreenTexts(library, recording);
      found = [
        for (final text in withoutStored(joinSameText(texts), stored))
          text.copyWith(added: true),
      ];
      if (found.isNotEmpty) {
        writeScreenTexts(library, recording, [...stored, ...found]);
      }
      return;
    }
    if (fromScratch) deleteReadings(library, recording);
    final ignored = readMeta(library, recording).ignoredAreas;
    final parts = total > _longestWhole ? (total / _partLength).round() : 1;
    final length = total / parts;
    final saved = _SavedTexts(library, recording, parts, ignored);
    final readings = SavedReadings(
      library,
      recording,
      model: generator.model,
      prompt: screenTextPrompt,
    );
    final (:done, :texts, known: before) = saved.load();
    final known = readings.load() ?? before;
    for (var part = done; part < parts; part++) {
      setParts(part, parts);
      final read = known.length;
      try {
        texts.addAll(
          await _textsIn(
            part * length,
            length,
            known: known,
            ignored: ignored,
            part: part + 1,
            parts: parts,
          ),
        );
      } finally {
        if (known.length > read) readings.save(known);
      }
      if (parts > 1) saved.save(part + 1, texts);
    }
    clearParts();
    final transcript = library.sidecarFile(recording, Sidecar.transcriptSrt);
    final added = [
      for (final text in readScreenTexts(library, recording))
        if (text.added) text,
    ];
    found = withoutStored(
      withoutSpeech(
        withoutLasting(joinSameText(texts), total),
        transcript.existsSync()
            ? parseSrt(transcript.readAsStringSync())
            : const [],
      ),
      added,
    );
    writeScreenTexts(library, recording, [...added, ...found]);
    saved.clear();
  }

  /// The text shown in [length] seconds from second [from], read by the model
  /// unless it is in [known], which gets what is new.
  /// They are the [part] of the video, from 1, out of [parts].
  Future<List<ScreenText>> _textsIn(
    double from,
    double length, {
    required ReadTexts known,
    required List<IgnoredArea> ignored,
    required int part,
    required int parts,
  }) async {
    final name = placeOf('part', part, parts);
    return _textsOf(await _scan(from, length, ignored, name), known, name);
  }

  /// What [scanned] says, read by the model unless it is in [known].
  Future<List<ScreenText>> _textsOf(
    List<ScannedText> scanned,
    ReadTexts known,
    String? part,
  ) async {
    final read = await _read(scanned, known, part);
    _throwIfCancelled();
    final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    return [
      for (final (i, scan) in scanned.indexed)
        if (read[i] case final text? when text.isNotEmpty)
          ScreenText(
            id: '$stamp-$i',
            start: scan.start,
            end: scan.end,
            text: text,
            box: scan.box,
          ),
    ];
  }

  Future<List<ScannedText>> _scan(
    double from,
    double length,
    List<IgnoredArea> ignored,
    String? part,
  ) async {
    void report(double seconds) => setStatus(
      'Looking for text',
      where: [part],
      done: length > 0 ? clockOf(seconds, length) : formatClock(seconds),
      progress: length > 0 ? min(1, seconds / length) : null,
    );

    final isPart = part != null;
    report(0);
    return _scanWith(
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

  Future<List<ScannedText>> _scanWith(
    Future<List<ScannedText>> Function(TextScan scan) look,
  ) async {
    final scan = TextScan(media, finder);
    onCancel = scan.stop;
    try {
      _throwIfCancelled();
      return [...await look(scan)]..sort((a, b) => a.start.compareTo(b.start));
    } finally {
      onCancel = null;
    }
  }

  /// What each of [scanned] says, by its index. The model gets one of those that
  /// look the same, and none that are in [known].
  Future<Map<int, String>> _read(
    List<ScannedText> scanned,
    ReadTexts known,
    String? part,
  ) async {
    final read = <int, String>{};
    final fresh = <int>[];
    final repeats = <int, int>{};
    for (final (i, scan) in scanned.indexed) {
      if (known.of(scan.patches) case final text?) {
        read[i] = text;
        continue;
      }
      final first = fresh
          .where((k) => showSameText(scan.patches, scanned[k].patches))
          .firstOrNull;
      first == null ? fresh.add(i) : repeats[i] = first;
    }
    bool isSmall(int i) =>
        scanned[i].pictures.every((png) => _pixelsIn(png) <= _smallPicture);
    final batches = [
      for (final small in [true, false])
        for (final batch in _batchesOf(scanned, [
          for (final i in fresh)
            if (isSmall(i) == small) i,
        ]))
          (batch, small),
    ];
    int picturesOf(List<int> texts) =>
        texts.fold(0, (sum, i) => sum + scanned[i].pictures.length);
    final pictures = picturesOf(fresh);
    var done = 0;
    for (final (batch, small) in batches) {
      setStatus(
        'Reading text with ${generator.model}',
        where: [part],
        done: countOf(done, pictures),
        progress: done / pictures,
      );
      var left = batch;
      for (var ask = 0; ask < 2 && left.isNotEmpty; ask++) {
        final texts = await _ask([
          for (final i in left) scanned[i],
        ], small: small);
        for (final MapEntry(:key, :value) in texts.entries) {
          read[left[key - 1]] = value;
        }
        left = [
          for (final i in left)
            if (!read.containsKey(i)) i,
        ];
      }
      for (final i in batch) {
        if (read[i] case final text?) known.add(scanned[i].patches, text);
      }
      done += picturesOf(batch);
    }
    for (final MapEntry(key: i, value: first) in repeats.entries) {
      if (read[first] case final text?) read[i] = text;
    }
    return read;
  }

  /// The [indexes] in [scanned] that go into each request.
  static List<List<int>> _batchesOf(
    List<ScannedText> scanned,
    List<int> indexes,
  ) {
    final batches = <List<int>>[];
    var room = 0;
    for (final i in indexes) {
      final scan = scanned[i];
      if (scan.pictures.length > room) {
        batches.add([]);
        room = _picturesAtOnce;
      }
      batches.last.add(i);
      room -= scan.pictures.length;
    }
    return batches;
  }

  /// How many pixels [png] has.
  static int _pixelsIn(Uint8List png) {
    final header = ByteData.sublistView(png);
    return header.getUint32(16) * header.getUint32(20);
  }

  /// What each of [scanned] says, by its number from 1. Those the model left
  /// out are missing. [small] sends the pictures at the lower resolution.
  Future<Map<int, String>> _ask(
    List<ScannedText> scanned, {
    required bool small,
  }) async {
    for (final delay in retryDelays) {
      try {
        return await _askOnce(scanned, small: small);
      } on Object catch (e) {
        if (isCancelled || !isPassing(e)) rethrow;
      }
      await Future<void>.delayed(delay);
      _throwIfCancelled();
    }
    return _askOnce(scanned, small: small);
  }

  Future<Map<int, String>> _askOnce(
    List<ScannedText> scanned, {
    required bool small,
  }) async {
    final reply = StringBuffer();
    await for (final chunk in generator.generate(
      openClient(),
      prompt: screenTextPrompt,
      input: 'Texts: ${scanned.length}',
      images: [
        for (final (i, scan) in scanned.indexed)
          for (final (k, picture) in scan.pictures.indexed)
            PromptImage(
              label: scan.pictures.length == 1
                  ? 'Text ${i + 1}:'
                  : 'Text ${i + 1}, picture ${k + 1} of ${scan.pictures.length}:',
              bytes: picture,
              mimeType: 'image/png',
            ),
      ],
      smallImages: small,
      onThought: setThought,
      onTokens: addTokens,
    )) {
      reply.write(chunk);
    }
    final texts = parseScreenTexts(reply.toString(), scanned.length);
    if (texts == null) {
      throw JobFailure(
        'the model replied without text: ${quotedReply(reply.toString())}',
      );
    }
    return texts;
  }

  void _throwIfCancelled() {
    if (isCancelled) throw const JobFailure('cancelled');
  }
}

File _partsFile(Library library, File recording) => File(
  p.join(library.sidecarDir(recording).path, '.onscreen.parts.tmp.json'),
);

List<File> _readingFiles(Library library, File recording) => [
  readingsFile(library, recording),
  _partsFile(library, recording),
];

/// Whether there is something for [deleteReadings] to delete.
bool hasReadings(Library library, File recording) =>
    _readingFiles(library, recording).any((file) => file.existsSync());

/// Deletes what was read in [recording], with the saved parts of an unfinished
/// run.
void deleteReadings(Library library, File recording) {
  for (final file in _readingFiles(library, recording)) {
    if (file.existsSync()) file.deleteSync();
  }
}

/// The text found in the finished ones of a video's [parts], saved in the
/// sidecar folder. It counts only for the same video cut the same way,
/// with the same ignored areas.
class _SavedTexts {
  _SavedTexts(
    Library library,
    this.recording,
    this.parts,
    List<IgnoredArea> ignored,
  ) : _ignored = jsonEncode([for (final area in ignored) area.toJson()]),
      _file = _partsFile(library, recording);

  final File recording;
  final int parts;
  final String _ignored;
  final File _file;

  /// `known` is what 2.14.5 and earlier saved with the parts.
  ({int done, List<ScreenText> texts, ReadTexts known}) load() {
    try {
      final saved = jsonDecode(_file.readAsStringSync()) as Map;
      if (saved['source'] == sourceStamp(recording) &&
          saved['parts'] == parts &&
          jsonEncode(saved['ignored'] ?? const []) == _ignored) {
        return (
          done: saved['done'] as int,
          texts: [
            for (final text in saved['texts'] as List)
              ?ScreenText.tryParse(text),
          ],
          known: .fromJson(saved['known'] as List? ?? const []),
        );
      }
    } on Object {
      // Starts over.
    }
    return (done: 0, texts: [], known: ReadTexts());
  }

  void save(int done, List<ScreenText> texts) {
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(
      jsonEncode({
        'source': sourceStamp(recording),
        'parts': parts,
        'ignored': jsonDecode(_ignored),
        'done': done,
        'texts': [for (final text in texts) text.toJson()],
      }),
    );
  }

  void clear() {
    if (_file.existsSync()) _file.deleteSync();
  }
}
