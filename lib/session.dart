import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart' show ColorScheme;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'ai/gemini.dart';
import 'ai/text_generator.dart';
import 'ai/text_jobs.dart';
import 'ai/text_provider.dart';
import 'editing/combine.dart';
import 'editing/rechunk.dart';
import 'editing/trim.dart';
import 'editing/trim_job.dart';
import 'export/share_options.dart';
import 'export/video_job.dart';
import 'importing/import_plan.dart';
import 'importing/import_steps.dart';
import 'importing/link_imports.dart';
import 'importing/video_downloader.dart';
import 'jobs/job.dart';
import 'languages/font_catalog.dart';
import 'languages/font_store.dart';
import 'languages/language_lookup.dart';
import 'languages/languages.dart';
import 'library/library.dart';
import 'library/notes.dart';
import 'library/recording_meta.dart';
import 'media/media_tools.dart';
import 'playback/playback.dart';
import 'playback/playback_source.dart';
import 'settings/settings.dart';
import 'speakers/speaker_match.dart';
import 'speakers/speaker_names.dart';
import 'subtitles/srt.dart';
import 'subtitles/transcript_edits.dart';
import 'transcription/gemini_transcription.dart';
import 'transcription/local_models.dart';
import 'transcription/local_transcription.dart';
import 'transcription/transcription_job.dart';
import 'ui/durations.dart';
import 'voice_over/recording_audio.dart';
import 'voice_over/voice_over.dart';
import 'voice_over/voices.dart';

const playbackSpeeds = [0.5, 1.0, 1.25, 1.5, 2.0];

const _lastAudioKey = 'lastAudio';
const _lastPositionKey = 'lastPositionMs';
const _speedKey = 'playbackSpeed';

enum JobKind {
  transcribe,
  translate,
  summary,
  voiceOver,
  folderFlat,
  folderHierarchical,
  rechunk,
  combine,
  trim,
  video,
  linkImport,
  speakerNames,
  localModel,
  appUpdate,
  backup,
  restore,
}

JobKind folderJobKind(FolderSummaryMode mode) {
  return mode == FolderSummaryMode.flat
      ? JobKind.folderFlat
      : JobKind.folderHierarchical;
}

/// The open recording, its transcript and its player, plus the running jobs.
class Session extends ChangeNotifier {
  Session(
    this.library,
    this.prefs,
    this.settings,
    this.media, {
    Playback? player,
    this.httpClient = http.Client.new,
    FontStore? fonts,
    LocalModelStore? localModels,
    VideoDownloader? downloader,
  }) : player = player ?? JustAudioPlayback(),
       fonts = fonts ?? FontStore(),
       localModels = localModels ?? LocalModelStore(),
       downloader = downloader ?? AndroidVideoDownloader() {
    _positionSub = this.player.positionStream.listen(_onPosition);
    _completedSub = this.player.completed.listen((_) {
      this.player.pause();
      this.player.seek(Duration.zero);
    });
    _playingSub = this.player.playingStream.listen((playing) {
      if (!playing) persistPosition();
    });
  }

  final Library library;
  final SharedPreferences prefs;
  final Settings settings;
  final MediaTools media;

  /// The downloaded fonts of the listed languages.
  final FontStore fonts;

  /// The speech recognition models on this phone.
  final LocalModelStore localModels;

  /// Downloads videos from links.
  final VideoDownloader downloader;

  /// Makes the HTTP clients for talking to Craig.
  final http.Client Function() httpClient;
  late final languages = LanguageList(library.root)
    ..addListener(notifyListeners);
  late final languageLookup = LanguageLookup(
    catalog: LanguageCatalog.load(),
    fonts: fonts,
    fontCatalog: FontCatalog.load(),
    askGemini: (name) async {
      if (settings.geminiKey.isEmpty) {
        throw const LookupException('Add a Gemini API key in Settings first');
      }
      final client = http.Client();
      try {
        return await askGeminiForLanguage(
          client,
          apiKey: settings.geminiKey,
          model: settings.geminiModel,
          name: name,
        );
      } finally {
        client.close();
      }
    },
  );
  late final durations = DurationCache(prefs, media);
  final Playback player;
  final activeIndex = ValueNotifier<int>(-1);
  final translationActiveIndex = ValueNotifier<int>(-1);

  /// The playback position in seconds.
  final seconds = ValueNotifier<double>(0);

  Recording? recording;
  List<Cue> cues = const [];

  /// The language shown on the Translation tab.
  String translationLang = englishLang;

  /// The open recording's translation into [translationLang].
  List<Cue> translatedCues = const [];

  /// The transcript with readings above its kanji, or empty when it has none.
  List<Cue> furiganaCues = const [];

  /// Whether fullscreen subtitles split long lines, and the language that
  /// choice was made for. Null follows the language's setting.
  ({String lang, bool split})? subtitleSplit;

  /// Where fullscreen subtitles in [language] are cut, or null when they are
  /// not.
  int? subtitleSplitAt(Language language) {
    final choice = subtitleSplit;
    final split = choice != null && choice.lang == language.code
        ? choice.split
        : language.splitLines;
    return split ? language.lineChars : null;
  }

  /// The open recording's translation with readings above its kanji, or
  /// empty when it has none.
  List<Cue> translationFuriganaCues = const [];

  /// The language shown on the Summary tab.
  String summaryLang = englishLang;

  /// The open recording's summary in [summaryLang].
  String? summary;
  List<Note> notes = const [];
  Map<String, String> speakerNames = const {};
  Map<String, String> speakerOverrides = const {};

  /// The separate recordings the open recording was mixed from.
  List<Track> tracks = const [];

  /// For each unnamed speaker in the open recording's transcript, the name
  /// of the track they talk over, as [unnamedSuggestions] finds it.
  Map<String, String> suggestedNames = const {};

  /// The open recording's speakers a model can suggest names for.
  List<String> speakersToName = const [];

  /// The names a model suggested for the open recording's speakers that
  /// still have none.
  Map<String, NameSuggestion> nameSuggestions = const {};

  /// Whether the open recording's offer to suggest names is turned down.
  bool nameHintHidden = false;

  /// Whether the open recording's track names bar is closed.
  bool trackNamesHidden = false;
  String? loadError;

  /// Whether the open recording is being converted so it can play.
  bool preparing = false;

  /// How far that conversion is, from 0 to 1, or null when not known.
  final preparingProgress = ValueNotifier<double?>(null);

  /// Whether the open video's picture cannot be shown, so only its sound
  /// plays.
  bool pictureUnavailable = false;

  /// The latest job per kind, target and language, kept after it ends so its
  /// outcome can be shown. The target is a recording's or folder's path. The
  /// language is the one a translation or summary is in, else null.
  final _jobs = <(JobKind, String, String?), Job>{};

  /// The name of the language each job works in, if any.
  final _jobLanguages = Expando<String>();

  /// Called when a job starts and when it ends, with its kind and target.
  /// A start also has the name of the language the job works in, if any.
  void Function(JobKind kind, String target, Job job, {String? language})?
  onJobStarted;
  void Function(JobKind kind, String target, Job job)? onJobFinished;

  /// How many jobs have ended.
  int jobsEnded = 0;

  late final StreamSubscription<Duration> _positionSub;
  late final StreamSubscription<void> _completedSub;
  late final StreamSubscription<bool> _playingSub;
  DateTime _lastPersist = DateTime.fromMillisecondsSinceEpoch(0);

  double get speed => prefs.getDouble(_speedKey) ?? 1.0;

  /// Opens [r] at [position]. Resolves once it is loaded, or once it starts
  /// converting when Android cannot play it as it is.
  Future<void> open(Recording r, {Duration position = Duration.zero}) {
    final opening = _opening = Completer<void>();
    final current = r.file.existsSync() ? library.describe(r.file) : r;
    return Future.any([_load(current, position, opening), opening.future]);
  }

  /// The current [open], completed when its recording starts converting.
  Completer<void>? _opening;

  /// How far each running playback conversion is, by recording path.
  final _converting = <String, double?>{};

  /// The files to play being found or made, by recording path.
  final _sources = <String, Future<PlaybackSource>>{};

  /// Where the recording being converted starts once it can play.
  Duration _startAt = Duration.zero;

  /// The unloading of the recording that was open before the one being
  /// converted.
  Future<void>? _unloading;

  /// Where the open recording is, or starts once it is converted.
  Duration get position => preparing ? _startAt : player.position;

  /// Whether the open recording can be played now.
  bool get playable => !preparing && loadError == null;

  void _onConverting(String relPath, double? done) {
    _converting[relPath] = done;
    if (recording?.relPath == relPath) _showPreparing(done);
  }

  void _showPreparing(double? done) {
    preparingProgress.value = done;
    if (preparing) return;
    preparing = true;
    _unloading = player.stop();
    _updateActive(_startAt);
    notifyListeners();
    if (_opening case final opening? when !opening.isCompleted) {
      opening.complete();
    }
  }

  Future<PlaybackSource> _sourceOf(Recording r) => _sources[r.relPath] ??=
      playbackSource(
        library,
        media.fresh(),
        r.file,
        onConverting: (done) => _onConverting(r.relPath, done),
      ).whenComplete(() {
        _sources.remove(r.relPath);
        _converting.remove(r.relPath);
      });

  Future<void> _load(
    Recording r,
    Duration position,
    Completer<void> opening,
  ) async {
    final before = recording;
    recording = r;
    _startAt = position;
    audio.reset();
    subtitleSplit = null;
    final translating = runningLangs(JobKind.translate, r.relPath);
    translationLang = translating.isNotEmpty
        ? translating.first
        : _firstTranslationLang(r);
    final summarizing = runningLangs(JobKind.summary, r.relPath);
    final preferred = settings.translateLang;
    summaryLang = summarizing.isNotEmpty
        ? summarizing.first
        : r.summaries.isEmpty || r.summaries.contains(preferred)
        ? preferred
        : r.summaries.contains(translationLang)
        ? translationLang
        : r.summaries.first;
    _loadSidecars();
    activeIndex.value = -1;
    translationActiveIndex.value = -1;
    loadError = null;
    preparing = false;
    pictureUnavailable = false;
    notifyListeners();
    await prefs.setString(_lastAudioKey, r.relPath);
    await prefs.setInt(_lastPositionKey, position.inMilliseconds);
    bool isCurrent() =>
        identical(_opening, opening) && recording?.relPath == r.relPath;
    try {
      if (_converting.containsKey(r.relPath)) {
        _showPreparing(_converting[r.relPath]);
      }
      final source = await _sourceOf(r);
      if (!isCurrent()) return;
      if (preparing) await _unloading;
      if (!isCurrent()) return;
      preparing = false;
      pictureUnavailable = source.pictureUnavailable;
      await _loadFile(r, source.file, _startAt);
      for (final file in {r.file.path, ?before?.file.path}) {
        audio.deleteOldCopies(File(file));
      }
      notifyListeners();
    } on PlaybackException catch (e) {
      if (!isCurrent()) return;
      loadError = e.message;
      notifyListeners();
    } on MediaException {
      if (!isCurrent()) return;
      preparing = false;
      loadError = 'This file could not be converted for playback';
      notifyListeners();
    }
  }

  Future<void> _loadFile(Recording r, File file, Duration position) async {
    final folder = r.file.parent.path;
    await player.load(
      file,
      label: (
        id: r.relPath,
        title: r.name,
        album: folder == library.root.path ? null : p.basename(folder),
      ),
      position: position,
    );
    await player.setSpeed(speed);
  }

  /// The sound the open recording plays with.
  late final audio = RecordingAudio(
    library: library,
    media: media,
    settings: settings,
    player: player,
    openRecording: () => playable ? recording : null,
    sourceOf: _sourceOf,
    load: _loadFile,
  )..addListener(notifyListeners);

  /// The language [r] opens on: the preferred one when [r] has it or has
  /// no translation, else the first it has.
  String _firstTranslationLang(Recording r) {
    final preferred = translateLangFor(r);
    return r.translations.isEmpty || r.translations.contains(preferred)
        ? preferred
        : r.translations.first;
  }

  /// The language preselected for translating [r]: the preferred one, or
  /// another when that is [r]'s own language.
  String translateLangFor(Recording r) => _translateLangFrom(r.lang);

  String _translateLangFrom(String spoken) {
    final preferred = settings.translateLang;
    if (preferred != spoken && languages.contains(preferred)) return preferred;
    if (spoken != englishLang) return englishLang;
    return languages.all.map((l) => l.code).firstWhere((c) => c != spoken);
  }

  /// [plan] as it would run now: with the default languages in Settings
  /// filled in, without languages that have left the list, and without
  /// transcription when that is not set up.
  ImportPlan settledPlan(ImportPlan plan) {
    final settled = plan.settled(
      transcribeLang: transcribeLang,
      translateLang: settings.translateLang,
      translateLangFor: _translateLangFrom,
      listed: languages.contains,
    );
    return settled.copyWith(
      transcribe:
          settled.transcribe &&
          transcriberFor(settled.lang, settled.transcribeWith).$1 != null,
    );
  }

  /// Shows the translation in [lang], and the summary in [lang] too when
  /// there is one.
  void showTranslation(String lang) {
    if (lang == translationLang) return;
    translationLang = lang;
    if (recording?.summaries.contains(lang) ?? false) summaryLang = lang;
    _loadSidecars();
    notifyListeners();
  }

  /// Shows the summary in [lang], and the translation into [lang] too when
  /// there is one.
  void showSummary(String lang) {
    if (lang == summaryLang) return;
    summaryLang = lang;
    if (recording?.translations.contains(lang) ?? false) {
      translationLang = lang;
    }
    _loadSidecars();
    notifyListeners();
  }

  void _loadSidecars() {
    final file = recording!.file;
    cues = _readCues(file, Sidecar.transcriptSrt);
    final translation = library.translationFile(file, translationLang);
    translatedCues = translation.existsSync()
        ? parseSrt(translation.readAsStringSync())
        : const [];
    furiganaCues = _readCues(file, Sidecar.furigana);
    final readings = library.translationFuriganaFile(file, translationLang);
    translationFuriganaCues = readings.existsSync()
        ? parseSrt(readings.readAsStringSync())
        : const [];
    final summaryFile = library.summaryFile(file, summaryLang);
    summary = summaryFile.existsSync() ? summaryFile.readAsStringSync() : null;
    final meta = readMeta(library, file);
    speakerNames = meta.speakerNames;
    speakerOverrides = meta.speakerOverrides;
    notes = meta.notes;
    tracks = meta.tracks;
    suggestedNames = unnamedSuggestions(cues, meta);
    speakersToName = cues.isEmpty ? const [] : namesWanted(cues, meta);
    nameSuggestions = {
      for (final MapEntry(:key, :value) in meta.nameSuggestions.entries)
        if (speakersToName.contains(key)) key: value,
    };
    nameHintHidden = meta.nameHintHidden;
    trackNamesHidden = meta.trackNamesHidden;
    _updateActive(position);
  }

  List<Cue> _readCues(File recording, Sidecar key) {
    final srt = library.sidecarFile(recording, key);
    return srt.existsSync() ? parseSrt(srt.readAsStringSync()) : const [];
  }

  /// Closes the open recording and forgets it as the one to restore.
  Future<void> close() async {
    final closed = recording;
    audio.reset();
    await player.stop();
    if (closed != null) audio.deleteOldCopies(closed.file);
    recording = null;
    subtitleSplit = null;
    cues = const [];
    translatedCues = const [];
    furiganaCues = const [];
    translationFuriganaCues = const [];
    summary = null;
    notes = const [];
    loadError = null;
    notifyListeners();
    await prefs.remove(_lastAudioKey);
  }

  /// Reopens the open recording at [file], its location after a rename or
  /// move, keeping the playback position.
  Future<void> reopenAt(File file) {
    return open(library.describe(file), position: position);
  }

  /// Applies [change] to the open recording's stored files, then reloads
  /// them.
  void edit(void Function(TranscriptEditor editor) change) {
    change(TranscriptEditor(library, recording!.file));
    _loadSidecars();
    notifyListeners();
  }

  /// The picture attached to [note] in the open recording, if any.
  File? noteImageOf(Note note) => noteImage(library, recording!.file, note);

  /// Adds [note] to the open recording, or replaces the note with its id.
  /// [newImage] becomes its picture, and [removeImage] drops the one it has.
  void saveNote(Note note, {File? newImage, bool removeImage = false}) {
    final file = recording!.file;
    var saved = note;
    if (newImage != null || removeImage) {
      removeNoteImage(library, file, note);
      saved = note.withImage(
        newImage == null
            ? null
            : storeNoteImage(library, file, newImage, note.id),
      );
    }
    writeNotes(library, file, [
      for (final n in notes)
        if (n.id != note.id) n,
      saved,
    ]);
    _loadSidecars();
    notifyListeners();
  }

  void deleteNote(Note note) {
    removeNoteImage(library, recording!.file, note);
    writeNotes(library, recording!.file, [
      for (final n in notes)
        if (n.id != note.id) n,
    ]);
    _loadSidecars();
    notifyListeners();
  }

  bool get anyJobRunning =>
      _jobs.values.any((job) => job.state == JobState.running);

  /// Whether a job is running on the recording at [relPath].
  bool recordingBusy(String relPath) => _jobs.entries.any(
    (e) => e.key.$2 == relPath && e.value.state == JobState.running,
  );

  /// The jobs running on the recording at [relPath], with the name of the
  /// language each works in, if any.
  List<({JobKind kind, String? language, Job job})> runningOn(
    String relPath,
  ) => [
    for (final MapEntry(key: (kind, target, _), value: job) in _jobs.entries)
      if (target == relPath && job.state == JobState.running)
        (kind: kind, language: _jobLanguages[job], job: job),
  ];

  /// Why a job could not start: another job is working on the same
  /// recordings.
  static const busyMessage = 'Wait for the running job to finish';

  /// Whether a folder summary is running on [folder].
  bool _folderSummaryOn(Directory folder) => _jobs.entries.any(
    (e) =>
        (e.key.$1 == JobKind.folderFlat ||
            e.key.$1 == JobKind.folderHierarchical) &&
        e.key.$2 == folder.path &&
        e.value.state == JobState.running,
  );

  /// Whether a job is running on [folder] or on a recording inside it.
  bool folderBusy(Directory folder) {
    final prefix = '${p.basename(folder.path)}/';
    return _jobs.entries.any(
      (e) =>
          e.value.state == JobState.running &&
          (e.key.$2 == folder.path || e.key.$2.startsWith(prefix)),
    );
  }

  /// The latest [kind] job on [target], in [lang] for a translation or
  /// summary.
  Job? jobFor(JobKind kind, String target, {String? lang}) =>
      _jobs[(kind, target, lang)];

  /// The languages that [kind] jobs on [target] are running in.
  Set<String> runningLangs(JobKind kind, String target) => {
    for (final MapEntry(key: (k, t, lang), value: job) in _jobs.entries)
      if (k == kind && t == target && lang != null)
        if (job.state == JobState.running) lang,
  };

  /// Deletes what [kind] made for the open recording: the transcript with
  /// its readings and speaker fixes, the translation into [lang] with its
  /// voice-over, or the voice-over or summary in [lang].
  void deleteOutput(JobKind kind, {String? lang}) {
    final open = recording;
    if (open == null) return;
    final file = open.file;
    final files = switch (kind) {
      JobKind.transcribe => [
        for (final key in [
          Sidecar.transcriptSrt,
          Sidecar.transcriptTxt,
          Sidecar.furigana,
        ])
          library.sidecarFile(file, key),
      ],
      JobKind.translate => [
        library.translationFile(file, lang!),
        library.translationFuriganaFile(file, lang),
      ],
      JobKind.summary => [library.summaryFile(file, lang!)],
      _ => const <File>[],
    };
    for (final f in files) {
      if (f.existsSync()) f.deleteSync();
    }
    if (kind == JobKind.translate || kind == JobKind.voiceOver) {
      deleteVoiceOver(library, file, lang!);
      _jobs.remove((JobKind.voiceOver, open.relPath, lang));
      if (audio.chosen == lang) {
        unawaited(audio.play(null).catchError((Object _) {}));
      }
      audio.deleteOldCopies(file);
    }
    if (kind == JobKind.transcribe) {
      updateMeta(
        library,
        file,
        (m) => m.copyWith(speakerOverrides: {}, nameSuggestions: {}),
      );
    }
    _jobs.remove((kind, open.relPath, lang));
    recording = library.describe(file);
    _loadSidecars();
    notifyListeners();
  }

  /// Runs [job], which works on [name], a download or a backup, and on no
  /// recording.
  Future<void> runAppJob(JobKind kind, String name, Job job) async {
    onJobStarted?.call(kind, name, job);
    await job.run();
    onJobFinished?.call(kind, name, job);
  }

  bool isRunning(JobKind kind, String target) =>
      jobFor(kind, target)?.state == JobState.running;

  void _start(
    JobKind kind,
    String target,
    Job job, {
    String? lang,
    String? language,
  }) {
    final name =
        language ?? (lang == null ? null : languages.resolve(lang).name);
    _jobs[(kind, target, lang)] = job;
    _jobLanguages[job] = name;
    onJobStarted?.call(kind, target, job, language: name);
    notifyListeners();
    job.run().then((_) {
      onJobFinished?.call(kind, target, job);
      jobsEnded++;
      final open = recording;
      if (open != null) {
        final now = recording = library.describe(open.file);
        translationLang = _langToShow(
          JobKind.translate,
          translationLang,
          before: open.translations,
          now: now.translations,
          finished: lang,
        );
        summaryLang = _langToShow(
          JobKind.summary,
          summaryLang,
          before: open.summaries,
          now: now.summaries,
          finished: lang,
        );
        _loadSidecars();
        if (kind == JobKind.voiceOver &&
            job.state == JobState.done &&
            target == open.relPath) {
          if (lang == audio.chosen) {
            unawaited(audio.play(lang).catchError((Object _) {}));
          }
          audio.deleteOldCopies(open.file);
        }
      }
      notifyListeners();
    });
  }

  /// The language to show now that the open recording's [kind] outputs went
  /// from [before] to [now]: [shown], unless it has no output, no job is
  /// making one, and there is a new one in another language. [finished] is
  /// preferred among the new ones.
  String _langToShow(
    JobKind kind,
    String shown, {
    required List<String> before,
    required List<String> now,
    required String? finished,
  }) {
    if (now.contains(shown)) return shown;
    if (runningLangs(kind, recording!.relPath).contains(shown)) return shown;
    final added = [
      for (final code in now)
        if (!before.contains(code)) code,
    ];
    if (added.isEmpty) return shown;
    return added.contains(finished) ? finished! : added.first;
  }

  /// The language preselected for new transcriptions, or [defaultLang] when
  /// the chosen one has left the list.
  String get transcribeLang {
    final code = settings.transcribeLang;
    return languages.contains(code) ? code : defaultLang;
  }

  /// The local model that transcribes [lang], or null when Gemini does.
  /// [provider] is the one chosen, or null for the default in Settings.
  LocalModel? localModelFor(String lang, [TranscriptionProvider? provider]) =>
      (provider ?? settings.transcriptionProvider) ==
          TranscriptionProvider.local
      ? localModels.modelFor(lang)
      : null;

  /// Why [lang] cannot be transcribed at all, or null when it can: it has no
  /// local model and there is no Gemini key.
  String? untranscribable(String lang) =>
      settings.geminiKey.isEmpty && localModels.modelFor(lang) == null
      ? 'There is no local model for ${languages.resolve(lang).name}. Add a '
            'Gemini API key in Settings to transcribe it.'
      : null;

  /// What transcribes [lang] when [provider] is chosen, as [localModelFor]
  /// takes it, or a message naming the setting it still needs.
  (Transcriber?, String?) transcriberFor(
    String lang, [
    TranscriptionProvider? provider,
  ]) {
    if (localModelFor(lang, provider) case final model?) {
      return (LocalTranscriber(localModels, model, media: media.fresh()), null);
    }
    if (settings.geminiKey.isEmpty) return (null, TextProvider.gemini.noKey);
    return (
      GeminiTranscriber(
        apiKey: settings.geminiKey,
        model: settings.geminiModel,
        media: media.fresh(),
      ),
      null,
    );
  }

  /// Starts transcribing [r] in [lang] with [provider], or the default in
  /// Settings, first saving [context] as the note about it when given.
  /// Returns a message instead when a setting is missing or a folder summary
  /// is working through [r]'s folder. Does nothing while [r] is being
  /// transcribed.
  String? startTranscription(
    Recording r,
    String lang, {
    TranscriptionProvider? provider,
    String? context,
  }) {
    final (transcriber, problem) = transcriberFor(lang, provider);
    if (transcriber == null) return problem;
    if (isRunning(JobKind.transcribe, r.relPath)) return null;
    if (_folderSummaryOn(r.file.parent)) return busyMessage;
    if (context != null) library.writeContext(r.file, context);
    _start(
      JobKind.transcribe,
      r.relPath,
      TranscriptionJob(
        library: library,
        recording: r,
        language: languages.resolve(lang),
        transcriber: transcriber,
      ),
      language: languages.resolve(lang).name,
    );
    return null;
  }

  /// Starts translating [r] into [lang], into English first when
  /// [viaEnglish], with the user's [instructions] for this translation.
  /// Returns a message instead when a setting is missing or a folder
  /// summary is working through [r]'s folder. Does nothing while a
  /// translation of [r] into [lang] runs.
  String? startTranslation(
    Recording r,
    String lang, {
    bool viaEnglish = false,
    String instructions = '',
  }) {
    final (generator, problem) = TextGenerator.fromSettings(settings);
    if (generator == null) return problem;
    if (runningLangs(JobKind.translate, r.relPath).contains(lang)) return null;
    if (_folderSummaryOn(r.file.parent)) return busyMessage;
    _start(
      JobKind.translate,
      r.relPath,
      TranslationJob(
        library: library,
        recording: r.file,
        generator: generator,
        languages: languages,
        to: lang,
        viaEnglish: viaEnglish,
        instructions: instructions,
      ),
      lang: lang,
    );
    return null;
  }

  /// Starts summarizing [r] in [lang], translating it first when needed.
  /// Returns a message instead when a setting is missing or a folder
  /// summary is working through [r]'s folder. Does nothing while a summary
  /// of [r] in [lang] runs. [instructions] are the user's notes for this
  /// summary.
  String? startSummary(Recording r, String lang, {String instructions = ''}) {
    final (generator, problem) = TextGenerator.fromSettings(settings);
    if (generator == null) return problem;
    if (runningLangs(JobKind.summary, r.relPath).contains(lang)) return null;
    if (_folderSummaryOn(r.file.parent)) return busyMessage;
    _start(
      JobKind.summary,
      r.relPath,
      SummaryJob(
        library: library,
        recording: r.file,
        generator: generator,
        languages: languages,
        lang: lang,
        instructions: instructions,
      ),
      lang: lang,
    );
    return null;
  }

  /// Starts reading [r]'s translation into [lang] aloud. With
  /// [keepUnchanged], what the current voice-over already says is kept. An
  /// unfinished one is carried on with the model it began with, or with
  /// [startOver] has its saved speech deleted. Returns a message instead when
  /// a setting is missing or that translation is being made. Does nothing
  /// while a voice-over of [r] in [lang] is being made.
  String? startVoiceOver(
    Recording r,
    String lang, {
    bool keepUnchanged = false,
    bool startOver = false,
  }) {
    if (settings.geminiKey.isEmpty) return TextProvider.gemini.noKey;
    if (runningLangs(JobKind.voiceOver, r.relPath).contains(lang)) return null;
    if (runningLangs(JobKind.translate, r.relPath).contains(lang) ||
        _folderSummaryOn(r.file.parent)) {
      return busyMessage;
    }
    if (startOver) deleteSavedSpeech(library, r.file, lang);
    final model =
        savedSpeech(
          library,
          r.file,
          lang,
          voiceOverPassages(library, r.file, lang),
        )?.model ??
        settings.voiceModel;
    _start(
      JobKind.voiceOver,
      r.relPath,
      VoiceOverJob(
        library: library,
        recording: r.file,
        lang: lang,
        apiKey: settings.geminiKey,
        model: model,
        dailyLimit: settings.voiceLimit(model),
        onDailyLimit: (limit) =>
            unawaited(settings.setVoiceLimit(model, limit)),
        media: media.fresh(),
        keepUnchanged: keepUnchanged,
        clientFactory: httpClient,
      ),
      lang: lang,
    );
    return null;
  }

  ({List<LibraryVoice> voices, String key, DateTime at})? _voiceLibrary;

  /// The voices in Gemini's voice library, asked for at most once an hour.
  Future<List<LibraryVoice>> voiceLibrary() async {
    final key = settings.geminiKey;
    final had = _voiceLibrary;
    if (had != null &&
        had.key == key &&
        DateTime.now().difference(had.at) < const Duration(hours: 1)) {
      return had.voices;
    }
    final client = httpClient();
    try {
      final voices = await GeminiClient(
        apiKey: key,
        client: client,
      ).listVoices();
      _voiceLibrary = (voices: voices, key: key, at: DateTime.now());
      return voices;
    } finally {
      client.close();
    }
  }

  /// Gives [speaker] the voice called [name] in the open recording's
  /// voice-overs.
  void setVoice(String speaker, String name) =>
      _updateOpenMeta((m) => m.copyWith(voices: {...m.voices, speaker: name}));

  /// The steps chosen at import that are still being worked through.
  late final ImportRuns imports = ImportRuns(
    recordingAt: (relPath) {
      final file = library.recordingAt(relPath);
      return file == null ? null : library.describe(file);
    },
    startStep: (r, run, step) => switch (step.kind) {
      StepKind.download => 'The download cannot run again',
      StepKind.transcribe => startTranscription(
        r,
        step.lang,
        provider: run.plan.transcribeWith,
        context: run.plan.context.trim().isEmpty ? null : run.plan.context,
      ),
      StepKind.translate => startTranslation(
        r,
        step.lang,
        instructions: run.plan.translateInstructions,
      ),
      StepKind.voiceOver => startVoiceOver(r, step.lang),
      StepKind.summarize => startSummary(
        r,
        step.lang,
        instructions: run.plan.summaryInstructions,
      ),
    },
    jobOf: (r, step) => switch (step.kind) {
      StepKind.download => null,
      StepKind.transcribe => jobFor(JobKind.transcribe, r.relPath),
      StepKind.translate => jobFor(
        JobKind.translate,
        r.relPath,
        lang: step.lang,
      ),
      StepKind.voiceOver => jobFor(
        JobKind.voiceOver,
        r.relPath,
        lang: step.lang,
      ),
      StepKind.summarize => jobFor(JobKind.summary, r.relPath, lang: step.lang),
    },
    startDownload: (run) {
      final job = linkImports.jobFor(run);
      _start(JobKind.linkImport, run.relPath, job);
      return job;
    },
    onFailed: (run, index) => onImportStepFailed?.call(run, index),
  )..addListener(notifyListeners);

  late final linkImports = LinkImports(
    library: library,
    runs: imports,
    media: media,
    downloader: downloader,
    httpClient: httpClient,
  );

  /// Called when a step chosen at import fails.
  void Function(ImportRun run, int index)? onImportStepFailed;

  /// Starts asking a model for names for the open recording's unnamed
  /// speakers. Returns a message instead when a setting is missing or
  /// another job is working on the recording.
  String? startNameSuggestions() {
    final open = recording;
    if (open == null) return null;
    final (generator, problem) = TextGenerator.fromSettings(settings);
    if (generator == null) return problem;
    if (recordingBusy(open.relPath)) return busyMessage;
    _updateOpenMeta((m) => m.copyWith(nameHintHidden: true));
    _start(
      JobKind.speakerNames,
      open.relPath,
      SpeakerNamesJob(
        library: library,
        recording: open.file,
        generator: generator,
        clientFactory: httpClient,
      ),
    );
    return null;
  }

  /// Names the open recording's speakers in [names] and drops every name
  /// suggestion.
  void useNameSuggestions(Map<String, String> names) {
    edit((e) => e.setSpeakerNames(names));
    dismissNameSuggestions();
  }

  /// Drops the open recording's name suggestions.
  void dismissNameSuggestions() => _updateOpenMeta(
    (m) => m.copyWith(nameSuggestions: {}, nameHintHidden: true),
  );

  /// Turns down the offer to suggest names for the open recording.
  void hideNameHint() =>
      _updateOpenMeta((m) => m.copyWith(nameHintHidden: true));

  /// Closes the open recording's track names bar.
  void hideTrackNames() =>
      _updateOpenMeta((m) => m.copyWith(trackNamesHidden: true));

  void _updateOpenMeta(RecordingMeta Function(RecordingMeta) change) {
    final open = recording;
    if (open == null) return;
    updateMeta(library, open.file, change);
    _loadSidecars();
    notifyListeners();
  }

  /// Starts summarizing [folder], transcribing its untranscribed recordings
  /// in [lang] first, with [provider] or the default in Settings. Returns a
  /// message instead when a setting is missing or another job is running in
  /// [folder].
  String? startFolderSummary(
    Directory folder,
    FolderSummaryMode mode,
    String lang, {
    TranscriptionProvider? provider,
  }) {
    final (generator, problem) = TextGenerator.fromSettings(settings);
    if (generator == null) return problem;
    if (folderBusy(folder)) return busyMessage;
    final (transcriber, missing) = transcriberFor(lang, provider);
    if (transcriber == null &&
        library.recordingsIn(folder).any((r) => !r.hasTranscript)) {
      return untranscribable(lang) ?? missing;
    }
    _start(
      folderJobKind(mode),
      folder.path,
      FolderSummaryJob(
        library: library,
        folder: folder,
        mode: mode,
        language: languages.resolve(lang),
        languages: languages,
        generator: generator,
        transcriber: transcriber,
      ),
    );
    return null;
  }

  /// Starts joining and re-cutting [recording]'s family into chunks of
  /// [targetSeconds], none longer than [maxSeconds].
  RechunkJob startRechunk(
    Recording recording,
    double targetSeconds,
    double maxSeconds,
  ) {
    final job = RechunkJob(
      library: library,
      recording: recording.file,
      targetSeconds: targetSeconds,
      maxSeconds: maxSeconds,
      media: media.fresh(),
    );
    _start(JobKind.rechunk, recording.relPath, job);
    return job;
  }

  /// Starts saving [range] of [recording] as a new recording named
  /// [outputStem].
  TrimJob startTrim(Recording recording, TrimRange range, String outputStem) {
    final job = TrimJob(
      library: library,
      recording: recording,
      range: range,
      outputStem: outputStem,
      media: media.fresh(),
    );
    _start(JobKind.trim, recording.relPath, job);
    return job;
  }

  /// Starts joining [parts] into one recording named [outputStem].
  CombineJob startCombine(
    List<CombinePart> parts,
    SpeakerMapping mapping,
    String outputStem, {
    CombineMode mode = CombineMode.append,
  }) {
    final job = CombineJob(
      library: library,
      parts: parts,
      mapping: mapping,
      outputStem: outputStem,
      media: media.fresh(),
      mode: mode,
    );
    _start(JobKind.combine, parts.first.file.parent.path, job);
    return job;
  }

  /// Starts making a video of [recording] at [output], as [options] say, with
  /// the app's branding in the dark scheme [colors].
  VideoJob startVideo(
    Recording recording,
    File output,
    RecordingShareOptions options, {
    required ColorScheme colors,
  }) {
    final job = VideoJob(
      library: library,
      recording: recording,
      languages: languages,
      media: media.fresh(),
      video: output,
      colors: colors,
      options: options,
      fonts: fonts,
    );
    _start(JobKind.video, recording.relPath, job);
    return job;
  }

  /// Reopens the recording that was open last, paused at its last position.
  Future<void> restore() async {
    final rel = prefs.getString(_lastAudioKey);
    final file = rel == null ? null : library.recordingAt(rel);
    if (file == null) return;
    await open(
      library.describe(file),
      position: Duration(milliseconds: prefs.getInt(_lastPositionKey) ?? 0),
    );
  }

  Future<void> setSpeed(double value) async {
    await prefs.setDouble(_speedKey, value);
    await player.setSpeed(value);
    notifyListeners();
  }

  /// Moves to [position], or starts there once the recording is converted.
  Future<void> seek(Duration position) async {
    if (!preparing) return player.seek(position);
    _startAt = position;
    _updateActive(position);
  }

  void seekAndPlay(double seconds) {
    seek(Duration(milliseconds: (seconds * 1000).round()));
    if (playable) player.play();
  }

  void seekBy(Duration delta) {
    if (playable) player.seek(skipTarget(player, delta));
  }

  void persistPosition() {
    if (recording == null || preparing || audio.switching) return;
    prefs.setInt(_lastPositionKey, player.position.inMilliseconds);
  }

  void _updateActive(Duration position) {
    final seconds = position.inMilliseconds / 1000;
    this.seconds.value = seconds;
    activeIndex.value = activeCueIndex(cues, seconds);
    translationActiveIndex.value = activeCueIndex(translatedCues, seconds);
  }

  void _onPosition(Duration position) {
    if (preparing || audio.switching) return;
    _updateActive(position);
    final now = DateTime.now();
    if (player.playing &&
        now.difference(_lastPersist) > const Duration(seconds: 1)) {
      _lastPersist = now;
      persistPosition();
    }
  }

  @override
  void dispose() {
    _positionSub.cancel();
    _completedSub.cancel();
    _playingSub.cancel();
    player.dispose();
    activeIndex.dispose();
    translationActiveIndex.dispose();
    seconds.dispose();
    preparingProgress.dispose();
    audio.dispose();
    super.dispose();
  }
}
