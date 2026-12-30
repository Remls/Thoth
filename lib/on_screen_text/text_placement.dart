import 'dart:math';
import 'dart:ui';

import 'screen_text.dart';

/// How many translations show over the video at once at most.
const _mostAtOnce = 3;

/// The space around a translation, as a share of the picture's shorter side.
const _gap = 0.02;

/// Where the translations of on-screen texts go in a picture of [size], by the
/// ids of [texts]. [bands] has the size of each translation to show.
///
/// Each goes high in the picture, from [top] to [bottom], where it covers little
/// of the text in the picture, of [taken] and of the other translations at that
/// time. Text counts less the shorter it shows with it. A translation that
/// would be one too many at its time is left out.
Map<String, Rect> placeTranslations(
  List<ScreenText> texts,
  Map<String, Size> bands,
  Size size, {
  double top = 0,
  double bottom = 0,
  List<Rect> taken = const [],
}) {
  final gap = size.shortestSide * _gap;
  final highest = top + gap;
  final placed = <(ScreenText, Rect)>[];
  for (final text in texts) {
    final band = bands[text.id];
    if (band == null) continue;
    final others = [
      for (final (other, rect) in placed)
        if (_showTogether(text, other)) (other, rect),
    ];
    final showing = others.where((other) => other.$1.end > text.start);
    if (showing.length >= _mostAtOnce) continue;
    final inPicture = [
      for (final rect in taken) (rect, 1.0),
      for (final other in texts)
        if (other.box case final box? when _showTogether(text, other))
          (
            Rect.fromLTWH(
              box.left * size.width,
              box.top * size.height,
              box.width * size.width,
              box.height * size.height,
            ),
            _sharedTime(text, other),
          ),
    ];
    final lowest = max(highest, size.height - bottom - gap - band.height);
    final tops = [
      highest,
      for (final (rect, _) in inPicture) rect.bottom + gap,
      for (final (_, rect) in others) rect.bottom + gap,
      lowest,
    ].where((y) => y >= highest && y <= lowest).toList()..sort();
    Rect? best;
    var least = double.infinity;
    for (final y in tops) {
      final rect = Rect.fromLTWH(
        (size.width - band.width) / 2,
        y,
        band.width,
        band.height,
      );
      var cost =
          band.width * band.height * (y - highest) / size.height * _lowerWeight;
      if (cost >= least) break;
      for (final (other, time) in inPicture) {
        cost += _covered(rect, other) * time;
      }
      for (final (_, other) in others) {
        cost += _covered(rect, other) * _translationWeight;
      }
      if (cost >= least) continue;
      least = cost;
      best = rect;
    }
    placed.add((text, best!));
  }
  return {for (final (text, rect) in placed) text.id: rect};
}

/// How much worse it is to cover a translation than text in the picture.
const _translationWeight = 10;

/// How bad the bottom of the picture is, next to covering text all the time.
const _lowerWeight = 0.3;

bool _showTogether(ScreenText a, ScreenText b) =>
    a.start < b.end && b.start < a.end;

/// The share of the time [text] shows that [other] shows too.
double _sharedTime(ScreenText text, ScreenText other) =>
    (min(text.end, other.end) - max(text.start, other.start)) /
    (text.end - text.start);

/// How much of [rect] is over [other].
double _covered(Rect rect, Rect other) {
  final shared = rect.intersect(other);
  return shared.width > 0 && shared.height > 0
      ? shared.width * shared.height
      : 0;
}
