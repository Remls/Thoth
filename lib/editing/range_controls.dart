import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../media/media_tools.dart';
import '../playback/playback.dart';
import '../subtitles/srt.dart';
import 'time_field.dart';
import 'trim.dart';

/// How far either side of a moved marker its preview plays, in ms.
const _previewMs = 1000;

/// What a change to the range moved.
enum _Moved { start, end, both }

/// The part of [file] being picked. [player] plays it, after loading [file]
/// into it when [loadPlayer].
class RangeController extends ChangeNotifier {
  /// Playback starts at [cursor], or at the start of [initial].
  RangeController({
    required this.file,
    required TrimRange initial,
    int? cursor,
    required this.media,
    required this.player,
    this.loadPlayer = false,
    this.picture = false,
    this.lines = _noLines,
    this.onRange,
  }) : _range = initial,
       _cursor = (cursor ?? initial.start).clamp(
         initial.start,
         initial.end - 1,
       ) {
    _showTimes();
    _startFocus.addListener(() => _focusChanged(start: true));
    _endFocus.addListener(() => _focusChanged(start: false));
    _positions = player.positionStream.listen(_onPosition);
    _loaded = !loadPlayer;
    unawaited(_loadLevels());
    if (picture && (loadPlayer || cursor != null)) unawaited(_loadPicture());
  }

  static List<Cue> _noLines() => const [];

  final File file;
  final MediaTools media;
  final Playback player;
  final bool loadPlayer;

  /// Whether the video's picture shows.
  final bool picture;

  /// The lines a dragged marker snaps to.
  final List<Cue> Function() lines;

  /// Called when the range changes.
  final VoidCallback? onRange;

  TrimRange _range;
  TrimRange get range => _range;

  /// Where playback is or would start, in ms.
  int get playhead => _live ?? _cursor;

  bool get isLoaded => _loaded;

  List<double>? _levels;
  var _isDisposed = false;

  /// Loads the recording so its picture shows at the cursor.
  Future<void> _loadPicture() async {
    if (!await _load() || _isDisposed) return;
    await player.seek(Duration(milliseconds: _cursor));
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _detailWait?.cancel();
    _replay?.cancel();
    unawaited(_positions?.cancel());
    if (loadPlayer) {
      unawaited(player.dispose());
    } else if (_stopAt != null) {
      unawaited(player.pause());
    }
    _startField.dispose();
    _endField.dispose();
    _startFocus.dispose();
    _endFocus.dispose();
    super.dispose();
  }

  final _startField = TextEditingController();
  final _endField = TextEditingController();
  final _startFocus = FocusNode();
  final _endFocus = FocusNode();

  StreamSubscription<Duration>? _positions;
  bool _loaded = false;

  /// Where Play starts, in ms, always inside the range.
  int _cursor;

  /// Where the cursor returns to when playback ends, or null when it is not
  /// following playback.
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

  /// Loudness measured for a zoomed-in view.
  ({TimelineView view, List<double> levels})? _detail;
  Timer? _detailWait;
  int _detailRound = 0;

  bool get _zoomed => _view.from > 0 || _view.to < _total;

  /// Shows [view], and measures it finely once it stops changing.
  void _setView(TimelineView view) {
    _view = view;
    notifyListeners();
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
        media,
        file,
        view.from / 1000,
        (view.to - view.from) / 1000,
      );
      if (!_isDisposed && round == _detailRound) {
        _detail = (view: view, levels: levels);
        notifyListeners();
      }
    } on Exception {
      return;
    }
  }

  Future<bool> _load() async {
    if (_loaded) return true;
    try {
      await player.load(
        file,
        label: (id: file.path, title: 'Trim', album: null),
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

  /// Shows the picture at [ms] while nothing plays. A seek waits for the one
  /// before it, then goes to the latest place asked for.
  Future<void> _showAt(int ms) async {
    if (!picture || !_loaded || _stopAt != null) return;
    _nextPicture = ms;
    if (_seekingPicture) return;
    _seekingPicture = true;
    try {
      for (
        var next = _nextPicture;
        next != null && !_isDisposed && _stopAt == null;
        next = _nextPicture
      ) {
        _nextPicture = null;
        await player.seek(Duration(milliseconds: next));
      }
    } finally {
      _seekingPicture = false;
      _nextPicture = null;
    }
  }

  Future<void> _loadLevels() async {
    try {
      final raw = await timelineLevels(media, file, _total / 1000);
      if (_isDisposed) return;
      _levels = raw;
      notifyListeners();
    } on MediaException {
      if (_isDisposed) return;
      _levels = const [];
      notifyListeners();
    }
  }

  /// Kept until the field changes.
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

  void _clearError({required bool start}) {
    if ((start ? _startError : _endError) == null) return;
    start ? _startError = null : _endError = null;
    notifyListeners();
  }

  int _inRange(int ms) => ms.clamp(_range.start, _range.end - 1);

  void _set(TrimRange range) {
    _range = range;
    _cursor = _inRange(_cursor);
    _showTimes();
    onRange?.call();
    notifyListeners();
  }

  /// Whether the picked range is being handed over.
  bool _finishing = false;

  /// Stops playback and applies a time still being typed. The range picked, or
  /// null when a typed time is wrong.
  TrimRange? finish() {
    _finishing = true;
    _startFocus.unfocus();
    _endFocus.unfocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    _finishing = false;
    if (_startError != null || _endError != null) return null;
    _replay?.cancel();
    if (_stopAt != null) unawaited(_stop());
    return _range;
  }

  /// Plays what [moved] changed, once edits stop for a moment when [settle].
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

  /// Selects a time field's text when it gains focus, and applies what was
  /// typed when it loses it. An emptied field goes back to the time it had.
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
      start ? _startError = error : _endError = error;
      notifyListeners();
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
  /// positive.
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

  /// Picks [range] and plays it.
  void pick(TrimRange range) {
    _set(range);
    _cursor = range.start;
    _replayAfter(_Moved.both);
  }

  void reset() {
    _set(TrimRange(0, _total, _total));
    _replayAfter(_Moved.both);
  }

  void _dragMarker(int ms, {required bool start}) {
    final snapped = snapToLines(ms, lines());
    _set(start ? _range.withStart(snapped) : _range.withEnd(snapped));
    unawaited(_showAt(snapped));
  }

  void _grabCursor() {
    _replay?.cancel();
    if (_stopAt != null) unawaited(_stop());
  }

  void _dragCursor(int ms) {
    _cursor = _inRange(ms);
    notifyListeners();
    unawaited(_showAt(_cursor));
  }

  /// Plays from [ms] to the range's end, with the cursor following and going
  /// back there at the end.
  void _playFrom(int ms) {
    _replay?.cancel();
    final from = _inRange(ms);
    _cursor = from;
    _cursorFrom = from;
    _live = null;
    notifyListeners();
    unawaited(_play(from, _range.end));
  }

  void _preview(int ms) {
    _cursorFrom = null;
    notifyListeners();
    unawaited(
      _play(math.max(0, ms - _previewMs), math.min(_total, ms + _previewMs)),
    );
  }

  Future<void> _play(int from, int to) async {
    if (!await _load() || _isDisposed) return;
    _stopAt = to;
    notifyListeners();
    await player.seek(Duration(milliseconds: from));
    await player.play();
  }

  Future<void> _stop({bool ended = false}) async {
    _replay?.cancel();
    final from = _cursorFrom;
    if (ended && from != null) _cursor = from;
    _cursorFrom = null;
    _stopAt = null;
    _live = null;
    notifyListeners();
    await player.pause();
    if (ended && from != null) await _showAt(from);
  }

  void _onPosition(Duration position) {
    final stopAt = _stopAt;
    if (stopAt == null || _isDisposed) return;
    final ms = position.inMilliseconds;
    if (ms >= stopAt) {
      unawaited(_stop(ended: true));
      return;
    }
    if (_cursorFrom != null) {
      _cursor = _inRange(ms);
    } else {
      _live = ms;
    }
    notifyListeners();
  }
}

/// The start and end of the range as times and on a timeline, with a button
/// that plays it.
class RangeControls extends StatelessWidget {
  const RangeControls(this.controller, {super.key});

  final RangeController controller;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: controller, builder: _build);

  Widget _build(BuildContext context, Widget? _) {
    final c = controller;
    final theme = Theme.of(context);
    final timeStyle = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            crossAxisAlignment: .start,
            children: [
              Expanded(
                child: TimeField(
                  label: 'Start',
                  controller: c._startField,
                  focus: c._startFocus,
                  error: c._startError,
                  onChanged: () => c._clearError(start: true),
                  onNudge: (by) => c._nudge(by, start: true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TimeField(
                  label: 'End',
                  controller: c._endField,
                  focus: c._endFocus,
                  error: c._endError,
                  onChanged: () => c._clearError(start: false),
                  onNudge: (by) => c._nudge(by, start: false),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
          child: _Timeline(
            levels: c._levels,
            detail: c._detail,
            range: c._range,
            view: c._view,
            onView: c._setView,
            cursor: c._cursor,
            live: c._live,
            onTap: c._playFrom,
            onMarker: c._dragMarker,
            onMarkerEnd: (start) =>
                c._replayAfter(start ? _Moved.start : _Moved.end),
            onCursorStart: c._grabCursor,
            onCursor: c._dragCursor,
            onCursorEnd: () => c._playFrom(c._cursor),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            children: [
              SizedBox(
                width: 56,
                child: Text(formatTime(c._view.from), style: timeStyle),
              ),
              Expanded(
                child: Stack(
                  alignment: .center,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: c._stopAt != null
                          ? c._stop
                          : () => c._playFrom(c._cursor),
                      icon: Icon(
                        c._stopAt != null ? Symbols.stop : Symbols.play_arrow,
                        fill: 1,
                      ),
                      label: Text(formatTime(c._range.end - c._range.start)),
                    ),
                    if (c._zoomed)
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: IconButton(
                          tooltip: 'Zoom out',
                          onPressed: () => c._setView((from: 0, to: c._total)),
                          icon: const Icon(Symbols.zoom_out_map),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(
                width: 56,
                child: Text(
                  formatTime(c._view.to),
                  textAlign: .end,
                  style: timeStyle,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The recording's loudness with the kept part between two markers. Tapping
/// calls [onTap]. Dragging near a handle moves that marker, and elsewhere the
/// cursor. Two fingers zoom and pan through [onView].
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

  /// How far up from the bottom a handle can be grabbed.
  static const handleZone = 32.0;

  /// The loudest of [values] from [from] to [to] ms, where they cover [covers]
  /// evenly.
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
