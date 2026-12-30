import 'package:material_ui/material_ui.dart';

import '../jobs/job.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../library/library_search.dart';
import '../library/notes.dart';
import '../session.dart';
import '../settings/settings.dart';
import '../subtitles/srt.dart';
import '../subtitles/subtitle_tracks.dart';
import '../ui/notice.dart';
import 'recording_search.dart';
import 'search.dart';

/// The tabs of an open recording.
enum RecordingTab {
  transcript('Transcript', 'transcript', JobKind.transcribe),
  translation('Translation', 'translation', JobKind.translate),
  summary('Summary', 'summary', JobKind.summary);

  const RecordingTab(this.label, this.noun, this.kind);

  final String label;
  final String noun;
  final JobKind kind;
}

/// What is typed and chosen in the panels of a recording's tabs before a job
/// starts.
class PanelDraft {
  PanelDraft(this._session, this._recording);

  final Session _session;
  final Recording _recording;

  /// The note about the recording, starting from its saved one.
  late String note = _session.library.contextOf(_recording.file);

  /// The language to transcribe in, starting from the default in Settings.
  late String transcribeLang = _session.transcribeLang;

  /// What to transcribe with, or null for the default in Settings.
  TranscriptionProvider? transcribeWith;

  /// The instructions for the next translation.
  String instructions = '';

  /// Raised whenever [instructions] are cleared.
  int instructionsRound = 0;
}

/// What the recording screen shows of the open recording: its tab, search,
/// selected lines and drafts, and the languages of its translations and
/// summaries.
class RecordingView extends ChangeNotifier {
  RecordingView(this.session, {required this.onOpenSettings}) {
    search.addListener(notifyListeners);
  }

  static const englishFirstNote =
      'Translating to English first usually gives a better translation.';

  final Session session;
  final VoidCallback onOpenSettings;
  final search = RecordingSearch();

  /// The tab on screen.
  RecordingTab tab = RecordingTab.transcript;

  /// The selected lines, or null when not selecting.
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

  /// Drops the selection and the place in the search, for another recording.
  void reset() {
    search.restart();
    selection = null;
  }

  bool isScrolledUnder(RecordingTab tab) => _scrolledUnder.contains(tab);

  /// Records whether [tab]'s content has scrolled under its strip, after the
  /// current frame.
  void setScrolledUnder(RecordingTab tab, bool under) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isScrolledUnder(tab) == under) return;
      _update(
        () => under ? _scrolledUnder.add(tab) : _scrolledUnder.remove(tab),
      );
    });
  }

  // Selected lines.

  /// Selects [lines], or stops selecting when there are none.
  void select(Set<LineRef> lines) =>
      _update(() => selection = lines.isEmpty ? null : lines);

  void clearSelection() => select(const {});

  void toggleLine(LineRef line) {
    final lines = {...?selection};
    if (!lines.remove(line)) lines.add(line);
    select(lines);
  }

  /// The selected lines in reading order.
  List<LineRef> get selectedLines =>
      [...?selection]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);

  // Search.

  /// The lines shown on [tab] of [recording], or null when it shows none.
  List<Cue>? _cuesOn(Recording recording, RecordingTab tab) => switch (tab) {
    .transcript => recording.hasTranscript ? session.cues : null,
    .translation => recording.hasTranslation ? session.translatedCues : null,
    .summary => null,
  };

  /// The matches of [query] on [tab] of [recording].
  List<SearchMatch> _find(Recording recording, RecordingTab tab, String query) {
    final cues = _cuesOn(recording, tab);
    if (cues == null) return const [];
    return findMatches(transcriptRows(cues, session.notes), cues, query);
  }

  /// The matches of the open search on [tab] of [recording].
  List<SearchMatch> matchesOn(Recording recording, RecordingTab tab) =>
      search.isOpen ? _find(recording, tab, search.query) : const [];

  /// The search to show on [tab], or null when no search is open.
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

  /// Opens the recording [hit] is in at its time, and a search for [query]
  /// on that match in the tab that shows it. Returns that recording, or null
  /// when it is gone.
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
      .transcript => .transcript,
      .translation => .translation,
      .note =>
        recording.hasTranscript || !recording.hasTranslation
            ? .transcript
            : .translation,
    };
    final rows = transcriptRows(
      _cuesOn(recording, tab) ?? const [],
      session.notes,
    );
    final at = _find(recording, tab, query).indexWhere(
      (m) => hit.source == HitSource.note
          ? m.cue == null &&
                (rows[m.row] as Note).id == hit.noteId &&
                m.start == hit.start
          : m.cue == hit.cue && m.item == hit.item && m.start == hit.start,
    );
    search.openAt(query, at < 0 ? 0 : at);
    return recording;
  }

  /// The subtitles of the tab on screen, for sharing.
  SubtitleTrack get subtitles => tab == RecordingTab.translation
      ? SubtitleTrack.translation(session.translationLang)
      : const SubtitleTrack.transcript();

  // Languages.

  /// The language shown on the Translation or Summary [tab].
  String shownLang(RecordingTab tab) => tab == RecordingTab.summary
      ? session.summaryLang
      : session.translationLang;

  /// Shows [lang] on the Translation or Summary [tab].
  void show(RecordingTab tab, String lang) => tab == RecordingTab.summary
      ? session.showSummary(lang)
      : session.showTranslation(lang);

  /// What [tab] shows, with its language when it can be in several.
  String nounOf(RecordingTab tab) => tab == RecordingTab.transcript
      ? tab.noun
      : '${session.languages.resolve(shownLang(tab)).name} ${tab.noun}';

  /// The languages [recording] has a translation or summary in, for [tab].
  List<String> langsOn(Recording recording, RecordingTab tab) =>
      tab == RecordingTab.summary
      ? recording.summaries
      : recording.translations;

  bool hasContent(Recording recording, RecordingTab tab) =>
      tab == RecordingTab.transcript
      ? recording.hasTranscript
      : langsOn(recording, tab).contains(shownLang(tab));

  /// The languages a new translation or summary of [recording] cannot be in.
  Set<String> takenLangs(Recording recording, RecordingTab tab) => {
    if (tab == RecordingTab.translation) recording.lang,
    ...langsOn(recording, tab),
  };

  /// The language a new translation or summary of [recording] starts on: the
  /// preferred one, else the first in the list it is not taken by.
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

  /// What summarizing [recording] in [lang] does first, or null when it
  /// summarizes straight away.
  String? summaryNote(Recording recording, String lang) =>
      recording.lang == lang || recording.translations.contains(lang)
      ? null
      : 'This translates the recording into '
            '${session.languages.resolve(lang).name} first.';

  /// Whether translating [recording] into [lang] would go better through an
  /// English translation it does not have yet.
  bool suggestsEnglish(Recording recording, String lang) =>
      lang != englishLang &&
      recording.lang != englishLang &&
      !recording.translations.contains(englishLang);

  /// The language the panel of [tab] offers for [recording]: the one shown,
  /// unless its picker cannot offer it.
  String panelLang(Recording recording, RecordingTab tab) =>
      pickerLanguage(
        session.languages,
        shownLang(tab),
        exclude: tab == RecordingTab.translation ? {recording.lang} : const {},
      ) ??
      shownLang(tab);

  // Jobs.

  /// What is typed and chosen in [recording]'s panels.
  PanelDraft draftOf(Recording recording) {
    if (_draftPath != recording.relPath) {
      _draftPath = recording.relPath;
      _draft = PanelDraft(session, recording);
    }
    return _draft!;
  }

  /// Makes [change] to [recording]'s draft.
  void editDraft(Recording recording, void Function(PanelDraft draft) change) =>
      _update(() => change(draftOf(recording)));

  /// The language to transcribe [recording] in.
  String transcribeLang(Recording recording) {
    final lang = draftOf(recording).transcribeLang;
    return pickerLanguage(session.languages, lang) ?? lang;
  }

  /// The latest job behind [tab] of [recording], for the language shown.
  Job? jobOn(Recording recording, RecordingTab tab) => session.jobFor(
    tab.kind,
    recording.relPath,
    lang: tab == RecordingTab.transcript ? null : shownLang(tab),
  );

  /// Starts a translation or summary from the panel of [tab], in the language
  /// the panel offers. A translation takes the draft's instructions, which
  /// are then cleared.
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

  /// Starts the job behind [tab], reporting a missing setting or a failed
  /// regeneration in a notice. [into] starts a translation or summary in a
  /// language other than the one shown, which is shown while it runs and
  /// dropped again if it does not finish.
  void start(
    Recording recording,
    RecordingTab tab, {
    String? lang,
    TranscriptionProvider? provider,
    String? note,
    String? into,
    bool viaEnglish = false,
    String instructions = '',
  }) {
    if (_disposed) return;
    final previous = shownLang(tab);
    final target = into ?? previous;
    final hadContent = tab == RecordingTab.transcript
        ? recording.hasTranscript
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
    void onChange() {
      if (job.state == JobState.running) return;
      job.removeListener(onChange);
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
