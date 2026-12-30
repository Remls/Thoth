import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../languages/font_runs.dart';
import '../languages/languages.dart';
import '../session.dart';
import '../subtitles/subtitle_painter.dart';
import '../ui/theme.dart';
import 'screen_text.dart';
import 'text_placement.dart';

const _textColor = Color(0xFFFFE082);
const _mostLines = 2;
const _padding = EdgeInsets.symmetric(horizontal: 8, vertical: 2);

/// The translations into [lang] of the text shown in the open video now, over
/// a picture that fills this. Each has at most two lines. Text that reads the
/// same in [lang] is left out.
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

  static bool _isShown(ScreenText text, String? translation) =>
      translation != null &&
      translation.toLowerCase() != text.text.toLowerCase();

  static TextDirection _direction(String text, Language language) =>
      lineIsRtl(text, rtl: language.rtl) ? .rtl : .ltr;

  static InlineSpan _span(String text, Language language, TextStyle style) =>
      runSpan(text, 0, latinRunsIn(text, language), style: style);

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
    return _places = placeTranslations(
      texts,
      {
        for (final text in texts)
          if (text.translations[language.code] case final translation?
              when _isShown(text, translation))
            text.id: _measure(translation, size, language, style),
      },
      size,
      top: widget.top,
      bottom: size.height * widget.bottom,
    );
  }

  /// The size of [text]'s band in a picture of [size].
  static Size _measure(
    String text,
    Size size,
    Language language,
    TextStyle style,
  ) {
    final span = _span(text, language, style);
    final scaler = TextScaler.linear(language.textScale);
    final direction = _direction(text, language);
    final most = max(
      0.0,
      min(
        size.width * 0.92 - _padding.horizontal,
        scaler.scale(style.fontSize!) * 26,
      ),
    );
    final painter = TextPainter(
      text: span,
      textAlign: .center,
      textDirection: direction,
      textScaler: scaler,
      maxLines: _mostLines,
      ellipsis: '…',
    )..layout(maxWidth: most);
    if (!painter.didExceedMaxLines) {
      painter.layout(
        maxWidth: balancedWidth(
          span,
          most,
          textScaler: scaler,
          textDirection: direction,
        ),
      );
    }
    final band = _padding.inflateSize(
      Size(painter.width.ceilToDouble(), painter.height.ceilToDouble()),
    );
    painter.dispose();
    return band;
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
            session.shownTexts,
          ]),
          builder: (context, _) {
            if (!session.settings.screenTranslations) {
              return const SizedBox.shrink();
            }
            final size = constraints.biggest;
            final language = session.languages.resolve(widget.lang);
            final style = Theme.of(context).textTheme.titleMedium!
                .merge(fontOf(language))
                .copyWith(
                  color: _textColor,
                  fontSize: (size.shortestSide * 0.045).clamp(12, 30),
                  fontWeight: .w500,
                  height: 1.35,
                );
            final places = _place(size, language, style);
            final now = [
              for (final text in session.screenTexts)
                if (session.shownTexts.value.contains(text.id))
                  if (places[text.id] case final place?)
                    (text.id, text.translations[language.code]!, place),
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
                  for (final (id, text, place) in now)
                    Positioned.fromRect(
                      key: ValueKey(id),
                      rect: place,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Padding(
                          padding: _padding,
                          child: Text.rich(
                            _span(text, language, style),
                            maxLines: _mostLines,
                            overflow: .ellipsis,
                            textAlign: .center,
                            textDirection: _direction(text, language),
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
