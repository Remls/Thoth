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

/// The size of the branding's address, as a share of its name's size.
const brandAddressScale = 0.5;

/// The size of the line crediting the app with a video's subtitles, as a
/// share of the branding's name size.
const brandCreditScale = 0.4;

/// The space under that credit line, as a share of the name's size.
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

/// The line that credits the app with a video's subtitles, [size] pixels
/// tall, quieter than its address.
TextStyle brandCreditStyle(ColorScheme colors, double size) =>
    brandAddressStyle(colors.onSurfaceVariant.withValues(alpha: 0.6), size);

/// The size of the logo in the corner of a picture [width] by [height],
/// and its distance from the top and left edges, in the same units.
({double size, double margin}) cornerLogoSize(double width, double height) {
  final shorter = math.min(width, height);
  return (size: shorter * 0.11, margin: shorter * 0.04);
}

/// [cornerLogoSize] for a video [width] by [height] pixels, in even pixels.
({int size, int margin}) cornerLogoBox(int width, int height) {
  final box = cornerLogoSize(width.toDouble(), height.toDouble());
  return (size: evenSize(box.size), margin: evenSize(box.margin));
}

/// The app's logo for the corner of a video: its mark on a circle in the
/// dark scheme [colors], filling the square it is drawn in.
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

  /// The moment this picture shows, in seconds from the start.
  final double seconds;

  /// How far the moon disc dips, as [moonAt] gives it for [seconds] when
  /// not given.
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
