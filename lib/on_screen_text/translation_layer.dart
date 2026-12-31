import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../languages/languages.dart';
import '../session.dart';
import 'placed_translations.dart';

/// The translations into [lang] of the text shown in the open video now, over
/// a picture that fills this. Text that reads the same in [lang] is left out.
class TranslationLayer extends StatefulWidget {
  const TranslationLayer({
    super.key,
    required this.session,
    required this.lang,
    this.top = 0,
    this.bottom = 0,
    this.coveredTop = 0,
  });

  final Session session;
  final String lang;

  /// The space along the top that is never used, in logical pixels.
  final double top;

  /// The space along the bottom that is left free where possible, as a share of
  /// the height.
  final double bottom;

  /// How far down controls cover the picture now. Translations under them move
  /// down.
  final double coveredTop;

  @override
  State<TranslationLayer> createState() => _TranslationLayerState();
}

class _TranslationLayerState extends State<TranslationLayer> {
  Object? _placedFor;
  Map<String, Rect> _places = const {};

  /// Where each translation goes in a picture of [size].
  Map<String, Rect> _place(Size size, Language language, TextStyle style) {
    final texts = widget.session.screenTexts;
    final key = (
      texts,
      language.code,
      language.textScale,
      size,
      style,
      widget.top,
      widget.bottom,
    );
    if (key == _placedFor) return _places;
    _placedFor = key;
    return _places = PlacedTranslations(
      texts,
      language,
      size,
      style,
      top: widget.top,
      bottom: size.height * widget.bottom,
    ).places;
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) => ListenableBuilder(
          listenable: Listenable.merge([
            session,
            session.settings,
            session.seconds,
          ]),
          builder: (context, _) {
            if (!session.settings.screenTranslations) {
              return const SizedBox.shrink();
            }
            final size = constraints.biggest;
            final language = session.languages.resolve(widget.lang);
            final fontSize = translationFontSize(
              (size.shortestSide * 0.045).clamp(14, 30),
            );
            final style = translationStyle(
              language,
              fontSize,
              base: Theme.of(context).textTheme.titleMedium!,
            );
            final places = _place(size, language, style);
            final now = [
              for (final text in session.screenTexts)
                if (translationShows(
                  text,
                  language.code,
                  session.seconds.value,
                  from: session.landedAt,
                ))
                  if (places[text.id] case final place?)
                    (text, text.translations[language.code]!, place),
            ];
            final highest = now.fold(
              double.infinity,
              (y, shown) => min(y, shown.$3.top),
            );
            final lowered = now.isEmpty
                ? 0.0
                : max(0.0, widget.coveredTop - highest);
            return AnimatedSlide(
              duration: const Duration(milliseconds: 200),
              offset: Offset(0, size.height <= 0 ? 0 : lowered / size.height),
              child: Stack(
                clipBehavior: .none,
                children: [
                  for (final (of, text, place) in now)
                    Positioned.fromRect(
                      key: ValueKey(of.id),
                      rect: place,
                      child: DecoratedBox(
                        decoration: translationBand(fontSize),
                        child: Padding(
                          padding: translationPadding(fontSize),
                          child: Text.rich(
                            translationSpan(text, language, style),
                            maxLines: mostTranslationLines(
                              of,
                              language,
                              size.height,
                              style,
                            ),
                            overflow: .ellipsis,
                            textAlign: .center,
                            textDirection: translationDirection(text, language),
                            textScaler: TextScaler.linear(language.textScale),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
