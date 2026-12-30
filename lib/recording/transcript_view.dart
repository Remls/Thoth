import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../languages/font_runs.dart';
import '../languages/languages.dart';
import '../library/notes.dart';
import '../on_screen_text/on_screen_text_icon.dart';
import '../on_screen_text/screen_text.dart';
import '../subtitles/ruby.dart';
import '../subtitles/ruby_text.dart';
import '../subtitles/srt.dart';
import '../ui/theme.dart';
import 'search.dart';

const _speakerColors = [
  Color(0xFFEF5350),
  Color(0xFF42A5F5),
  Color(0xFF66BB6A),
  Color(0xFFFFA726),
  Color(0xFFAB47BC),
  Color(0xFF26C6DA),
  Color(0xFFEC407A),
  Color(0xFF9CCC65),
];

Color speakerColor(String speaker) {
  final n = int.tryParse(speaker) ?? 1;
  return _speakerColors[(n - 1).clamp(0, 1 << 30) % _speakerColors.length];
}

/// The cue list. It follows the active cue, or the on-screen text showing when
/// there are no cues, until the user scrolls away. Then it offers a button to
/// jump back.
class TranscriptView extends StatefulWidget {
  const TranscriptView({
    super.key,
    required this.cues,
    required this.notes,
    required this.language,
    required this.speakerNames,
    required this.speakerOverrides,
    required this.activeIndex,
    required this.onSeek,
    required this.onLineLongPress,
    required this.onNoteTap,
    required this.noteImage,
    required this.onPictureTap,
    this.screenTexts = const [],
    this.shownTexts,
    this.onScreenTextTap,
    this.search,
    this.selected,
    this.onLineTap,
    this.onScrolledUnder,
    this.readings,
  });

  final List<Cue> cues;

  /// [cues] with readings, shown in their place when set.
  final List<Cue>? readings;

  final List<Note> notes;
  final Language language;
  final Map<String, String> speakerNames;

  /// By "cueIndex:itemIndex", in place of the SRT's own label.
  final Map<String, String> speakerOverrides;
  final ValueListenable<int> activeIndex;
  final ValueChanged<double> onSeek;

  /// Gets the cue index and the line's index in the cue.
  final void Function(int cue, int item) onLineLongPress;
  final ValueChanged<Note> onNoteTap;

  /// Null when the note has no picture.
  final File? Function(Note note) noteImage;
  final ValueChanged<File> onPictureTap;

  final List<ScreenText> screenTexts;

  /// The ids of the [screenTexts] on screen now.
  final ValueListenable<Set<String>>? shownTexts;
  final ValueChanged<ScreenText>? onScreenTextTap;

  /// The open search, or null. While one is open the list shows the current
  /// match instead of following playback.
  final SearchHighlight? search;

  /// The selected lines, or null when not selecting. While selecting, a tap
  /// calls [onLineTap] instead of seeking.
  final Set<(int, int)>? selected;
  final void Function(int cue, int item)? onLineTap;

  /// Gets whether the content has scrolled up past the top edge.
  final ValueChanged<bool>? onScrolledUnder;

  @override
  State<TranscriptView> createState() => _TranscriptViewState();
}

/// How far down the list the active row may end before the list scrolls, as a
/// share of its height.
const _followEdge = 0.85;

class _TranscriptViewState extends State<TranscriptView> {
  final _scroll = ItemScrollController();
  final _positions = ItemPositionsListener.create();
  bool _userScrolled = false;
  bool? _scrolledUnder;

  /// Cue indexes, notes and on-screen texts, in reading order.
  late List<Object> _rows;

  /// The row of each cue.
  late List<int> _rowOfCue;

  void _layOutRows() {
    _rows = transcriptRows(widget.cues, widget.notes, widget.screenTexts);
    _rowOfCue = List.filled(widget.cues.length, 0);
    for (final (row, entry) in _rows.indexed) {
      if (entry is int) _rowOfCue[entry] = row;
    }
  }

  Set<String> get _shownTexts => widget.shownTexts?.value ?? const {};

  /// What changes the active row.
  Listenable get _playing =>
      Listenable.merge([widget.activeIndex, widget.shownTexts]);

  /// The row of the active cue, or without cues that of the on-screen text that
  /// showed up last. -1 when there is none.
  int get _activeRow {
    if (widget.cues.isEmpty) {
      return _rows.lastIndexWhere(
        (row) => row is ScreenText && _shownTexts.contains(row.id),
      );
    }
    final active = widget.activeIndex.value;
    return active >= 0 && active < _rowOfCue.length ? _rowOfCue[active] : -1;
  }

  @override
  void initState() {
    super.initState();
    _layOutRows();
    widget.activeIndex.addListener(_onActiveChanged);
    widget.shownTexts?.addListener(_onActiveChanged);
    _positions.itemPositions.addListener(_onPositionsChanged);
    final match = widget.search?.currentMatch;
    if (match != null) {
      _afterLayout(() => _scrollTo(match.row));
    } else if (widget.search == null) {
      _afterLayout(() => _follow(jump: true));
    }
  }

  /// Runs [action] once the rows are laid out.
  void _afterLayout(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.isAttached) return;
      if (_positions.itemPositions.value.isEmpty) return _afterLayout(action);
      action();
    });
  }

  void _onPositionsChanged() {
    final positions = _positions.itemPositions.value;
    if (positions.isEmpty) return;
    final under = !positions.any((p) => p.index == 0 && p.itemLeadingEdge >= 0);
    if (under == _scrolledUnder) return;
    _scrolledUnder = under;
    widget.onScrolledUnder?.call(under);
  }

  /// Scrolls to the active row when it is off screen or close to the bottom.
  void _follow({bool jump = false}) {
    final index = _activeRow;
    if (index < 0 || !_scroll.isAttached) return;
    if (_positions.itemPositions.value.isEmpty) {
      return _afterLayout(() => _follow(jump: jump));
    }
    final shown = _positions.itemPositions.value.any(
      (p) =>
          p.index == index &&
          p.itemLeadingEdge >= 0 &&
          p.itemTrailingEdge <= _followEdge,
    );
    if (shown) return;
    if (jump) {
      _scroll.jumpTo(index: index, alignment: 0.35);
    } else {
      _scrollTo(index);
    }
  }

  @override
  void didUpdateWidget(TranscriptView old) {
    super.didUpdateWidget(old);
    if (old.cues != widget.cues ||
        old.notes != widget.notes ||
        old.screenTexts != widget.screenTexts) {
      _layOutRows();
    }
    if (old.shownTexts != widget.shownTexts) {
      old.shownTexts?.removeListener(_onActiveChanged);
      widget.shownTexts?.addListener(_onActiveChanged);
    }
    if (old.activeIndex != widget.activeIndex) {
      old.activeIndex.removeListener(_onActiveChanged);
      widget.activeIndex.addListener(_onActiveChanged);
    }
    final match = widget.search?.currentMatch;
    final before = old.search?.currentMatch;
    if (match != null &&
        (before == null ||
            match.row != before.row ||
            match.item != before.item ||
            match.start != before.start)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollTo(match.row));
    } else if (old.search != null && widget.search == null) {
      _userScrolled = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToCurrent());
    }
  }

  @override
  void dispose() {
    widget.activeIndex.removeListener(_onActiveChanged);
    widget.shownTexts?.removeListener(_onActiveChanged);
    _positions.itemPositions.removeListener(_onPositionsChanged);
    super.dispose();
  }

  bool _isFullyVisible(int index) {
    return _positions.itemPositions.value.any(
      (p) =>
          p.index == index && p.itemLeadingEdge >= 0 && p.itemTrailingEdge <= 1,
    );
  }

  /// Whether the active cue is above (true) or below (false) the visible cues,
  /// or null when it is on screen or there is none.
  bool? _activeIsAbove() {
    final active = _activeRow;
    if (active < 0) return null;
    final visible = [
      for (final p in _positions.itemPositions.value)
        if (p.itemTrailingEdge > 0 && p.itemLeadingEdge < 1) p.index,
    ];
    if (visible.isEmpty || visible.contains(active)) return null;
    return active < visible.reduce((a, b) => a < b ? a : b);
  }

  void _scrollTo(int index) {
    if (!_scroll.isAttached) return;
    _scroll.scrollTo(
      index: index,
      alignment: 0.35,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  void _onActiveChanged() {
    if (widget.search != null) return;
    final index = _activeRow;
    if (index < 0) return;
    if (!_userScrolled) {
      _follow();
    } else if (_isFullyVisible(index)) {
      setState(() => _userScrolled = false);
    }
  }

  /// The lines of cue [i] with readings, null where a line has none or no
  /// longer matches the transcript.
  List<String?>? _readingsOf(int i) {
    final readings = widget.readings;
    if (readings == null || i >= readings.length) return null;
    final items = widget.cues[i].items;
    final marked = readings[i].items;
    if (marked.length != items.length) return null;
    return [
      for (final (j, item) in items.indexed)
        withReadings(item.text, marked[j].text),
    ];
  }

  void _jumpToCurrent() {
    setState(() => _userScrolled = false);
    final index = _activeRow;
    if (index >= 0) _scrollTo(index);
  }

  @override
  Widget build(BuildContext context) {
    final language = widget.language;
    final search = widget.search;
    final highlights = <int, List<_Highlight>>{};
    if (search != null) {
      for (final (i, m) in search.matches.indexed) {
        (highlights[m.row] ??= []).add((
          item: m.item,
          start: m.start,
          end: m.end,
          current: i == search.current,
        ));
      }
    }
    return Stack(
      children: [
        NotificationListener<UserScrollNotification>(
          onNotification: (n) {
            if (n.direction != ScrollDirection.idle && !_userScrolled) {
              setState(() => _userScrolled = true);
            }
            return false;
          },
          child: Directionality(
            textDirection: language.rtl ? .rtl : .ltr,
            child: ListenableBuilder(
              listenable: _playing,
              builder: (context, _) {
                final active = widget.activeIndex.value;
                final shown = _shownTexts;
                return ScrollablePositionedList.builder(
                  itemScrollController: _scroll,
                  itemPositionsListener: _positions,
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 88),
                  itemCount: _rows.length,
                  itemBuilder: (context, row) {
                    final entry = _rows[row];
                    if (entry is Note) {
                      return _NoteTile(
                        note: entry,
                        picture: widget.noteImage(entry),
                        highlights: highlights[row] ?? const [],
                        onTap: () => widget.onNoteTap(entry),
                        onPictureTap: widget.onPictureTap,
                      );
                    }
                    if (entry is ScreenText) {
                      return _ScreenTextTile(
                        text: entry,
                        shown: shown.contains(entry.id),
                        language: language,
                        highlights: highlights[row] ?? const [],
                        onTap: () => widget.onScreenTextTap?.call(entry),
                      );
                    }
                    final i = entry as int;
                    final selected = widget.selected;
                    bool picked(int row, int Function(Cue) line) {
                      if (selected == null) return false;
                      if (row < 0 || row >= _rows.length) return false;
                      final c = _rows[row];
                      return c is int &&
                          selected.contains((c, line(widget.cues[c])));
                    }

                    return _CueTile(
                      cue: widget.cues[i],
                      readings: _readingsOf(i),
                      index: i,
                      active: i == active,
                      highlights: highlights[row] ?? const [],
                      textScale: language.textScale,
                      language: language,
                      speakerNames: widget.speakerNames,
                      speakerOverrides: widget.speakerOverrides,
                      onTap: () => widget.onSeek(widget.cues[i].start),
                      onLineLongPress: (item) =>
                          widget.onLineLongPress(i, item),
                      selected: widget.selected == null
                          ? null
                          : {
                              for (final (c, item) in widget.selected!)
                                if (c == i) item,
                            },
                      onLineTap: (item) => widget.onLineTap?.call(i, item),
                      joinsAbove: picked(row - 1, (c) => c.items.length - 1),
                      joinsBelow: picked(row + 1, (_) => 0),
                    );
                  },
                );
              },
            ),
          ),
        ),
        ListenableBuilder(
          listenable: Listenable.merge([_playing, _positions.itemPositions]),
          builder: (context, _) {
            final above = _activeIsAbove();
            if (!_userScrolled || above == null || widget.search != null) {
              return const SizedBox.shrink();
            }
            return Positioned(
              left: 0,
              right: 0,
              bottom: 16,
              child: Center(
                child: FilledButton.icon(
                  onPressed: _jumpToCurrent,
                  icon: Icon(
                    above ? Symbols.arrow_upward : Symbols.arrow_downward,
                    size: 18,
                  ),
                  label: const Text('Jump to current'),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// A selected run's outline around one line, with the rounded [top] and
/// [bottom] edges where the run starts and ends.
class _RunOutline extends CustomPainter {
  _RunOutline({required this.color, required this.top, required this.bottom});

  final Color color;
  final bool top;
  final bool bottom;

  static const _width = 1.5;
  static const _radius = 12.0;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = _width / 2;
    const open = _radius + _width;
    final rect = Rect.fromLTRB(
      inset,
      top ? inset : -open,
      size.width - inset,
      bottom ? size.height - inset : size.height + open,
    );
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(_radius)),
        Paint()
          ..color = color
          ..style = .stroke
          ..strokeWidth = _width,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_RunOutline old) =>
      old.color != color || old.top != top || old.bottom != bottom;
}

/// A search match in a row. [item] is null in a note or on-screen text.
typedef _Highlight = ({int? item, int start, int end, bool current});

/// [text] with [highlights], ordered by offset, marked.
InlineSpan _highlighted(
  String text,
  List<_Highlight> highlights,
  TextStyle? style, {
  List<(int, int)> runs = const [],
}) => highlights.isEmpty
    ? runSpan(text, 0, runs, style: style)
    : TextSpan(style: style, children: _marked(text, 0, highlights, runs));

/// [text], which starts at [offset] in its line, with [highlights] marked and
/// [runs] in the app's font.
List<InlineSpan> _marked(
  String text,
  int offset,
  List<_Highlight> highlights, [
  List<(int, int)> runs = const [],
]) {
  final spans = <InlineSpan>[];
  var at = 0;
  for (final h in highlights) {
    final start = (h.start - offset).clamp(0, text.length);
    final end = (h.end - offset).clamp(0, text.length);
    if (end <= start || start < at) continue;
    if (start > at) {
      spans.add(runSpan(text.substring(at, start), offset + at, runs));
    }
    spans.add(
      runSpan(
        text.substring(start, end),
        offset + start,
        runs,
        style: TextStyle(
          backgroundColor: h.current ? currentMatchColor : matchColor,
          color: h.current ? Colors.black : null,
        ),
      ),
    );
    at = end;
  }
  if (at < text.length) {
    spans.add(runSpan(text.substring(at), offset + at, runs));
  }
  return spans;
}

/// A note between cues. It always reads left to right.
class _NoteTile extends StatelessWidget {
  const _NoteTile({
    required this.note,
    required this.picture,
    required this.highlights,
    required this.onTap,
    required this.onPictureTap,
  });

  final Note note;
  final File? picture;
  final List<_Highlight> highlights;
  final VoidCallback onTap;
  final ValueChanged<File> onPictureTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _BoxedRow(
      icon: const Icon(Symbols.sticky_note_2),
      title: 'Note at ${formatClock(note.time)}',
      background: scheme.tertiaryContainer,
      foreground: scheme.onTertiaryContainer,
      onTap: onTap,
      children: [
        if (note.text.isNotEmpty)
          Text.rich(
            _highlighted(
              note.text,
              highlights,
              theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onTertiaryContainer,
              ),
            ),
          ),
        if (picture != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: GestureDetector(
              onTap: () => onPictureTap(picture!),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  picture!,
                  height: 140,
                  width: double.infinity,
                  fit: .cover,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Text shown in the video, between cues, with an outline while it is [shown].
class _ScreenTextTile extends StatelessWidget {
  const _ScreenTextTile({
    required this.text,
    required this.shown,
    required this.language,
    required this.highlights,
    required this.onTap,
  });

  final ScreenText text;
  final bool shown;
  final Language language;
  final List<_Highlight> highlights;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (background, foreground) = theme.brightness == .dark
        ? (const Color(0xFF463A12), const Color(0xFFFFE3A0))
        : (const Color(0xFFFFECC0), const Color(0xFF4A3800));
    final rtl = lineIsRtl(text.text, rtl: false);
    return _BoxedRow(
      icon: const OnScreenTextIcon(),
      title: 'On screen at ${formatClock(text.start)}',
      background: background,
      foreground: foreground,
      outline: shown ? theme.colorScheme.primary : null,
      onTap: onTap,
      children: [
        SizedBox(
          width: double.infinity,
          child: Text.rich(
            _highlighted(
              text.text,
              highlights,
              theme.textTheme.bodyLarge
                  ?.merge(fontOf(language))
                  .copyWith(color: foreground),
              runs: latinRunsIn(text.text, language),
            ),
            textDirection: rtl ? .rtl : .ltr,
          ),
        ),
      ],
    );
  }
}

/// A colored box between cues, with a small [title] over its [children]. It is
/// laid out left to right.
class _BoxedRow extends StatelessWidget {
  const _BoxedRow({
    required this.icon,
    required this.title,
    required this.background,
    required this.foreground,
    this.outline,
    required this.onTap,
    required this.children,
  });

  final Widget icon;
  final String title;
  final Color background;
  final Color foreground;
  final Color? outline;
  final VoidCallback onTap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Directionality(
      textDirection: .ltr,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Material(
          color: background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: switch (outline) {
              final color? => BorderSide(color: color, width: 1.5),
              null => BorderSide.none,
            },
          ),
          clipBehavior: .antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
              child: Row(
                crossAxisAlignment: .start,
                children: [
                  IconTheme.merge(
                    data: IconThemeData(size: 18, color: foreground),
                    child: icon,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: .start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: foreground,
                          ),
                        ),
                        ...children,
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CueTile extends StatelessWidget {
  const _CueTile({
    required this.cue,
    required this.readings,
    required this.index,
    required this.active,
    required this.highlights,
    required this.textScale,
    required this.language,
    required this.speakerNames,
    required this.speakerOverrides,
    required this.onTap,
    required this.onLineLongPress,
    required this.selected,
    required this.onLineTap,
    this.joinsAbove = false,
    this.joinsBelow = false,
  });

  final Cue cue;

  /// Null for a line without readings.
  final List<String?>? readings;
  final int index;
  final bool active;
  final List<_Highlight> highlights;
  final double textScale;

  final Language language;
  final Map<String, String> speakerNames;
  final Map<String, String> speakerOverrides;
  final VoidCallback onTap;
  final ValueChanged<int> onLineLongPress;

  /// The selected lines of this cue, or null when not selecting.
  final Set<int>? selected;
  final ValueChanged<int> onLineTap;

  /// Whether the selection runs on from the cue above, and into the cue below.
  final bool joinsAbove;
  final bool joinsBelow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final viewRtl = Directionality.of(context) == .rtl;
    final selected = this.selected;
    if (selected != null) return _selecting(theme, selected, viewRtl);
    return Material(
      color: active ? scheme.secondaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: .antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Column(
            children: [
              for (final (i, item) in cue.items.indexed)
                GestureDetector(
                  behavior: .opaque,
                  onLongPress: () => onLineLongPress(i),
                  child: _row(theme, i, item, viewRtl),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The cue while selecting, with an outline around each run of selected
  /// lines.
  Widget _selecting(ThemeData theme, Set<int> selected, bool viewRtl) {
    final scheme = theme.colorScheme;
    final last = cue.items.length - 1;
    bool picked(int i) => selected.contains(i);
    return Stack(
      children: [
        if (active)
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
            ),
          ),
        Column(
          children: [
            for (final (i, item) in cue.items.indexed)
              GestureDetector(
                behavior: .opaque,
                onTap: () => onLineTap(i),
                onLongPress: () => onLineLongPress(i),
                child: CustomPaint(
                  foregroundPainter: picked(i)
                      ? _RunOutline(
                          color: scheme.primary,
                          top: !(i == 0 ? joinsAbove : picked(i - 1)),
                          bottom: !(i == last ? joinsBelow : picked(i + 1)),
                        )
                      : null,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      8,
                      i == 0 ? 6 : 2,
                      8,
                      i == last ? 6 : 2,
                    ),
                    child: _row(theme, i, item, viewRtl),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  InlineSpan _lineSpan(ThemeData theme, int i, CueItem item) {
    final ruby = readings?[i];
    final style = theme.textTheme.bodyLarge!
        .merge(fontOf(language))
        .copyWith(
          height: ruby == null ? 1.6 : rubyLineHeight,
          color: active ? theme.colorScheme.onSecondaryContainer : null,
        );
    final mine = [
      for (final h in highlights)
        if (h.item == i) h,
    ];
    final runs = latinRunsIn(item.text, language);
    if (ruby == null) return _highlighted(item.text, mine, style, runs: runs);
    return rubySpan(
      ruby,
      style,
      (text, offset) => _marked(text, offset, mine, runs),
    );
  }

  Widget _row(ThemeData theme, int i, CueItem item, bool viewRtl) {
    final scheme = theme.colorScheme;
    final lineRtl = lineIsRtl(item.text, rtl: viewRtl);
    final speaker = speakerOverrides['$index:$i'] ?? item.speaker;
    return Row(
      crossAxisAlignment: .start,
      children: [
        SizedBox(
          width: 60,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Column(
              crossAxisAlignment: .start,
              children: [
                if (speaker != null)
                  Text(
                    speakerNames[speaker] ?? 'Sp $speaker',
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: speakerColor(speaker),
                      fontWeight: .w600,
                    ),
                  ),
                if (i == 0)
                  Text(
                    formatClock(cue.start),
                    textDirection: .ltr,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            _lineSpan(theme, i, item),
            textDirection: lineRtl ? .rtl : .ltr,
            textAlign: viewRtl ? .right : .left,
            textScaler: TextScaler.linear(textScale),
          ),
        ),
      ],
    );
  }
}
