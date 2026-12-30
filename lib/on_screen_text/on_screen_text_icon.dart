import 'package:material_ui/material_ui.dart';

/// A T between the corners of a viewfinder. Sized and colored by the
/// [IconTheme].
class OnScreenTextIcon extends StatelessWidget {
  const OnScreenTextIcon({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    return SizedBox.square(
      dimension: theme.size ?? 24,
      child: CustomPaint(painter: _OnScreenTextPainter(theme.color!)),
    );
  }
}

/// The icon's lines, on a 24 by 24 grid.
final _lines = Path()
  ..moveTo(3, 8)
  ..lineTo(3, 5.5)
  ..arcToPoint(const Offset(4.75, 3.75), radius: const .circular(1.75))
  ..lineTo(7.5, 3.75)
  ..moveTo(16.5, 3.75)
  ..lineTo(19.25, 3.75)
  ..arcToPoint(const Offset(21, 5.5), radius: const .circular(1.75))
  ..lineTo(21, 8)
  ..moveTo(21, 16)
  ..lineTo(21, 18.5)
  ..arcToPoint(const Offset(19.25, 20.25), radius: const .circular(1.75))
  ..lineTo(16.5, 20.25)
  ..moveTo(7.5, 20.25)
  ..lineTo(4.75, 20.25)
  ..arcToPoint(const Offset(3, 18.5), radius: const .circular(1.75))
  ..lineTo(3, 16)
  ..moveTo(8, 8.2)
  ..lineTo(16, 8.2)
  ..moveTo(12, 8.2)
  ..lineTo(12, 16.8);

class _OnScreenTextPainter extends CustomPainter {
  _OnScreenTextPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 24);
    canvas.drawPath(
      _lines,
      Paint()
        ..color = color
        ..style = .stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_OnScreenTextPainter old) => old.color != color;
}
