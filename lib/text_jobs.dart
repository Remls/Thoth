import 'dart:io';

import 'package:path/path.dart' as p;

import 'job.dart';
import 'languages.dart';
import 'library.dart';
import 'recording_meta.dart';
import 'media_tools.dart';
import 'notes.dart';
import 'prompts.dart';
import 'ruby.dart';
import 'srt.dart';
import 'text_generator.dart';
import 'transcription_job.dart';
import 'writing_progress.dart';

/// The cue text of [srt], one of [recording]'s SRT files, as "Name: text"
/// lines, with speaker overrides and custom names applied. [notes] are
/// placed between the lines at their times. Null when the file does not
/// exist.
String? speakerLines(
  Library library,
  File recording,
  File srt, {
  List<Note> notes = const [],
  Map<String, int> pictureNumbers = const {},
}) {
  if (!srt.existsSync()) return null;
  final cues = parseSrt(srt.readAsStringSync());
  final meta = readMeta(library, recording);
  final overrides = meta.speakerOverrides;
  final names = meta.speakerNames;
  final lines = <String>[];
  for (final row in transcriptRows(cues, notes)) {
    if (row is Note) {
      final line = noteLine(row, picture: pictureNumbers[row.id]);
      if (line != null) lines.add(line);
      continue;
    }
    final ci = row as int;
    for (final (ii, item) in cues[ci].items.indexed) {
      final speaker = overrides['$ci:$ii'] ?? item.speaker;
      lines.add(
        speaker == null
            ? item.text
            : '${names[speaker] ?? 'Speaker $speaker'}: ${item.text}',
      );
    }
  }
  return lines.join('\n');
}

/// [recording]'s text in [lang]: the transcript when the recording is in
/// [lang], else its translation into [lang].
File textIn(Library library, File recording, String lang) =>
    library.langOf(recording) == lang
    ? library.sidecarFile(recording, Sidecar.transcriptSrt)
    : library.translationFile(recording, lang);

/// The English transcript as speaker lines with the user's notes in place,
/// as given to the summarizer. Reads the translation, or the transcript
/// itself for an English recording. Null when that file does not exist.
String? translatedTranscriptText(Library library, File recording) {
  return speakerLines(
    library,
    recording,
    textIn(library, recording, englishLang),
    notes: readNotes(library, recording),
  );
}

/// What the summarizer is given for one recording.
class SummaryInput {
  const SummaryInput(this.text, this.images, {required this.hasNotes});

  /// The English transcript with notes in place.
  final String text;

  /// The notes' pictures, numbered as the note lines name them.
  final List<PromptImage> images;
  final bool hasNotes;
}

/// The summary input for [recording] in [lang] with its notes' pictures
/// attached. Null when there is no text in [lang] to summarize.
SummaryInput? summaryInput(
  Library library,
  File recording, {
  String lang = englishLang,
}) {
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
    textIn(library, recording, lang),
    notes: notes,
    pictureNumbers: numbers,
  );
  if (text == null || text.isEmpty) return null;
  return SummaryInput(
    text,
    images,
    hasNotes: images.isNotEmpty || notes.any((n) => n.text.trim().isNotEmpty),
  );
}

/// Whether [recording] has a note with text.
bool hasTextNotes(Library library, File recording) =>
    readNotes(library, recording).any((n) => n.text.trim().isNotEmpty);

/// [prompt] with [recording]'s file name and the user's note about it.
String _aboutRecording(String prompt, Library library, File recording) =>
    withBackground(
      prompt,
      title: p.basenameWithoutExtension(recording.path),
      note: library.contextOf(recording),
    );

/// The model's answer to [prompt] about [input], streamed into [job]'s
/// output when [live], else gathered apart so other work can share the
/// job. [writing] estimates how far a live answer is.
Future<String> _generate(
  Job job,
  TextGenerator generator, {
  required String prompt,
  required String input,
  List<PromptImage> images = const [],
  bool live = true,
  WritingProgress? writing,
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
        ? job.appendOutput(chunk, progress: writing?.add(chunk))
        : apart.write(chunk);
  }
  final text = (live ? job.output : apart).toString().trim();
  if (text.isEmpty) throw const JobFailure('empty response from the model');
  return text;
}

/// Translates [recording]'s transcript into [to], storing the plain
/// translation and, when the model adds readings, the translation with them.
/// A recording in another language that has an English translation is
/// translated from the English, with the transcript as a reference.
/// [instructions] are the user's notes for this translation only. The
/// answer streams into [job]'s output when [live].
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
  if (!srt.existsSync()) throw const JobFailure('no source transcript');
  final lang = library.langOf(recording);
  final english = library.translationFile(recording, englishLang);
  final viaEnglish =
      to != englishLang && lang != englishLang && english.existsSync();
  final source = (viaEnglish ? english : srt).readAsStringSync();
  final out = await _generate(
    job,
    generator,
    prompt: _aboutRecording(
      withInstructions(
        viaEnglish
            ? buildTranslationPrompt(
                languages.resolve(englishLang),
                languages.resolve(to),
                original: languages.resolve(lang),
              )
            : buildTranslationPrompt(
                languages.resolve(lang),
                languages.resolve(to),
              ),
        instructions,
      ),
      library,
      recording,
    ),
    input: viaEnglish ? withOriginal(source, srt.readAsStringSync()) : source,
    live: live,
    writing: WritingProgress.ofCues(parseSrt(source).length),
  );
  final withReadings = stripCodeFence(out);
  if (parseSrt(withReadings).isEmpty) throw noSubtitlesIn(out);
  library
      .translationFile(recording, to)
      .writeAsStringSync('${stripRuby(withReadings)}\n');
  final readings = library.translationFuriganaFile(recording, to);
  if (hasRuby(withReadings)) {
    readings.writeAsStringSync('$withReadings\n');
  } else if (readings.existsSync()) {
    readings.deleteSync();
  }
}

/// Summarizes [recording] in [lang] from its text in that language. The
/// answer streams into [job]'s output when [live].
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
    prompt: _aboutRecording(
      withInstructions(
        summaryPromptFor(
          notes: input.hasNotes,
          pictures: input.images.isNotEmpty,
          language: lang == englishLang ? null : languages.resolve(lang),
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
    this.instructions = '',
    super.clientFactory,
  });

  final Library library;
  final File recording;
  final TextGenerator generator;
  final LanguageList languages;

  /// The language to translate into.
  final String to;

  /// Whether to translate into English first and then from the English.
  final bool viaEnglish;

  /// The user's notes for this translation, sent with each pass.
  final String instructions;

  @override
  Future<void> perform() async {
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

/// Summarizes a recording in [lang], translating it into [lang] first when
/// it has no text in that language.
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

  /// The user's notes for this summary.
  final String instructions;

  @override
  Future<void> perform() async {
    final name = languages.resolve(lang).name;
    if (!textIn(library, recording, lang).existsSync()) {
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

/// How many recordings a folder summary translates or summarizes at once.
const _atOnce = 3;

/// Summarizes every recording in a folder as one document. Transcribes,
/// translates and (in hierarchical mode) summarizes the recordings that lack
/// those files first.
class FolderSummaryJob extends Job {
  FolderSummaryJob({
    required this.library,
    required this.folder,
    required this.mode,
    required this.language,
    required this.languages,
    required this.generator,
    required this.geminiKey,
    required this.geminiModel,
    this.media,
    super.clientFactory,
    this.pollInterval = const Duration(seconds: 2),
  });

  final Library library;
  final Directory folder;
  final FolderSummaryMode mode;

  /// The language used to transcribe recordings that have no transcript.
  final Language language;

  /// The languages of recordings being translated.
  final LanguageList languages;
  final TextGenerator generator;
  final String geminiKey;
  final String geminiModel;
  final MediaTools? media;
  final Duration pollInterval;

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
      if (geminiKey.isEmpty || geminiModel.isEmpty) {
        throw const JobFailure(
          'transcription needs a Gemini API key and model in Settings',
        );
      }
      try {
        await transcribeRecording(
          this,
          library: library,
          recording: file,
          language: language,
          apiKey: geminiKey,
          model: geminiModel,
          media: media,
          where: 'Recording ${i + 1} of $n',
          pollInterval: pollInterval,
        );
      } on JobFailure catch (e) {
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
          if (!textIn(library, file, englishLang).existsSync()) file,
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
            )
          : folderHierPrompt,
      input: parts.join('\n\n'),
    );
    library.folderSummaryFile(folder, mode.fileKey).writeAsStringSync('$out\n');
  }

  /// The texts the job writes, the folder's summary included, and how many
  /// of them are written.
  var _total = 1;
  var _done = 0;

  bool _transcribed(File file) =>
      library.sidecarFile(file, Sidecar.transcriptSrt).existsSync();

  /// How many texts [file] lacks for the summary: its transcript, its
  /// English translation and, in hierarchical mode, its summary.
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

  /// Runs [work] on each of [files], [_atOnce] at a time, reporting as
  /// [doing] how many are done. Once one fails, no new one starts and the
  /// first failure is thrown when the rest end.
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
      return library.summaryFile(file, englishLang).readAsStringSync().trim();
    }
    return translatedTranscriptText(library, file) ?? '';
  }
}
