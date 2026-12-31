import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/languages/languages.dart';
import 'package:thoth/on_screen_text/placed_translations.dart';
import 'package:thoth/on_screen_text/screen_text.dart';
import 'package:thoth/on_screen_text/text_placement.dart';

const _size = Size(400, 200);
const _band = Size(200, 20);

ScreenText _text(String id, double start, double end, [ScreenBox? box]) =>
    ScreenText(id: id, start: start, end: end, text: id, box: box);

Map<String, Rect> _place(List<ScreenText> texts, {double bottom = 0}) =>
    placeTranslations(
      texts,
      {for (final text in texts) text.id: _band},
      _size,
      bottom: bottom,
    );

void main() {
  const top = (left: 0.2, top: 0.0, width: 0.6, height: 0.2);
  const low = (left: 0.2, top: 0.8, width: 0.6, height: 0.2);
  const corner = (left: 0.0, top: 0.0, width: 0.2, height: 0.2);

  test('goes to the top when the text is elsewhere', () {
    expect(_place([_text('a', 0, 5, low)])['a']!.topLeft, const Offset(100, 4));
    expect(_place([_text('a', 0, 5, corner)])['a']!.top, 4);
    expect(_place([_text('a', 0, 5)])['a']!.top, 4);
  });

  test('goes below text at the top, also that of another', () {
    expect(_place([_text('a', 0, 5, top)])['a']!.top, 44);
    final places = _place([_text('a', 0, 5, low), _text('b', 4, 9, top)]);
    expect(places['a']!.top, 44);
    expect(places['b']!.top, 68);
    expect(_place([_text('a', 0, 4, low), _text('b', 4, 9, top)])['a']!.top, 4);
  });

  test('a translation shows for as long as it takes to read', () {
    double shownFor(String translation, {double end = 60, double from = 0}) {
      final text = ScreenText(
        id: 'a',
        start: 1,
        end: end,
        text: 'a',
        translations: {'en': translation},
      );
      final start = from > 1 ? from : 1.0;
      var at = start;
      while (translationShows(text, 'en', at, from: from)) {
        at += 0.5;
      }
      return at - start;
    }

    expect(shownFor('Exit'), 4);
    expect(shownFor('a' * 48), 6);
    expect(shownFor('a' * 500), 10);
    expect(shownFor('Exit', end: 3), 2);
    expect(shownFor('Exit', from: 30), 4);
    expect(shownFor('Exit', from: 58), 2);
  });

  test('a translation has more lines when its text is high', () {
    final language = LanguageList(Directory.systemTemp).resolve('en');
    double heightOf(double share, int words) {
      final text = ScreenText(
        id: 'a',
        start: 0,
        end: 5,
        text: 'a',
        box: (left: 0.2, top: 0.3, width: 0.6, height: share),
        translations: {'en': List.filled(words, 'word').join(' ')},
      );
      return PlacedTranslations(
        [text],
        language,
        _size,
        translationStyle(language, 10),
      ).places['a']!.height;
    }

    final two = heightOf(0.1, 200);
    expect(two, closeTo(2 * 13.5 + 2, 1));
    expect(heightOf(0.3, 200), closeTo(6 * 13.5 + 2, 4));
    expect(heightOf(0.3, 1), lessThan(two));
  });

  test('translations are smaller than subtitles', () {
    expect(translationFontSize(30), closeTo(24, 0.001));
  });

  test('text that shows briefly does not push a lasting one down', () {
    const upper = (left: 0.2, top: 0.0, width: 0.6, height: 0.5);
    expect(
      _place([_text('a', 0, 100, corner), _text('b', 40, 45, upper)])['a']!.top,
      4,
    );
    expect(
      _place([_text('a', 0, 100, corner), _text('b', 40, 99, upper)])['a']!.top,
      104,
    );
  });

  test('covers as little as it can when the picture is full of text', () {
    const most = (left: 0.0, top: 0.0, width: 1.0, height: 0.95);
    expect(_place([_text('a', 0, 5, most)])['a']!.bottom, 196);
    const much = (left: 0.0, top: 0.0, width: 1.0, height: 0.7);
    expect(_place([_text('a', 0, 5, much)], bottom: 40)['a']!.bottom, 156);
  });

  test('shows at most three at once', () {
    final places = _place([
      for (final (i, id) in ['a', 'b', 'c', 'd'].indexed)
        _text(id, i.toDouble(), 10),
      _text('e', 10, 12),
    ]);
    expect(places.keys, ['a', 'b', 'c', 'e']);
    expect(places['e']!.top, 4);
  });
}
