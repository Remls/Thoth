import 'package:material_ui/material_ui.dart';

/// The ends of the slash, on a 24 by 24 grid.
const _from = Offset(1.55, 2.6);
const _to = Offset(21.35, 22.4);

/// [icon], crossed out when [off]. Sized and colored by the [IconTheme].
class CrossedIcon extends StatelessWidget {
  const CrossedIcon({super.key, required this.off, required this.icon});

  final bool off;
  final Widget icon;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    return SizedBox.square(
      dimension: theme.size ?? 24,
      child: CustomPaint(
        foregroundPainter: off ? _SlashPainter(theme.color!) : null,
        child: ClipPath(clipper: off ? const _GapClipper() : null, child: icon),
      ),
    );
  }
}

class _SlashPainter extends CustomPainter {
  _SlashPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.shortestSide / 24);
    canvas.drawLine(
      _from,
      _to,
      Paint()
        ..color = color
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_SlashPainter old) => old.color != color;
}

/// Leaves a gap along the upper side of the slash.
class _GapClipper extends CustomClipper<Path> {
  const _GapClipper();

  static const _near = Offset(0.53, -0.53);
  static const _far = Offset(1.59, -1.59);

  @override
  Path getClip(Size size) {
    final unit = size.shortestSide / 24;
    return Path()
      ..fillType = .evenOdd
      ..addRect(Offset.zero & size)
      ..addPolygon([
        for (final corner in [
          _from + _near,
          _from + _far,
          _to + _far,
          _to + _near,
        ])
          corner * unit,
      ], true);
  }

  @override
  bool shouldReclip(_GapClipper old) => false;
}
