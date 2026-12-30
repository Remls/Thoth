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
/// Each goes to the highest place, from [top] to [bottom], that is clear of the
/// text in the picture, of [taken] and of the other translations at that time.
/// When no place is clear, it goes where it covers least. A translation that would be
/// one too many at its time is left out.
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
      ...taken,
      for (final other in texts)
        if (other.box case final box? when _showTogether(text, other))
          Rect.fromLTWH(
            box.left * size.width,
            box.top * size.height,
            box.width * size.width,
            box.height * size.height,
          ),
    ];
    final translations = [for (final (_, rect) in others) rect];
    final lowest = max(highest, size.height - bottom - gap - band.height);
    final tops = [
      highest,
      for (final rect in inPicture.followedBy(translations)) rect.bottom + gap,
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
      final covered =
          _covered(rect, inPicture) +
          _covered(rect, translations) * _translationWeight;
      if (covered >= least) continue;
      least = covered;
      best = rect;
      if (covered == 0) break;
    }
    placed.add((text, best!));
  }
  return {for (final (text, rect) in placed) text.id: rect};
}

/// How much worse it is to cover a translation than text in the picture.
const _translationWeight = 10;

bool _showTogether(ScreenText a, ScreenText b) =>
    a.start < b.end && b.start < a.end;

/// How much of [rect] is over [others].
double _covered(Rect rect, List<Rect> others) {
  var area = 0.0;
  for (final other in others) {
    final shared = rect.intersect(other);
    if (shared.width > 0 && shared.height > 0) {
      area += shared.width * shared.height;
    }
  }
  return area;
}
