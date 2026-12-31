import 'dart:io';

import '../ai/ai_client.dart';
import '../ai/prompts.dart';
import '../ai/text_generator.dart';
import '../ai/text_jobs.dart';
import '../jobs/job.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../media/media_tools.dart';
import '../subtitles/srt.dart';
import '../ui/progress_text.dart';
import 'detect_text_job.dart';
import 'detected_texts.dart';
import 'found_text.dart';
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

/// Reads text shown in a video with a model and stores it. With [chosen], reads
/// those of the detected texts. The first time after detecting they replace
/// what was stored, except text the user added. What the model read is kept, so
/// another run sends only what is new. With [at], finds and reads the text in
/// the picture at that second, or in [area] of it, and adds what is not stored
/// yet. New text is then translated into the languages the recording is
/// translated into.
class ReadTextJob extends Job {
  ReadTextJob({
    required this.library,
    required this.recording,
    required this.media,
    required this.finder,
    required this.generator,
    required this.translator,
    required this.languages,
    this.chosen = const {},
    this.at,
    this.area,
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

  /// The ids of the detected texts to read.
  final Set<String> chosen;

  /// In seconds.
  final double? at;

  /// The part of the picture at second [at] that is read as one text.
  final ScreenBox? area;

  /// The waits before trying a request again.
  final List<Duration> retryDelays;

  /// What was stored by this job.
  List<ScreenText> found = const [];

  @override
  Future<void> perform() async {
    final into = library.describe(recording).translatedInto;
    final at = this.at;
    await (at == null ? _readChosen() : _readFrame(at));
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

  Future<void> _readFrame(double at) async {
    final total = await media.duration(recording) ?? 0;
    setStatus('Detecting text');
    final scanned = await scanWith(
      this,
      TextScan(media, finder),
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
    final read = await _read(scanned, ReadTexts());
    _throwIfCancelled();
    final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final texts = [
      for (final (i, scan) in scanned.indexed)
        if (read[i] case final text? when text.isNotEmpty)
          ScreenText(
            id: '$stamp-$i',
            start: scan.start,
            end: total > scan.start && total < scan.end ? total : scan.end,
            text: text,
            box: scan.box,
          ),
    ];
    final stored = readScreenTexts(library, recording);
    found = [
      for (final text in withoutStored(joinSameText(texts), stored))
        text.copyWith(added: true),
    ];
    if (found.isNotEmpty) {
      writeScreenTexts(library, recording, [...stored, ...found]);
    }
  }

  Future<void> _readChosen() async {
    setStatus('Reading text with ${generator.model}');
    final detected = DetectedTexts.load(library, recording);
    if (detected == null) {
      throw const JobFailure('the detected text is gone, detect it again');
    }
    final stored = [
      for (final text in readScreenTexts(library, recording))
        if (text.added || detected.read.isNotEmpty) text,
    ];
    final ids = {for (final text in stored) text.id};
    final texts = [
      for (final text in detected.texts)
        if (chosen.contains(text.id) &&
            !text.times.indexed.any((time) => ids.contains(text.idOf(time.$1))))
          text,
    ];
    final readings = SavedReadings(
      library,
      recording,
      model: generator.model,
      prompt: screenTextPrompt,
    );
    final known = readings.load() ?? ReadTexts();
    final before = known.length;
    final Map<int, String> read;
    try {
      read = await _read([
        for (final text in texts) await detected.scanOf(text),
      ], known);
    } finally {
      if (known.length > before) readings.save(known);
    }
    _throwIfCancelled();
    final shown = [
      for (final (i, text) in texts.indexed)
        if (read[i] case final says? when says.isNotEmpty)
          for (final (time, (start, end)) in text.times.indexed)
            ScreenText(
              id: text.idOf(time),
              start: start,
              end: end,
              text: says,
              box: text.box,
            ),
    ]..sort((a, b) => a.start.compareTo(b.start));
    final transcript = library.sidecarFile(recording, Sidecar.transcriptSrt);
    found = withoutStored(
      withoutSpeech(
        joinSameText(shown),
        transcript.existsSync()
            ? parseSrt(transcript.readAsStringSync())
            : const [],
      ),
      stored,
    );
    writeScreenTexts(library, recording, [...stored, ...found]);
    detected.markRead(chosen);
  }

  /// What each of [scanned] says, by its index. The model gets those that are
  /// not in [known].
  Future<Map<int, String>> _read(
    List<ScannedText> scanned,
    ReadTexts known,
  ) async {
    final read = <int, String>{};
    final fresh = <int>[];
    for (final (i, scan) in scanned.indexed) {
      if (known.of(scan.patches) case final text?) {
        read[i] = text;
      } else {
        fresh.add(i);
      }
    }
    bool isSmall(int i) =>
        scanned[i].pictures.every((png) => pixelsIn(png) <= _smallPicture);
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
