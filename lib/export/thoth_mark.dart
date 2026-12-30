import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The app's mark, a moon disc in a crescent on a pen nib, in [color],
/// filling [box] the way it fills the launcher icon's circle. With [pen] at
/// 1 the whole mark dips until the nib touches the edge of that circle, as
/// if writing. Values between 0 and 1 move it part of the way. The moon
/// disc dips by [moon] instead, the same as [pen] when not given.
///
/// [lift] moves the crescent and nib down by that many of the mark's 72
/// units, and [opacity] fades them as one shape. With [eye], the disc is
/// drawn as that eye.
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

  /// The pupil's color.
  final Color pupilColor;

  /// The color of the light caught in the eye, beside the pupil.
  final Color glintColor;

  /// How far apart the lids are, from 0 for shut to 1 for the whole disc.
  final double open;

  /// Where the pupil sits from the disc's centre, or none for no pupil.
  final Offset? pupil;

  /// How opaque the whole eye is.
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

/// The app's mark as an icon, in the surrounding icon color and size.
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

  /// How far up the mark moves, as a share of the icon's height, to centre
  /// it on its own bounds rather than the launcher icon's circle.
  static const _lift = 4.75 / 72;

  @override
  void paint(Canvas canvas, Size size) =>
      paintThothMark(canvas, Offset(0, -size.height * _lift) & size, color);

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}
