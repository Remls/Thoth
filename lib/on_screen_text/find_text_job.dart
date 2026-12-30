import 'dart:io';
import 'dart:math';

import '../ai/ai_client.dart';
import '../ai/prompts.dart';
import '../ai/text_generator.dart';
import '../ai/text_jobs.dart';
import '../jobs/job.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../media/media_tools.dart';
import '../subtitles/srt.dart';
import 'found_text.dart';
import 'screen_text.dart';
import 'text_finder.dart';
import 'text_scan.dart';

/// How many pictures one request has at most.
const _picturesAtOnce = 20;

/// How far around a frame its text is followed, in seconds.
const _aroundFrame = 25.0;

/// Finds the text shown in a video, reads it with a model and stores it in
/// place of what was stored before. With [at], finds only the text shown at
/// that second, and adds what is not stored yet. New text is then translated
/// into the languages the recording is translated into.
class FindTextJob extends Job {
  FindTextJob({
    required this.library,
    required this.recording,
    required this.media,
    required this.finder,
    required this.generator,
    required this.languages,
    this.at,
    this.retryDelays = const [Duration(seconds: 3), Duration(seconds: 10)],
    super.clientFactory,
  });

  final Library library;
  final File recording;
  final MediaTools media;
  final TextFinder finder;
  final TextGenerator generator;
  final LanguageList languages;

  /// In seconds.
  final double? at;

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
    for (final (done, lang) in langs.indexed) {
      setParts(done, langs.length);
      setStatus('Translating into ${languages.resolve(lang).name}');
      try {
        await translateScreenTexts(
          this,
          library,
          recording,
          generator,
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
    final scanned = await _scan();
    final texts = <ScreenText>[];
    final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final read = await _read(scanned);
    _throwIfCancelled();
    for (final (i, scan) in scanned.indexed) {
      final text = read[i];
      if (text == null || text.isEmpty) continue;
      texts.add(
        ScreenText(
          id: '$stamp-$i',
          start: scan.start,
          end: scan.end,
          text: text,
          box: scan.box,
        ),
      );
    }
    if (at != null) {
      final stored = readScreenTexts(library, recording);
      found = withoutStored(joinSameText(texts), stored);
      if (found.isNotEmpty) {
        writeScreenTexts(library, recording, [...stored, ...found]);
      }
      return;
    }
    final transcript = library.sidecarFile(recording, Sidecar.transcriptSrt);
    found = withoutSpeech(
      joinSameText(texts),
      transcript.existsSync()
          ? parseSrt(transcript.readAsStringSync())
          : const [],
    );
    writeScreenTexts(library, recording, found);
  }

  Future<List<ScannedText>> _scan() async {
    setStatus('Looking for text', progress: 0);
    final total = await media.duration(recording) ?? 0;
    final at = this.at;
    final from = at == null ? 0.0 : max(0.0, at - _aroundFrame);
    final length = at == null
        ? total
        : (total > 0 ? min(total, at + _aroundFrame) : at + _aroundFrame) -
              from;
    final scan = TextScan(media, finder);
    onCancel = scan.stop;
    try {
      _throwIfCancelled();
      final scanned = await scan.scan(
        recording,
        from: from,
        length: at == null ? null : length,
        at: at,
        onProgress: (seconds) => length > 0
            ? setStatus(
                'Looking for text (${formatClock(min(seconds, length))} of '
                '${formatClock(length)})',
                progress: min(1, seconds / length),
              )
            : setStatus('Looking for text (${formatClock(seconds)})'),
      );
      return scanned..sort((a, b) => a.start.compareTo(b.start));
    } finally {
      onCancel = null;
    }
  }

  /// What each of [scanned] says, by its index.
  Future<Map<int, String>> _read(List<ScannedText> scanned) async {
    final read = <int, String>{};
    final batches = _batchesOf(scanned);
    for (final (done, batch) in batches.indexed) {
      setParts(done, batches.length);
      setStatus(
        'Reading text with ${generator.model}',
        progress: done / batches.length,
      );
      var left = batch;
      for (var ask = 0; ask < 2 && left.isNotEmpty; ask++) {
        final texts = await _ask([for (final i in left) scanned[i]]);
        for (final MapEntry(:key, :value) in texts.entries) {
          read[left[key - 1]] = value;
        }
        left = [
          for (final i in left)
            if (!read.containsKey(i)) i,
        ];
      }
    }
    return read;
  }

  /// The indexes in [scanned] that go into each request.
  static List<List<int>> _batchesOf(List<ScannedText> scanned) {
    final batches = <List<int>>[];
    var room = 0;
    for (final (i, scan) in scanned.indexed) {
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
  /// out are missing.
  Future<Map<int, String>> _ask(List<ScannedText> scanned) async {
    for (final delay in retryDelays) {
      try {
        return await _askOnce(scanned);
      } on Object catch (e) {
        if (isCancelled || !isPassing(e)) rethrow;
      }
      await Future<void>.delayed(delay);
      _throwIfCancelled();
    }
    return _askOnce(scanned);
  }

  Future<Map<int, String>> _askOnce(List<ScannedText> scanned) async {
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
