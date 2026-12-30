import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'confirm_dialog.dart';
import 'fullscreen_video.dart';
import 'furigana_icon.dart';
import 'import_steps.dart';
import 'import_steps_sheet.dart';
import 'library_list.dart';
import 'job.dart';
import 'job_ring.dart';
import 'job_tab.dart';
import 'job_panel.dart';
import 'language_editor.dart';
import 'languages.dart';
import 'library.dart';
import 'library_search.dart';
import 'line_actions.dart';
import 'line_selection.dart';
import 'markdown_view.dart';
import 'note_editor.dart';
import 'notes.dart';
import 'notice.dart';
import 'pip.dart';
import 'playback.dart';
import 'recording_actions.dart';
import 'player_bar.dart';
import 'ruby.dart';
import 'search.dart';
import 'session.dart';
import 'media_tools.dart';
import 'share_sheet.dart';
import 'trim.dart';
import 'share_video.dart';
import 'sheet.dart';
import 'settings_screen.dart';
import 'srt.dart';
import 'swipe_back.dart';
import 'transcript_view.dart';
import 'updates.dart';
import 'video_panel.dart';
import 'voice_over.dart';
import 'voice_over_sheet.dart';
import 'transcription_job.dart';
import 'menu.dart';
import 'prompts.dart';
import 'progress_text.dart';

enum _Tab {
  transcript('Transcript', 'transcript', JobKind.transcribe),
  translation('Translation', 'translation', JobKind.translate),
  summary('Summary', 'summary', JobKind.summary);

  const _Tab(this.label, this.noun, this.kind);

  final String label;
  final String noun;
  final JobKind kind;
}

/// The open recording: its video, its transcript, translation and summary
/// tabs, and the player.
class RecordingScreen extends StatefulWidget {
  const RecordingScreen({
    super.key,
    required this.session,
    required this.pip,
    required this.onLibraryChanged,
    this.hit,
    this.query = '',
  });

  final Session session;
  final PipController pip;

  /// Called when an action here changed the library's files.
  final VoidCallback onLibraryChanged;

  /// A library search hit to show, with the [query] that found it.
  final LibraryHit? hit;
  final String query;

  @override
  State<RecordingScreen> createState() => _RecordingScreenState();
}

class _RecordingScreenState extends State<RecordingScreen> with RouteAware {
  bool _showVideo = true;

  /// The picture of the open recording when it is a video.
  VideoPicture? _picture;

  /// The open recording's path, to notice when another one opens.
  String? _openPath;

  /// Whether this screen is in front of every other route.
  bool _inFront = true;
  StreamSubscription<bool>? _playingSub;

  /// The tab controller of the open recording, its key and its last index.
  TabController? _tabController;
  String? _tabKey;
  int _tabIndex = 0;

  /// The search in the open recording: whether it is open, the query it
  /// searches for, and the index of the current match.
  bool _searching = false;

  /// The selected lines as (cue, item) pairs, or null when not selecting.
  Set<(int, int)>? _selection;

  /// Whether the search field takes the keyboard when it opens.
  bool _focusSearch = true;
  final _searchField = TextEditingController();

  /// The tabs whose content has scrolled up under their strip.
  final _scrolledUnder = <_Tab>{};

  /// Records whether [tab]'s content has scrolled under its strip, after the
  /// current frame.
  void _setScrolledUnder(_Tab tab, bool under) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _scrolledUnder.contains(tab) == under) return;
      setState(
        () => under ? _scrolledUnder.add(tab) : _scrolledUnder.remove(tab),
      );
    });
  }

  /// The note about the open recording, as typed in the transcription panel.
  var _context = '';
  String? _contextPath;

  /// The instructions typed in the translation panel for the open recording.
  var _instructions = '';
  String? _instructionsPath;

  /// Raised whenever the translation panel's instructions are cleared.
  var _instructionsRound = 0;

  /// The language chosen for the open recording in the transcription panel.
  var _transcribeLang = '';
  String? _transcribeLangPath;
  Timer? _searchDebounce;
  String _query = '';
  int _matchIndex = 0;

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _session.subtitleSplit = null;
    _session.addListener(_onSessionChanged);
    _playingSub = _session.player.playingStream.listen((_) => _updatePip());
    widget.pip.onAction = _onPipAction;
    _onSessionChanged();
    final hit = widget.hit;
    if (hit != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openAtHit(hit, widget.query);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) pipRouteObserver.subscribe(this, route);
  }

  @override
  void didPushNext() {
    _inFront = false;
    _updatePip();
  }

  @override
  void didPopNext() {
    _inFront = true;
    _updatePip();
  }

  void _onSessionChanged() {
    final recording = _session.recording;
    if (recording == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final route = ModalRoute.of(context);
        if (mounted && route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      });
    }
    final video = _session.player.video;
    final path = recording?.relPath;
    final picture = _picture;
    if (!_session.switchingAudio && !identical(video, picture?.controller)) {
      if (video != null && picture != null && path == _openPath) {
        picture.controller = video;
      } else {
        picture
          ?..removeListener(_updatePip)
          ..dispose();
        _picture = video == null
            ? null
            : (VideoPicture(video)..addListener(_updatePip));
      }
    }
    if (path != _openPath) {
      _openPath = path;
      _matchIndex = 0;
      _selection = null;
    }
    _updatePip();
  }

  /// Tells the system whether leaving the app shrinks the video.
  void _updatePip() {
    final picture = _picture;
    final ready = picture != null && picture.isInitialized;
    final size = ready ? picture.controller.value.size : Size.zero;
    widget.pip.update(
      active: pipAllowed(
        isVideo: picture != null,
        showVideo: _showVideo,
        playing: _session.player.playing,
        videoReady: ready,
        inFront: _inFront || (picture?.fullscreen ?? false),
      ),
      playing: _session.player.playing,
      width: size.width.round(),
      height: size.height.round(),
    );
  }

  void _onPipAction(PipAction action) {
    final player = _session.player;
    switch (action) {
      case .back:
        _session.seekBy(-skipInterval);
      case .forward:
        _session.seekBy(skipInterval);
      case .play:
        player.play();
      case .pause:
        player.pause();
    }
  }

  void _setShowVideo(bool show) {
    setState(() => _showVideo = show);
    _updatePip();
  }

  /// Moves [step] tabs along, stopping at the first and last.
  void _swipeTab(int step) {
    final controller = _tabController;
    if (controller == null) return;
    final to = controller.index + step;
    if (to >= 0 && to < controller.length) controller.animateTo(to);
  }

  /// Keeps [_tabIndex] current for the tab controller of [key].
  void _rememberTabs(TabController controller, String key) {
    if (identical(controller, _tabController)) return;
    _tabController = controller;
    _tabKey = key;
    _tabIndex = controller.index;
    controller.addListener(() {
      if (controller.index == _tabIndex) return;
      _tabIndex = controller.index;
      if (_searching) setState(() => _matchIndex = 0);
    });
  }

  /// Opens the actions for a line of the transcript, or of the translation
  /// into [translation] when given.
  void _onLineLongPress(int cue, int item, {String? translation}) {
    if (_selection != null) {
      _toggleLine(cue, item);
      return;
    }
    showLineActions(
      context,
      _session,
      translation: translation,
      cue: cue,
      item: item,
      onSelect: () => setState(() => _selection = {(cue, item)}),
    );
  }

  void _toggleLine(int cue, int item) => setState(() {
    final selection = _selection;
    if (selection == null) return;
    if (!selection.remove((cue, item))) selection.add((cue, item));
    if (selection.isEmpty) _selection = null;
  });

  void _clearSelection() => setState(() => _selection = null);

  /// The selected lines in reading order.
  List<(int, int)> _selectedLines() {
    final lines = _selection!.toList()
      ..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    return lines;
  }

  PreferredSizeWidget _tabBar(Recording recording, List<_Tab> tabs) => TabBar(
    tabs: [
      for (final t in tabs)
        JobTab(
          t.label,
          running: t == _Tab.transcript
              ? _session.isRunning(t.kind, recording.relPath)
              : _session.runningLangs(t.kind, recording.relPath).isNotEmpty ||
                    t == _Tab.translation &&
                        _session
                            .runningLangs(JobKind.voiceOver, recording.relPath)
                            .isNotEmpty,
        ),
    ],
  );

  /// Opens Export on the open recording, cut from the start of the first
  /// selected line to the end of the last, with [tab]'s subtitles.
  Future<void> _exportSelection(_Tab tab) async {
    final recording = _session.recording;
    if (recording == null) return;
    final lines = _selectedLines();
    final seconds =
        _session.durations.of(recording) ??
        await FfmpegMediaTools().duration(recording.file);
    if (seconds == null || !mounted) return;
    final trim = TrimRange.lines(
      _session.cues,
      lines.first.$1,
      lines.last.$1,
      TrimRange.whole(seconds).total,
    );
    await showShareSheet(
      context,
      _session,
      recording,
      subtitles: tab == _Tab.translation
          ? SubtitleTrack.translation(_session.translationLang)
          : const SubtitleTrack.transcript(),
      trim: trim.isWhole ? null : trim,
    );
  }

  /// The strip while lines are selected: how many, and what to do with
  /// them.
  Widget _selectionStrip(_Tab tab, List<Widget> below) {
    final selection = _selection!;
    final cues = _session.cues;
    final overrides = _session.speakerOverrides;
    final speakers = {
      for (final line in selection) speakerOfLine(cues, overrides, line),
    }.length;
    void select(Set<(int, int)> lines) =>
        setState(() => _selection = lines.isEmpty ? null : lines);
    return ActionStrip(
      scrolledUnder: _scrolledUnder.contains(tab),
      below: below,
      leading: IconButton(
        tooltip: 'Stop selecting',
        icon: const Icon(Symbols.close),
        onPressed: _clearSelection,
      ),
      info: '${selection.length} selected',
      actions: [
        if (linesAreConsecutive(cues, selection))
          IconButton(
            tooltip: 'Export',
            icon: const Icon(Symbols.ios_share),
            onPressed: () => _exportSelection(tab),
          ),
        IconButton(
          tooltip: 'Change speaker',
          icon: const Icon(Symbols.swap_horiz),
          onPressed: () async {
            if (await changeSpeakerOf(context, _session, _selectedLines())) {
              _clearSelection();
            }
          },
        ),
        IconButton(
          tooltip: 'Delete',
          icon: const Icon(Symbols.delete),
          onPressed: () async {
            if (await deleteLines(context, _session, _selectedLines())) {
              _clearSelection();
            }
          },
        ),
        MenuButton(
          tooltip: 'Select',
          groups: [
            [
              menuEntry(
                Symbols.select_all,
                'Select all',
                () => select(allLines(cues).toSet()),
              ),
              menuEntry(
                Symbols.record_voice_over,
                speakers == 1
                    ? 'Select all from speaker'
                    : 'Select all from speakers',
                () => select(sameSpeakerLines(cues, overrides, selection)),
              ),
              menuEntry(
                Symbols.flip,
                'Invert selection',
                () => select(invertedLines(cues, selection)),
              ),
              menuEntry(
                Symbols.vertical_align_center,
                'Fill gaps',
                () => select(filledLines(cues, selection)),
              ),
            ],
          ],
        ),
      ],
    );
  }

  void _openSearch() => setState(() {
    _searching = true;
    _focusSearch = true;
  });

  void _closeSearch() {
    _searchDebounce?.cancel();
    _searchField.clear();
    setState(() {
      _searching = false;
      _query = '';
      _matchIndex = 0;
    });
  }

  void _setQuery(String text) {
    _searchDebounce?.cancel();
    setState(() {
      _query = text;
      _matchIndex = 0;
    });
  }

  void _onSearchChanged(String text) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _setQuery(text);
    });
  }

  void _onSearchSubmitted(String text, int count) {
    if (text != _query) {
      _setQuery(text);
    } else if (count > 0) {
      setState(() => _matchIndex = (_matchIndex + 1) % count);
    }
  }

  /// The lines shown on [tab] of [recording], or null when it shows none.
  List<Cue>? _cuesOn(Recording recording, _Tab tab) => switch (tab) {
    _Tab.transcript => recording.hasTranscript ? _session.cues : null,
    _Tab.translation =>
      recording.hasTranslation ? _session.translatedCues : null,
    _Tab.summary => null,
  };

  /// The matches of the query on [tab] of [recording].
  List<SearchMatch> _matchesOn(Recording recording, _Tab tab) {
    final cues = _cuesOn(recording, tab);
    if (!_searching || cues == null) return const [];
    return findMatches(transcriptRows(cues, _session.notes), cues, _query);
  }

  /// Opens the recording [hit] is in at its time, on the tab that shows it,
  /// with a search for [query] on that match.
  Future<void> _openAtHit(LibraryHit hit, String query) async {
    final file = _session.library.recordingAt(hit.relPath);
    if (file == null) return;
    final recording = _session.library.describe(file);
    final position = Duration(milliseconds: (hit.time * 1000).round());
    if (_session.recording?.relPath == recording.relPath) {
      await _session.seek(position);
    } else {
      await _session.open(recording, position: position);
    }
    if (hit.source == HitSource.translation) {
      _session.showTranslation(hit.lang);
    }
    if (!mounted) return;
    final tabs = _tabsFor(recording);
    final tab = switch (hit.source) {
      HitSource.transcript => _Tab.transcript,
      HitSource.translation => _Tab.translation,
      HitSource.note =>
        recording.hasTranscript || !recording.hasTranslation
            ? _Tab.transcript
            : _Tab.translation,
    };
    final tabIndex = tabs.indexOf(tab).clamp(0, tabs.length - 1);
    _searchDebounce?.cancel();
    _searchField.text = query;
    setState(() {
      _searching = true;
      _focusSearch = false;
      _query = query;
      _tabIndex = tabIndex;
      _tabKey = '${recording.relPath}:${tabs.length}';
      final cues = _cuesOn(recording, tab) ?? const [];
      final rows = transcriptRows(cues, _session.notes);
      final matches = _matchesOn(recording, tab);
      final at = matches.indexWhere(
        (m) => hit.source == HitSource.note
            ? m.cue == null &&
                  (rows[m.row] as Note).id == hit.noteId &&
                  m.start == hit.start
            : m.cue == hit.cue && m.item == hit.item && m.start == hit.start,
      );
      _matchIndex = at < 0 ? 0 : at;
    });
    final controller = _tabController;
    if (controller != null && controller.length == tabs.length) {
      controller.animateTo(tabIndex);
    }
  }

  /// The search to show on [tab], or null when no search is open.
  SearchHighlight? _highlightOn(Recording recording, _Tab tab) {
    if (!_searching) return null;
    final matches = _matchesOn(recording, tab);
    final tabs = _tabsFor(recording);
    final shown = tabs[_tabIndex.clamp(0, tabs.length - 1)];
    return SearchHighlight(
      matches,
      tab == shown && matches.isNotEmpty
          ? _matchIndex.clamp(0, matches.length - 1)
          : -1,
    );
  }

  Future<void> _onRecordingAction(
    Recording recording,
    RecordingAction action,
  ) async {
    final tabs = _tabsFor(recording);
    final produced = await runRecordingAction(
      context,
      _session,
      recording,
      action,
      widget.onLibraryChanged,
      subtitles: tabs[_tabIndex.clamp(0, tabs.length - 1)] == _Tab.translation
          ? SubtitleTrack.translation(_session.translationLang)
          : const SubtitleTrack.transcript(),
    );
    widget.onLibraryChanged();
    if (produced != null) {
      await _session.open(_session.library.describe(produced));
    }
    _refresh();
  }

  @override
  void dispose() {
    pipRouteObserver.unsubscribe(this);
    widget.pip.update(active: false);
    _session.subtitleSplit = null;
    _session.removeListener(_onSessionChanged);
    _playingSub?.cancel();
    widget.pip.onAction = null;
    _picture?.dispose();
    _searchDebounce?.cancel();
    _searchField.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _openSettings() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(session: _session),
      ),
    ).then((_) => _refresh());
  }

  List<_Tab> _tabsFor(Recording recording) => _Tab.values;

  bool _hasContent(Recording recording, _Tab tab) => switch (tab) {
    _Tab.transcript => recording.hasTranscript,
    _ => _langsOn(recording, tab).contains(_shownLang(tab)),
  };

  /// The language shown on the Translation or Summary [tab].
  String _shownLang(_Tab tab) =>
      tab == _Tab.summary ? _session.summaryLang : _session.translationLang;

  /// Shows [lang] on the Translation or Summary [tab].
  void _show(_Tab tab, String lang) => tab == _Tab.summary
      ? _session.showSummary(lang)
      : _session.showTranslation(lang);

  /// The languages [recording] has a translation or summary in, for [tab].
  List<String> _langsOn(Recording recording, _Tab tab) =>
      tab == _Tab.summary ? recording.summaries : recording.translations;

  /// The latest job behind [tab] of [recording], for the language shown.
  Job? _jobOn(Recording recording, _Tab tab) => _session.jobFor(
    tab.kind,
    recording.relPath,
    lang: tab == _Tab.transcript ? null : _shownLang(tab),
  );

  /// The languages a new translation or summary of [recording] cannot be in.
  Set<String> _taken(Recording recording, _Tab tab) => {
    if (tab == _Tab.translation) recording.lang,
    ..._langsOn(recording, tab),
  };

  /// The language a new translation or summary of [recording] starts on:
  /// the preferred one, else the first in the list it is not taken by.
  String? _newLang(Recording recording, _Tab tab) {
    final taken = _taken(recording, tab);
    final preferred = tab == _Tab.translation
        ? _session.translateLangFor(recording)
        : _session.settings.translateLang;
    if (!taken.contains(preferred) && _session.languages.contains(preferred)) {
      return preferred;
    }
    for (final l in _session.languages.all) {
      if (!taken.contains(l.code)) return l.code;
    }
    return null;
  }

  /// What summarizing [recording] in [lang] does first, or null when it
  /// summarizes straight away.
  String? _summaryNote(Recording recording, String lang) =>
      recording.lang == lang || recording.translations.contains(lang)
      ? null
      : 'This translates the recording into '
            '${_session.languages.resolve(lang).name} first.';

  /// Whether translating [recording] into [lang] would go better through
  /// an English translation it does not have yet.
  bool _suggestEnglish(Recording recording, String lang) =>
      lang != englishLang &&
      recording.lang != englishLang &&
      !recording.translations.contains(englishLang);

  static const _englishFirstNote =
      'Translating to English first usually gives a better translation.';

  /// The note typed for [recording], starting from its saved note.
  String _contextFor(Recording recording) {
    if (_contextPath != recording.relPath) {
      _contextPath = recording.relPath;
      _context = _session.library.contextOf(recording.file);
    }
    return _context;
  }

  /// The instructions typed for translating [recording], empty for a
  /// recording just opened.
  String _instructionsFor(Recording recording) {
    if (_instructionsPath != recording.relPath) {
      _instructionsPath = recording.relPath;
      _instructions = '';
    }
    return _instructions;
  }

  /// A field for [recording]'s translation instructions, which go with one
  /// translation into [lang] and are not saved.
  Widget _instructionsField({
    Key? key,
    required String? lang,
    required String initialText,
    required ValueChanged<String> onChanged,
  }) => ContextField(
    key: key,
    initialText: initialText,
    onChanged: onChanged,
    label: 'Instructions (optional)',
    hint: 'Terms and how to translate them',
    notesLink: _notesLink(lang, 'translation'),
  );

  /// A link to [lang]'s notes for every [noun] in it, or null when [lang]
  /// is not on the language list.
  LanguageNotesLink? _notesLink(String? lang, String noun) =>
      lang == null || !_session.languages.contains(lang)
      ? null
      : LanguageNotesLink(
          languages: _session.languages,
          lookup: _session.languageLookup,
          language: _session.languages.resolve(lang),
          noun: noun,
        );

  /// Starts a translation from the panel with its instructions, then clears
  /// them.
  void _translateFromPanel(
    Recording recording,
    _Tab tab, {
    bool viaEnglish = false,
  }) {
    _matchPanel(recording, tab);
    final instructions = _instructionsFor(recording);
    setState(() {
      _instructions = '';
      _instructionsRound++;
    });
    _start(recording, tab, viaEnglish: viaEnglish, instructions: instructions);
  }

  /// The language chosen for transcribing [recording], starting from the
  /// default in Settings.
  String _transcribeLangFor(Recording recording) {
    if (_transcribeLangPath != recording.relPath) {
      _transcribeLangPath = recording.relPath;
      _transcribeLang = _session.transcribeLang;
    }
    return pickerLanguage(_session.languages, _transcribeLang) ??
        _transcribeLang;
  }

  /// The language the panel of [tab] offers for [recording]: the one shown,
  /// unless its picker cannot offer it.
  String _panelLang(Recording recording, _Tab tab) =>
      pickerLanguage(
        _session.languages,
        _shownLang(tab),
        exclude: tab == _Tab.translation ? {recording.lang} : const {},
      ) ??
      _shownLang(tab);

  /// Shows the language the panel of [tab] offers, so a job started from it
  /// runs in that language.
  void _matchPanel(Recording recording, _Tab tab) {
    final lang = _panelLang(recording, tab);
    if (lang != _shownLang(tab)) _show(tab, lang);
  }

  /// Starts the job behind [tab], reporting a missing setting or a failed
  /// regeneration in a snackbar. [into] starts a translation or summary in a
  /// language other than the one shown, which is shown while it runs and
  /// dropped again if it does not finish.
  void _start(
    Recording recording,
    _Tab tab, {
    String? lang,
    String? note,
    String? into,
    bool viaEnglish = false,
    String instructions = '',
  }) {
    final previous = _shownLang(tab);
    final target = into ?? previous;
    final hadContent = tab == _Tab.transcript
        ? recording.hasTranscript
        : _langsOn(recording, tab).contains(target);
    final problem = switch (tab) {
      _Tab.transcript => _session.startTranscription(
        recording,
        lang ?? _transcribeLangFor(recording),
        context: note ?? _contextFor(recording),
      ),
      _Tab.translation => _session.startTranslation(
        recording,
        target,
        viaEnglish: viaEnglish,
        instructions: instructions,
      ),
      _Tab.summary => _session.startSummary(recording, target),
    };
    if (problem != null) {
      showNotice(
        problem,
        action: problem == Session.busyMessage
            ? null
            : (label: 'Settings', onPressed: _openSettings),
      );
      return;
    }
    if (tab != _Tab.transcript) _show(tab, target);
    final job = _jobOn(recording, tab)!;
    void onChange() {
      if (job.state == JobState.running) return;
      job.removeListener(onChange);
      if (!mounted) return;
      _refresh();
      if (tab != _Tab.transcript &&
          target != previous &&
          job.state != JobState.done) {
        if (_shownLang(tab) == target) _show(tab, previous);
        if (job.state == JobState.failed) {
          showFailure('${tab.label} failed', detail: job.error);
        }
        return;
      }
      if (job.state == JobState.failed && hadContent) {
        showFailure('${tab.label} failed', detail: job.error);
      }
    }

    job.addListener(onChange);
  }

  Future<void> _regenerate(Recording recording, _Tab tab) async {
    var lang = _session.languages.contains(recording.lang)
        ? recording.lang
        : pickerLanguage(_session.languages, _session.transcribeLang) ??
              _session.transcribeLang;
    var note = _session.library.contextOf(recording.file);
    var instructions = '';
    final confirmed = await confirmRegenerate(
      context,
      what: tab == _Tab.transcript
          ? tab.noun
          : '${_session.languages.resolve(_shownLang(tab)).name} ${tab.noun}',
      options: tab == _Tab.summary
          ? null
          : tab == _Tab.translation
          ? _instructionsField(
              lang: _shownLang(tab),
              initialText: '',
              onChanged: (text) => instructions = text,
            )
          : StatefulBuilder(
              builder: (context, setDialogState) => Column(
                mainAxisSize: .min,
                crossAxisAlignment: .start,
                children: [
                  LanguageRow(
                    label: 'Language',
                    languages: _session.languages,
                    lookup: _session.languageLookup,
                    value: lang,
                    onChanged: (code) => setDialogState(() => lang = code),
                  ),
                  _TranscriberNote(_session, lang),
                  const SizedBox(height: 16),
                  ContextField(
                    initialText: note,
                    onChanged: (text) => note = text,
                    notesLink: _notesLink(lang, 'transcript'),
                  ),
                ],
              ),
            ),
    );
    if (confirmed && mounted) {
      _start(
        recording,
        tab,
        lang: lang,
        note: note,
        instructions: instructions,
      );
    }
  }

  Widget _menu(Recording recording) {
    return ListenableBuilder(
      listenable: appUpdates,
      builder: (context, _) => MenuButton(
        tooltip: 'More options',
        dot: appUpdates.available != null,
        groups: [
          for (final group in recordingActionsFor(recording))
            [
              for (final (action, icon, label) in group)
                menuEntry(
                  icon,
                  label,
                  () => _onRecordingAction(recording, action),
                  destructive: action == RecordingAction.trash,
                ),
            ],
          [
            menuEntry(
              Symbols.settings,
              'Settings',
              _openSettings,
              dot: appUpdates.available != null,
            ),
          ],
        ],
      ),
    );
  }

  /// The voice-over being made of the translation shown, or null.
  VoiceOverJob? _voiceOverOn(Recording recording) => switch (_session.jobFor(
    JobKind.voiceOver,
    recording.relPath,
    lang: _shownLang(_Tab.translation),
  )) {
    final VoiceOverJob job when job.state == JobState.running => job,
    _ => null,
  };

  /// The bar under the Translation strip while a voice-over is being made.
  Widget? _voiceOverBar(Recording recording) {
    final job = _voiceOverOn(recording);
    if (job == null) return null;
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) => _OfferBar(
        icon: Symbols.text_to_speech,
        busy: true,
        progress: job.progress,
        text: job.isLimited
            ? 'Waiting for the request limit…'
            : 'Making a voice-over…',
        actions: [
          TextButton(onPressed: job.cancel, child: const Text('Cancel')),
        ],
      ),
    );
  }

  /// The strip above [tab]'s content, with the actions that belong to it
  /// and the [below] bars. With [menuOnly], it holds just the language menu,
  /// for a translation or summary that is not there yet.
  /// The bar about the open recording's speaker names: track names to use,
  /// or names a model can suggest, is suggesting or has suggested.
  Widget? _speakerBar(Recording recording, _Tab tab) {
    final session = _session;
    final tracks = session.suggestedNames;
    if (tracks.isNotEmpty && !session.trackNamesHidden) {
      return _OfferBar(
        icon: Symbols.graphic_eq,
        accent: true,
        text: 'Track names found: ${_ordered(tracks).join(', ')}',
        actions: [
          TextButton(
            onPressed: () => useTrackNames(context, session),
            child: const Text('Use'),
          ),
        ],
        onClose: session.hideTrackNames,
      );
    }
    if (tab != _Tab.transcript) return null;
    final job = session.jobFor(JobKind.speakerNames, recording.relPath);
    if (job != null && job.state == JobState.running) {
      return _OfferBar(
        icon: Symbols.auto_awesome,
        busy: true,
        text: 'Suggesting names…',
        actions: [
          TextButton(onPressed: job.cancel, child: const Text('Cancel')),
        ],
      );
    }
    final suggestions = session.nameSuggestions;
    if (suggestions.isNotEmpty) {
      return _OfferBar(
        icon: Symbols.auto_awesome,
        accent: true,
        text:
            'Names suggested: '
            '${_ordered({for (final MapEntry(:key, :value) in suggestions.entries) key: value.name}).join(', ')}',
        actions: [
          TextButton(
            onPressed: () => reviewNameSuggestions(context, session),
            child: const Text('Review'),
          ),
        ],
        onClose: session.dismissNameSuggestions,
      );
    }
    final count = session.speakersToName.length;
    if (count >= 2 && !session.nameHintHidden) {
      return _OfferBar(
        icon: Symbols.auto_awesome,
        text: 'Suggest names for the $count speakers?',
        actions: [
          TextButton(
            onPressed: () => declineNameHint(context, session),
            child: const Text('No'),
          ),
          TextButton(
            onPressed: () => suggestSpeakerNames(context, session),
            child: const Text('Yes'),
          ),
        ],
      );
    }
    return null;
  }

  Widget _strip(
    Recording recording,
    _Tab tab, {
    bool menuOnly = false,
    List<Widget> below = const [],
  }) {
    if (menuOnly) {
      return ActionStrip(actions: [_languageMenu(recording, tab)]);
    }
    if (_selection != null && tab != _Tab.summary) {
      return _selectionStrip(tab, below);
    }
    final lines = switch (tab) {
      _Tab.transcript => _session.cues,
      _Tab.translation => _session.translatedCues,
      _Tab.summary => null,
    }?.fold(0, (sum, cue) => sum + cue.items.length);
    final furigana = _session.settings.readings;
    final readings = switch (tab) {
      _Tab.transcript => _session.furiganaCues,
      _Tab.translation => _session.translationFuriganaCues,
      _Tab.summary => const <Cue>[],
    };
    return ActionStrip(
      scrolledUnder: _scrolledUnder.contains(tab),
      below: below,
      info: lines == null || lines == 0
          ? null
          : '$lines ${lines == 1 ? 'line' : 'lines'}',
      actions: [
        if (tab != _Tab.transcript) _languageMenu(recording, tab),
        if (readings.isNotEmpty)
          IconButton(
            tooltip: furigana ? 'Hide furigana' : 'Show furigana',
            onPressed: () => _session.settings.setReadings(!furigana),
            icon: FuriganaIcon(off: !furigana),
          ),
        if (tab == _Tab.transcript)
          IconButton(
            tooltip: 'Speakers',
            onPressed: () => showSpeakersSheet(
              context,
              _session,
              onSelect: (lines) => setState(() => _selection = lines),
            ),
            icon: const Icon(Symbols.record_voice_over),
          ),
        if (tab == _Tab.translation)
          IconButton(
            tooltip: 'Voice-over',
            onPressed: _voiceOverOn(recording) != null
                ? null
                : () => showVoiceOverSheet(
                    context,
                    _session,
                    _shownLang(tab),
                    onSettings: _openSettings,
                  ),
            icon: Icon(
              Symbols.text_to_speech,
              color:
                  _voiceOverOn(recording) == null &&
                      recording.voiceOvers.contains(_shownLang(tab))
                  ? Theme.of(context).colorScheme.primary
                  : null,
            ),
          ),
        IconButton(
          tooltip: 'Regenerate',
          onPressed: () => _regenerate(recording, tab),
          icon: const Icon(Symbols.refresh),
        ),
        IconButton(
          tooltip: 'Delete',
          onPressed: _session.recordingBusy(recording.relPath)
              ? null
              : () => _delete(tab),
          icon: const Icon(Symbols.delete),
        ),
      ],
    );
  }

  Future<void> _delete(_Tab tab) async {
    final what = tab == _Tab.transcript
        ? 'transcript'
        : '${_session.languages.resolve(_shownLang(tab)).name} ${tab.noun}';
    final delete = await confirmAction(
      context,
      title: 'Delete the $what?',
      body: 'This cannot be undone.',
      action: 'Delete',
      destructive: true,
    );
    if (!delete || !mounted) return;
    _session.deleteOutput(
      tab.kind,
      lang: tab == _Tab.transcript ? null : _shownLang(tab),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        _session,
        _session.settings,
        _session.durations,
        widget.pip,
      ]),
      builder: (context, _) {
        final recording = _session.recording;
        final picture = _picture;
        if (widget.pip.inPip && picture != null && picture.isInitialized) {
          return PipVideo(picture: picture);
        }
        if (recording == null) return const Scaffold();
        final tabs = _tabsFor(recording);
        final tabKey = '${recording.relPath}:${tabs.length}';
        return DefaultTabController(
          key: ValueKey(tabKey),
          length: tabs.length,
          initialIndex: tabKey == _tabKey ? _tabIndex : 0,
          child: Builder(
            builder: (tabContext) {
              _rememberTabs(DefaultTabController.of(tabContext), tabKey);
              return _scaffold(recording, tabs);
            },
          ),
        );
      },
    );
  }

  Widget _scaffold(Recording recording, List<_Tab> tabs) {
    final picture = _picture;
    final shown = tabs[_tabIndex.clamp(0, tabs.length - 1)];
    final matchCount = _matchesOn(recording, shown).length;
    final current = matchCount == 0 ? 0 : _matchIndex.clamp(0, matchCount - 1);
    return PopScope(
      canPop: !_searching && _selection == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selection != null) {
          _clearSelection();
        } else {
          _closeSearch();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: _searching
              ? IconButton(
                  tooltip: 'Close search',
                  icon: const Icon(Symbols.arrow_back),
                  onPressed: _closeSearch,
                )
              : null,
          title: _searching
              ? TextField(
                  controller: _searchField,
                  autofocus: _focusSearch,
                  textInputAction: TextInputAction.search,
                  onChanged: _onSearchChanged,
                  onSubmitted: (text) => _onSearchSubmitted(text, matchCount),
                  decoration: const InputDecoration(
                    hintText: 'Search',
                    border: InputBorder.none,
                  ),
                )
              : InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () =>
                      _onRecordingAction(recording, RecordingAction.rename),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(recording.name),
                  ),
                ),
          actions: _searching
              ? [
                  if (_query.trim().isNotEmpty)
                    Text(
                      matchCount == 0
                          ? 'No matches'
                          : '${current + 1} of $matchCount',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  IconButton(
                    tooltip: 'Previous match',
                    icon: const Icon(Symbols.keyboard_arrow_up),
                    onPressed: matchCount == 0
                        ? null
                        : () => setState(
                            () => _matchIndex = (current - 1) % matchCount,
                          ),
                  ),
                  IconButton(
                    tooltip: 'Next match',
                    icon: const Icon(Symbols.keyboard_arrow_down),
                    onPressed: matchCount == 0
                        ? null
                        : () => setState(
                            () => _matchIndex = (current + 1) % matchCount,
                          ),
                  ),
                ]
              : [
                  if (_session.imports.of(recording.relPath) case final run?)
                    FilledButton.tonalIcon(
                      onPressed: () => showImportSteps(
                        context,
                        _session,
                        relPath: recording.relPath,
                        name: recording.name,
                      ),
                      icon: run.failedAt != null
                          ? const Icon(Symbols.error, size: 18)
                          : JobRing(switch (run.runningAt) {
                              final at? => _session.imports.jobOf(run, at),
                              null => null,
                            }, size: 16),
                      label: Text(runPosition(run)),
                    ),
                  if (recording.isVideo && !_session.pictureUnavailable)
                    IconButton(
                      tooltip: _showVideo ? 'Hide video' : 'Show video',
                      icon: Icon(
                        _showVideo ? Symbols.videocam : Symbols.videocam_off,
                      ),
                      onPressed: () => _setShowVideo(!_showVideo),
                    ),
                  IconButton(
                    tooltip: 'Search',
                    icon: const Icon(Symbols.search),
                    onPressed: _openSearch,
                  ),
                  _menu(recording),
                ],
          bottom: _tabBar(recording, tabs),
        ),
        body: _session.loadError != null
            ? _Message(_session.loadError!)
            : Column(
                children: [
                  if (_session.preparing)
                    _Notice(
                      'Preparing this file for playback. This happens once.',
                      progress: _session.preparingProgress,
                    ),
                  if (_session.makingAudioCopy)
                    _Notice(
                      'Preparing this voice-over for playback.',
                      progress: _session.audioProgress,
                    ),
                  if (_session.pictureUnavailable)
                    const _Notice(
                      'This video\'s picture can\'t be shown on this phone. '
                      'Its sound plays as usual.',
                    ),
                  if (picture != null && _showVideo)
                    VideoPanel(
                      key: ValueKey(recording.relPath),
                      session: _session,
                      picture: picture,
                      pip: widget.pip,
                      onSwipe: _swipeTab,
                      subtitles: () => firstSubtitles(
                        switch (tabs[_tabIndex.clamp(0, tabs.length - 1)]) {
                          _Tab.transcript => [SubtitleMode.transcript],
                          _Tab.translation => [SubtitleMode.translation],
                          _Tab.summary => [
                            SubtitleMode.translation,
                            SubtitleMode.transcript,
                          ],
                        },
                        hasTranscript: _session.cues.isNotEmpty,
                        hasTranslation: _session.translatedCues.isNotEmpty,
                      ),
                    ),
                  Expanded(
                    child: SwipeBack(
                      onSwipeBack: () => Navigator.maybePop(context),
                      child: TabBarView(
                        children: [
                          for (final t in tabs) _tabBody(recording, t),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
        bottomNavigationBar: PlayerBar(
          session: _session,
          onAddNote: () => editNote(context, _session),
        ),
      ),
    );
  }

  Widget _tabBody(Recording recording, _Tab tab) {
    final job = _jobOn(recording, tab);
    final running = job?.state == JobState.running;
    final language = _session.languages.resolve(recording.lang);
    switch (tab) {
      case _Tab.transcript:
        if (!recording.hasTranscript || running) {
          return JobPanel(
            icon: Symbols.subject,
            title: 'No transcript yet',
            actionLabel: 'Transcribe',
            job: job,
            outputRtl: job is TranscriptionJob
                ? job.language.rtl
                : language.rtl,
            showOutput: stripRuby,
            options: Column(
              mainAxisSize: .min,
              children: [
                LanguageRow(
                  label: 'Language',
                  languages: _session.languages,
                  lookup: _session.languageLookup,
                  value: _transcribeLangFor(recording),
                  onChanged: (code) => setState(() => _transcribeLang = code),
                ),
                _TranscriberNote(_session, _transcribeLangFor(recording)),
                const SizedBox(height: 16),
                ContextField(
                  key: ValueKey('${recording.relPath}:context'),
                  initialText: _contextFor(recording),
                  onChanged: (text) => _context = text,
                  notesLink: _notesLink(
                    _transcribeLangFor(recording),
                    'transcript',
                  ),
                ),
              ],
            ),
            onStart: () => _start(recording, tab),
          );
        }
        return Column(
          children: [
            _strip(
              recording,
              tab,
              below: [
                ?_speakerBar(recording, tab),
                if (!_session.languages.contains(recording.lang))
                  _UnknownLanguageBar(
                    language: language,
                    onAdd: () => showLanguageEditor(
                      context,
                      _session.languages,
                      _session.languageLookup,
                      code: recording.lang,
                    ),
                  ),
              ],
            ),
            Expanded(
              child: _session.cues.isEmpty
                  ? _NoCues(
                      _session.library.sidecarFile(
                        recording.file,
                        Sidecar.transcriptSrt,
                      ),
                    )
                  : _transcriptView(recording),
            ),
          ],
        );
      case _Tab.translation:
        final target = _session.languages.resolve(
          _hasContent(recording, tab) && !running
              ? _session.translationLang
              : _panelLang(recording, tab),
        );
        if (!_hasContent(recording, tab) || running) {
          final englishFirst =
              recording.hasTranscript &&
              _suggestEnglish(recording, target.code);
          final panel = JobPanel(
            icon: Symbols.translate,
            title: 'No translation yet',
            actionLabel: 'Translate',
            job: job,
            outputRtl: target.rtl,
            showOutput: stripRuby,
            note: !recording.hasTranscript
                ? 'Transcribe this recording first'
                : englishFirst
                ? _englishFirstNote
                : null,
            secondary: englishFirst
                ? (
                    'English first',
                    () => _translateFromPanel(recording, tab, viaEnglish: true),
                  )
                : null,
            options: recording.hasTranscript
                ? Column(
                    mainAxisSize: .min,
                    children: [
                      LanguageRow(
                        label: 'Language',
                        languages: _session.languages,
                        lookup: _session.languageLookup,
                        value: target.code,
                        exclude: {recording.lang},
                        running: _session.runningLangs(
                          JobKind.translate,
                          recording.relPath,
                        ),
                        onChanged: _session.showTranslation,
                      ),
                      const SizedBox(height: 16),
                      _instructionsField(
                        key: ValueKey(
                          '${recording.relPath}:instructions:'
                          '$_instructionsRound',
                        ),
                        lang: target.code,
                        initialText: _instructionsFor(recording),
                        onChanged: (text) => _instructions = text,
                      ),
                    ],
                  )
                : null,
            onStart: recording.hasTranscript
                ? () => _translateFromPanel(recording, tab)
                : null,
          );
          if (!recording.hasTranslation) return panel;
          return Column(
            children: [
              _strip(recording, tab, menuOnly: true),
              Expanded(child: panel),
            ],
          );
        }
        return Column(
          children: [
            _strip(recording, tab, below: [?_voiceOverBar(recording)]),
            Expanded(
              child: _session.translatedCues.isEmpty
                  ? _NoCues(
                      _session.library.translationFile(
                        recording.file,
                        _session.translationLang,
                      ),
                    )
                  : _translationView(recording),
            ),
          ],
        );
      case _Tab.summary:
        final target = _session.languages.resolve(
          _session.summary != null && !running
              ? _session.summaryLang
              : _panelLang(recording, tab),
        );
        final summary = _session.summary;
        if (summary == null || running) {
          final ready = recording.hasTranscript;
          final panel = JobPanel(
            icon: Symbols.summarize,
            title: 'No summary yet',
            actionLabel: 'Summarize',
            job: job,
            outputRtl: target.rtl,
            showOutput: stripRuby,
            note: ready
                ? _summaryNote(recording, target.code)
                : 'Transcribe this recording first',
            options: ready
                ? LanguageRow(
                    label: 'Language',
                    languages: _session.languages,
                    lookup: _session.languageLookup,
                    value: target.code,
                    running: _session.runningLangs(
                      JobKind.summary,
                      recording.relPath,
                    ),
                    onChanged: _session.showSummary,
                  )
                : null,
            onStart: ready
                ? () {
                    _matchPanel(recording, tab);
                    _start(recording, tab);
                  }
                : null,
          );
          if (!recording.hasSummary) return panel;
          return Column(
            children: [
              _strip(recording, tab, menuOnly: true),
              Expanded(child: panel),
            ],
          );
        }
        return Column(
          children: [
            _strip(recording, tab),
            Expanded(
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (n) {
                  if (n.depth == 0) {
                    _setScrolledUnder(_Tab.summary, n.metrics.pixels > 0);
                  }
                  return false;
                },
                child: NotificationListener<ScrollUpdateNotification>(
                  onNotification: (n) {
                    if (n.depth == 0) {
                      _setScrolledUnder(_Tab.summary, n.metrics.pixels > 0);
                    }
                    return false;
                  },
                  child: Directionality(
                    textDirection: target.rtl ? .rtl : .ltr,
                    child: MarkdownView(summary),
                  ),
                ),
              ),
            ),
          ],
        );
    }
  }

  /// Switches between [recording]'s translations or summaries, for [tab], or
  /// starts a new one.
  Widget _languageMenu(Recording recording, _Tab tab) {
    return Tooltip(
      message: '${tab.label} language',
      child: TextButton(
        onPressed: () => _pickLanguageOn(recording, tab),
        style: TextButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.onSurface,
          padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
        ),
        child: Row(
          mainAxisSize: .min,
          children: [
            Text(_session.languages.resolve(_shownLang(tab)).name),
            const Icon(Symbols.arrow_drop_down),
          ],
        ),
      ),
    );
  }

  /// Asks which of [recording]'s translations or summaries to show on [tab],
  /// or to start a new one.
  Future<void> _pickLanguageOn(Recording recording, _Tab tab) async {
    const newOne = '';
    final shown = _shownLang(tab);
    final code = await showSheet<String>(
      context,
      builder: (context) => SheetBody(
        title: '${tab.label} language',
        children: [
          for (final code in _session.languages.sorted(
            _langsOn(recording, tab),
          ))
            SheetOption(
              title: _session.languages.resolve(code).name,
              selected: code == shown,
              onTap: () => Navigator.pop(context, code),
            ),
          const SheetDivider(),
          SheetOption(
            leading: const Icon(Symbols.add),
            title: 'New ${tab.noun}…',
            onTap: () => Navigator.pop(context, newOne),
          ),
        ],
      ),
    );
    if (code == null || !mounted) return;
    if (code == newOne) {
      await _newInLanguage(recording, tab);
    } else {
      _show(tab, code);
    }
  }

  /// Asks for a language [recording] has no translation or summary in, for
  /// [tab], then starts one and shows it.
  Future<void> _newInLanguage(Recording recording, _Tab tab) async {
    final summary = tab == _Tab.summary;
    String? lang = _newLang(recording, tab);
    var viaEnglish = false;
    var instructions = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final englishFirst =
              !summary && lang != null && _suggestEnglish(recording, lang!);
          final note = lang == null
              ? null
              : summary
              ? _summaryNote(recording, lang!)
              : englishFirst
              ? _englishFirstNote
              : null;
          return AlertDialog(
            title: Text('New ${tab.noun}'),
            content: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              children: [
                LanguageRow(
                  label: 'Language',
                  languages: _session.languages,
                  lookup: _session.languageLookup,
                  value: lang,
                  exclude: _taken(recording, tab),
                  onChanged: (code) => setDialogState(() => lang = code),
                ),
                if (note != null) ...[const SizedBox(height: 12), Text(note)],
                if (englishFirst) ...[
                  const SizedBox(height: 4),
                  CheckboxListTile(
                    value: viaEnglish,
                    onChanged: (value) =>
                        setDialogState(() => viaEnglish = value ?? false),
                    title: const Text('Translate to English first'),
                    controlAffinity: .leading,
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
                if (!summary) ...[
                  const SizedBox(height: 16),
                  _instructionsField(
                    lang: lang,
                    initialText: instructions,
                    onChanged: (text) => instructions = text,
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: lang == null
                    ? null
                    : () => Navigator.pop(context, true),
                child: Text(summary ? 'Summarize' : 'Translate'),
              ),
            ],
          );
        },
      ),
    );
    final chosen = lang;
    if (confirmed != true || chosen == null || !mounted) return;
    _start(
      recording,
      tab,
      into: chosen,
      viaEnglish: !summary && viaEnglish && _suggestEnglish(recording, chosen),
      instructions: summary ? '' : instructions,
    );
  }

  Widget _transcriptView(Recording recording) {
    return TranscriptView(
      key: ValueKey('${recording.relPath}:transcript'),
      search: _highlightOn(recording, _Tab.transcript),
      cues: _session.cues,
      readings: _session.settings.readings && _session.furiganaCues.isNotEmpty
          ? _session.furiganaCues
          : null,
      notes: _session.notes,
      noteImage: _session.noteImageOf,
      onPictureTap: (picture) => showPicture(context, picture),
      onNoteTap: (note) => editNote(context, _session, existing: note),
      language: _session.languages.resolve(recording.lang),
      speakerNames: _session.speakerNames,
      speakerOverrides: _session.speakerOverrides,
      activeIndex: _session.activeIndex,
      onSeek: _session.seekAndPlay,
      onLineLongPress: (cue, item) => _onLineLongPress(cue, item),
      onScrolledUnder: (under) => _setScrolledUnder(_Tab.transcript, under),
      selected: _selection,
      onLineTap: _toggleLine,
    );
  }

  Widget _translationView(Recording recording) {
    return TranscriptView(
      key: ValueKey('${recording.relPath}:translation'),
      search: _highlightOn(recording, _Tab.translation),
      cues: _session.translatedCues,
      readings:
          _session.settings.readings &&
              _session.translationFuriganaCues.isNotEmpty
          ? _session.translationFuriganaCues
          : null,
      notes: _session.notes,
      noteImage: _session.noteImageOf,
      onPictureTap: (picture) => showPicture(context, picture),
      onNoteTap: (note) => editNote(context, _session, existing: note),
      language: _session.languages.resolve(_session.translationLang),
      speakerNames: _session.speakerNames,
      speakerOverrides: _session.speakerOverrides,
      activeIndex: _session.translationActiveIndex,
      onSeek: _session.seekAndPlay,
      onLineLongPress: (cue, item) =>
          _onLineLongPress(cue, item, translation: _session.translationLang),
      onScrolledUnder: (under) => _setScrolledUnder(_Tab.translation, under),
      selected: _selection,
      onLineTap: _toggleLine,
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          textAlign: .center,
          style: Theme.of(context).textTheme.bodyLarge
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

/// What a transcript or translation [file] without cues shows: the text it
/// has instead.
class _NoCues extends StatelessWidget {
  const _NoCues(this.file);

  final File file;

  @override
  Widget build(BuildContext context) {
    final text = file.existsSync() ? file.readAsStringSync().trim() : '';
    if (text.isEmpty) return const _Message('No cues parsed');
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          'No subtitles in this file. It reads:',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(12),
          ),
          child: SelectableText(text, style: theme.textTheme.bodyMedium),
        ),
      ],
    );
  }
}

/// Says whether Gemini or the local model transcribes [lang], when the local
/// model is chosen in Settings.
class _TranscriberNote extends StatelessWidget {
  const _TranscriberNote(this.session, this.lang);

  final Session session;
  final String lang;

  String get _text {
    final language = session.languages.resolve(lang);
    final model = session.localModelFor(lang);
    if (model == null) {
      return 'There is no local model for ${language.name}, so this will be '
          'transcribed with Gemini.';
    }
    final missing = hasReadings(language) ? 'speaker or furigana' : 'speaker';
    final download = session.localModels.has(model)
        ? ''
        : ' Downloads ${formatBytes(model.bytes)} first.';
    return 'This will be transcribed with the local model, without $missing '
        'support.$download';
  }

  @override
  Widget build(BuildContext context) {
    if (session.settings.transcriptionProvider != .local) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        _text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Says that the open recording's language is missing from the list, and
/// offers to add it.
class _UnknownLanguageBar extends StatelessWidget {
  const _UnknownLanguageBar({required this.language, required this.onAdd});

  final Language language;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.secondaryContainer,
      child: InkWell(
        onTap: onAdd,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(
            children: [
              Icon(
                Symbols.translate,
                size: 18,
                color: theme.colorScheme.onSecondaryContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  language.name,
                  style: TextStyle(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
              TextButton(onPressed: onAdd, child: const Text('Add')),
            ],
          ),
        ),
      ),
    );
  }
}

/// A bar under the action strip with an offer about the open recording or work
/// being done on it, its [actions], and a close button when [onClose] is set.
class _OfferBar extends StatelessWidget {
  const _OfferBar({
    required this.icon,
    required this.text,
    this.actions = const [],
    this.onClose,
    this.accent = false,
    this.busy = false,
    this.progress,
  });

  final IconData icon;
  final String text;
  final List<Widget> actions;
  final VoidCallback? onClose;
  final bool accent;
  final bool busy;

  /// How far along it is while [busy], when known.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = accent
        ? colors.onSecondaryContainer
        : colors.onSurfaceVariant;
    return Material(
      color: accent ? colors.secondaryContainer : colors.surfaceContainerHigh,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 4, onClose == null ? 8 : 4, 4),
            child: Row(
              children: [
                Icon(icon, size: 18, color: foreground),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    text,
                    maxLines: 2,
                    overflow: .ellipsis,
                    style: TextStyle(color: foreground),
                  ),
                ),
                TextButtonTheme(
                  data: TextButtonThemeData(
                    style: TextButton.styleFrom(
                      visualDensity: .compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(48, 40),
                    ),
                  ),
                  child: Row(mainAxisSize: .min, children: actions),
                ),
                if (onClose != null)
                  IconButton(
                    tooltip: 'Close',
                    onPressed: onClose,
                    icon: Icon(Symbols.close, size: 20, color: foreground),
                  ),
              ],
            ),
          ),
          if (busy) LinearProgressIndicator(value: progress, minHeight: 2),
        ],
      ),
    );
  }
}

/// A slim bar above the tabs with a line about the open recording, and a
/// progress bar when it has a [progress].
class _Notice extends StatelessWidget {
  const _Notice(this.text, {this.progress});

  final String text;
  final ValueListenable<double?>? progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Text(text, style: theme.textTheme.bodyMedium),
          ),
          if (progress case final progress?)
            ValueListenableBuilder(
              valueListenable: progress,
              builder: (context, value, _) =>
                  LinearProgressIndicator(minHeight: 2, value: value),
            ),
        ],
      ),
    );
  }
}

/// The values of [bySpeaker] in speaker number order.
List<String> _ordered(Map<String, String> bySpeaker) {
  final speakers = bySpeaker.keys.toList()
    ..sort((a, b) => (int.tryParse(a) ?? 0).compareTo(int.tryParse(b) ?? 0));
  return [for (final s in speakers) bySpeaker[s]!];
}
