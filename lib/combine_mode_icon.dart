import 'package:material_ui/material_ui.dart';

import 'combine.dart';

/// Two bars beside a start line. For [CombineMode.append] the second bar
/// starts where the first ends, and for [CombineMode.mix] both start at the
/// line. Sized and colored by the [IconTheme].
class CombineModeIcon extends StatelessWidget {
  const CombineModeIcon(this.mode, {super.key});

  final CombineMode mode;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final size = theme.size ?? 24;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _CombineModePainter(theme.color!, mode)),
    );
  }
}

class _CombineModePainter extends CustomPainter {
  _CombineModePainter(this.color, this.mode);

  final Color color;
  final CombineMode mode;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 24);
    final fill = Paint()..color = color;
    canvas.drawRect(const Rect.fromLTRB(2, 2, 4, 22), fill);
    final bars = switch (mode) {
      .append => const [Rect.fromLTWH(6, 5, 8, 5), Rect.fromLTWH(14, 14, 8, 5)],
      .mix => const [Rect.fromLTWH(6, 5, 16, 5), Rect.fromLTWH(6, 14, 11, 5)],
    };
    for (final bar in bars) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(bar, const Radius.circular(1)),
        fill,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CombineModePainter old) =>
      old.color != color || old.mode != mode;
}
