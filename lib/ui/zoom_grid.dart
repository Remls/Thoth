import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _padding = 8.0;

/// How far from the top and bottom a held finger scrolls the grid.
const _scrollZone = 72.0;

/// The fastest that a held finger scrolls the grid, in pixels a second.
const _scrollSpeed = 1100.0;

/// How much of the way to another size a pinch has to go to end there.
const _enoughPinch = 0.25;

/// Where the tiles are in a grid [width] wide.
class _Layout {
  _Layout(double width, this.columns, double aspect)
    : gap = columns <= 3 ? 6 : 3 {
    tile = (width - 2 * _padding - (columns - 1) * gap) / columns;
    height = tile / aspect;
  }

  final int columns;
  final double gap;
  late final double tile;
  late final double height;

  double get step => height + gap;

  Offset at(int index) => Offset(
    _padding + index % columns * (tile + gap),
    _padding + index ~/ columns * step,
  );

  double lengthOf(int count) =>
      2 * _padding + max(0, (count / columns).ceil() * step - gap);

  /// The tile nearest to [point].
  int nearest(Offset point, int count) {
    final column = ((point.dx - _padding + gap / 2) / (tile + gap))
        .floor()
        .clamp(0, columns - 1);
    final row = max(0, ((point.dy - _padding + gap / 2) / step).floor());
    return min(row * columns + column, count - 1);
  }
}

/// A change of the tiles' size around the one under the fingers.
class _Zoom {
  _Zoom({
    required this.anchor,
    required this.grip,
    required this.focal,
    required this.tile,
  });

  final int anchor;

  /// Where on the anchor the fingers are, in tiles.
  final Offset grip;

  /// The point between the fingers.
  Offset focal;

  /// The width of the tiles now.
  double tile;

  /// The width and the distance of the fingers when they came down.
  double startTile = 0;
  double startSpan = 1;
  Offset lastFocal = .zero;

  final layers = <int, Widget>{};

  /// The hidden grid.
  Widget? grid;
}

/// A grid of tiles that two fingers resize, keeping the tile between them in
/// place. Holding a tile and dragging goes over the tiles on the way, and
/// scrolls at the top and bottom.
class ZoomGrid extends StatefulWidget {
  const ZoomGrid({
    super.key,
    required this.count,
    required this.aspect,
    required this.tile,
    required this.onTap,
    required this.onHold,
    required this.onHoldOver,
    required this.onHoldEnd,
    this.columns = 3,
  });

  static const fewest = 2;
  static const most = 6;

  /// The width of the largest tiles in a grid [width] wide.
  static double largestTile(double width) => _Layout(width, fewest, 1).tile;

  final int count;

  /// The width of a tile by its height.
  final double aspect;
  final Widget Function(int index, int columns) tile;
  final ValueChanged<int> onTap;
  final ValueChanged<int> onHold;
  final ValueChanged<int> onHoldOver;
  final VoidCallback onHoldEnd;

  /// How many there are side by side at first.
  final int columns;

  @override
  State<ZoomGrid> createState() => ZoomGridState();
}

class ZoomGridState extends State<ZoomGrid> with TickerProviderStateMixin {
  final _scroll = ScrollController();
  final _pointers = <int, Offset>{};
  late final _settling = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  )..addListener(_settle);
  late final Ticker _scroller = createTicker(_scrollHeld);
  late int _columns = widget.columns;
  Size _size = .zero;
  _Zoom? _zoom;
  double _settleFrom = 0;
  int _settleTo = 0;

  /// Whether two fingers were down since the first one came down.
  bool _pinched = false;
  Offset? _held;
  int? _heldOver;
  Duration _scrolledAt = .zero;

  int get columns => _columns;

  _Layout _layout(int columns) => _Layout(_size.width, columns, widget.aspect);

  double get _offset => _scroll.hasClients ? _scroll.offset : 0;

  @override
  void dispose() {
    _settling.dispose();
    _scroller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Where the tile at [index] is on the screen.
  Rect rectOf(int index) {
    final layout = _layout(_columns);
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(layout.at(index) - Offset(0, _offset)) &
        Size(layout.tile, layout.height);
  }

  /// Scrolls to the tile at [index] when it is not in view.
  void reveal(int index) {
    final layout = _layout(_columns);
    final top = layout.at(index).dy;
    if (top >= _offset && top + layout.height <= _offset + _size.height) return;
    _scroll.jumpTo(_within(layout, top - (_size.height - layout.height) / 2));
  }

  double _within(_Layout layout, double offset) =>
      offset.clamp(0, max(0, layout.lengthOf(widget.count) - _size.height));

  void _down(PointerDownEvent event) {
    if (_pointers.isEmpty) _pinched = false;
    if (_pointers.length == 2) return;
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length < 2 || _held != null || widget.count == 0) return;
    _pinched = true;
    final [a, b] = [..._pointers.values];
    final focal = (a + b) / 2;
    _settling.stop();
    final layout = _layout(_columns);
    final zoom = _zoom ?? _zoomFrom(layout, focal);
    zoom
      ..startTile = zoom.tile
      ..startSpan = max(1, (a - b).distance)
      ..lastFocal = focal;
    setState(() => _zoom = zoom);
  }

  _Zoom _zoomFrom(_Layout layout, Offset focal) {
    final point = focal + Offset(0, _offset);
    final anchor = layout.nearest(point, widget.count);
    final from = point - layout.at(anchor);
    return _Zoom(
      anchor: anchor,
      grip: Offset(from.dx / layout.tile, from.dy / layout.height),
      focal: focal,
      tile: layout.tile,
    );
  }

  void _move(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    final zoom = _zoom;
    if (zoom == null || _pointers.length < 2) return;
    final [a, b] = [..._pointers.values];
    final focal = (a + b) / 2;
    setState(() {
      zoom
        ..focal += focal - zoom.lastFocal
        ..lastFocal = focal
        ..tile = (zoom.startTile * (a - b).distance / zoom.startSpan).clamp(
          _layout(ZoomGrid.most).tile,
          _layout(ZoomGrid.fewest).tile,
        );
    });
  }

  void _up(PointerEvent event) {
    if (_pointers.remove(event.pointer) == null) return;
    final zoom = _zoom;
    if (zoom == null || _pointers.length != 1) return;
    final (from, share) = _between(zoom.tile);
    final smaller = zoom.tile < zoom.startTile;
    _settleTo = share > (smaller ? _enoughPinch : 1 - _enoughPinch)
        ? from + 1
        : from;
    _settleFrom = zoom.tile;
    _settling.forward(from: 0);
  }

  void _settle() {
    final zoom = _zoom;
    if (zoom == null) return;
    if (_settling.isCompleted) {
      _scroll.position.correctPixels(_restOf(zoom, _settleTo).offset);
      setState(() {
        _columns = _settleTo;
        _zoom = null;
      });
      return;
    }
    final to = _layout(_settleTo).tile;
    final done = Curves.easeOutCubic.transform(_settling.value);
    setState(() => zoom.tile = _settleFrom + (to - _settleFrom) * done);
  }

  /// The columns of the grid whose tiles are at least [tile] wide, and how far
  /// [tile] is towards one more column, up to 1.
  (int, double) _between(double tile) {
    for (var columns = ZoomGrid.fewest; columns < ZoomGrid.most; columns++) {
      final wide = _layout(columns).tile;
      final next = _layout(columns + 1).tile;
      if (tile >= next) {
        return (columns, ((wide - tile) / (wide - next)).clamp(0, 1));
      }
    }
    return (ZoomGrid.most - 1, 1);
  }

  /// Where the anchor of [zoom] is on the screen in a grid of [columns], and
  /// how far that grid is scrolled.
  ({Offset at, double offset}) _restOf(_Zoom zoom, int columns) {
    final layout = _layout(columns);
    final at = layout.at(zoom.anchor);
    final offset = _within(
      layout,
      at.dy + zoom.grip.dy * layout.height - zoom.focal.dy,
    );
    return (at: at - Offset(0, offset), offset: offset);
  }

  List<Widget> _layersOf(_Zoom zoom) {
    final (columns, share) = _between(zoom.tile);
    final anchor = Offset.lerp(
      _restOf(zoom, columns).at,
      _restOf(zoom, columns + 1).at,
      share,
    )!;
    return [
      for (final (columns, opacity) in [
        (columns + 1, min(1.0, share * 2)),
        (columns, min(1.0, (1 - share) * 2)),
      ])
        if (opacity > 0) _layer(zoom, columns, anchor, opacity),
    ];
  }

  /// The tiles around the anchor of [zoom] in a grid of [columns], resized so
  /// the anchor is at [to].
  Widget _layer(_Zoom zoom, int columns, Offset to, double opacity) {
    final layout = _layout(columns);
    final smallest = _layout(min(columns + 1, ZoomGrid.most)).tile;
    final reach =
        (_size.height / (layout.step * smallest / layout.tile)).ceil() + 1;
    final row = zoom.anchor ~/ columns;
    final first = max(0, row - reach);
    final last = min((widget.count - 1) ~/ columns, row + reach);
    final top = layout.at(first * columns).dy;
    final tiles = zoom.layers[columns] ??= RepaintBoundary(
      child: SizedBox(
        width: _size.width,
        height: (last - first + 1) * layout.step,
        child: Stack(
          children: [
            for (
              var i = first * columns;
              i < min(widget.count, (last + 1) * columns);
              i++
            )
              Positioned(
                left: layout.at(i).dx,
                top: layout.at(i).dy - top,
                width: layout.tile,
                height: layout.height,
                child: widget.tile(i, columns),
              ),
          ],
        ),
      ),
    );
    final scale = zoom.tile / layout.tile;
    final from = to - (layout.at(zoom.anchor) - Offset(0, top)) * scale;
    return Positioned(
      key: ValueKey(columns),
      left: 0,
      top: 0,
      child: Transform(
        transform: Matrix4.identity()
          ..translateByDouble(from.dx, from.dy, 0, 1)
          ..scaleByDouble(scale, scale, 1, 1),
        child: Opacity(opacity: opacity, child: tiles),
      ),
    );
  }

  void _hold(LongPressStartDetails details) {
    if (_pinched || widget.count == 0) return;
    _held = details.localPosition;
    final index = _heldTile();
    _heldOver = index;
    HapticFeedback.vibrate();
    widget.onHold(index);
    _scrolledAt = .zero;
    _scroller.start();
  }

  int _heldTile() =>
      _layout(_columns).nearest(_held! + Offset(0, _offset), widget.count);

  void _holdOver() {
    final index = _heldTile();
    if (index == _heldOver) return;
    _heldOver = index;
    HapticFeedback.selectionClick();
    widget.onHoldOver(index);
  }

  void _endHold() {
    if (_held == null) return;
    _held = _heldOver = null;
    _scroller.stop();
    widget.onHoldEnd();
  }

  void _scrollHeld(Duration elapsed) {
    final seconds = (elapsed - _scrolledAt).inMicroseconds / 1e6;
    _scrolledAt = elapsed;
    final y = _held!.dy;
    final past = y < _scrollZone
        ? y - _scrollZone
        : max(0, y - (_size.height - _scrollZone));
    if (past == 0) return;
    final speed = (past / _scrollZone).clamp(-1, 1) * _scrollSpeed;
    final to = _within(_layout(_columns), _offset + speed * seconds);
    if (to == _offset) return;
    _scroll.jumpTo(to);
    _holdOver();
  }

  Widget _grid(_Layout layout, {required bool resting}) => Opacity(
    opacity: resting ? 1 : 0,
    child: Scrollbar(
      controller: _scroll,
      interactive: true,
      child: GridView.builder(
        controller: _scroll,
        physics: resting ? null : const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(_padding),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: _columns,
          mainAxisSpacing: layout.gap,
          crossAxisSpacing: layout.gap,
          childAspectRatio: widget.aspect,
        ),
        itemCount: widget.count,
        itemBuilder: (_, index) => widget.tile(index, _columns),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (_size != constraints.biggest) {
        _size = constraints.biggest;
        _zoom
          ?..layers.clear()
          ..grid = null;
      }
      final zoom = _zoom;
      final layout = _layout(_columns);
      return Listener(
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: GestureDetector(
          behavior: .opaque,
          onTapUp: (details) {
            if (_pinched || widget.count == 0) return;
            final point = details.localPosition + Offset(0, _offset);
            final index = layout.nearest(point, widget.count);
            final tile = layout.at(index) & Size(layout.tile, layout.height);
            if (tile.contains(point)) widget.onTap(index);
          },
          onLongPressStart: _hold,
          onLongPressMoveUpdate: (details) {
            if (_held == null) return;
            _held = details.localPosition;
            _holdOver();
          },
          onLongPressEnd: (_) => _endHold(),
          onLongPressCancel: _endHold,
          child: ClipRect(
            child: Stack(
              fit: .expand,
              children: [
                if (zoom == null)
                  _grid(layout, resting: true)
                else
                  zoom.grid ??= _grid(layout, resting: false),
                if (zoom != null) ..._layersOf(zoom),
              ],
            ),
          ),
        ),
      );
    },
  );
}
