import 'package:material_ui/material_ui.dart';

import '../languages/languages.dart';

/// The app's font, for text in no particular language.
const appFontFamily = 'Noto Sans';

/// The fonts for characters a text's font lacks: the app's font, then those of
/// the user's languages in list order.
List<String> fallbackFonts = fontsOf(defaultLanguages);

List<String> fontsOf(Iterable<Language> languages) =>
    {appFontFamily, for (final l in languages) l.font}.toList();

/// The app's font with [fallbackFonts].
TextStyle get appFont =>
    TextStyle(fontFamily: appFontFamily, fontFamilyFallback: fallbackFonts);

/// [language]'s font, or the app's when it is null, with [fallbackFonts].
TextStyle fontOf(Language? language) => TextStyle(
  fontFamily: language?.font ?? appFontFamily,
  fontFamilyFallback: fallbackFonts,
);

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

ColorScheme appColorScheme(Brightness brightness) =>
    .fromSeed(seedColor: Colors.teal, brightness: brightness);

/// Whether this phone offers colors from its wallpaper.
bool wallpaperColorsAvailable = true;
