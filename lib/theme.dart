import 'package:material_ui/material_ui.dart';

import 'languages.dart';

/// The app's font, for text in no particular language.
const appFontFamily = 'Noto Sans';

/// The fonts for the characters a text's font lacks: the app's font, then
/// the fonts of the user's languages in list order. Set from the language
/// list.
List<String> fallbackFonts = fontsOf(defaultLanguages);

/// The fallbacks for a list of [languages]: the app's font, then each
/// language's font in order, each once.
List<String> fontsOf(Iterable<Language> languages) => {
  appFontFamily,
  for (final l in languages)
    if (l.font.isNotEmpty) l.font,
}.toList();

/// The app's font with [fallbackFonts].
TextStyle get appFont =>
    TextStyle(fontFamily: appFontFamily, fontFamilyFallback: fallbackFonts);

/// [language]'s font, with [fallbackFonts]. The app's font when [language]
/// is null or has none.
TextStyle fontOf(Language? language) => TextStyle(
  fontFamily: language == null || language.font.isEmpty
      ? appFontFamily
      : language.font,
  fontFamilyFallback: fallbackFonts,
);

/// The app's theme for [scheme].
ThemeData appTheme(ColorScheme scheme) {
  return ThemeData(
    colorScheme: scheme,
    fontFamily: appFontFamily,
    fontFamilyFallback: fallbackFonts,
  );
}

/// A dark scheme in the colors of [scheme].
ColorScheme darkVariant(ColorScheme scheme) =>
    .fromSeed(seedColor: scheme.primary, brightness: .dark);

/// The app's color scheme for [brightness].
ColorScheme appColorScheme(Brightness brightness) =>
    .fromSeed(seedColor: Colors.teal, brightness: brightness);

/// Whether this phone offers colors from its wallpaper. Set when the app
/// starts.
bool wallpaperColorsAvailable = true;
