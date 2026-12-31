import 'package:material_ui/material_ui.dart';

import '../jobs/job.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../library/library_search.dart';
import '../library/notes.dart';
import '../on_screen_text/screen_text.dart';
import '../on_screen_text/on_screen_text_sheet.dart';
import '../session.dart';
import '../settings/settings.dart';
import '../subtitles/srt.dart';
import '../subtitles/subtitle_tracks.dart';
import '../ui/notice.dart';
import 'recording_search.dart';
import 'search.dart';

enum RecordingTab {
  transcript('Transcript', 'transcript', JobKind.transcribe),
  translation('Translation', 'translation', JobKind.translate),
  summary('Summary', 'summary', JobKind.summary);

  const RecordingTab(this.label, this.noun, this.kind);

  final String label;
  final String noun;
  final JobKind kind;
}

/// What is typed and chosen in a recording's panels before a job starts.
class PanelDraft {
  PanelDraft(this._session, this._recording);

  final Session _session;
  final Recording _recording;

  /// Starts as the recording's saved note.
  late String note = _session.library.contextOf(_recording.file);

  /// Starts as the default in Settings.
  late String transcribeLang = _session.transcribeLang;

  /// Null for the default in Settings.
  TranscriptionProvider? transcribeWith;

  /// Whether transcribing also detects on-screen text.
  bool findText = false;

  /// For the next translation.
  String instructions = '';

  /// Raised when [instructions] are cleared.
  int instructionsRound = 0;
}

/// What the recording screen shows of the open recording: its tab, search,
/// selected lines and drafts.
class RecordingView extends ChangeNotifier {
  RecordingView(this.session, {required this.onOpenSettings}) {
    search.addListener(notifyListeners);
  }

  static const englishFirstNote =
      'Translating to English first usually gives a better translation.';

  final Session session;
  final VoidCallback onOpenSettings;
  final search = RecordingSearch();

  RecordingTab tab = RecordingTab.transcript;

  /// Null when not selecting.
  Set<LineRef>? selection;

  /// The tabs whose content has scrolled up under their strip.
  final _scrolledUnder = <RecordingTab>{};
  PanelDraft? _draft;
  String? _draftPath;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    search.dispose();
    super.dispose();
  }

  void _update(VoidCallback change) {
    if (_disposed) return;
    change();
    notifyListeners();
  }

  /// Drops the selection and the place in the search.
  void reset() {
    search.restart();
    selection = null;
  }

  bool isScrolledUnder(RecordingTab tab) => _scrolledUnder.contains(tab);

  /// Takes effect after the current frame.
  void setScrolledUnder(RecordingTab tab, bool under) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isScrolledUnder(tab) == under) return;
      _update(
        () => under ? _scrolledUnder.add(tab) : _scrolledUnder.remove(tab),
      );
    });
  }

  /// Stops selecting when [lines] is empty.
  void select(Set<LineRef> lines) =>
      _update(() => selection = lines.isEmpty ? null : lines);

  void clearSelection() => select(const {});

  void toggleLine(LineRef line) {
    final lines = {...?selection};
    if (!lines.remove(line)) lines.add(line);
    select(lines);
  }

  /// In reading order.
  List<LineRef> get selectedLines =>
      [...?selection]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);

  /// The lines shown on [tab], or null when it shows none.
  List<Cue>? _cuesOn(Recording recording, RecordingTab tab) => switch (tab) {
    .transcript =>
      recording.hasTranscript || session.screenTexts.isNotEmpty
          ? session.cues
          : null,
    .translation => recording.hasTranslation ? session.translatedCues : null,
    .summary => null,
  };

  List<Object> _rowsOn(RecordingTab tab, List<Cue> cues) =>
      transcriptRows(cues, session.notes, textsOn(tab));

  /// The on-screen text shown on [tab].
  List<ScreenText> textsOn(RecordingTab tab) => switch (tab) {
    .transcript => session.screenTexts,
    .translation => session.translatedTexts,
    .summary => const [],
  };

  List<SearchMatch> _find(Recording recording, RecordingTab tab, String query) {
    final cues = _cuesOn(recording, tab);
    if (cues == null) return const [];
    return findMatches(_rowsOn(tab, cues), cues, query);
  }

  /// The matches of the open search.
  List<SearchMatch> matchesOn(Recording recording, RecordingTab tab) =>
      search.isOpen ? _find(recording, tab, search.query) : const [];

  /// Null when no search is open.
  SearchHighlight? highlightOn(Recording recording, RecordingTab tab) {
    if (!search.isOpen) return null;
    final matches = matchesOn(recording, tab);
    return SearchHighlight(
      matches,
      tab == this.tab && matches.isNotEmpty
          ? search.current(matches.length)
          : -1,
    );
  }

  /// Opens [hit]'s recording at its time, with a search for [query] on that
  /// match. Returns the recording, or null when it is gone.
  Future<Recording?> openHit(LibraryHit hit, String query) async {
    final file = session.library.recordingAt(hit.relPath);
    if (file == null) return null;
    final recording = session.library.describe(file);
    final position = Duration(milliseconds: (hit.time * 1000).round());
    if (session.recording?.relPath == recording.relPath) {
      await session.seek(position);
    } else {
      await session.open(recording, position: position);
    }
    if (hit.source == HitSource.translation) session.showTranslation(hit.lang);
    if (_disposed) return null;
    tab = switch (hit.source) {
      .transcript || .screenText => .transcript,
      .translation => .translation,
      .note =>
        recording.hasTranscript || !recording.hasTranslation
            ? .transcript
            : .translation,
    };
    final rows = _rowsOn(tab, _cuesOn(recording, tab) ?? const []);
    final at = _find(recording, tab, query).indexWhere(
      (m) =>
          m.start == hit.start &&
          switch (rows[m.row]) {
            Note(:final id) => id == hit.noteId,
            ScreenText(:final id) => id == hit.screenTextId,
            _ => m.cue == hit.cue && m.item == hit.item,
          },
    );
    search.openAt(query, at < 0 ? 0 : at);
    return recording;
  }

  SubtitleTrack get subtitles => tab == RecordingTab.translation
      ? SubtitleTrack.translation(session.translationLang)
      : const SubtitleTrack.transcript();

  /// The language shown on the Translation or Summary [tab].
  String shownLang(RecordingTab tab) => tab == RecordingTab.summary
      ? session.summaryLang
      : session.translationLang;

  void show(RecordingTab tab, String lang) => tab == RecordingTab.summary
      ? session.showSummary(lang)
      : session.showTranslation(lang);

  /// What [tab] shows, with its language when it can be in several.
  String nounOf(RecordingTab tab) => tab == RecordingTab.transcript
      ? tab.noun
      : '${session.languages.resolve(shownLang(tab)).name} ${tab.noun}';

  /// The on-screen text that is not in the translation shown.
  int get untranslatedTexts =>
      session.screenTexts.length - session.translatedTexts.length;

  /// Whether the translation shown lacks the transcript, and has only on-screen
  /// text.
  bool lacksTranscript(Recording recording) =>
      recording.hasTranscript &&
      recording.lang != session.translationLang &&
      !recording.translations.contains(session.translationLang);

  /// The language a translation of [recording] cannot be in, if any.
  Set<String> untranslatableLang(Recording recording) => {
    if (recording.hasTranscript && !recording.hasScreenText) recording.lang,
  };

  /// Whether a translation of [recording] into [lang] has only on-screen text,
  /// since its transcript is in [lang].
  bool translatesTextsOnly(Recording recording, String lang) =>
      recording.hasTranscript && recording.lang == lang;

  static const textsOnlyNote =
      'The transcript is already in this language. This translates only the '
      'on-screen text.';

  /// The languages [recording] has a translation or summary in.
  List<String> langsOn(Recording recording, RecordingTab tab) =>
      tab == RecordingTab.summary
      ? recording.summaries
      : recording.translatedInto;

  bool hasContent(Recording recording, RecordingTab tab) =>
      tab == RecordingTab.transcript
      ? recording.hasTranscript
      : langsOn(recording, tab).contains(shownLang(tab));

  /// The languages a new translation or summary cannot be in.
  Set<String> takenLangs(Recording recording, RecordingTab tab) => {
    if (tab == RecordingTab.translation) ...untranslatableLang(recording),
    ...langsOn(recording, tab),
  };

  /// The language a new translation or summary starts on: the preferred one,
  /// else the first that is not taken.
  String? newLang(Recording recording, RecordingTab tab) {
    final taken = takenLangs(recording, tab);
    final preferred = tab == RecordingTab.translation
        ? session.translateLangFor(recording)
        : session.settings.translateLang;
    if (!taken.contains(preferred) && session.languages.contains(preferred)) {
      return preferred;
    }
    for (final l in session.languages.all) {
      if (!taken.contains(l.code)) return l.code;
    }
    return null;
  }

  /// What summarizing [recording] in [lang] does first, or null when nothing.
  String? summaryNote(Recording recording, String lang) =>
      !recording.hasTranscript ||
          recording.lang == lang ||
          recording.translations.contains(lang)
      ? null
      : 'This translates the recording into '
            '${session.languages.resolve(lang).name} first.';

  /// Whether [recording] would translate better through an English translation
  /// it does not have yet.
  bool suggestsEnglish(Recording recording, String lang) =>
      recording.hasTranscript &&
      lang != englishLang &&
      recording.lang != englishLang &&
      recording.lang != lang &&
      !recording.translations.contains(englishLang);

  /// The language the panel of [tab] offers: the one shown, unless its picker
  /// cannot offer it.
  String panelLang(Recording recording, RecordingTab tab) =>
      pickerLanguage(
        session.languages,
        shownLang(tab),
        exclude: tab == RecordingTab.translation
            ? untranslatableLang(recording)
            : const {},
      ) ??
      shownLang(tab);

  PanelDraft draftOf(Recording recording) {
    if (_draftPath != recording.relPath) {
      _draftPath = recording.relPath;
      _draft = PanelDraft(session, recording);
    }
    return _draft!;
  }

  void editDraft(Recording recording, void Function(PanelDraft draft) change) =>
      _update(() => change(draftOf(recording)));

  String transcribeLang(Recording recording) {
    final lang = draftOf(recording).transcribeLang;
    return pickerLanguage(session.languages, lang) ?? lang;
  }

  /// The latest job behind [tab], for the language shown.
  Job? jobOn(Recording recording, RecordingTab tab) => session.jobFor(
    tab.kind,
    recording.relPath,
    lang: tab == RecordingTab.transcript ? null : shownLang(tab),
  );

  /// Starts a translation or summary in the language the panel offers. A
  /// translation takes the draft's instructions and clears them.
  void startFromPanel(
    Recording recording,
    RecordingTab tab, {
    bool viaEnglish = false,
  }) {
    final lang = panelLang(recording, tab);
    if (lang != shownLang(tab)) show(tab, lang);
    var instructions = '';
    if (tab == RecordingTab.translation) {
      editDraft(recording, (draft) {
        instructions = draft.instructions;
        draft
          ..instructions = ''
          ..instructionsRound += 1;
      });
    }
    start(recording, tab, viaEnglish: viaEnglish, instructions: instructions);
  }

  /// Starts the job behind [tab], and says why when it cannot. [into] is a
  /// language other than the one shown. It is shown while the job runs, and
  /// dropped again if the job does not finish. With [newTextsOnly], a
  /// translation gets only the on-screen text it lacks.
  void start(
    Recording recording,
    RecordingTab tab, {
    String? lang,
    TranscriptionProvider? provider,
    String? note,
    String? into,
    bool viaEnglish = false,
    bool newTextsOnly = false,
    bool findText = false,
    String instructions = '',
  }) {
    if (_disposed) return;
    final previous = shownLang(tab);
    final target = into ?? previous;
    final hadContent = tab == RecordingTab.transcript
        ? recording.hasTranscript || session.screenTexts.isNotEmpty
        : langsOn(recording, tab).contains(target);
    final problem = switch (tab) {
      .transcript => session.startTranscription(
        recording,
        lang ?? transcribeLang(recording),
        provider: provider,
        context: note ?? draftOf(recording).note,
      ),
      .translation => session.startTranslation(
        recording,
        target,
        viaEnglish: viaEnglish,
        newTextsOnly: newTextsOnly,
        instructions: instructions,
      ),
      .summary => session.startSummary(recording, target),
    };
    if (problem != null) {
      showNotice(
        problem,
        action: problem == Session.busyMessage
            ? null
            : (label: 'Settings', onPressed: onOpenSettings),
      );
      return;
    }
    if (tab != RecordingTab.transcript) show(tab, target);
    final job = jobOn(recording, tab)!;
    final detectsAfter =
        findText &&
        session.localModelFor(lang ?? transcribeLang(recording), provider) !=
            null;
    if (findText && !detectsAfter) detectOnScreenText(session, recording);
    void onChange() {
      if (job.state == JobState.running) return;
      job.removeListener(onChange);
      if (detectsAfter && (job.state == JobState.done || job.hasNoSpeech)) {
        detectOnScreenText(session, recording);
      }
      if (_disposed) return;
      notifyListeners();
      final dropped =
          tab != RecordingTab.transcript &&
          target != previous &&
          job.state != JobState.done;
      if (dropped && shownLang(tab) == target) show(tab, previous);
      if (job.state == JobState.failed && (dropped || hadContent)) {
        showFailure('${tab.label} failed', detail: job.error);
      }
    }

    job.addListener(onChange);
  }
}
