import 'dart:async';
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
import 'trim.dart';

/// How far either side of a moved marker its preview plays, in
/// milliseconds.
const _previewMs = 1000;

/// A set of lines the trim screen can show: the transcript or a
/// translation, named for the picker.
typedef TrimLines = ({String name, List<Cue> lines, Language language});

/// Lets the user pick the part of [file] to keep: by typing its start and
/// end, by dragging two markers over its loudness, or by tapping its first
/// and last line in one of [tracks], starting with [initialTrack]. Pops
/// with the [TrimRange] picked. [player] plays the range, after loading
/// [file] into it when [loadPlayer]. The app bar shows [title], and [done]
/// on the button that pops or, when given, calls [onDone] instead, with a
/// button for the whole recording when [canPickWhole].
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

  /// Whether to show the recording's picture, following the playhead.
  final bool picture;

  final String title;
  final String done;
  final bool canPickWhole;
  final void Function(BuildContext context, TrimRange range)? onDone;

  @override
  State<TrimScreen> createState() => _TrimScreenState();
}

/// What a change to the range moved.
enum _Moved { start, end, both }

class _TrimScreenState extends State<TrimScreen> {
  late TrimRange _range = widget.initial;
  late int _track = widget.initialTrack;
  int? _anchor;
  List<double>? _levels;

  final _startField = TextEditingController();
  final _endField = TextEditingController();
  final _startFocus = FocusNode();
  final _endFocus = FocusNode();

  StreamSubscription<Duration>? _positions;
  bool _loaded = false;

  final _lineScroll = ItemScrollController();
  final _visibleLines = ItemPositionsListener.create();

  /// Where Play starts, in ms, always inside the range.
  late int _cursor = _range.start;

  /// Where the cursor goes back to when playing from it reaches the end, or
  /// null when the cursor is not following playback.
  int? _cursorFrom;

  /// Where the playing part stops, in ms, or null when nothing plays.
  int? _stopAt;

  /// Where playback is, in ms, while a preview plays.
  int? _live;

  /// Waits for edits to settle before playing them.
  Timer? _replay;

  int get _total => _range.total;

  /// The part of the recording the timeline shows.
  late TimelineView _view = (from: 0, to: _total);

  /// Loudness measured finely for a zoomed-in view.
  ({TimelineView view, List<double> levels})? _detail;
  Timer? _detailWait;
  int _detailRound = 0;

  bool get _zoomed => _view.from > 0 || _view.to < _total;

  /// Shows [view] on the timeline, and measures it finely once it stops
  /// changing.
  void _setView(TimelineView view) {
    setState(() => _view = view);
    _detailWait?.cancel();
    if (_zoomed) {
      _detailWait = Timer(const Duration(milliseconds: 300), _loadDetail);
    }
  }

  Future<void> _loadDetail() async {
    final view = _view;
    final round = ++_detailRound;
    final kept = _detail;
    if (kept != null &&
        kept.view.from <= view.from &&
        kept.view.to >= view.to &&
        kept.view.to - kept.view.from <= 2 * (view.to - view.from)) {
      return;
    }
    try {
      final levels = await windowLevels(
        widget.media,
        widget.file,
        view.from / 1000,
        (view.to - view.from) / 1000,
      );
      if (mounted && round == _detailRound) {
        setState(() => _detail = (view: view, levels: levels));
      }
    } on Exception {
      return;
    }
  }

  List<Cue> get _lines =>
      widget.tracks.isEmpty ? const [] : widget.tracks[_track].lines;

  /// The line playing at [ms], or the first one after it, or the last
  /// line when [ms] is past them all.
  int _lineAt(int ms) {
    final lines = _lines;
    for (final (i, cue) in lines.indexed) {
      if (cue.end * 1000 > ms) return i;
    }
    return lines.length - 1;
  }

  /// Whether the playhead's line is off screen above the visible lines
  /// (true) or below them (false). Null when it is on screen.
  bool? _playheadIsAbove() {
    if (_lines.isEmpty) return null;
    final line = _lineAt(_live ?? _cursor);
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
      index: _lineAt(_live ?? _cursor),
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

  @override
  void initState() {
    super.initState();
    _showTimes();
    _startFocus.addListener(() => _focusChanged(start: true));
    _endFocus.addListener(() => _focusChanged(start: false));
    _positions = widget.player.positionStream.listen(_onPosition);
    _loaded = !widget.loadPlayer;
    unawaited(_loadLevels());
    if (widget.picture && !_loaded) unawaited(_loadPicture());
  }

  /// Loads the recording so its picture shows at the start of the range.
  Future<void> _loadPicture() async {
    if (!await _load() || !mounted) return;
    await widget.player.seek(Duration(milliseconds: _range.start));
    if (mounted) setState(() {});
  }

  Future<bool> _load() async {
    if (_loaded) return true;
    try {
      await widget.player.load(
        widget.file,
        label: (id: widget.file.path, title: 'Trim', album: null),
      );
    } on PlaybackException {
      return false;
    }
    _loaded = true;
    return true;
  }

  /// Where the picture should go next, while a seek is under way.
  int? _nextPicture;
  bool _seekingPicture = false;

  /// Shows the picture at [ms] while nothing plays. A seek waits for the
  /// one before it to finish, then goes to the latest place asked for.
  Future<void> _showAt(int ms) async {
    if (!widget.picture || !_loaded || _stopAt != null) return;
    _nextPicture = ms;
    if (_seekingPicture) return;
    _seekingPicture = true;
    try {
      for (
        var next = _nextPicture;
        next != null && mounted && _stopAt == null;
        next = _nextPicture
      ) {
        _nextPicture = null;
        await widget.player.seek(Duration(milliseconds: next));
      }
    } finally {
      _seekingPicture = false;
      _nextPicture = null;
    }
  }

  @override
  void dispose() {
    _detailWait?.cancel();
    _replay?.cancel();
    unawaited(_positions?.cancel());
    if (widget.loadPlayer) {
      unawaited(widget.player.dispose());
    } else if (_stopAt != null) {
      unawaited(widget.player.pause());
    }
    _startField.dispose();
    _endField.dispose();
    _startFocus.dispose();
    _endFocus.dispose();
    super.dispose();
  }

  Future<void> _loadLevels() async {
    try {
      final raw = await timelineLevels(
        widget.media,
        widget.file,
        _total / 1000,
      );
      if (mounted) setState(() => _levels = raw);
    } on MediaException {
      if (mounted) setState(() => _levels = const []);
    }
  }

  /// What is wrong with the time typed into each field, kept until the
  /// field changes.
  String? _startError;
  String? _endError;

  void _showTimes() {
    if (!_startFocus.hasFocus && _startError == null) {
      _startField.text = formatTimeExact(_range.start);
    }
    if (!_endFocus.hasFocus && _endError == null) {
      _endField.text = formatTimeExact(_range.end);
    }
  }

  int _inRange(int ms) => ms.clamp(_range.start, _range.end - 1);

  void _set(TrimRange range) {
    setState(() {
      _range = range;
      _anchor = null;
      _cursor = _inRange(_cursor);
      _showTimes();
    });
  }

  /// Whether the picked range is being handed over.
  bool _finishing = false;

  /// Applies a time still being typed, then hands over the range, unless a
  /// typed time is wrong.
  void _finish() {
    _finishing = true;
    _startFocus.unfocus();
    _endFocus.unfocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    _finishing = false;
    if (_startError != null || _endError != null) return;
    _replay?.cancel();
    if (_stopAt != null) unawaited(_stop());
    final onDone = widget.onDone;
    if (onDone == null) {
      Navigator.pop(context, _range);
    } else {
      onDone(context, _range);
    }
  }

  /// Plays what [moved] changed once edits stop for a moment, or at once
  /// when not [settle].
  void _replayAfter(_Moved moved, {bool settle = false}) {
    _replay?.cancel();
    if (_finishing) return;
    void play() => switch (moved) {
      _Moved.start => _preview(_range.start),
      _Moved.end => _preview(_range.end),
      _Moved.both => _playFrom(_range.start),
    };
    if (settle) {
      _replay = Timer(const Duration(milliseconds: 600), play);
    } else {
      play();
    }
  }

  /// Selects a time field's text when it gains focus, so the first digit
  /// typed replaces it, and applies what was typed when it loses focus. An
  /// emptied field goes back to the time it had.
  void _focusChanged({required bool start}) {
    final field = start ? _startField : _endField;
    if ((start ? _startFocus : _endFocus).hasFocus) {
      field.selection = TextSelection(
        baseOffset: 0,
        extentOffset: field.text.length,
      );
      return;
    }
    if (field.text.isEmpty) {
      _showTimes();
      return;
    }
    final error = timeError(field.text);
    if (error != null) {
      setState(() => start ? _startError = error : _endError = error);
      return;
    }
    final ms = msFromTime(field.text);
    final current = start ? _range.start : _range.end;
    if (ms == current) {
      _showTimes();
      return;
    }
    final before = _range;
    _set(start ? _range.typedStart(ms) : _range.typedEnd(ms));
    _replayAfter(
      before.start != _range.start && before.end != _range.end
          ? _Moved.both
          : start
          ? _Moved.start
          : _Moved.end,
    );
  }

  /// Moves a marker to the next whole tenth of a second, later when [by] is
  /// positive: from the time typed into its field while that is being
  /// edited, else from where the marker is.
  void _nudge(int by, {required bool start}) {
    final field = start ? _startField : _endField;
    final editing = (start ? _startFocus : _endFocus).hasFocus;
    final typed = editing && field.text.isNotEmpty
        ? msFromTime(field.text)
        : null;
    final from = typed ?? (start ? _range.start : _range.end);
    final to = nextTenth(from, up: by > 0);
    _set(start ? _range.withStart(to) : _range.withEnd(to));
    if (editing) {
      final text = formatTimeExact(start ? _range.start : _range.end);
      field.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    _replayAfter(start ? _Moved.start : _Moved.end, settle: true);
  }

  void _tapLine(int i) {
    final anchor = _anchor;
    final next = TrimRange.lines(_lines, anchor ?? i, i, _total);
    _set(next);
    setState(() => _cursor = next.start);
    if (anchor == null) setState(() => _anchor = i);
    _replayAfter(_Moved.both);
  }

  void _reset() {
    _set(TrimRange(0, _total, _total));
    _replayAfter(_Moved.both);
  }

  void _dragMarker(int ms, {required bool start}) {
    final snapped = snapToLines(ms, _lines);
    _set(start ? _range.withStart(snapped) : _range.withEnd(snapped));
    unawaited(_showAt(snapped));
  }

  void _grabCursor() {
    _replay?.cancel();
    if (_stopAt != null) unawaited(_stop());
  }

  void _dragCursor(int ms) {
    setState(() => _cursor = _inRange(ms));
    unawaited(_showAt(_cursor));
  }

  /// Plays from [ms], kept inside the range, to the range's end, with
  /// the cursor following and going back there at the end.
  void _playFrom(int ms) {
    _replay?.cancel();
    final from = _inRange(ms);
    setState(() {
      _cursor = from;
      _cursorFrom = from;
      _live = null;
    });
    unawaited(_play(from, _range.end));
  }

  void _preview(int ms) {
    setState(() => _cursorFrom = null);
    unawaited(
      _play(math.max(0, ms - _previewMs), math.min(_total, ms + _previewMs)),
    );
  }

  Future<void> _play(int from, int to) async {
    final player = widget.player;
    if (!await _load() || !mounted) return;
    setState(() => _stopAt = to);
    await player.seek(Duration(milliseconds: from));
    await player.play();
  }

  Future<void> _stop({bool ended = false}) async {
    _replay?.cancel();
    final from = _cursorFrom;
    setState(() {
      if (ended && from != null) _cursor = from;
      _cursorFrom = null;
      _stopAt = null;
      _live = null;
    });
    await widget.player.pause();
    if (ended && from != null) await _showAt(from);
  }

  void _onPosition(Duration position) {
    final stopAt = _stopAt;
    if (stopAt == null || !mounted) return;
    final ms = position.inMilliseconds;
    if (ms >= stopAt) {
      unawaited(_stop(ended: true));
    } else if (_cursorFrom != null) {
      setState(() => _cursor = _inRange(ms));
    } else {
      setState(() => _live = ms);
    }
  }

  /// The recording's picture on black, a quarter of the screen high.
  Widget _picture(BuildContext context) {
    final video = widget.player.video;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height / 4,
      child: ColoredBox(
        color: Colors.black,
        child: Center(
          child: !_loaded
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
    final timeStyle = theme.textTheme.labelMedium?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (widget.canPickWhole)
            IconButton(
              tooltip: 'Whole recording',
              onPressed: _range.isWhole ? null : _reset,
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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Row(
              crossAxisAlignment: .start,
              children: [
                Expanded(
                  child: _TimeField(
                    label: 'Start',
                    controller: _startField,
                    focus: _startFocus,
                    error: _startError,
                    onChanged: () {
                      if (_startError != null) {
                        setState(() => _startError = null);
                      }
                    },
                    onNudge: (by) => _nudge(by, start: true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _TimeField(
                    label: 'End',
                    controller: _endField,
                    focus: _endFocus,
                    error: _endError,
                    onChanged: () {
                      if (_endError != null) setState(() => _endError = null);
                    },
                    onNudge: (by) => _nudge(by, start: false),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
            child: _Timeline(
              levels: _levels,
              detail: _detail,
              range: _range,
              view: _view,
              onView: _setView,
              cursor: _cursor,
              live: _live,
              onTap: _playFrom,
              onMarker: _dragMarker,
              onMarkerEnd: (start) =>
                  _replayAfter(start ? _Moved.start : _Moved.end),
              onCursorStart: _grabCursor,
              onCursor: _dragCursor,
              onCursorEnd: () => _playFrom(_cursor),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                SizedBox(
                  width: 56,
                  child: Text(formatTime(_view.from), style: timeStyle),
                ),
                Expanded(
                  child: Stack(
                    alignment: .center,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _stopAt != null
                            ? _stop
                            : () => _playFrom(_cursor),
                        icon: Icon(
                          _stopAt != null ? Symbols.stop : Symbols.play_arrow,
                          fill: 1,
                        ),
                        label: Text(formatTime(_range.end - _range.start)),
                      ),
                      if (_zoomed)
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: IconButton(
                            tooltip: 'Zoom out',
                            onPressed: () => _setView((from: 0, to: _total)),
                            icon: const Icon(Symbols.zoom_out_map),
                          ),
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 56,
                  child: Text(
                    formatTime(_view.to),
                    textAlign: .end,
                    style: timeStyle,
                  ),
                ),
              ],
            ),
          ),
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
                      initialScrollIndex: math.max(0, _lineAt(_range.start)),
                      padding: const EdgeInsets.all(8),
                      itemCount: _lines.length,
                      itemBuilder: (context, i) => _LineRow(
                        cue: _lines[i],
                        cover: lineCover(_lines[i], _range),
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

/// How far digits sit above the middle of their line, as a share of the
/// text size.
const _digitRise = 0.156;

class _TimeField extends StatelessWidget {
  const _TimeField({
    required this.label,
    required this.controller,
    required this.focus,
    required this.error,
    required this.onChanged,
    required this.onNudge,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode focus;

  /// What is wrong with the time typed, shown under the field.
  final String? error;
  final VoidCallback onChanged;
  final ValueChanged<int> onNudge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final textSize = MediaQuery.textScalerOf(context)
        .scale(theme.textTheme.bodyLarge?.fontSize ?? 16);
    final lift = 2 * _digitRise * textSize;
    final color = error == null
        ? scheme.onSurfaceVariant
        : scheme.onSurface.withValues(alpha: 0.38);
    return TextField(
      controller: controller,
      focusNode: focus,
      onChanged: (_) => onChanged(),
      onSubmitted: (_) => focus.unfocus(),
      onTap: () => controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      ),
      keyboardType: TextInputType.number,
      inputFormatters: [TimeDigitsFormatter()],
      textAlign: .center,
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      decoration: InputDecoration(
        labelText: label,
        hintText: formatTimeExact(0),
        errorText: error,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(vertical: 16),
        prefixIcon: IconButton(
          tooltip: '$label back a tenth',
          onPressed: error == null ? () => onNudge(-1) : null,
          icon: Padding(
            padding: EdgeInsets.only(bottom: lift),
            child: Icon(Symbols.remove, color: color),
          ),
        ),
        suffixIcon: IconButton(
          tooltip: '$label forward a tenth',
          onPressed: error == null ? () => onNudge(1) : null,
          icon: Padding(
            padding: EdgeInsets.only(bottom: lift),
            child: Icon(Symbols.add, color: color),
          ),
        ),
      ),
    );
  }
}

/// The recording's loudness, scaled to its loudest point, with the kept
/// part between two markers and the [cursor] where Play starts, over the
/// part [view] shows. Tapping calls [onTap]. Dragging from near a marker's
/// handle moves that marker, and dragging anywhere else moves the cursor.
/// Pinching zooms and dragging with two fingers pans, through [onView].
class _Timeline extends StatefulWidget {
  const _Timeline({
    required this.levels,
    required this.detail,
    required this.range,
    required this.view,
    required this.cursor,
    required this.live,
    required this.onTap,
    required this.onMarker,
    required this.onMarkerEnd,
    required this.onCursorStart,
    required this.onCursor,
    required this.onCursorEnd,
    required this.onView,
  });

  /// The loudness of the whole recording.
  final List<double>? levels;

  /// The loudness of part of it measured more finely, when there is one.
  final ({TimelineView view, List<double> levels})? detail;
  final TrimRange range;
  final TimelineView view;
  final int cursor;

  /// Where a preview is playing, in ms.
  final int? live;
  final ValueChanged<int> onTap;
  final void Function(int ms, {required bool start}) onMarker;
  final ValueChanged<bool> onMarkerEnd;
  final VoidCallback onCursorStart;
  final ValueChanged<int> onCursor;
  final VoidCallback onCursorEnd;
  final ValueChanged<TimelineView> onView;

  @override
  State<_Timeline> createState() => _TimelineState();
}

/// What a drag on the timeline moves.
enum _Grab { start, end, cursor }

class _TimelineState extends State<_Timeline> {
  static const _height = 96.0;
  static const _reach = 32.0;

  _Grab? _grab;

  /// The view and focal point a two-finger gesture started from.
  TimelineView? _pinchView;
  double _pinchX = 0;

  TimelineView get _view => widget.view;

  /// The time at [x], to the nearest tenth of a second.
  int _msAt(double x, double width) {
    final total = widget.range.total;
    final ms = _view.from + x / width * (_view.to - _view.from);
    return ms >= total ? total : math.min((ms / 100).round() * 100, total);
  }

  double _x(int ms, double width) =>
      (ms - _view.from) / (_view.to - _view.from) * width;

  void _begin(Offset at, double width) {
    final r = widget.range;
    final toStart = (at.dx - _x(r.start, width)).abs();
    final toEnd = (at.dx - _x(r.end, width)).abs();
    final low = at.dy > _height - _TimelinePainter.handleZone;
    if (low && math.min(toStart, toEnd) <= _reach) {
      _grab = toStart <= toEnd ? _Grab.start : _Grab.end;
    } else {
      _grab = _Grab.cursor;
      widget.onCursorStart();
    }
    _move(at.dx, width);
  }

  void _move(double x, double width) {
    final t = _msAt(x, width);
    switch (_grab) {
      case _Grab.start:
        widget.onMarker(t, start: true);
      case _Grab.end:
        widget.onMarker(t, start: false);
      case _Grab.cursor:
        widget.onCursor(t);
      case null:
    }
  }

  void _end() {
    switch (_grab) {
      case _Grab.start:
        widget.onMarkerEnd(true);
      case _Grab.end:
        widget.onMarkerEnd(false);
      case _Grab.cursor:
        widget.onCursorEnd();
      case null:
    }
    _grab = null;
  }

  void _scaleStart(ScaleStartDetails d, double width) {
    if (d.pointerCount > 1) {
      _pinchView = _view;
      _pinchX = d.localFocalPoint.dx;
    } else {
      _begin(d.localFocalPoint, width);
    }
  }

  void _scaleUpdate(ScaleUpdateDetails d, double width) {
    if (d.pointerCount > 1) {
      if (_grab != null) _end();
      final from = _pinchView;
      if (from == null) {
        _pinchView = _view;
        _pinchX = d.localFocalPoint.dx;
        return;
      }
      widget.onView(
        zoomView(
          from,
          widget.range.total,
          scale: d.horizontalScale,
          focal: (_pinchX / width).clamp(0.0, 1.0),
          shift: (_pinchX - d.localFocalPoint.dx) / width,
        ),
      );
    } else if (_grab != null) {
      _move(d.localFocalPoint.dx, width);
    }
  }

  void _scaleEnd() {
    _pinchView = null;
    if (_grab != null) _end();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: .opaque,
          onTapUp: (d) => widget.onTap(_msAt(d.localPosition.dx, width)),
          onScaleStart: (d) => _scaleStart(d, width),
          onScaleUpdate: (d) => _scaleUpdate(d, width),
          onScaleEnd: (_) => _scaleEnd(),
          child: SizedBox(
            height: _height,
            child: CustomPaint(
              painter: _TimelinePainter(
                levels: widget.levels,
                detail: widget.detail,
                range: widget.range,
                view: _view,
                cursor: widget.cursor,
                live: widget.live,
                kept: scheme.primary,
                cut: scheme.outlineVariant,
                cursorColor: scheme.onSurface,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    required this.levels,
    required this.detail,
    required this.range,
    required this.view,
    required this.cursor,
    required this.live,
    required this.kept,
    required this.cut,
    required this.cursorColor,
  });

  final List<double>? levels;
  final ({TimelineView view, List<double> levels})? detail;
  final TrimRange range;
  final TimelineView view;
  final int cursor;
  final int? live;
  final Color kept;
  final Color cut;
  final Color cursorColor;

  static const _bar = 3.0;
  static const _gap = 1.0;
  static const _handle = 8.0;
  static const _tab = 12.0;

  /// How far up from the bottom a marker's handle can be grabbed.
  static const handleZone = 32.0;

  /// The loudest value of [values] from [from] to [to] ms, where
  /// [values] covers [covers] evenly.
  static double _peak(
    List<double> values,
    TimelineView covers,
    double from,
    double to,
  ) {
    final span = covers.to - covers.from;
    final a = ((from - covers.from) / span * values.length).floor();
    final b = math.max(
      a + 1,
      ((to - covers.from) / span * values.length).ceil(),
    );
    var level = 0.0;
    for (var j = math.max(0, a); j < math.min(b, values.length); j++) {
      level = math.max(level, values[j]);
    }
    return level;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final top = _tab + 2;
    final bottom = size.height - _handle * 2 - 4;
    final middle = (top + bottom) / 2;
    final waveHeight = bottom - top;
    final count = (size.width / (_bar + _gap)).floor();
    final whole = levels ?? const <double>[];
    final loudest = whole.fold(0.0, math.max);
    final fine = detail;
    final useFine =
        fine != null &&
        fine.view.from <= view.from &&
        fine.view.to >= view.to &&
        fine.levels.isNotEmpty;
    final span = (view.to - view.from).toDouble();
    final paint = Paint();
    double x(int ms) => (ms - view.from) / span * size.width;
    for (var i = 0; i < count; i++) {
      final left = i * (_bar + _gap);
      final from = view.from + i * span / count;
      final to = view.from + (i + 1) * span / count;
      final level = useFine
          ? _peak(fine.levels, fine.view, from, to)
          : whole.isEmpty
          ? 0.0
          : _peak(whole, (from: 0, to: range.total), from, to);
      final scaled = loudest > 0 ? math.min(1.0, level / loudest) : 0.0;
      final h = math.max(2.0, scaled * waveHeight);
      final centre = left + _bar / 2;
      final inside = centre >= x(range.start) && centre <= x(range.end);
      paint.color = inside ? kept : cut;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(centre, middle),
            width: _bar,
            height: h,
          ),
          const Radius.circular(1.5),
        ),
        paint,
      );
    }
    final markerPaint = Paint()..color = kept;
    for (final t in [range.start, range.end]) {
      final mx = x(t);
      final hy = size.height - _handle;
      if (mx < 0 || mx > size.width) {
        final edge = mx < 0 ? 0.0 : size.width;
        final towards = mx < 0 ? 1.0 : -1.0;
        canvas.drawPath(
          Path()
            ..moveTo(edge, hy)
            ..lineTo(edge + towards * _handle * 1.5, hy - _handle)
            ..lineTo(edge + towards * _handle * 1.5, hy + _handle)
            ..close(),
          markerPaint,
        );
        continue;
      }
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(mx - 1.5, top, mx + 1.5, bottom + 8),
          const Radius.circular(1.5),
        ),
        markerPaint,
      );
      canvas.drawCircle(Offset(mx, hy), _handle, markerPaint);
    }
    final cursorPaint = Paint()..color = cursorColor;
    final cx = x(cursor);
    if (cx >= 0 && cx <= size.width) {
      canvas.drawRect(Rect.fromLTRB(cx - 1, 2, cx + 1, bottom), cursorPaint);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(cx, _tab / 2),
            width: 14,
            height: _tab,
          ),
          const Radius.circular(3),
        ),
        cursorPaint,
      );
    }
    final at = live;
    if (at != null) {
      final lx = x(at);
      if (lx >= 0 && lx <= size.width) {
        canvas.drawLine(
          Offset(lx, top),
          Offset(lx, bottom),
          Paint()
            ..color = cursorColor.withValues(alpha: 0.5)
            ..strokeWidth = 1.5,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter old) =>
      old.levels != levels ||
      old.detail != detail ||
      old.range != range ||
      old.view != view ||
      old.cursor != cursor ||
      old.live != live ||
      old.kept != kept ||
      old.cut != cut ||
      old.cursorColor != cursorColor;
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
