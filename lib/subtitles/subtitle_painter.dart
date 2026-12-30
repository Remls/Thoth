import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../languages/font_runs.dart';
import '../languages/languages.dart';
import '../ui/theme.dart';
import 'ruby.dart';
import 'ruby_text.dart';

/// Draws [text] as subtitles near the bottom of a frame of [size] the way
/// the video player shows them: each line on its own dark band, in
/// [language]'s text size and each line's own direction, sized to the
/// frame's height.
void paintSubtitle(
  Canvas canvas,
  Size size, {
  required String text,
  Language? language,
  double scale = 1,
}) {
  final key = (
    text,
    scale,
    size.width,
    size.height,
    language?.rtl ?? false,
    language?.textScale ?? 1.0,
  );
  var picture = _subtitlePictures.remove(key);
  if (picture == null) {
    final recorder = ui.PictureRecorder();
    _drawSubtitle(Canvas(recorder), size, text, language, scale);
    picture = recorder.endRecording();
  }
  _subtitlePictures[key] = picture;
  if (_subtitlePictures.length > 8) {
    _subtitlePictures.remove(_subtitlePictures.keys.first);
  }
  canvas.drawPicture(picture);
}

/// The readings of [text] laid out as [paintSubtitle] draws them in a
/// frame of [size], each with its box relative to its line's top left.
List<List<(String, Rect)>> subtitleReadings(
  String text,
  Size size,
  Language? language,
) {
  final block = _SubtitleBlock(size, text, language);
  final readings = [for (final line in block.lines) line.readingRects];
  block.dispose();
  return readings;
}

/// Subtitles drawn lately, reused while the same line shows from frame to
/// frame, the latest last.
final _subtitlePictures =
    <(String, double, double, double, bool, double), ui.Picture>{};

/// How far up from the bottom of a frame of [size] the subtitles of [text]
/// reach, in [language]'s text size, laid out as [paintSubtitle] draws
/// them.
double subtitleReach(
  String text,
  Size size,
  Language? language, {
  double scale = 1,
}) {
  final block = _SubtitleBlock(size, text, language, scale: scale);
  final reach = block.reach;
  block.dispose();
  return reach;
}

/// [text] laid out as subtitles at the bottom of a frame of [size]: one
/// dark box a line, in [language]'s text size and each line's direction,
/// sized from the frame's shorter side.
class _SubtitleBlock {
  _SubtitleBlock(Size size, String text, this.language, {double scale = 1})
    : fontSize = size.shortestSide * 0.045 * scale,
      margin = size.shortestSide / 30,
      width = size.width,
      height = size.height {
    final scaler = TextScaler.linear(language?.textScale ?? 1);
    final style = TextStyle(
      color: Colors.white,
      fontSize: fontSize,
      fontWeight: FontWeight.w500,
      height: 1.35,
    ).merge(fontOf(language));
    final maxWidth = math.min(
      size.width - 2 * margin - fontSize * 0.6,
      scaler.scale(fontSize) * 26,
    );
    lines = [
      for (final line in text.split('\n'))
        if (line.trim().isNotEmpty) _SubtitleLine(line.trim(), style, scaler),
    ];
    for (final line in lines) {
      line.layout(maxWidth, language: language);
    }
  }

  final Language? language;
  final double fontSize;
  final double margin;
  final double width;
  final double height;
  late final List<_SubtitleLine> lines;

  double get _padX => fontSize * 0.27;
  double get _padY => fontSize * 0.07;
  double get _gap => fontSize * 0.13;

  /// How far up from the bottom of the frame the boxes reach.
  double get reach =>
      margin +
      lines.fold(0.0, (sum, l) => sum + l.painter.height + 2 * _padY + _gap);

  void paint(Canvas canvas) {
    var top = height - reach;
    final band = Paint()..color = Colors.black.withValues(alpha: 0.75);
    for (final line in lines) {
      final painter = line.painter;
      top += _gap;
      final box = Rect.fromLTWH(
        (width - painter.width) / 2 - _padX,
        top,
        painter.width + 2 * _padX,
        painter.height + 2 * _padY,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, Radius.circular(fontSize * 0.13)),
        band,
      );
      line.paint(canvas, Offset(box.left + _padX, box.top + _padY));
      top = box.bottom;
    }
  }

  void dispose() {
    for (final line in lines) {
      line.painter.dispose();
    }
  }
}

void _drawSubtitle(
  Canvas canvas,
  Size size,
  String text,
  Language? language,
  double scale,
) {
  final block = _SubtitleBlock(size, text, language, scale: scale);
  block.paint(canvas);
  block.dispose();
}

/// One subtitle line, with readings above its words when it has them in
/// ruby notation.
class _SubtitleLine {
  _SubtitleLine(String text, this.style, this.scaler)
    : segments = parseRuby(text);

  final List<RubySegment> segments;
  final TextStyle style;
  final TextScaler scaler;
  late final TextPainter painter;

  bool get _ruby => segments.any((s) => s.reading != null);

  /// Where each of [segments] sits in the laid out text, as the start and
  /// end of its base.
  final List<(int, int)> _ranges = [];

  void layout(double maxWidth, {required Language? language}) {
    final plain = segments.map((s) => s.base).join();
    final runs = latinRunsIn(plain, language);
    final direction = lineIsRtl(plain, rtl: language?.rtl ?? false)
        ? TextDirection.rtl
        : TextDirection.ltr;
    final baseStyle = _ruby ? style.copyWith(height: rubyLineHeight) : style;
    _ranges.clear();
    final children = <InlineSpan>[];
    final gaps = <PlaceholderDimensions>[];
    var at = 0;
    var plainAt = 0;
    for (final segment in segments) {
      final gap = _gap(segment, baseStyle);
      void addGap() {
        children.add(
          const WidgetSpan(
            child: SizedBox.shrink(),
            alignment: .baseline,
            baseline: .alphabetic,
          ),
        );
        gaps.add(
          PlaceholderDimensions(
            size: Size(gap, 0),
            alignment: .baseline,
            baseline: .alphabetic,
            baselineOffset: 0,
          ),
        );
        at++;
      }

      if (gap > 0) addGap();
      children.add(runSpan(segment.base, plainAt, runs));
      _ranges.add((at, at + segment.base.length));
      at += segment.base.length;
      plainAt += segment.base.length;
      if (gap > 0) addGap();
    }
    final span = TextSpan(style: baseStyle, children: children);
    painter =
        TextPainter(
            text: span,
            textAlign: TextAlign.center,
            textDirection: direction,
            textScaler: scaler,
          )
          ..setPlaceholderDimensions(gaps)
          ..layout(
            maxWidth: balancedWidth(
              span,
              maxWidth,
              textScaler: scaler,
              textDirection: direction,
              placeholders: gaps,
            ),
          );
  }

  /// The room to leave on each side of [segment]'s base so that its
  /// reading fits over it.
  double _gap(RubySegment segment, TextStyle baseStyle) {
    final reading = segment.reading;
    if (reading == null) return 0;
    final base = TextPainter(
      text: TextSpan(text: segment.base, style: baseStyle),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final above = _reading(reading);
    final gap = math.max(0.0, (above.width - base.width) / 2);
    base.dispose();
    above.dispose();
    return gap;
  }

  /// [reading] laid out in the size readings are drawn in.
  TextPainter _reading(String reading) => TextPainter(
    text: TextSpan(
      text: reading,
      style: style.copyWith(
        fontSize: scaler.scale(style.fontSize!) * 0.5,
        height: 1,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  void paint(Canvas canvas, Offset offset) {
    painter.paint(canvas, offset);
    if (_ruby) _paintReadings(canvas, offset);
  }

  /// The readings and the boxes they are drawn in, relative to the line's
  /// top left.
  List<(String, Rect)> get readingRects {
    final fontSize = scaler.scale(style.fontSize!);
    final lines = painter.computeLineMetrics();
    final rects = <(String, Rect)>[];
    for (final (k, segment) in segments.indexed) {
      final reading = segment.reading;
      if (reading == null) continue;
      final (start, end) = _ranges[k];
      final boxes = painter.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );
      if (boxes.isEmpty) continue;
      final first = boxes.first.toRect();
      final word = boxes
          .map((b) => b.toRect())
          .where((r) => (r.center.dy - first.center.dy).abs() < 1)
          .reduce((a, b) => a.expandToInclude(b));
      final baseline = lines
          .firstWhere(
            (l) => word.center.dy < l.baseline + l.descent,
            orElse: () => lines.last,
          )
          .baseline;
      final text = _reading(reading);
      rects.add((
        reading,
        Offset(
              word.center.dx - text.width / 2,
              baseline - fontSize * 0.92 - text.height,
            ) &
            text.size,
      ));
      text.dispose();
    }
    return rects;
  }

  void _paintReadings(Canvas canvas, Offset offset) {
    for (final (reading, rect) in readingRects) {
      final text = _reading(reading);
      text.paint(canvas, offset + rect.topLeft);
      text.dispose();
    }
  }
}

/// Subtitles drawn over a frame, for laying over a video.
class SubtitlePainter extends CustomPainter {
  const SubtitlePainter({required this.text, this.language, this.scale = 1});

  final String? text;
  final Language? language;

  /// How large the subtitles are, as a share of the default.
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final text = this.text?.trim();
    if (text == null || text.isEmpty) return;
    paintSubtitle(canvas, size, text: text, language: language, scale: scale);
  }

  @override
  bool shouldRepaint(SubtitlePainter old) =>
      old.text != text || old.language != language || old.scale != scale;
}

/// The narrowest width up to [maxWidth] that lays [span] out in as few
/// lines as [maxWidth] does, so that its lines come out about even.
/// [placeholders] are the sizes of its widgets, in order.
double balancedWidth(
  InlineSpan span,
  double maxWidth, {
  required TextScaler textScaler,
  required TextDirection textDirection,
  List<PlaceholderDimensions> placeholders = const [],
}) {
  final painter = TextPainter(
    text: span,
    textDirection: textDirection,
    textScaler: textScaler,
  )..setPlaceholderDimensions(placeholders);
  int lines(double width) {
    painter.layout(maxWidth: width);
    return painter.computeLineMetrics().length;
  }

  final target = lines(maxWidth);
  var width = maxWidth;
  if (target > 1) {
    var low = 0.0;
    while (width - low > 1) {
      final middle = (low + width) / 2;
      if (lines(middle) > target) {
        low = middle;
      } else {
        width = middle;
      }
    }
  }
  painter.dispose();
  return width.ceilToDouble();
}
