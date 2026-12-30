import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../jobs/job.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../library/notes.dart';
import '../library/recording_meta.dart';
import '../on_screen_text/found_text.dart';
import '../on_screen_text/screen_text.dart';
import '../speakers/speakers.dart';
import '../subtitles/ruby.dart';
import '../subtitles/srt.dart';
import '../transcription/transcription_job.dart';
import 'ai_client.dart';
import 'background.dart';
import 'prompts.dart';
import 'summary_times.dart';
import 'translation_parts.dart';
import 'text_generator.dart';
import 'writing_progress.dart';

/// [srt]'s text as "Name: text" lines, with [notes] and [texts] between them at
/// their times. With [times], each line starts with its own. Null when the file
/// does not exist and there are no [texts].
String? speakerLines(
  Library library,
  File recording,
  File srt, {
  List<Note> notes = const [],
  List<ScreenText> texts = const [],
  Map<String, int> pictureNumbers = const {},
  bool times = false,
}) {
  final written = srt.existsSync();
  if (!written && texts.isEmpty) return null;
  final cues = written ? parseSrt(srt.readAsStringSync()) : const <Cue>[];
  final meta = readMeta(library, recording);
  final overrides = meta.speakerOverrides;
  final names = meta.speakerNames;
  final lines = <String>[];
  for (final row in transcriptRows(cues, notes, texts)) {
    if (row is ScreenText) {
      lines.add(screenTextLine(row));
      continue;
    }
    if (row is Note) {
      final line = noteLine(row, picture: pictureNumbers[row.id]);
      if (line != null) lines.add(line);
      continue;
    }
    final ci = row as int;
    final time = times ? '[${formatClock(cues[ci].start)}] ' : '';
    for (final (ii, item) in cues[ci].items.indexed) {
      final speaker = speakerOfLine(cues, overrides, (ci, ii));
      lines.add(
        speaker == null
            ? '$time${item.text}'
            : '$time${speakerLabel(names, speaker)}: ${item.text}',
      );
    }
  }
  return lines.join('\n');
}

/// The transcript when it is in [lang], else the translation into [lang].
File textIn(Library library, File recording, String lang) =>
    library.langOf(recording) == lang
    ? library.sidecarFile(recording, Sidecar.transcriptSrt)
    : library.translationFile(recording, lang);

bool _hasTranscript(Library library, File recording) =>
    library.sidecarFile(recording, Sidecar.transcriptSrt).existsSync();

/// The text shown in [recording], in [lang] where it is translated.
List<ScreenText> _screenTextsFor(
  Library library,
  File recording,
  String lang,
) => [
  for (final text in readScreenTexts(library, recording))
    text.copyWith(text: text.translations[lang]),
];

/// The English transcript as speaker lines with notes and on-screen text in
/// place. Without a transcript, the on-screen text alone. Null when there is
/// neither, or the transcript is not in English yet.
String? translatedTranscriptText(Library library, File recording) {
  final srt = textIn(library, recording, englishLang);
  if (!srt.existsSync() && _hasTranscript(library, recording)) return null;
  return speakerLines(
    library,
    recording,
    srt,
    notes: readNotes(library, recording),
    texts: _screenTextsFor(library, recording, englishLang),
  );
}

/// What the summarizer is given for one recording.
class SummaryInput {
  const SummaryInput(
    this.text,
    this.images, {
    required this.hasNotes,
    required this.hasSpeech,
    required this.hasScreenTexts,
  });

  final String text;

  /// The notes' pictures, numbered as the note lines name them.
  final List<PromptImage> images;
  final bool hasNotes;
  final bool hasSpeech;
  final bool hasScreenTexts;
}

/// The text of [recording] in [lang] with its notes and pictures, or null when
/// it has none or its transcript is not in [lang] yet.
SummaryInput? summaryInput(
  Library library,
  File recording, {
  String lang = englishLang,
}) {
  final srt = textIn(library, recording, lang);
  final hasSpeech = srt.existsSync();
  if (!hasSpeech && _hasTranscript(library, recording)) return null;
  final texts = _screenTextsFor(library, recording, lang);
  final notes = readNotes(library, recording);
  final numbers = <String, int>{};
  final images = <PromptImage>[];
  for (final note in notes) {
    final file = noteImage(library, recording, note);
    if (file == null) continue;
    numbers[note.id] = images.length + 1;
    final ext = p.extension(file.path).toLowerCase();
    images.add(
      PromptImage(
        label: 'Picture ${images.length + 1}:',
        bytes: file.readAsBytesSync(),
        mimeType: ext == '.png' ? 'image/png' : 'image/jpeg',
      ),
    );
  }
  final text = speakerLines(
    library,
    recording,
    srt,
    notes: notes,
    texts: texts,
    pictureNumbers: numbers,
    times: true,
  );
  if (text == null || text.isEmpty) return null;
  return SummaryInput(
    text,
    images,
    hasNotes: images.isNotEmpty || notes.any((n) => n.text.trim().isNotEmpty),
    hasSpeech: hasSpeech,
    hasScreenTexts: texts.isNotEmpty,
  );
}

bool hasTextNotes(Library library, File recording) =>
    readNotes(library, recording).any((n) => n.text.trim().isNotEmpty);

/// How many lines of the part before it a part of a translation gets.
const _linesBefore = 10;

/// The model's answer to [prompt] about [input], streamed into [job]'s output
/// when [live]. [progressAt] takes each piece of a live answer and returns how
/// far the job is.
Future<String> _generate(
  Job job,
  TextGenerator generator, {
  required String prompt,
  required String input,
  List<PromptImage> images = const [],
  bool live = true,
  double? Function(String chunk)? progressAt,
}) async {
  if (live) job.resetOutput();
  final apart = StringBuffer();
  final chunks = generator.generate(
    job.openClient(),
    prompt: prompt,
    input: input,
    images: images,
    onThought: live ? job.setThought : null,
    onTokens: job.addTokens,
  );
  await for (final chunk in chunks) {
    live
        ? job.appendOutput(chunk, progress: progressAt?.call(chunk))
        : apart.write(chunk);
  }
  final text = (live ? job.output : apart).toString().trim();
  if (text.isEmpty) throw const JobFailure('empty response from the model');
  return text;
}

/// Translates [recording]'s transcript and on-screen text into [to], or what
/// there is of the two that is not in [to]. A recording in another language is
/// translated from its English translation when it has one, with the transcript
/// as a reference. A long transcript is translated in parts, each saved as it
/// finishes so a failed run can carry on, and a part that is cut off at the
/// output limit is halved. The answer streams into [job]'s output when [live].
Future<void> translateRecording(
  Job job,
  Library library,
  File recording,
  TextGenerator generator,
  LanguageList languages, {
  String to = englishLang,
  String instructions = '',
  bool live = true,
}) async {
  final srt = library.sidecarFile(recording, Sidecar.transcriptSrt);
  final texts = readScreenTexts(library, recording);
  final lang = library.langOf(recording);
  if (!srt.existsSync() || to == lang) {
    if (texts.isEmpty) throw const JobFailure('no source transcript');
    return translateScreenTexts(
      job,
      library,
      recording,
      generator,
      languages,
      to: to,
      instructions: instructions,
    );
  }
  final english = library.translationFile(recording, englishLang);
  final viaEnglish =
      to != englishLang && lang != englishLang && english.existsSync();
  final source = (viaEnglish ? english : srt).readAsStringSync();
  final original = viaEnglish ? srt.readAsStringSync() : null;
  final blocks = SrtBlocks(source);
  if (blocks.length == 0) throw const JobFailure('no source transcript');
  final originalBlocks = original == null ? null : SrtBlocks(original);
  final saved = SavedTranslation(library, recording, to, [
    source,
    ?original,
    _textsJson(texts),
    instructions,
  ]);
  final done = saved.load();
  final left = blocks.partsFrom(done.lastOrNull?.end ?? 0);
  if (done.lastOrNull?.end == blocks.length) left.clear();
  final status = job.status;

  Future<TranslatedPart> translate((int, int) part) async {
    final (start, end) = part;
    final number = done.length + 1;
    final count = done.length + left.length;
    final whole = count == 1;
    final from = start == 0
        ? double.negativeInfinity
        : blocks.cues[start].start;
    final until = end == blocks.length
        ? double.infinity
        : blocks.cues[end].start;
    final shown = [
      for (final text in texts)
        if (text.start >= from && text.start < until) text,
    ];
    final prompt = buildTranslationPrompt(
      languages.resolve(viaEnglish ? englishLang : lang),
      languages.resolve(to),
      original: viaEnglish ? languages.resolve(lang) : null,
      screenTexts: shown.isNotEmpty,
    );
    final piece = whole ? source : blocks.between(start, end);
    final input = originalBlocks == null
        ? piece
        : withOriginal(
            piece,
            whole ? original! : originalBlocks.during(from, until),
          );
    final writing = WritingProgress.ofCues(end - start);
    double at(double cues) => (start + cues * (end - start)) / blocks.length;
    if (live && !whole) {
      job.setStatus(
        labelledStatus(['Part $number of $count'], status),
        progress: start == 0 ? null : at(0),
      );
    }
    final out = await _generate(
      job,
      generator,
      prompt: aboutRecording(
        withInstructions(
          whole
              ? prompt
              : forTranslationPart(
                  prompt,
                  part: number,
                  parts: count,
                  previous: start == 0
                      ? ''
                      : lastLinesOf(blocks.between(0, start), _linesBefore),
                  translated: done.isEmpty
                      ? ''
                      : lastLinesOf(done.last.srt, _linesBefore),
                ),
          instructions,
        ),
        library,
        recording,
      ),
      input: shown.isEmpty ? input : withScreenTexts(input, _textsJson(shown)),
      live: live,
      progressAt: (chunk) => switch (writing.add(chunk)) {
        final written? => at(written),
        null => null,
      },
    );
    final (subtitles, written) = splitScreenTexts(stripCodeFence(out));
    final translated = stripCodeFence(subtitles);
    if (parseSrt(translated).isEmpty) {
      throw noSubtitlesIn(out, where: whole ? null : 'Part $number of $count');
    }
    return (
      end: end,
      srt: translated,
      texts: _translationsIn(shown, written ?? ''),
    );
  }

  while (left.isNotEmpty) {
    try {
      done.add(await translate(left.first));
      left.removeAt(0);
      if (left.isNotEmpty || done.length > 1) saved.save(done);
    } on AiException catch (e) {
      final halves = e.isCutOff ? blocks.halvesOf(left.first) : null;
      if (halves == null || job.isCancelled) rethrow;
      left.replaceRange(0, 1, halves);
    }
  }
  final withReadings = done.length == 1
      ? done.single.srt
      : joinSrtParts(
          [for (final part in done) normalizeSrtTimestamps(part.srt)],
          [for (final _ in done) 0],
        );
  library
      .translationFile(recording, to)
      .writeAsStringSync('${stripRuby(withReadings)}\n');
  final readings = library.translationFuriganaFile(recording, to);
  if (hasRuby(withReadings)) {
    readings.writeAsStringSync('$withReadings\n');
  } else if (readings.existsSync()) {
    readings.deleteSync();
  }
  final translated = {for (final part in done) ...part.texts};
  saveTextTranslations(library, recording, to, texts, translated);
  saved.clear();
  final untranslated = [
    for (final text in texts)
      if (!translated.containsKey(text.id)) text,
  ];
  if (untranslated.isEmpty) return;
  try {
    await _translateTexts(
      job,
      library,
      recording,
      generator,
      languages,
      untranslated,
      to: to,
      instructions: instructions,
    );
  } on Object {
    if (job.isCancelled) rethrow;
  }
}

/// [texts] as numbered JSON for a model.
String _textsJson(List<ScreenText> texts) => jsonEncode({
  'texts': [
    for (final (i, text) in texts.indexed)
      {'number': i + 1, 'time': formatClock(text.start), 'text': text.text},
  ],
});

/// The translations of [texts] in a model's [reply], by id.
Map<String, String> _translationsIn(List<ScreenText> texts, String reply) {
  final read = parseScreenTexts(reply, texts.length) ?? const {};
  return {
    for (final MapEntry(:key, :value) in read.entries)
      if (stripRuby(value) case final text when text.isNotEmpty)
        texts[key - 1].id: text,
  };
}

/// Translates [recording]'s on-screen text into [to], or with [missing] only
/// what is not in [to] yet.
Future<void> translateScreenTexts(
  Job job,
  Library library,
  File recording,
  TextGenerator generator,
  LanguageList languages, {
  required String to,
  String instructions = '',
  bool missing = false,
}) => _translateTexts(
  job,
  library,
  recording,
  generator,
  languages,
  [
    for (final text in readScreenTexts(library, recording))
      if (!missing || !text.translations.containsKey(to)) text,
  ],
  to: to,
  instructions: instructions,
);

/// Asks for [texts] in [to], and once more for those the model leaves out.
Future<void> _translateTexts(
  Job job,
  Library library,
  File recording,
  TextGenerator generator,
  LanguageList languages,
  List<ScreenText> texts, {
  required String to,
  required String instructions,
}) async {
  var left = texts;
  for (var ask = 0; ask < 2 && left.isNotEmpty; ask++) {
    final reply = await _generate(
      job,
      generator,
      prompt: aboutRecording(
        withInstructions(
          buildScreenTranslationPrompt(languages.resolve(to)),
          instructions,
        ),
        library,
        recording,
      ),
      input: _textsJson(left),
      live: false,
    );
    final asked = left;
    final translated = _translationsIn(asked, reply);
    saveTextTranslations(library, recording, to, asked, translated);
    left = [
      for (final text in asked)
        if (!translated.containsKey(text.id)) text,
    ];
    if (left.length == asked.length) {
      throw JobFailure('the model replied without text: ${quotedReply(reply)}');
    }
  }
}

/// Summarizes [recording]'s text in [lang]. The answer streams into [job]'s
/// output when [live].
Future<void> summarizeRecording(
  Job job,
  Library library,
  File recording,
  TextGenerator generator,
  LanguageList languages, {
  String lang = englishLang,
  String instructions = '',
  bool live = true,
}) async {
  final input = summaryInput(library, recording, lang: lang);
  if (input == null) {
    throw JobFailure(
      'no ${languages.resolve(lang).name} translation yet, translate this '
      'recording first',
    );
  }
  final out = await _generate(
    job,
    generator,
    prompt: aboutRecording(
      withInstructions(
        input.hasSpeech
            ? summaryPromptFor(
                notes: input.hasNotes,
                pictures: input.images.isNotEmpty,
                screenTexts: input.hasScreenTexts,
                language: lang == englishLang ? null : languages.resolve(lang),
              )
            : screenSummaryPromptFor(
                language: languages.resolve(lang),
                notes: input.hasNotes,
                pictures: input.images.isNotEmpty,
              ),
        instructions,
        summary: true,
      ),
      library,
      recording,
    ),
    input: input.text,
    images: input.images,
    live: live,
  );
  library.summaryFile(recording, lang).writeAsStringSync('$out\n');
}

class TranslationJob extends Job {
  TranslationJob({
    required this.library,
    required this.recording,
    required this.generator,
    required this.languages,
    this.to = englishLang,
    this.viaEnglish = false,
    this.newTextsOnly = false,
    this.instructions = '',
    super.clientFactory,
  });

  final Library library;
  final File recording;
  final TextGenerator generator;
  final LanguageList languages;

  final String to;

  /// Whether to translate into English first and then from the English.
  final bool viaEnglish;

  /// Whether to translate only the on-screen text that is not in [to] yet.
  final bool newTextsOnly;

  final String instructions;

  @override
  Future<void> perform() async {
    if (newTextsOnly) {
      setStatus('Translating on-screen text with ${generator.model}');
      return translateScreenTexts(
        this,
        library,
        recording,
        generator,
        languages,
        to: to,
        missing: true,
      );
    }
    if (viaEnglish) {
      setParts(0, 2);
      setStatus('Writing English first with ${generator.model}');
      await translateRecording(
        this,
        library,
        recording,
        generator,
        languages,
        instructions: instructions,
      );
      setParts(1, 2);
    }
    setStatus('Writing with ${generator.model}');
    return translateRecording(
      this,
      library,
      recording,
      generator,
      languages,
      to: to,
      instructions: instructions,
    );
  }
}

/// Summarizes a recording in [lang], translating it first when its transcript
/// is not in that language.
class SummaryJob extends Job {
  SummaryJob({
    required this.library,
    required this.recording,
    required this.generator,
    required this.languages,
    this.lang = englishLang,
    this.instructions = '',
    super.clientFactory,
  });

  final Library library;
  final File recording;
  final TextGenerator generator;
  final LanguageList languages;
  final String lang;

  final String instructions;

  @override
  Future<void> perform() async {
    final name = languages.resolve(lang).name;
    if (_hasTranscript(library, recording) &&
        !textIn(library, recording, lang).existsSync()) {
      setParts(0, 2);
      setStatus('Translating into $name first with ${generator.model}');
      await translateRecording(
        this,
        library,
        recording,
        generator,
        languages,
        to: lang,
      );
      setParts(1, 2);
    }
    setStatus('Writing with ${generator.model}');
    await summarizeRecording(
      this,
      library,
      recording,
      generator,
      languages,
      lang: lang,
      instructions: instructions,
    );
  }
}

enum FolderSummaryMode {
  flat('flat'),
  hierarchical('hier');

  const FolderSummaryMode(this.fileKey);

  /// The mode's name in the summary file name.
  final String fileKey;
}

/// How many recordings a folder summary works on at once.
const _atOnce = 3;

/// Summarizes a folder as one document, first making the transcripts,
/// translations and, in hierarchical mode, summaries it lacks. A video without
/// speech goes by its on-screen text.
class FolderSummaryJob extends Job {
  FolderSummaryJob({
    required this.library,
    required this.folder,
    required this.mode,
    required this.language,
    required this.languages,
    required this.generator,
    required this.transcriber,
    super.clientFactory,
  });

  final Library library;
  final Directory folder;
  final FolderSummaryMode mode;

  final Language language;

  final LanguageList languages;
  final TextGenerator generator;

  /// Null when a setting it needs is missing.
  final Transcriber? transcriber;

  @override
  Future<void> perform() async {
    final sources = [for (final r in library.recordingsIn(folder)) r.file];
    if (sources.isEmpty) throw const JobFailure('no audio in folder');
    final n = sources.length;
    String label(int i, File f) => '${i + 1} of $n: ${p.basename(f.path)}';

    _total = sources.fold(1, (sum, file) => sum + _stepsFor(file));
    setParts(0, _total);
    for (final (i, file) in sources.indexed) {
      if (_transcribed(file)) continue;
      final transcriber = this.transcriber;
      final hasTexts = readScreenTexts(library, file).isNotEmpty;
      if (transcriber == null) {
        if (hasTexts) {
          _skipTranscript(file);
          continue;
        }
        throw const JobFailure(
          'transcription needs a Gemini API key and model in Settings',
        );
      }
      try {
        await transcriber.transcribe(
          this,
          library: library,
          recording: file,
          language: language,
          where: 'Recording ${i + 1} of $n',
        );
      } on JobFailure catch (e) {
        if (e is NoSpeechFailure && hasTexts) {
          _skipTranscript(file);
          continue;
        }
        throw JobFailure(
          'transcribe failed on ${p.basename(file.path)}: ${e.message}',
        );
      }
      setParts(++_done, _total);
      setStatus('Transcribed ${label(i, file)}');
    }

    await _together(
      'Translating',
      [
        for (final file in sources)
          if (_transcribed(file) &&
              !textIn(library, file, englishLang).existsSync())
            file,
      ],
      (file) => translateRecording(
        this,
        library,
        file,
        generator,
        languages,
        live: false,
      ),
    );

    if (mode == FolderSummaryMode.hierarchical) {
      await _together(
        'Summarizing',
        [
          for (final file in sources)
            if (!library.summaryFile(file, englishLang).existsSync()) file,
        ],
        (file) => summarizeRecording(
          this,
          library,
          file,
          generator,
          languages,
          live: false,
        ),
      );
    }

    setStatus('Synthesizing the summary of $n recordings');
    final parts = [
      for (final file in sources)
        '## ${p.basenameWithoutExtension(file.path)}\n\n${_content(file)}',
    ];
    final out = await _generate(
      this,
      generator,
      prompt: mode == FolderSummaryMode.flat
          ? folderFlatPromptFor(
              notes: sources.any((f) => hasTextNotes(library, f)),
              screenTexts: sources.any(
                (f) => readScreenTexts(library, f).isNotEmpty,
              ),
            )
          : folderHierPrompt,
      input: parts.join('\n\n'),
    );
    library.folderSummaryFile(folder, mode.fileKey).writeAsStringSync('$out\n');
  }

  /// How many texts the job writes, and how many are written.
  var _total = 1;
  var _done = 0;

  bool _transcribed(File file) => _hasTranscript(library, file);

  /// Leaves the transcript and translation of [file] out of the count.
  void _skipTranscript(File file) {
    _total -= language.code == englishLang ? 1 : 2;
    setParts(_done, _total);
  }

  /// How many texts [file] lacks for the folder summary.
  int _stepsFor(File file) {
    final transcribed = _transcribed(file);
    final lang = transcribed ? library.langOf(file) : language.code;
    return [
      !transcribed,
      lang != englishLang &&
          !library.translationFile(file, englishLang).existsSync(),
      mode == FolderSummaryMode.hierarchical &&
          !library.summaryFile(file, englishLang).existsSync(),
    ].where((missing) => missing).length;
  }

  /// Runs [work] on each of [files], [_atOnce] at a time, with [doing] as the
  /// status. After a failure no new one starts, and the first failure is thrown
  /// when the rest end.
  Future<void> _together(
    String doing,
    List<File> files,
    Future<void> Function(File file) work,
  ) async {
    if (files.isEmpty) return;
    final todo = files.iterator;
    var done = 0;
    Object? failure;
    StackTrace? trace;
    void report() =>
        setStatus('$doing ${files.length} recordings ($done done)');
    Future<void> worker() async {
      while (failure == null && todo.moveNext()) {
        try {
          await work(todo.current);
          done++;
          setParts(++_done, _total);
          report();
        } on Object catch (e, s) {
          failure ??= e;
          trace ??= s;
        }
      }
    }

    report();
    await Future.wait([for (var i = 0; i < _atOnce; i++) worker()]);
    if (failure case final e?) Error.throwWithStackTrace(e, trace!);
  }

  String _content(File file) {
    if (mode == FolderSummaryMode.hierarchical) {
      return withoutTimes(
        library.summaryFile(file, englishLang).readAsStringSync(),
      ).trim();
    }
    return translatedTranscriptText(library, file) ?? '';
  }
}
