import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../languages/font_runs.dart';
import '../languages/languages.dart';
import '../subtitles/subtitle_painter.dart';
import '../ui/theme.dart';
import 'screen_text.dart';
import 'text_placement.dart';

/// The lines that a translation can always have.
const _leastLines = 2;

/// The most height that a longer translation takes, as a share of that of the
/// text itself.
const _mostHeight = 1.5;

/// The most lines that the translation of [text] into [language] has over a
/// picture [height] pixels high.
int mostTranslationLines(
  ScreenText text,
  Language language,
  double height,
  TextStyle style,
) {
  final line = TextScaler.linear(language.textScale).scale(style.fontSize!);
  final room = (text.box?.height ?? 0) * height * _mostHeight;
  return max(_leastLines, room ~/ (line * style.height!));
}

/// How long a translation shows at least and at most, in seconds, while its
/// text does.
const _leastShown = 4.0;
const _mostShown = 10.0;

/// The time to notice a translation, in seconds.
const _toNotice = 2.0;

/// How many letters are read in a second.
const _lettersRead = 12;

/// Whether the translation of [text] into [lang] shows at [seconds]: from the
/// start of the text, or from second [from] in the middle of it, for as long as
/// it takes to read, and never past the end of the text.
bool translationShows(
  ScreenText text,
  String lang,
  double seconds, {
  double from = 0,
}) {
  final letters = text.translations[lang]?.length ?? 0;
  final shown = (_toNotice + letters / _lettersRead).clamp(
    _leastShown,
    _mostShown,
  );
  final end = min(text.end, max(text.start, from) + shown);
  return text.start <= seconds && seconds < end;
}

/// The size of a translation, as a share of that of subtitles.
const _ofSubtitles = 0.8;

/// The longest line of a translation, in font sizes.
const _longestLine = 32;

/// The font size of translations over a picture where that of subtitles is
/// [subtitles].
double translationFontSize(double subtitles) => subtitles * _ofSubtitles;

/// The look of a translation in [language], over [base].
TextStyle translationStyle(
  Language language,
  double fontSize, {
  TextStyle base = const TextStyle(),
}) => base
    .merge(fontOf(language))
    .copyWith(
      color: const Color(0xFFFFE082),
      fontSize: fontSize,
      fontWeight: .w500,
      height: 1.35,
    );

EdgeInsets translationPadding(double fontSize) =>
    .symmetric(horizontal: fontSize * 0.4, vertical: fontSize * 0.1);

BoxDecoration translationBand(double fontSize) => BoxDecoration(
  color: Colors.black.withValues(alpha: 0.75),
  borderRadius: .circular(fontSize * 0.2),
);

InlineSpan translationSpan(String text, Language language, TextStyle style) =>
    runSpan(text, 0, latinRunsIn(text, language), style: style);

TextDirection translationDirection(String text, Language language) =>
    lineIsRtl(text, rtl: language.rtl) ? .rtl : .ltr;

/// The translations of [texts] into [language], laid out over a picture of
/// [size]. Text that reads the same in [language] is left out.
class PlacedTranslations {
  PlacedTranslations(
    this.texts,
    this.language,
    this.size,
    this.style, {
    double top = 0,
    double bottom = 0,
    List<Rect> taken = const [],
  }) {
    places = placeTranslations(
      texts,
      {
        for (final text in texts)
          if (translatedText(text, language.code) case final translation?)
            text.id: _measure(text, translation),
      },
      size,
      top: top,
      bottom: bottom,
      taken: taken,
    );
  }

  final List<ScreenText> texts;
  final Language language;
  final Size size;
  final TextStyle style;

  /// By the ids of [texts].
  late final Map<String, Rect> places;

  double get _fontSize => style.fontSize!;

  /// The translations shown at [seconds].
  List<ScreenText> at(double seconds) => [
    for (final text in texts)
      if (translationShows(text, language.code, seconds) &&
          places.containsKey(text.id))
        text,
  ];

  void paint(Canvas canvas, List<ScreenText> shown) {
    final padding = translationPadding(_fontSize);
    for (final text in shown) {
      final place = places[text.id]!;
      canvas.drawRRect(
        translationBand(_fontSize).borderRadius!.resolve(null).toRRect(place),
        Paint()..color = translationBand(_fontSize).color!,
      );
      final painter = _painter(text, text.translations[language.code]!)
        ..layout(
          minWidth: place.width - padding.horizontal,
          maxWidth: place.width - padding.horizontal,
        )
        ..paint(canvas, padding.topLeft + place.topLeft);
      painter.dispose();
    }
  }

  TextPainter _painter(ScreenText of, String text) => TextPainter(
    text: translationSpan(text, language, style),
    textAlign: .center,
    textDirection: translationDirection(text, language),
    textScaler: .linear(language.textScale),
    maxLines: mostTranslationLines(of, language, size.height, style),
    ellipsis: '…',
  );

  /// The size of the band with [text], the translation of [of].
  Size _measure(ScreenText of, String text) {
    final padding = translationPadding(_fontSize);
    final scaler = TextScaler.linear(language.textScale);
    final most = max(
      0.0,
      min(
        size.width * 0.92 - padding.horizontal,
        scaler.scale(_fontSize) * _longestLine,
      ),
    );
    final painter = _painter(of, text)..layout(maxWidth: most);
    if (!painter.didExceedMaxLines) {
      painter.layout(
        maxWidth: balancedWidth(
          painter.text!,
          most,
          textScaler: scaler,
          textDirection: painter.textDirection!,
        ),
      );
    }
    final band = padding.inflateSize(
      Size(painter.width.ceilToDouble(), painter.height.ceilToDouble()),
    );
    painter.dispose();
    return band;
  }
}

/// [text] in [lang], or null when it has no translation or reads the same.
String? translatedText(ScreenText text, String lang) {
  final translation = text.translations[lang];
  return translation?.toLowerCase() == text.text.toLowerCase()
      ? null
      : translation;
}
