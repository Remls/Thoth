import 'package:material_ui/material_ui.dart';

/// A round animal face with ears, the mark for Craig recordings. Sized and
/// colored by the [IconTheme].
class CraigIcon extends StatelessWidget {
  const CraigIcon({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final size = theme.size ?? 24;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _CraigPainter(theme.color!)),
    );
  }
}

class _CraigPainter extends CustomPainter {
  _CraigPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 24);
    final stroke = Paint()
      ..color = color
      ..style = .stroke
      ..strokeWidth = 2
      ..strokeCap = .round
      ..strokeJoin = .round;
    final fill = Paint()..color = color;
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(12, 13.5), width: 17, height: 15),
      stroke,
    );
    const ear = Radius.circular(2.6);
    canvas.drawPath(
      Path()
        ..moveTo(5, 9.25)
        ..arcToPoint(const Offset(8.86, 6.53), radius: ear, largeArc: true)
        ..moveTo(15.14, 6.53)
        ..arcToPoint(const Offset(19, 9.25), radius: ear, largeArc: true),
      stroke,
    );
    canvas.drawCircle(const Offset(8.75, 13), 1.5, fill);
    canvas.drawCircle(const Offset(15.25, 13), 1.5, fill);
    final nose = Path()
      ..moveTo(11, 16)
      ..lineTo(13, 16)
      ..lineTo(12, 17.3)
      ..close();
    canvas.drawPath(nose, fill);
    canvas.drawPath(
      nose,
      Paint()
        ..color = color
        ..style = .stroke
        ..strokeWidth = 1
        ..strokeJoin = .round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CraigPainter old) => old.color != color;
}
