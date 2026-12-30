import 'package:material_ui/material_ui.dart';

import '../languages/languages.dart';
import '../on_screen_text/placed_translations.dart';
import '../on_screen_text/screen_text.dart';
import 'branding.dart';

/// The share of a picture's height left to subtitles of the default size.
const _subtitleShare = 0.2;

/// The translated on-screen text of a shared video.
class ExportedTexts {
  ExportedTexts(
    this.texts,
    this.language, {
    this.scale = 1,
    this.subtitled = false,
    this.logo = false,
  });

  final List<ScreenText> texts;
  final Language language;

  /// Of the default text size.
  final double scale;

  /// Whether the video has subtitles too.
  final bool subtitled;

  /// Whether the corner logo shows.
  final bool logo;

  PlacedTranslations? _placed;

  /// When the first one starts, in seconds, or null without any.
  double? get firstShown => texts
      .where((text) => translatedText(text, language.code) != null)
      .firstOrNull
      ?.start;

  /// The texts laid out over a picture of [size].
  PlacedTranslations placedIn(Size size) {
    if (_placed case final placed? when placed.size == size) return placed;
    final corner = cornerLogoSize(size.width, size.height);
    return _placed = PlacedTranslations(
      texts,
      language,
      size,
      translationStyle(
        language,
        translationFontSize(size.shortestSide * 0.045 * scale),
      ),
      bottom: subtitled ? size.height * _subtitleShare * scale : 0,
      taken: [
        if (logo)
          Rect.fromLTWH(corner.margin, corner.margin, corner.size, corner.size),
      ],
    );
  }
}

/// Draws the [texts] shown at [seconds].
class ExportedTextsPainter extends CustomPainter {
  ExportedTextsPainter(this.texts, this.seconds);

  final ExportedTexts texts;
  final double seconds;

  @override
  void paint(Canvas canvas, Size size) {
    final placed = texts.placedIn(size);
    placed.paint(canvas, placed.at(seconds));
  }

  @override
  bool shouldRepaint(ExportedTextsPainter old) =>
      old.texts != texts || old.seconds != seconds;
}
