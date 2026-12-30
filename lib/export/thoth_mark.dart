import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The app's mark in [box]. [pen] at 1 dips it until the nib touches the edge
/// of the launcher icon's circle, and [moon] dips the disc instead of [pen].
/// [lift] moves the crescent and nib down, in the mark's 72 units. With [eye],
/// the disc is drawn as that eye.
void paintThothMark(
  Canvas canvas,
  Rect box,
  Color color, {
  double pen = 0,
  double? moon,
  double lift = 0,
  double opacity = 1,
  MarkEye? eye,
}) {
  final dip = 4 * pen.clamp(0.0, 1.0);
  canvas.save();
  canvas.translate(box.left, box.top);
  canvas.scale(box.width / 72, box.height / 72);
  canvas.translate(-18, 4 + dip - 18);
  final paint = Paint()..color = color;
  if (opacity > 0) {
    if (opacity < 1) {
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    } else {
      canvas.save();
    }
    canvas.translate(0, lift);
    canvas.drawPath(_crescent, paint);
    canvas.drawPath(_nib, paint);
    canvas.restore();
  }
  final disc = Offset(54, 39 + 4 * (moon ?? pen) - dip);
  if (eye == null) {
    canvas.drawCircle(disc, _discRadius, paint);
  } else {
    eye._paint(canvas, disc, color);
  }
  canvas.restore();
}

final _crescent = Path()
  ..moveTo(35.75, 33.71)
  ..arcToPoint(
    const Offset(72.25, 33.71),
    radius: const Radius.circular(22),
    largeArc: true,
    clockwise: false,
  )
  ..arcToPoint(
    const Offset(35.75, 33.71),
    radius: const Radius.circular(19),
    largeArc: true,
  )
  ..close();

final _nib = Path()
  ..moveTo(49.5, 65)
  ..lineTo(58.5, 65)
  ..lineTo(58.5, 73)
  ..lineTo(54, 82)
  ..lineTo(49.5, 73)
  ..close();

const _discRadius = 11.5;

/// The mark's disc drawn as an eye, in the mark's 72 units.
class MarkEye {
  const MarkEye({
    required this.pupilColor,
    required this.glintColor,
    this.open = 1,
    this.pupil,
    this.opacity = 1,
  });

  final Color pupilColor;

  final Color glintColor;

  /// From 0 for shut to 1 for the whole disc.
  final double open;

  /// From the disc's centre, or null for no pupil.
  final Offset? pupil;

  final double opacity;

  void _paint(Canvas canvas, Offset centre, Color color) {
    if (opacity <= 0) return;
    if (opacity < 1) {
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    } else {
      canvas.save();
    }
    const r = _discRadius;
    final lids = open.clamp(0.0, 1.0);
    if (lids < 0.2) {
      const thick = 1.4;
      canvas.drawRect(
        Rect.fromCenter(
          center: centre,
          width: 2 * math.sqrt(r * r - thick * thick / 4),
          height: thick,
        ),
        Paint()..color = color.withValues(alpha: color.a * (1 - lids / 0.2)),
      );
    }
    if (lids > 0) {
      if (lids < 1) {
        final h = lids * r;
        final arc = Radius.circular((r * r + h * h) / (2 * h));
        canvas.clipPath(
          Path()
            ..moveTo(centre.dx - r, centre.dy)
            ..arcToPoint(Offset(centre.dx + r, centre.dy), radius: arc)
            ..arcToPoint(Offset(centre.dx - r, centre.dy), radius: arc)
            ..close(),
        );
      }
      canvas.drawCircle(centre, r, Paint()..color = color);
      final pupil = this.pupil;
      if (pupil != null) {
        canvas.drawCircle(centre + pupil, 4.6, Paint()..color = pupilColor);
        canvas.drawCircle(
          centre + const Offset(-3.4, -3.8),
          1.5,
          Paint()..color = glintColor.withValues(alpha: glintColor.a * 0.9),
        );
      }
    }
    canvas.restore();
  }
}

/// Takes the surrounding icon color and size.
class ThothMarkIcon extends StatelessWidget {
  const ThothMarkIcon({super.key});

  @override
  Widget build(BuildContext context) {
    final icon = IconTheme.of(context);
    final size = icon.size ?? 24;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _MarkPainter(icon.color ?? Colors.black)),
    );
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color);

  final Color color;

  /// Centres the mark on its own bounds, as a share of the icon's height.
  static const _lift = 4.75 / 72;

  @override
  void paint(Canvas canvas, Size size) =>
      paintThothMark(canvas, Offset(0, -size.height * _lift) & size, color);

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}
