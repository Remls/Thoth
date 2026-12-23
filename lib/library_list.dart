import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'craig_icon.dart';
import 'job.dart';
import 'job_ring.dart';
import 'library.dart';
import 'srt.dart';
import 'menu.dart';
import 'progress_text.dart';
import 'sheet.dart';

/// A recording being downloaded, at [relPath] once it is: its [name],
/// whether it comes from Craig or is a [video], where its steps have got
/// to, and whether one [failed]. [job] is the download while it runs.
typedef PendingImport = ({
  String relPath,
  String name,
  bool craig,
  bool video,
  String Function() status,
  bool failed,
  Job? job,
});

/// Where the work on a recording has got to, whether it [failed], and the
/// [job] that is running.
typedef RowProgress = ({String Function() status, bool failed, Job? job});

enum LibraryAction { search, import, importLink, newFolder, settings }

enum FolderAction { summary, combine, shareZip, rename, trash }

enum RecordingAction {
  share,
  openLink,
  trim,
  split,
  combine,
  rename,
  move,
  trash,
}

/// The actions on [recording], in menu order, with the groups they fall in.
List<List<(RecordingAction, IconData, String)>> recordingActionsFor(
  Recording recording,
) => [
  for (final group in _recordingActionGroups)
    [
      for (final entry in group)
        if (entry.$1 != RecordingAction.openLink ||
            recording.importedFrom != null)
          entry,
    ],
];

const _recordingActionGroups = [
  [
    (RecordingAction.share, Symbols.ios_share, 'Export and share'),
    (RecordingAction.openLink, Symbols.open_in_new, 'Open link'),
  ],
  [
    (RecordingAction.trim, Symbols.content_cut, 'Trim'),
    (RecordingAction.split, Symbols.call_split, 'Split into chunks'),
    (RecordingAction.combine, Symbols.merge, 'Combine with others'),
  ],
  [
    (RecordingAction.rename, Symbols.edit, 'Rename'),
    (RecordingAction.move, Symbols.drive_file_move, 'Move to folder'),
    (RecordingAction.trash, Symbols.delete, 'Move to trash'),
  ],
];

/// [sections] with an empty section added for each of [folders] that has
/// none. [root] stands for the section of loose files.
List<LibrarySection> withFolders(
  List<LibrarySection> sections,
  Iterable<Directory> folders,
  Directory root,
) {
  final out = [...sections];
  for (final folder in folders) {
    final isRoot = folder.path == root.path;
    final has = out.any(
      (s) => isRoot ? s.folder == null : s.folder?.path == folder.path,
    );
    if (has) continue;
    out.add(
      isRoot
          ? const LibrarySection(looseSectionTitle, [])
          : LibrarySection(p.basename(folder.path), const [], folder: folder),
    );
  }
  return out;
}

/// The library's folders as expandable sections, each listing its
/// recordings.
class LibraryList extends StatefulWidget {
  const LibraryList({
    super.key,
    required this.sections,
    required this.selected,
    required this.expanded,
    required this.durationOf,
    required this.isBusy,
    required this.onSelect,
    required this.onFolderAction,
    required this.onRecordingAction,
    this.folderTotal,
    this.importsIn,
    this.onImportTap,
    this.workOn,
    this.stepsOf,
    this.onStepsTap,
    this.ticked,
    this.onTick,
    this.bottomPadding = 88,
  });

  /// The empty space under the last row.
  final double bottomPadding;

  final List<LibrarySection> sections;

  /// A total shown after each folder's count, or null for none.
  final String? Function(LibrarySection section)? folderTotal;

  /// The open recording's path relative to the library root.
  final String? selected;

  /// The titles of the sections shown open. The list updates it as the user
  /// opens and closes sections.
  final Set<String> expanded;

  /// A recording's length in seconds, when known.
  final double? Function(Recording recording) durationOf;

  /// Whether a job is running on a recording.
  final bool Function(Recording recording) isBusy;
  final ValueChanged<Recording> onSelect;
  final void Function(LibrarySection section, FolderAction action)
  onFolderAction;
  final void Function(Recording recording, RecordingAction action)
  onRecordingAction;

  /// The recordings being downloaded into a section's folder.
  final List<PendingImport> Function(LibrarySection section)? importsIn;
  final ValueChanged<PendingImport>? onImportTap;

  /// Where the jobs running on a recording have got to, or null when there
  /// are none.
  final RowProgress? Function(Recording recording)? workOn;

  /// Where the steps chosen at import have got to on a recording, and
  /// whether one failed, or null when it has none left.
  final RowProgress? Function(Recording recording)? stepsOf;

  /// Called to show a recording's steps.
  final ValueChanged<Recording>? onStepsTap;

  /// The paths of the recordings ticked, relative to the library root, or
  /// null when not selecting.
  final Set<String>? ticked;

  /// Called to tick or untick a recording, or to start selecting with it.
  final ValueChanged<Recording>? onTick;

  @override
  State<LibraryList> createState() => _LibraryListState();
}

class _LibraryListState extends State<LibraryList> {
  @override
  void initState() {
    super.initState();
    for (final section in widget.sections) {
      if (section.recordings.any((r) => r.relPath == widget.selected)) {
        widget.expanded.add(section.title);
      }
    }
  }

  void _toggle(String title) => setState(() {
    if (!widget.expanded.remove(title)) widget.expanded.add(title);
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.only(bottom: widget.bottomPadding),
      children: [
        for (final (section, imports) in [
          for (final section in widget.sections)
            (section, widget.importsIn?.call(section) ?? const []),
        ]) ...[
          _FolderRow(
            section: section,
            total: widget.folderTotal?.call(section),
            open: widget.expanded.contains(section.title),
            ticked: widget.ticked == null
                ? null
                : section.recordings
                      .where((r) => widget.ticked!.contains(r.relPath))
                      .length,
            busy: imports.isNotEmpty || section.recordings.any(widget.isBusy),
            onToggle: () => _toggle(section.title),
            onAction: (action) => widget.onFolderAction(section, action),
          ),
          if (widget.expanded.contains(section.title))
            for (final import in imports)
              _ImportRow(
                import: import,
                onTap: () => widget.onImportTap?.call(import),
              ),
          if (widget.expanded.contains(section.title))
            for (final r in section.recordings)
              _RecordingRow(
                recording: r,
                duration: widget.durationOf(r),
                busy: widget.isBusy(r),
                work: widget.workOn?.call(r),
                steps: widget.stepsOf?.call(r),
                onSteps: () => widget.onStepsTap?.call(r),
                ticked: widget.ticked?.contains(r.relPath),
                selected:
                    widget.ticked?.contains(r.relPath) ??
                    r.relPath == widget.selected,
                onTap: () => widget.ticked == null
                    ? widget.onSelect(r)
                    : widget.onTick?.call(r),
                onLongPress: () => widget.ticked == null
                    ? _showRecordingActions(context, r)
                    : widget.onTick?.call(r),
              ),
        ],
      ],
    );
  }

  Future<void> _showRecordingActions(
    BuildContext context,
    Recording recording,
  ) async {
    final run = await showSheet<VoidCallback>(
      context,
      builder: (context) => SheetBody(
        title: recording.name,
        children: [
          if (widget.onTick case final onTick?) ...[
            SheetOption(
              leading: const Icon(Symbols.checklist),
              title: 'Select multiple',
              onTap: () => Navigator.pop(context, () => onTick(recording)),
            ),
            const SheetDivider(),
          ],
          for (final (i, group) in recordingActionsFor(recording).indexed) ...[
            if (i > 0) const SheetDivider(),
            for (final (action, icon, label) in group)
              SheetOption(
                leading: Icon(icon),
                title: label,
                destructive: action == RecordingAction.trash,
                onTap: () => Navigator.pop(
                  context,
                  () => widget.onRecordingAction(recording, action),
                ),
              ),
          ],
        ],
      ),
    );
    run?.call();
  }
}

// Column positions shared by folder and recording rows, so icons, names,
// numbers and trailing controls line up.
const _iconLeft = 32.0;
const _iconBox = 18.0;
const _nameGap = 8.0;
const _statusIcon = 14.0;
const _statusGap = 4.0;
const _trailingWidth = 3 * (_statusIcon + _statusGap);
const _rightPad = 14.0;

/// Centres glyphs in their line box so text sits level with icons.
const _level = TextStyle(height: 1.2, leadingDistribution: .even);

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) {
    return const SizedBox.square(
      dimension: 12,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }
}

/// A folder's header row: tap to open or close it.
class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.section,
    required this.total,
    required this.open,
    required this.ticked,
    required this.busy,
    required this.onToggle,
    required this.onAction,
  });

  final LibrarySection section;
  final String? total;
  final bool open;

  /// How many of its recordings are ticked, or null when not selecting.
  final int? ticked;
  final bool busy;
  final VoidCallback onToggle;
  final ValueChanged<FolderAction> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      child: InkWell(
        onTap: onToggle,
        child: SizedBox(
          height: 40,
          child: Row(
            children: [
              SizedBox(
                width: _iconLeft,
                child: Icon(
                  open ? Symbols.expand_more : Symbols.chevron_right,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              SizedBox.square(
                dimension: _iconBox,
                child: busy
                    ? const Center(child: _Spinner())
                    : Icon(
                        section.folder == null
                            ? Symbols.inbox
                            : open
                            ? Symbols.folder_open
                            : Symbols.folder,
                        fill: section.folder != null && !open ? 1 : 0,
                        size: _iconBox,
                        color: scheme.primary,
                      ),
              ),
              const SizedBox(width: _nameGap),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        section.title,
                        maxLines: 1,
                        overflow: .ellipsis,
                        style: theme.textTheme.titleSmall?.merge(_level),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      switch (ticked) {
                        final ticked? when ticked > 0 =>
                          '$ticked of ${section.recordings.length} selected',
                        _ => [
                          '${section.recordings.length}',
                          ?total,
                        ].join(', '),
                      },
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: scheme.onSurfaceVariant)
                          .merge(_level),
                    ),
                  ],
                ),
              ),
              if (section.folder == null || ticked != null)
                const SizedBox(width: _trailingWidth + _rightPad)
              else
                MenuButton(
                  tooltip: 'Folder actions',
                  groups: [
                    [
                      menuEntry(
                        Symbols.summarize,
                        'Summary',
                        () => onAction(FolderAction.summary),
                      ),
                      menuEntry(
                        Symbols.merge,
                        'Combine recordings',
                        () => onAction(FolderAction.combine),
                      ),
                      menuEntry(
                        Symbols.folder_zip,
                        'Share as .zip',
                        () => onAction(FolderAction.shareZip),
                      ),
                    ],
                    [
                      menuEntry(
                        Symbols.edit,
                        'Rename',
                        () => onAction(FolderAction.rename),
                      ),
                      menuEntry(
                        Symbols.delete,
                        'Move to trash',
                        () => onAction(FolderAction.trash),
                        destructive: true,
                      ),
                    ],
                  ],
                  child: SizedBox(
                    width: _trailingWidth + _rightPad,
                    height: 40,
                    child: Align(
                      alignment: const Alignment(0.62, 0),
                      child: Icon(
                        Symbols.more_vert,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One recording indented under its folder: its name, with its length and
/// size below.
class _RecordingRow extends StatelessWidget {
  const _RecordingRow({
    required this.recording,
    required this.duration,
    required this.busy,
    required this.work,
    required this.steps,
    required this.onSteps,
    required this.ticked,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
  });

  final Recording recording;
  final double? duration;
  final bool busy;

  /// Where the jobs running have got to, shown in place of the length and
  /// size when there are no [steps].
  final RowProgress? work;

  /// Where the steps chosen at import have got to, shown in place of the
  /// length and size, or null when there are none left.
  final RowProgress? steps;
  final VoidCallback onSteps;

  /// Whether it is ticked, or null when not selecting.
  final bool? ticked;

  /// Whether the row is highlighted.
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    Widget status(IconData icon, String label, bool done) {
      return Padding(
        padding: const EdgeInsetsDirectional.only(start: _statusGap),
        child: Icon(
          icon,
          size: _statusIcon,
          semanticLabel: '$label: ${done ? 'done' : 'not done'}',
          color: done ? scheme.primary : scheme.outlineVariant,
        ),
      );
    }

    return Material(
      color: selected ? scheme.secondaryContainer : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(_iconLeft, 8, _rightPad, 8),
          child: Row(
            children: [
              SizedBox(
                width: _iconBox,
                child: switch (ticked) {
                  final ticked? => Icon(
                    ticked
                        ? Symbols.check_circle
                        : Symbols.radio_button_unchecked,
                    fill: ticked ? 1 : 0,
                    size: _iconBox,
                    color: ticked ? scheme.primary : muted,
                  ),
                  null => Icon(
                    recording.isVideo ? Symbols.videocam : Symbols.graphic_eq,
                    size: 16,
                    color: muted,
                  ),
                },
              ),
              const SizedBox(width: _nameGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: .start,
                  children: [
                    Text(
                      recording.name,
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(
                            color: selected
                                ? scheme.onSecondaryContainer
                                : null,
                            fontWeight: selected ? .w600 : null,
                          )
                          .merge(_level),
                    ),
                    const SizedBox(height: 2),
                    ListenableBuilder(
                      listenable: Listenable.merge([?(steps ?? work)?.job]),
                      builder: (context, _) => Text(
                        (steps ?? work)?.status() ??
                            [
                              if (duration != null) formatClock(duration!),
                              formatBytes(recording.size),
                            ].join('   '),
                        maxLines: 1,
                        overflow: .ellipsis,
                        style: theme.textTheme.labelSmall
                            ?.copyWith(
                              color: steps?.failed ?? false
                                  ? scheme.error
                                  : muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            )
                            .merge(_level),
                      ),
                    ),
                  ],
                ),
              ),
              if (steps case final steps?)
                IconButton(
                  tooltip: 'Steps',
                  visualDensity: .compact,
                  onPressed: onSteps,
                  icon: steps.failed
                      ? Icon(Symbols.error, size: 18, color: scheme.error)
                      : JobRing(steps.job),
                )
              else if (busy) ...[
                JobRing(work?.job),
                const SizedBox(width: 4),
              ],
              status(Symbols.subject, 'Transcript', recording.hasTranscript),
              status(
                Symbols.translate,
                'Translation',
                recording.hasTranslation,
              ),
              status(Symbols.summarize, 'Summary', recording.hasSummary),
            ],
          ),
        ),
      ),
    );
  }
}

/// A recording being downloaded, in the place it will take: its name, with
/// where its steps have got to below.
class _ImportRow extends StatelessWidget {
  const _ImportRow({required this.import, required this.onTap});

  final PendingImport import;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final job = import.job;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(_iconLeft, 8, _rightPad, 8),
        child: ListenableBuilder(
          listenable: Listenable.merge([?job]),
          builder: (context, _) => Row(
            children: [
              SizedBox(
                width: _iconBox,
                child: IconTheme.merge(
                  data: IconThemeData(size: 16, color: muted),
                  child: import.craig
                      ? const CraigIcon()
                      : Icon(
                          import.video ? Symbols.videocam : Symbols.graphic_eq,
                        ),
                ),
              ),
              const SizedBox(width: _nameGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: .start,
                  children: [
                    Text(
                      import.name,
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: theme.textTheme.bodyMedium?.merge(_level),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      import.status(),
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: theme.textTheme.labelSmall
                          ?.copyWith(
                            color: import.failed ? scheme.error : muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          )
                          .merge(_level),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (import.failed)
                Icon(Symbols.error, size: 18, color: scheme.error)
              else
                JobRing(job, size: 16),
            ],
          ),
        ),
      ),
    );
  }
}
