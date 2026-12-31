import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../importing/import_steps.dart';
import '../importing/import_steps_sheet.dart';
import '../jobs/job_ring.dart';
import '../library/library.dart';
import '../library/library_list.dart';
import '../library/library_search.dart';
import '../playback/fullscreen_video.dart';
import '../playback/pip.dart';
import '../playback/playback.dart';
import '../playback/player_bar.dart';
import '../playback/video_panel.dart';
import '../session.dart';
import '../settings/settings_screen.dart';
import '../settings/updates.dart';
import '../ui/menu.dart';
import '../ui/swipe_back.dart';
import 'job_tab.dart';
import 'note_editor.dart';
import 'recording_actions.dart';
import 'recording_view.dart';
import 'summary_tab.dart';
import 'tab_lines.dart';
import 'transcript_tab.dart';
import 'translation_tab.dart';

/// The open recording: its video, its tabs and the player.
class RecordingScreen extends StatefulWidget {
  const RecordingScreen({
    super.key,
    required this.session,
    required this.pip,
    required this.onLibraryChanged,
    required this.onProduced,
    this.hit,
    this.query = '',
  });

  final Session session;
  final PipController pip;

  final VoidCallback onLibraryChanged;

  /// Opens the recording a trim, split or combine made. May be called after
  /// this screen has closed.
  final ValueChanged<File> onProduced;

  /// A library search hit to show, found by [query].
  final LibraryHit? hit;
  final String query;

  @override
  State<RecordingScreen> createState() => _RecordingScreenState();
}

class _RecordingScreenState extends State<RecordingScreen> with RouteAware {
  late final _view = RecordingView(
    widget.session,
    onOpenSettings: _openSettings,
  );
  bool _showVideo = true;

  VideoPicture? _picture;

  /// The open recording's path.
  String? _openPath;

  /// Whether this screen is in front of every other route.
  bool _inFront = true;
  StreamSubscription<bool>? _playingSub;

  /// The open recording's tab controller and its key.
  TabController? _tabController;
  String? _tabKey;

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
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      });
    }
    final video = _session.player.video;
    final path = recording?.relPath;
    final picture = _picture;
    if (!_session.audio.switching && !identical(video, picture?.controller)) {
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
      _view.reset();
    }
    _updatePip();
  }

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

  /// Shows the tab with the lines of [subtitles].
  void _showSubtitles(SubtitleMode subtitles) {
    final tab = switch (subtitles) {
      .transcript => RecordingTab.transcript,
      .translation => RecordingTab.translation,
      .off => null,
    };
    if (tab != null) _tabController?.index = tab.index;
  }

  /// Keeps the shown tab current for the tab controller of [key].
  void _rememberTabs(TabController controller, String key) {
    if (identical(controller, _tabController)) return;
    _tabController = controller;
    _tabKey = key;
    _view.tab = RecordingTab.values[controller.index];
    controller.addListener(() {
      if (controller.index == _view.tab.index) return;
      setState(() {
        _view.tab = RecordingTab.values[controller.index];
        if (_view.search.isOpen) _view.search.restart();
      });
    });
  }

  PreferredSizeWidget _tabBar(Recording recording) => TabBar(
    tabs: [
      for (final t in RecordingTab.values)
        JobTab(
          t.label,
          running: t == RecordingTab.transcript
              ? _session.isRunning(t.kind, recording.relPath) ||
                    _session.isRunning(JobKind.screenText, recording.relPath) ||
                    _session.isRunning(JobKind.readText, recording.relPath)
              : _session.runningLangs(t.kind, recording.relPath).isNotEmpty ||
                    t == RecordingTab.translation &&
                        _session
                            .runningLangs(JobKind.voiceOver, recording.relPath)
                            .isNotEmpty,
        ),
    ],
  );

  Future<void> _openAtHit(LibraryHit hit, String query) async {
    final recording = await _view.openHit(hit, query);
    if (recording == null || !mounted) return;
    _tabKey = recording.relPath;
    _tabController?.animateTo(_view.tab.index);
  }

  Future<void> _onRecordingAction(
    Recording recording,
    RecordingAction action,
  ) async {
    final produced = await runRecordingAction(
      context,
      _session,
      recording,
      action,
      widget.onLibraryChanged,
      subtitles: _view.subtitles,
    );
    widget.onLibraryChanged();
    if (produced != null) widget.onProduced(produced);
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
    _view.dispose();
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        _session,
        _view,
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
        final tabKey = recording.relPath;
        return DefaultTabController(
          key: ValueKey(tabKey),
          length: RecordingTab.values.length,
          initialIndex: tabKey == _tabKey ? _view.tab.index : 0,
          child: Builder(
            builder: (tabContext) {
              _rememberTabs(DefaultTabController.of(tabContext), tabKey);
              return _scaffold(recording);
            },
          ),
        );
      },
    );
  }

  Widget _scaffold(Recording recording) {
    final picture = _picture;
    final searching = _view.search.isOpen;
    return PopScope(
      canPop: !searching && _view.selection == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_view.selection != null) {
          _view.clearSelection();
        } else {
          _view.search.close();
        }
      },
      child: Scaffold(
        appBar: searching ? _searchBar(recording) : _appBar(recording),
        body: _session.loadError != null
            ? TabMessage(_session.loadError!)
            : Column(
                children: [
                  if (_session.preparing)
                    _Notice(
                      'Preparing this file for playback. This happens once.',
                      progress: _session.preparingProgress,
                    ),
                  if (_session.audio.makingCopy)
                    _Notice(
                      'Preparing this voice-over for playback.',
                      progress: _session.audio.progress,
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
                      translations: _view.tab != RecordingTab.transcript,
                      onSubtitles: _showSubtitles,
                      subtitles: () => firstSubtitles(
                        switch (_view.tab) {
                          RecordingTab.transcript => [SubtitleMode.transcript],
                          RecordingTab.translation => [
                            SubtitleMode.translation,
                          ],
                          RecordingTab.summary => [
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
                          TranscriptTab(_view, recording),
                          TranslationTab(_view, recording),
                          SummaryTab(_view, recording),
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

  AppBar _appBar(Recording recording) => AppBar(
    titleSpacing: 8,
    title: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _onRecordingAction(recording, RecordingAction.rename),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(recording.name),
      ),
    ),
    actions: [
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
              : switch (run.runningAt) {
                  final at? => JobRing(
                    _session.imports.jobOf(run, at),
                    size: 16,
                  ),
                  null => const Icon(Symbols.schedule, size: 18),
                },
          label: Text(runPosition(run)),
        ),
      if (recording.isVideo && !_session.pictureUnavailable)
        IconButton(
          tooltip: _showVideo ? 'Hide video' : 'Show video',
          icon: Icon(_showVideo ? Symbols.videocam : Symbols.videocam_off),
          onPressed: () => _setShowVideo(!_showVideo),
        ),
      IconButton(
        tooltip: 'Search',
        icon: const Icon(Symbols.search),
        onPressed: _view.search.open,
      ),
      _menu(recording),
    ],
    bottom: _tabBar(recording),
  );

  AppBar _searchBar(Recording recording) {
    final search = _view.search;
    final count = _view.matchesOn(recording, _view.tab).length;
    Widget stepButton(String tooltip, IconData icon, int by) => IconButton(
      tooltip: tooltip,
      icon: Icon(icon),
      onPressed: count == 0 ? null : () => search.step(by, count),
    );
    return AppBar(
      leading: IconButton(
        tooltip: 'Close search',
        icon: const Icon(Symbols.arrow_back),
        onPressed: search.close,
      ),
      title: TextField(
        controller: search.field,
        autofocus: search.takesFocus,
        textInputAction: TextInputAction.search,
        onChanged: search.onChanged,
        onSubmitted: (text) => search.onSubmitted(text, count),
        decoration: const InputDecoration(
          hintText: 'Search',
          border: InputBorder.none,
        ),
      ),
      actions: [
        if (search.query.trim().isNotEmpty)
          Text(
            count == 0
                ? 'No matches'
                : '${search.current(count) + 1} of $count',
            style: Theme.of(context).textTheme.labelLarge,
          ),
        stepButton('Previous match', Symbols.keyboard_arrow_up, -1),
        stepButton('Next match', Symbols.keyboard_arrow_down, 1),
      ],
      bottom: _tabBar(recording),
    );
  }
}

/// A slim bar with a line about the open recording and its [progress].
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
