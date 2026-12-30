import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../library/recording_meta.dart';
import 'frame_renderer.dart';
import 'pen_strokes.dart';
import 'thoth_mark.dart';

/// The app's name in shared videos, in Bricolage Grotesque ExtraBold.
TextStyle brandNameStyle(Color color, double size) => TextStyle(
  color: color,
  fontFamily: 'Bricolage Grotesque',
  fontSize: size,
  fontWeight: FontWeight.w800,
  fontVariations: const [FontVariation('wght', 800), FontVariation('opsz', 96)],
  letterSpacing: -size * 0.022,
  height: 1.1,
);

/// As a share of the name's size.
const brandAddressScale = 0.5;

/// As a share of the name's size.
const brandCreditScale = 0.4;

/// As a share of the name's size.
const brandCreditGapScale = 0.18;

/// The app's address in shared videos, in Instrument Sans Medium.
TextStyle brandAddressStyle(Color color, double size) => TextStyle(
  color: color,
  fontFamily: 'Instrument Sans',
  fontSize: size,
  fontWeight: FontWeight.w500,
  fontVariations: const [FontVariation('wght', 500)],
  height: 1.3,
);

/// The line that credits the app with a video's subtitles.
TextStyle brandCreditStyle(ColorScheme colors, double size) =>
    brandAddressStyle(colors.onSurfaceVariant.withValues(alpha: 0.6), size);

/// For a picture [width] by [height], in the same units. The margin is from the
/// top and left.
({double size, double margin}) cornerLogoSize(double width, double height) {
  final shorter = math.min(width, height);
  return (size: shorter * 0.11, margin: shorter * 0.04);
}

/// [cornerLogoSize] in even pixels.
({int size, int margin}) cornerLogoBox(int width, int height) {
  final box = cornerLogoSize(width.toDouble(), height.toDouble());
  return (size: evenSize(box.size), margin: evenSize(box.margin));
}

/// The app's mark on a circle, filling the square it is drawn in.
class CornerLogoPainter extends CustomPainter {
  const CornerLogoPainter({
    required this.colors,
    this.spans = const [],
    this.seconds = 0,
    this.moon,
  });

  final ColorScheme colors;

  /// When subtitles show, from [penSpans].
  final List<Span> spans;

  /// In seconds from the start.
  final double seconds;

  /// From [moonAt] when null.
  final double? moon;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    canvas.drawCircle(
      box.center,
      size.shortestSide / 2,
      Paint()..color = colors.primary,
    );
    paintRecordStrokes(canvas, box, colors.onPrimary, spans, seconds);
    paintThothMark(
      canvas,
      box,
      colors.onPrimary,
      pen: penAt(spans, seconds),
      moon: moon ?? moonAt(spans, seconds),
    );
  }

  @override
  bool shouldRepaint(CornerLogoPainter old) =>
      old.colors != colors ||
      old.spans != spans ||
      old.seconds != seconds ||
      old.moon != moon;
}
