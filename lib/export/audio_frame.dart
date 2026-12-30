import 'dart:ui' as ui;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../languages/languages.dart';
import '../library/recording_meta.dart';
import '../subtitles/subtitle_painter.dart';
import '../ui/theme.dart';
import 'branding.dart';
import 'frame_renderer.dart';
import 'pen_strokes.dart';
import 'share_options.dart';
import 'thoth_mark.dart';

/// The layers of a frame of a video made from an audio recording.
enum FramePart { background, circle, subtitle }

/// One frame of a video made from an audio recording: a circle that grows
/// with [level] (0 to 1) in the middle, [subtitle] below it, written in
/// [language]'s direction, and the app's branding as [watermark] says,
/// crediting it with the subtitles when [subtitled]. Drawn on a square of
/// any size, laid out as [videoFrameSize] pixels, in the dark scheme
/// [colors].
class AudioFramePainter extends CustomPainter {
  const AudioFramePainter({
    required this.colors,
    required this.level,
    this.subtitle,
    this.language,
    this.watermark = Watermark.full,
    this.subtitled = false,
    this.subtitleScale = 1,
    this.spans = const [],
    this.seconds = 0,
    this.moon,
    this.parts = const {
      FramePart.background,
      FramePart.circle,
      FramePart.subtitle,
    },
  });

  final ColorScheme colors;
  final bool subtitled;

  /// How large [subtitle] is, as a share of the default.
  final double subtitleScale;

  /// The layers drawn, on a transparent canvas when the background is not
  /// one of them.
  final Set<FramePart> parts;

  /// When subtitles show, from [penSpans], so the app's mark can write
  /// around the circle while they do.
  final List<Span> spans;

  /// The moment this frame shows, in seconds from the start.
  final double seconds;

  /// How far the moon disc dips, as [moonAt] gives it for [seconds] when
  /// not given.
  final double? moon;

  /// Anything but [Watermark.none] puts the app's mark in the circle, and
  /// [Watermark.full] adds its name and address at the top.
  final Watermark watermark;
  final double level;
  final String? subtitle;
  final Language? language;

  @override
  void paint(Canvas canvas, Size size) {
    final subtitle = this.subtitle;
    final scale = size.shortestSide / videoFrameSize;
    canvas.save();
    canvas.scale(scale);
    const side = videoFrameSize;
    if (parts.contains(FramePart.background)) {
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, side, side),
        Paint()..color = colors.surfaceContainer,
      );
      if (watermark == Watermark.full) _brand(canvas);
    }
    if (parts.contains(FramePart.circle)) _circle(canvas);
    canvas.restore();
    final hasSubtitle = subtitle != null && subtitle.trim().isNotEmpty;
    if (hasSubtitle && parts.contains(FramePart.subtitle)) {
      paintSubtitle(
        canvas,
        size,
        text: subtitle.trim(),
        language: language,
        scale: subtitleScale,
      );
    }
  }

  /// The circle that grows with [level], with the app's mark or a sound
  /// icon in it.
  void _circle(Canvas canvas) {
    const side = videoFrameSize;
    const center = Offset(side / 2, side / 2);
    final pulse = level.clamp(0.0, 1.0);
    const base = 80.0;
    for (var ring = 3; ring >= 1; ring--) {
      canvas.drawCircle(
        center,
        base + ring * (12 + 26 * pulse),
        Paint()
          ..color = colors.primary.withValues(alpha: 0.07 + 0.05 * (3 - ring)),
      );
    }
    final core = base + 8 * pulse;
    canvas.drawCircle(center, core, Paint()..color = colors.primary);
    if (watermark == Watermark.none) {
      _icon(canvas, center);
    } else {
      final box = Rect.fromCircle(center: center, radius: core);
      paintRecordStrokes(canvas, box, colors.onPrimary, spans, seconds);
      paintThothMark(
        canvas,
        box,
        colors.onPrimary,
        pen: penAt(spans, seconds),
        moon: moon ?? moonAt(spans, seconds),
      );
    }
  }

  void _icon(Canvas canvas, Offset center) {
    final icon = Symbols.graphic_eq;
    final painter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: 84,
          color: colors.onPrimary,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      center - Offset(painter.width / 2, painter.height / 2),
    );
  }

  /// The app's name and address, centred at the top.
  void _brand(Canvas canvas) {
    final key = (colors.onSurface, colors.onSurfaceVariant, subtitled);
    var picture = _brandPictures[key];
    if (picture == null) {
      final recorder = ui.PictureRecorder();
      _drawBrand(Canvas(recorder));
      picture = _brandPictures[key] = recorder.endRecording();
    }
    canvas.drawPicture(picture);
  }

  void _drawBrand(Canvas canvas) {
    final name = _layout(
      'Thoth',
      brandNameStyle(colors.onSurface, _brandName),
      1,
      TextDirection.ltr,
    );
    final address = _layout(
      'remls.io/Thoth',
      brandAddressStyle(
        colors.onSurfaceVariant,
        _brandName * brandAddressScale,
      ),
      1,
      TextDirection.ltr,
    );
    var top = 44.0;
    if (subtitled) {
      final credit = _layout(
        'Subtitled with',
        brandCreditStyle(colors, _brandName * brandCreditScale),
        1,
        TextDirection.ltr,
      );
      credit.paint(canvas, Offset((videoFrameSize - credit.width) / 2, top));
      top += credit.height + _brandName * brandCreditGapScale;
    }
    name.paint(canvas, Offset((videoFrameSize - name.width) / 2, top));
    address.paint(
      canvas,
      Offset((videoFrameSize - address.width) / 2, top + name.height),
    );
  }

  TextPainter _layout(
    String text,
    TextStyle style,
    int? maxLines,
    TextDirection direction,
  ) => TextPainter(
    text: TextSpan(text: text, style: appFont.merge(style)),
    textAlign: TextAlign.center,
    textDirection: direction,
    maxLines: maxLines,
    ellipsis: '…',
  )..layout(maxWidth: videoFrameSize - 96);

  @override
  bool shouldRepaint(AudioFramePainter old) =>
      old.colors != colors ||
      old.watermark != watermark ||
      old.spans != spans ||
      old.seconds != seconds ||
      old.moon != moon ||
      old.level != level ||
      old.parts != parts ||
      old.subtitleScale != subtitleScale ||
      old.subtitled != subtitled ||
      old.subtitle != subtitle ||
      old.language != language;
}

/// The app's name and address drawn in each pair of text colors.
final _brandPictures = <(Color, Color, bool), ui.Picture>{};

/// The size of the app's name at the top of an audio video's frame.
const _brandName = 46.0;
