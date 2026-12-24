import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'copied_link.dart';
import 'folder_screen.dart';
import 'import_steps.dart';
import 'import_steps_sheet.dart';
import 'library.dart';
import 'import_link.dart';
import 'job_keeper.dart';
import 'link_import.dart';
import 'library_actions.dart' as actions;
import 'library_list.dart';
import 'library_search.dart';
import 'library_search_screen.dart';
import 'mini_player.dart';
import 'notice.dart';
import 'pip.dart';
import 'recording_actions.dart';
import 'recording_screen.dart';
import 'progress_text.dart';
import 'session.dart';
import 'settings_screen.dart';
import 'share_receiver.dart';
import 'share_sheet.dart';
import 'share_video.dart';
import 'sort_sheet.dart';
import 'srt.dart';
import 'updates.dart';
import 'menu.dart';

/// Opens the recording at a path in the library over the library screen.
/// Set while the library screen is up.
Future<void> Function(String relPath)? openRecording;

/// The app's first screen: every folder and recording in the library.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.session, required this.pip});

  final Session session;
  final PipController pip;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with WidgetsBindingObserver, RouteAware {
  late List<LibrarySection> _sections;

  /// The titles of the sections the user has open.
  final _expanded = <String>{};

  /// The paths of the recordings ticked, or null when not selecting.
  Set<String>? _ticked;

  /// The recording screen's route while it is open above this one.
  Route<void>? _recordingRoute;

  /// Ends when the recording that was open last is open again.
  late final Future<void> _restored;

  Session get _session => widget.session;

  late final _copiedLink = CopiedLinkOffer(
    const PlatformLinkClipboard(),
    _session.settings,
  );

  /// How far the loaded recording has played, from 0 to 1.
  late final Stream<double> _progress = _session.player.positionStream.map((
    position,
  ) {
    final total = _session.player.duration?.inMilliseconds ?? 0;
    return total == 0 ? 0.0 : (position.inMilliseconds / total).clamp(0.0, 1.0);
  }).asBroadcastStream();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sections = _session.library.scan();
    _probeDurations();
    _restored = _session.restore();
    listenForShares(
      onFiles: _importShared,
      onText: _importSharedText,
      onCopying: _receiving.update,
    );
    _session.addListener(_onSessionChanged);
    openRecording = _openPath;
    _copiedLink.check();
  }

  /// The open recording's path when the library was last scanned.
  String? _scannedWith;

  /// The paths of the recordings being downloaded when the library was
  /// last scanned.
  String _downloadingWith = '';

  /// How many jobs had ended when the library was last scanned.
  int _jobsEndedWith = 0;

  String get _downloading =>
      [for (final run in _session.imports.downloading) run.relPath].join('\n');

  void _onSessionChanged() {
    final open = _session.recording?.relPath;
    if (open != _scannedWith ||
        _downloading != _downloadingWith ||
        _session.jobsEnded != _jobsEndedWith) {
      _rescan();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) pipRouteObserver.subscribe(this, route);
  }

  @override
  void didPopNext() => _rescan();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _session.persistPosition();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pipRouteObserver.unsubscribe(this);
    _session.removeListener(_onSessionChanged);
    if (openRecording == _openPath) openRecording = null;
    _copiedLink.dispose();
    super.dispose();
  }

  void _rescan() {
    if (!mounted) return;
    _scannedWith = _session.recording?.relPath;
    _downloadingWith = _downloading;
    _jobsEndedWith = _session.jobsEnded;
    setState(() {
      _sections = _session.library.scan();
      final paths = {for (final r in _recordings) r.relPath};
      _setTicked(_ticked?.intersection(paths));
    });
    _probeDurations();
  }

  Iterable<Recording> get _recordings =>
      _sections.expand((section) => section.recordings);

  /// Ticks only [paths], and stops selecting when there are none.
  void _setTicked(Set<String>? paths) =>
      _ticked = paths == null || paths.isEmpty ? null : paths;

  void _tick(Recording recording) => setState(() {
    final ticked = {...?_ticked};
    if (!ticked.remove(recording.relPath)) ticked.add(recording.relPath);
    _setTicked(ticked);
  });

  List<Recording> get _tickedRecordings => [
    for (final r in _recordings)
      if (_ticked?.contains(r.relPath) ?? false) r,
  ];

  /// Combines the ticked recordings, which sit in [folder], and opens the
  /// result.
  Future<void> _combineTicked(Directory folder) async {
    final combined = await combineInFolder(context, _session, folder, {
      for (final r in _tickedRecordings) r.file.path,
    });
    if (combined == null || !mounted) return;
    setState(() => _ticked = null);
    _rescan();
    await _openProduced(combined);
  }

  /// Runs [action] on the ticked recordings, and stops selecting once it
  /// has done something.
  Future<void> _onTicked(
    Future<bool> Function(List<Recording> recordings) action,
  ) async {
    final done = await action(_tickedRecordings);
    if (done && mounted) setState(() => _ticked = null);
    _rescan();
  }

  /// The app bar while selecting. Select all ticks the recordings in the
  /// open [sections].
  AppBar _selectionBar(Set<String> ticked, List<LibrarySection> sections) =>
      AppBar(
        leading: IconButton(
          tooltip: 'Stop selecting',
          icon: const Icon(Symbols.close),
          onPressed: () => setState(() => _ticked = null),
        ),
        title: Text('${ticked.length} selected'),
        actions: [
          IconButton(
            tooltip: 'Select all in open folders',
            icon: const Icon(Symbols.select_all),
            onPressed: () => setState(
              () => _ticked = {
                ...ticked,
                for (final section in sections)
                  if (_expanded.contains(section.title))
                    for (final r in section.recordings) r.relPath,
              },
            ),
          ),
          MenuButton(
            tooltip: 'More actions',
            groups: [
              [
                menuEntry(
                  Symbols.drive_file_move,
                  'Move to folder',
                  () => _onTicked(
                    (recordings) =>
                        actions.moveRecordings(context, _session, recordings),
                  ),
                ),
                menuEntry(Symbols.merge, 'Combine', switch (combineFolderOf(
                  _tickedRecordings,
                )) {
                  final folder? => () => _combineTicked(folder),
                  null => null,
                }),
                menuEntry(
                  Symbols.folder_zip,
                  'Share as .zip',
                  () => _onTicked(
                    (recordings) =>
                        shareRecordingsZip(context, _session, recordings),
                  ),
                ),
              ],
              [
                menuEntry(
                  Symbols.delete,
                  'Move to trash',
                  () => _onTicked(
                    (recordings) => actions.trashRecordings(
                      context,
                      _session,
                      recordings,
                      _rescan,
                    ),
                  ),
                  destructive: true,
                ),
              ],
            ],
          ),
        ],
      );

  void _probeDurations() {
    _session.durations.probe([
      for (final section in _sections) ...section.recordings,
    ]);
  }

  /// Opens [recording] in the recording screen, at [hit] with [query] when
  /// given.
  Future<void> _open(
    Recording recording, {
    LibraryHit? hit,
    String query = '',
  }) async {
    if (_session.recording?.relPath != recording.relPath) {
      await _session.open(recording);
    }
    if (!mounted) return;
    await _showRecording(hit: hit, query: query);
  }

  /// Opens the recording at [relPath] over whatever is showing, or says it
  /// is gone.
  Future<void> _openPath(String relPath) async {
    await _restored;
    if (!mounted) return;
    if (_session.recording?.relPath == relPath &&
        (_recordingRoute?.isCurrent ?? false)) {
      return;
    }
    final file = _session.library.recordingAt(relPath);
    if (file == null) {
      showNotice('That recording is no longer in the library');
      return;
    }
    Navigator.popUntil(context, (route) => route.isFirst);
    _recordingRoute = null;
    await _open(_session.library.describe(file));
  }

  /// Pushes the recording screen for the open recording, unless it is open.
  Future<void> _showRecording({LibraryHit? hit, String query = ''}) async {
    if (_recordingRoute != null || _session.recording == null) return;
    final route = MaterialPageRoute<void>(
      builder: (_) => RecordingScreen(
        session: _session,
        pip: widget.pip,
        onLibraryChanged: _rescan,
        hit: hit,
        query: query,
      ),
    );
    _recordingRoute = route;
    await Navigator.push(context, route);
    if (_recordingRoute == route) _recordingRoute = null;
  }

  /// Opens [file] when a flow produced it.
  Future<void> _openProduced(File? file) async {
    if (file == null || !mounted) return;
    await _open(_session.library.describe(file));
  }

  final _receiving = ReceivingNotice(appNotices);

  /// Opens the link import with the [text] another app shared.
  Future<void> _importSharedText(String text) async {
    if (!mounted) return;
    await _importLink(text: text.trim());
  }

  /// Opens the link import with the link on the clipboard.
  Future<void> _importCopiedLink() async {
    final text = await _copiedLink.take();
    if (!mounted) return;
    await _importLink(text: text?.trim() ?? '');
  }

  Future<void> _importLink({String text = ''}) async {
    await importLink(
      context,
      _session,
      text: text,
      onStarted: (job) => setState(
        () => _expanded.add(
          job.folder.path == _session.library.root.path
              ? looseSectionTitle
              : p.basename(job.folder.path),
        ),
      ),
    );
  }

  Future<void> _importPicked() async {
    final picked = await FilePicker.pickFiles();
    if (!mounted) return;
    await _importFrom([
      for (final f in picked)
        if (f.path != null) (file: File(f.path!), name: f.name),
    ]);
    await FilePicker.clearTemporaryFiles();
  }

  /// Imports files another app shared, then removes their cache copies.
  Future<void> _importShared(List<File> files, int unreadable) async {
    if (!mounted) return;
    if (files.isEmpty) {
      showNotice(
        unreadable == 1
            ? 'The shared file could not be read'
            : 'The shared files could not be read',
      );
      return;
    }
    await _importFrom([
      for (final f in files) (file: f, name: p.basename(f.path)),
    ]);
    for (final f in files) {
      if (f.parent.existsSync()) f.parent.deleteSync(recursive: true);
    }
  }

  /// Imports [sources], then shows the recording the import opened.
  Future<void> _importFrom(List<actions.ImportSource> sources) async {
    final before = _session.recording?.relPath;
    await actions.importSources(context, _session, sources);
    _rescan();
    final after = _session.recording?.relPath;
    if (mounted && after != null && after != before) await _showRecording();
  }

  Future<void> _search() async {
    final picked = await Navigator.push<PickedHit>(
      context,
      MaterialPageRoute(
        builder: (_) => LibrarySearchScreen(
          rootPath: _session.library.root.path,
          languageOf: _session.languages.resolve,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final file = _session.library.recordingAt(picked.hit.relPath);
    if (file == null) return;
    await _open(
      _session.library.describe(file),
      hit: picked.hit,
      query: picked.query,
    );
  }

  Future<void> _openSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(session: _session),
      ),
    );
    _rescan();
  }

  Future<void> _onLibraryAction(LibraryAction action) async {
    switch (action) {
      case LibraryAction.search:
        await _search();
      case LibraryAction.import:
        await _importPicked();
      case LibraryAction.importLink:
        await _importLink();
      case LibraryAction.newFolder:
        await actions.createFolder(context, _session);
      case LibraryAction.settings:
        await _openSettings();
    }
    _rescan();
  }

  Future<void> _onFolderAction(
    LibrarySection section,
    FolderAction action,
  ) async {
    final folder = section.folder!;
    switch (action) {
      case FolderAction.summary:
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => FolderScreen(
              session: _session,
              folder: folder,
              onOpenSettings: _openSettings,
            ),
          ),
        );
      case FolderAction.combine:
        final combined = await combineInFolder(
          context,
          _session,
          folder,
          allIfOneFormat(section),
        );
        _rescan();
        await _openProduced(combined);
      case FolderAction.shareZip:
        await shareFolderZip(context, _session, folder);
      case FolderAction.rename:
        await actions.renameFolder(context, _session, folder);
      case FolderAction.trash:
        await actions.trashFolder(context, _session, folder, _rescan);
    }
    _rescan();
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
      _rescan,
    );
    _rescan();
    await _openProduced(produced);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        _session,
        _session.durations,
        _session.settings,
        appUpdates,
        _copiedLink,
      ]),
      builder: (context, _) {
        final (sort, ascending) = librarySortOf(_session.settings);
        final imports = [
          for (final run in _session.imports.downloading)
            (
              relPath: run.relPath,
              name: run.name,
              craig: run.download is CraigCheckedLink,
              video: videoExts.contains(p.extension(run.relPath).toLowerCase()),
              status: () => runStatus(
                run,
                (code) => _session.languages.resolve(code).name,
                progress: _session.imports.jobOf(run, 0)?.progress,
                parts: _session.imports.jobOf(run, 0)?.partCount,
                size: switch (_session.imports.jobOf(run, 0)) {
                  VideoImportJob(:final downloaded) => downloaded,
                  _ => null,
                },
              ),
              failed: run.failedAt != null,
              job: _session.imports.jobOf(run, 0),
            ),
        ];
        final root = _session.library.root;
        final sections = withFolders(
          sortSections(
            _sections,
            sort,
            ascending: ascending,
            durationOf: _session.durations.of,
          ),
          {
            for (final import in imports)
              Directory(
                p.normalize(p.join(root.path, p.dirname(import.relPath))),
              ),
          },
          root,
        );
        final ticked = _ticked;
        final scaffold = Scaffold(
          bottomNavigationBar: switch (_session.recording) {
            final recording? => MiniPlayer(
              recording: recording,
              playing: _session.player.playingStream,
              progress: _progress,
              onPlay: _session.player.play,
              onPause: _session.player.pause,
              onOpen: _showRecording,
              playable: _session.playable,
            ),
            null => null,
          },
          floatingActionButton: sections.isEmpty || ticked != null
              ? null
              : Column(
                  mainAxisSize: .min,
                  crossAxisAlignment: .end,
                  children: [
                    if (_copiedLink.available) ...[
                      CopiedLinkPill(
                        onImport: _importCopiedLink,
                        onDismiss: _copiedLink.dismiss,
                      ),
                      const SizedBox(height: copiedLinkPillGap),
                    ],
                    FloatingActionButton.extended(
                      onPressed: () => _onLibraryAction(LibraryAction.import),
                      icon: const Icon(Symbols.add),
                      label: const Text('Import'),
                    ),
                  ],
                ),
          appBar: ticked != null
              ? _selectionBar(ticked, sections)
              : AppBar(
                  title: Row(
                    children: [
                      IconTheme(
                        data: IconThemeData(
                          size: 28,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        child: const ThothMarkIcon(),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Thoth',
                        style: brandNameStyle(
                          Theme.of(context).colorScheme.onSurface,
                          24,
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    IconButton(
                      tooltip: 'Search all recordings',
                      icon: const Icon(Symbols.search),
                      onPressed: () => _onLibraryAction(LibraryAction.search),
                    ),
                    MenuButton(
                      tooltip: 'More options',
                      dot: appUpdates.available != null,
                      groups: [
                        [
                          menuEntry(
                            Symbols.link,
                            'Import link',
                            () => _onLibraryAction(LibraryAction.importLink),
                          ),
                          menuEntry(
                            Symbols.create_new_folder,
                            'New folder',
                            () => _onLibraryAction(LibraryAction.newFolder),
                          ),
                          menuEntry(
                            Symbols.sort,
                            'Sort…',
                            () => showSortSheet(context, _session.settings),
                          ),
                        ],
                        [
                          menuEntry(
                            Symbols.settings,
                            'Settings',
                            () => _onLibraryAction(LibraryAction.settings),
                            dot: appUpdates.available != null,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
          body: sections.isEmpty
              ? EmptyLibrary(
                  onImport: () => _onLibraryAction(LibraryAction.import),
                  onImportLink: () =>
                      _onLibraryAction(LibraryAction.importLink),
                  onImportCopiedLink: _copiedLink.available
                      ? _importCopiedLink
                      : null,
                )
              : LibraryList(
                  bottomPadding: _copiedLink.available
                      ? 88 + copiedLinkPillHeight + copiedLinkPillGap
                      : 88,
                  sections: sections,
                  importsIn: (section) => [
                    for (final import in imports)
                      if (p.normalize(
                            p.join(root.path, p.dirname(import.relPath)),
                          ) ==
                          p.normalize((section.folder ?? root).path))
                        import,
                  ],
                  onImportTap: (import) => showImportSteps(
                    context,
                    _session,
                    relPath: import.relPath,
                    name: import.name,
                  ),
                  workOn: (r) => switch (_session.runningOn(r.relPath)) {
                    [] => null,
                    [final one] => (
                      status: () =>
                          jobDoing(one.kind, one.language) +
                          progressDetail(
                            one.job.progress,
                            parts: one.job.partCount,
                          ),
                      failed: false,
                      job: one.job,
                    ),
                    final several => (
                      status: () => '${several.length} jobs running',
                      failed: false,
                      job: null,
                    ),
                  },
                  stepsOf: (r) {
                    final run = _session.imports.of(r.relPath);
                    if (run == null) return null;
                    final job = switch (run.runningAt) {
                      final at? => _session.imports.jobOf(run, at),
                      null => null,
                    };
                    return (
                      status: () => runStatus(
                        run,
                        (code) => _session.languages.resolve(code).name,
                        progress: job?.progress,
                        parts: job?.partCount,
                      ),
                      failed: run.failedAt != null,
                      job: job,
                    );
                  },
                  onStepsTap: (r) => showImportSteps(
                    context,
                    _session,
                    relPath: r.relPath,
                    name: r.name,
                  ),
                  folderTotal: switch (sort) {
                    LibrarySort.name => null,
                    LibrarySort.size => (s) => formatBytes(s.size),
                    LibrarySort.duration => (s) => _totalDuration(s),
                    LibrarySort.imported => null,
                  },
                  selected: _session.recording?.relPath,
                  expanded: _expanded,
                  durationOf: _session.durations.of,
                  isBusy: (r) => _session.recordingBusy(r.relPath),
                  onSelect: _open,
                  onFolderAction: _onFolderAction,
                  onRecordingAction: _onRecordingAction,
                  ticked: ticked,
                  onTick: _tick,
                ),
        );
        return PopScope(
          canPop: ticked == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) setState(() => _ticked = null);
          },
          child: scaffold,
        );
      },
    );
  }

  /// The total length of [section]'s recordings, or null while any is
  /// unknown.
  String? _totalDuration(LibrarySection section) {
    var total = 0.0;
    for (final r in section.recordings) {
      final seconds = _session.durations.of(r);
      if (seconds == null) return null;
      total += seconds;
    }
    return formatClock(total);
  }
}

/// What the library shows with no recordings in it.
class EmptyLibrary extends StatelessWidget {
  const EmptyLibrary({
    super.key,
    required this.onImport,
    required this.onImportLink,
    this.onImportCopiedLink,
  });

  final VoidCallback onImport;
  final VoidCallback onImportLink;

  /// Imports the link on the clipboard, or null when it holds none on
  /// offer.
  final VoidCallback? onImportCopiedLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: .min,
          children: [
            Icon(
              Symbols.library_music,
              size: 48,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text('No recordings yet', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              'Import audio or video files, or share them into the app from '
              'another one.',
              textAlign: .center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onImport,
              icon: const Icon(Symbols.add),
              label: const Text('Import files'),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: onImportLink,
              icon: const Icon(Symbols.link),
              label: const Text('Import a link'),
            ),
            if (onImportCopiedLink case final onImportCopiedLink?)
              TextButton.icon(
                onPressed: onImportCopiedLink,
                icon: const Icon(Symbols.content_paste_go),
                label: const Text('Import copied link'),
              ),
          ],
        ),
      ),
    );
  }
}
