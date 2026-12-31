import 'dart:io';
import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:video_player/video_player.dart';

import '../languages/font_runs.dart';
import '../languages/languages.dart';
import '../media/media_tools.dart';
import '../playback/playback.dart';
import '../subtitles/srt.dart';
import '../ui/sheet.dart';
import '../ui/theme.dart';
import 'range_controls.dart';
import 'trim.dart';

/// The transcript or a translation, named for the picker.
typedef TrimLines = ({String name, List<Cue> lines, Language language});

/// Picks the part of [file] to keep. [player] plays the range, after loading
/// [file] into it when [loadPlayer]. The button named [done] pops with the
/// [TrimRange], or calls [onDone] when given.
class TrimScreen extends StatefulWidget {
  const TrimScreen({
    super.key,
    required this.file,
    required this.initial,
    required this.tracks,
    this.initialTrack = 0,
    required this.media,
    required this.player,
    this.loadPlayer = false,
    this.picture = false,
    this.title = 'Trim',
    this.done = 'Done',
    this.canPickWhole = true,
    this.onDone,
  });

  final File file;
  final TrimRange initial;
  final List<TrimLines> tracks;
  final int initialTrack;
  final MediaTools media;
  final Playback player;
  final bool loadPlayer;

  final bool picture;

  final String title;
  final String done;
  final bool canPickWhole;
  final void Function(BuildContext context, TrimRange range)? onDone;

  @override
  State<TrimScreen> createState() => _TrimScreenState();
}

class _TrimScreenState extends State<TrimScreen> {
  late final RangeController _part;
  late int _track = widget.initialTrack;
  int? _anchor;

  final _lineScroll = ItemScrollController();
  final _visibleLines = ItemPositionsListener.create();

  @override
  void initState() {
    super.initState();
    _part = RangeController(
      file: widget.file,
      initial: widget.initial,
      media: widget.media,
      player: widget.player,
      loadPlayer: widget.loadPlayer,
      picture: widget.picture,
      lines: () => _lines,
      onRange: () => _anchor = null,
    )..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _part.dispose();
    super.dispose();
  }

  List<Cue> get _lines =>
      widget.tracks.isEmpty ? const [] : widget.tracks[_track].lines;

  /// The line playing at [ms], or the next one, or the last.
  int _lineAt(int ms) {
    final lines = _lines;
    for (final (i, cue) in lines.indexed) {
      if (cue.end * 1000 > ms) return i;
    }
    return lines.length - 1;
  }

  /// Whether the playhead's line is above (true) or below (false) the visible
  /// lines, or null when it is on screen.
  bool? _playheadIsAbove() {
    if (_lines.isEmpty) return null;
    final line = _lineAt(_part.playhead);
    final visible = [
      for (final p in _visibleLines.itemPositions.value)
        if (p.itemTrailingEdge > 0 && p.itemLeadingEdge < 1) p.index,
    ];
    if (visible.isEmpty || visible.contains(line)) return null;
    return line < visible.reduce(math.min);
  }

  void _jumpToPlayhead() {
    if (!_lineScroll.isAttached) return;
    _lineScroll.scrollTo(
      index: _lineAt(_part.playhead),
      alignment: 0.35,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  Future<void> _pickTrack() async {
    final picked = await showSheet<int>(
      context,
      builder: (context) => SheetBody(
        title: 'Lines',
        children: [
          for (final (i, track) in widget.tracks.indexed)
            SheetOption(
              title: track.name,
              selected: i == _track,
              onTap: () => Navigator.pop(context, i),
            ),
        ],
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _track = picked;
        _anchor = null;
      });
    }
  }

  void _finish() {
    final range = _part.finish();
    if (range == null) return;
    final onDone = widget.onDone;
    if (onDone == null) {
      Navigator.pop(context, range);
    } else {
      onDone(context, range);
    }
  }

  void _tapLine(int i) {
    final anchor = _anchor;
    _part.pick(TrimRange.lines(_lines, anchor ?? i, i, widget.initial.total));
    if (anchor == null) setState(() => _anchor = i);
  }

  Widget _picture(BuildContext context) {
    final video = widget.player.video;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height / 4,
      child: ColoredBox(
        color: Colors.black,
        child: Center(
          child: !_part.isLoaded
              ? const CircularProgressIndicator()
              : video == null || !video.value.isInitialized
              ? null
              : AspectRatio(
                  aspectRatio: video.value.aspectRatio,
                  child: VideoPlayer(video),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (widget.canPickWhole)
            IconButton(
              tooltip: 'Whole recording',
              onPressed: _part.range.isWhole ? null : _part.reset,
              icon: const Icon(Symbols.restart_alt),
            ),
          TextButton(onPressed: _finish, child: Text(widget.done)),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        crossAxisAlignment: .stretch,
        children: [
          if (widget.picture) _picture(context),
          RangeControls(_part),
          const Divider(height: 1),
          if (widget.tracks.isEmpty)
            Expanded(
              child: Center(
                child: Text(
                  'No transcript or translation',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: PickerButton(
                  label: widget.tracks[_track].name,
                  onPressed: widget.tracks.length > 1 ? _pickTrack : null,
                ),
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  Directionality(
                    textDirection: widget.tracks[_track].language.rtl
                        ? .rtl
                        : .ltr,
                    child: ScrollablePositionedList.builder(
                      key: ValueKey(_track),
                      itemScrollController: _lineScroll,
                      itemPositionsListener: _visibleLines,
                      initialScrollIndex: math.max(
                        0,
                        _lineAt(_part.range.start),
                      ),
                      padding: const EdgeInsets.all(8),
                      itemCount: _lines.length,
                      itemBuilder: (context, i) => _LineRow(
                        cue: _lines[i],
                        cover: lineCover(_lines[i], _part.range),
                        anchor: _anchor == i,
                        language: widget.tracks[_track].language,
                        onTap: () => _tapLine(i),
                      ),
                    ),
                  ),
                  ValueListenableBuilder(
                    valueListenable: _visibleLines.itemPositions,
                    builder: (context, _, _) {
                      final above = _playheadIsAbove();
                      if (above == null) return const SizedBox.shrink();
                      return Positioned(
                        left: 0,
                        right: 0,
                        bottom: 16 + MediaQuery.paddingOf(context).bottom,
                        child: Center(
                          child: FilledButton.icon(
                            onPressed: _jumpToPlayhead,
                            icon: Icon(
                              above
                                  ? Symbols.arrow_upward
                                  : Symbols.arrow_downward,
                              size: 18,
                            ),
                            label: const Text('Jump to playhead'),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({
    required this.cue,
    required this.cover,
    required this.anchor,
    required this.language,
    required this.onTap,
  });

  final Cue cue;
  final LineCover cover;
  final bool anchor;
  final Language language;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = cue.items.map((i) => i.text).join('\n');
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final background = switch (cover) {
      LineCover.inside => scheme.secondaryContainer,
      LineCover.partly => scheme.secondaryContainer.withValues(alpha: 0.4),
      LineCover.outside => Colors.transparent,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Material(
        color: background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: anchor
              ? BorderSide(color: scheme.primary, width: 1.5)
              : BorderSide.none,
        ),
        clipBehavior: .antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              crossAxisAlignment: .start,
              children: [
                SizedBox(
                  width: 52,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      formatClock(cue.start),
                      textDirection: .ltr,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    runSpan(text, 0, latinRunsIn(text, language)),
                    textDirection: lineIsRtl(text, rtl: rtl) ? .rtl : .ltr,
                    textAlign: rtl ? .right : .left,
                    textScaler: TextScaler.linear(language.textScale),
                    style: theme.textTheme.bodyLarge
                        ?.merge(fontOf(language))
                        .copyWith(
                          height: 1.5,
                          color: cover == LineCover.inside
                              ? scheme.onSecondaryContainer
                              : null,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
