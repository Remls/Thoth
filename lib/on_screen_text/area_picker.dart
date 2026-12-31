import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'screen_text.dart';

/// How near a finger has to be to a side of the box to drag it, in logical
/// pixels.
const _reach = 24.0;

/// The shortest side of a box, as a share of the picture's.
const _least = 0.02;

const _mostZoom = 6.0;

/// The space around the picture, in logical pixels.
const _margin = 24.0;

/// A [picture] in the middle of the space there is, to draw a box on. One
/// finger draws the box, moves it or drags its sides and corners, and two
/// fingers zoom.
class AreaPicker extends StatefulWidget {
  const AreaPicker({
    super.key,
    required this.picture,
    required this.aspect,
    required this.area,
    required this.onChanged,
    this.ignored = const [],
    this.number,
  });

  final Widget picture;

  /// How wide [picture] is for its height.
  final double aspect;
  final ScreenBox? area;
  final ValueChanged<ScreenBox> onChanged;

  /// Ignored areas to show, with their numbers.
  final List<(int, ScreenBox)> ignored;

  /// Shows [area] as the ignored area with this number.
  final int? number;

  @override
  State<AreaPicker> createState() => _AreaPickerState();
}

/// What a finger drags: a new box, all of the box, or the side or corner in
/// direction ([x], [y]) from its middle.
sealed class _Grab {}

class _New extends _Grab {}

class _Edge extends _Grab {
  _Edge(this.x, this.y);

  /// -1 for left, 1 for right, and 0 for neither.
  final int x;

  /// -1 for the top, 1 for the bottom, and 0 for neither.
  final int y;
}

class _All extends _Grab {}

class _AreaPickerState extends State<AreaPicker> {
  var _zoom = 1.0;

  /// How far the picture is from the middle.
  var _pan = Offset.zero;

  /// Null while two fingers zoom.
  _Grab? _grab;

  /// The finger, box, zoom and picture when the gesture began.
  var _from = Offset.zero;
  Rect? _boxFrom;
  var _zoomFrom = 1.0;
  var _pictureFrom = Rect.zero;

  /// The box in shares of the picture.
  Rect? get _box => switch (widget.area) {
    final area? => _rectOf(area),
    null => null,
  };

  /// Where the picture is in a space of [size].
  Rect _pictureIn(Size size) {
    final room = Size(
      max(0, size.width - 2 * _margin),
      max(0, size.height - 2 * _margin),
    );
    final width = min(room.width, room.height * widget.aspect) * _zoom;
    final height = width / widget.aspect;
    final x = max(0.0, (width - room.width) / 2);
    final y = max(0.0, (height - room.height) / 2);
    return Rect.fromCenter(
      center:
          size.center(.zero) +
          Offset(_pan.dx.clamp(-x, x), _pan.dy.clamp(-y, y)),
      width: width,
      height: height,
    );
  }

  static Offset _shareOf(Rect picture, Offset point) => Offset(
    (point.dx - picture.left) / picture.width,
    (point.dy - picture.top) / picture.height,
  );

  void _start(ScaleStartDetails details, Size size) {
    _from = details.localFocalPoint;
    _boxFrom = _box;
    _zoomFrom = _zoom;
    _pictureFrom = _pictureIn(size);
    _grab = details.pointerCount > 1 ? null : _grabAt(_from);
  }

  _Grab _grabAt(Offset point) {
    final box = _box;
    if (box == null) return _New();
    final shown = _shownRect(box, _pictureFrom);
    if (!shown.inflate(_reach).contains(point)) return _New();
    int side(double at, double low, double high) {
      final inside = min(_reach, (high - low) / 4);
      if (at < low + inside) return -1;
      return at > high - inside ? 1 : 0;
    }

    final x = side(point.dx, shown.left, shown.right);
    final y = side(point.dy, shown.top, shown.bottom);
    return x == 0 && y == 0 ? _All() : _Edge(x, y);
  }

  void _update(ScaleUpdateDetails details, Size size) {
    final now = details.localFocalPoint;
    final grab = _grab;
    if (grab == null) {
      setState(() {
        _zoom = (_zoomFrom * details.scale).clamp(1.0, _mostZoom);
        _pan =
            now -
            (_from - _pictureFrom.center) * (_zoom / _zoomFrom) -
            size.center(.zero);
        _pan = _pictureIn(size).center - size.center(.zero);
      });
      return;
    }
    final from = _shareOf(_pictureFrom, _from);
    final to = _shareOf(_pictureFrom, now);
    final by = to - from;
    final before = _boxFrom;
    final Rect box;
    switch (grab) {
      case _New():
        box = Rect.fromPoints(
          from,
          to,
        ).intersect(const Rect.fromLTWH(0, 0, 1, 1));
        if (box.width < _least || box.height < _least) return;
      case _All():
        box = before!.translate(
          by.dx.clamp(-before.left, 1 - before.right),
          by.dy.clamp(-before.top, 1 - before.bottom),
        );
      case _Edge(:final x, :final y):
        box = Rect.fromLTRB(
          x < 0 ? _low(before!.left + by.dx, before.right) : before!.left,
          y < 0 ? _low(before.top + by.dy, before.bottom) : before.top,
          x > 0 ? _high(before.right + by.dx, before.left) : before.right,
          y > 0 ? _high(before.bottom + by.dy, before.top) : before.bottom,
        );
    }
    widget.onChanged((
      left: box.left,
      top: box.top,
      width: box.width,
      height: box.height,
    ));
  }

  /// A left or top side at [at], short of [other], the side across from it.
  static double _low(double at, double other) =>
      min(max(0, at), other - _least);

  static double _high(double at, double other) =>
      max(min(1, at), other + _least);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final picture = _pictureIn(size);
      return GestureDetector(
        behavior: .opaque,
        dragStartBehavior: .down,
        onScaleStart: (details) => _start(details, size),
        onScaleUpdate: (details) => _update(details, size),
        child: ClipRect(
          child: CustomPaint(
            foregroundPainter: _BoxPainter(
              box: _box,
              picture: picture,
              color: widget.number == null
                  ? Theme.of(context).colorScheme.primaryFixedDim
                  : _ignoredColor,
              ignored: widget.ignored,
              number: widget.number,
              style: _numberStyle(context),
            ),
            child: Stack(
              children: [
                Positioned.fromRect(rect: picture, child: widget.picture),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// How wide [png] is for its height.
double aspectOf(Uint8List png) {
  final header = ByteData.sublistView(png);
  return header.getUint32(16) / header.getUint32(20);
}

Rect _rectOf(ScreenBox box) =>
    Rect.fromLTWH(box.left, box.top, box.width, box.height);

/// Where [box] is when the picture is at [picture].
Rect _shownRect(Rect box, Rect picture) => Rect.fromLTRB(
  picture.left + box.left * picture.width,
  picture.top + box.top * picture.height,
  picture.left + box.right * picture.width,
  picture.top + box.bottom * picture.height,
);

const _ignoredColor = Color(0xFFFFB4AB);

TextStyle _numberStyle(BuildContext context) =>
    Theme.of(context).textTheme.labelMedium!
        .copyWith(color: Colors.white, fontWeight: .bold);

/// Marks [area], an ignored area, with its number.
void _paintIgnored(Canvas canvas, Rect area, int number, TextStyle style) {
  canvas
    ..save()
    ..clipRect(area)
    ..drawRect(area, Paint()..color = const Color(0x99410002));
  final stripe = Paint()
    ..color = const Color(0xB393000A)
    ..strokeWidth = 7;
  for (var x = area.left - area.height; x < area.right; x += 20) {
    canvas.drawLine(
      Offset(x, area.top),
      Offset(x + area.height, area.bottom),
      stripe,
    );
  }
  canvas
    ..restore()
    ..drawRect(
      area,
      Paint()
        ..style = .stroke
        ..strokeWidth = 2
        ..color = _ignoredColor,
    )
    ..drawCircle(area.center, 11, Paint()..color = const Color(0xFF410002));
  final label = TextPainter(
    text: TextSpan(text: '$number', style: style),
    textDirection: .ltr,
  )..layout();
  label.paint(canvas, area.center - label.size.center(.zero));
  label.dispose();
}

/// A picture with [ignored] areas marked on it, by number.
class IgnoredAreasPicture extends StatelessWidget {
  const IgnoredAreasPicture({
    super.key,
    required this.png,
    required this.ignored,
  });

  final Uint8List png;
  final List<(int, ScreenBox)> ignored;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: aspectOf(png),
    child: CustomPaint(
      foregroundPainter: _IgnoredPainter(ignored, _numberStyle(context)),
      child: Image.memory(png, fit: .fill, gaplessPlayback: true),
    ),
  );
}

class _IgnoredPainter extends CustomPainter {
  const _IgnoredPainter(this.ignored, this.style);

  final List<(int, ScreenBox)> ignored;
  final TextStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (number, box) in ignored) {
      _paintIgnored(
        canvas,
        _shownRect(_rectOf(box), Offset.zero & size),
        number,
        style,
      );
    }
  }

  @override
  bool shouldRepaint(_IgnoredPainter old) =>
      old.ignored != ignored || old.style != style;
}

/// Draws the box with its handles. What is outside it is darkened, unless it is
/// an ignored area.
class _BoxPainter extends CustomPainter {
  const _BoxPainter({
    required this.box,
    required this.picture,
    required this.color,
    required this.ignored,
    required this.number,
    required this.style,
  });

  final Rect? box;
  final Rect picture;
  final Color color;
  final List<(int, ScreenBox)> ignored;
  final int? number;
  final TextStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (number, box) in ignored) {
      _paintIgnored(canvas, _shownRect(_rectOf(box), picture), number, style);
    }
    final box = this.box;
    if (box == null) return;
    final shown = _shownRect(box, picture);
    if (number case final number?) {
      _paintIgnored(canvas, shown, number, style);
    } else {
      canvas
        ..drawPath(
          Path()
            ..fillType = .evenOdd
            ..addRect(picture)
            ..addRect(shown),
          Paint()..color = Colors.black.withValues(alpha: 0.6),
        )
        ..drawRect(
          shown,
          Paint()
            ..style = .stroke
            ..strokeWidth = 2
            ..color = color,
        );
    }
    final handle = Paint()..color = color;
    for (final point in [
      shown.topLeft,
      shown.topRight,
      shown.bottomLeft,
      shown.bottomRight,
    ]) {
      canvas.drawCircle(point, 6, handle);
    }
    void bar(Offset middle, double width, double height) => canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: middle, width: width, height: height),
        const Radius.circular(3),
      ),
      handle,
    );
    if (shown.width > 48) {
      bar(shown.topCenter, 18, 6);
      bar(shown.bottomCenter, 18, 6);
    }
    if (shown.height > 48) {
      bar(shown.centerLeft, 6, 18);
      bar(shown.centerRight, 6, 18);
    }
  }

  @override
  bool shouldRepaint(_BoxPainter old) =>
      old.box != box ||
      old.picture != picture ||
      old.color != color ||
      old.ignored != ignored ||
      old.number != number ||
      old.style != style;
}
