import 'dart:math';

import 'rgb_picture.dart';
import 'screen_text.dart';
import 'text_block.dart';
import 'text_line.dart';
import 'text_look.dart';

/// Text that stays on screen from the still at [first] to the one at [last].
class TextTrack {
  const TextTrack({
    required this.first,
    required this.last,
    required this.block,
    required this.moments,
  });

  final int first;
  final int last;

  /// Where the text is in the stills at [moments].
  final TextBlock block;

  /// The stills that show the text best, the best one first. There are more
  /// than one when each shows a part that is covered in the others.
  final List<int> moments;

  /// Whether [other] is in this text's box for as long as it shows.
  bool _shows(TextTrack other) =>
      first <= other.first && last >= other.last && block.contains(other.block);
}

/// Follows text through the stills of a video.
class TextTracker {
  TextTracker({required this.every});

  /// The model looks at one still out of this many.
  final int every;

  final _live = <_Live>[];
  final _done = <_Live>[];

  /// What the model found in each still it looked at.
  final _looks = <(int, List<TextLine>)>[];

  /// The stills since the last one the model looked at, oldest first.
  final _recent = <GrayPicture>[];
  var _index = -1;

  /// Whether the model looks at the next still.
  bool get isDue => (_index + 1) % every == 0;

  /// Takes the next still, with its [blocks] when [isDue]. [still] may change
  /// after the call.
  void add(RgbPicture still, List<TextBlock> blocks) {
    final picture = still.gray;
    final due = isDue;
    _index++;
    (double, double)? shift;
    for (final text in _live) {
      shift = text.follow(picture, _index, shift) ?? shift;
    }
    if (due) {
      _looks.add((_index, [for (final block in blocks) ...block.lines]));
      _match(picture, blocks);
      _recent.clear();
    }
    _live.removeWhere((text) {
      if (!text.isReplaced &&
          !text.endedBefore(_index, every) &&
          _index - text.last <= every) {
        return false;
      }
      _done.add(text);
      return true;
    });
    _recent.add(picture);
  }

  void _match(GrayPicture picture, List<TextBlock> blocks) {
    final free = [...blocks.where((block) => block.isReadable)];
    for (final text in _live) {
      final here = text.last == _index;
      TextBlock? best;
      var likeness = here ? -1.0 : text._least;
      for (final block in free) {
        if (here ? !block.overlaps(text.block) : !text.canBe(block)) continue;
        if (here && !block.isShapedLike(text.block)) {
          text.findPart(picture, block, _index);
          continue;
        }
        final value = text.likenessAt(picture, block);
        if (value > likeness) {
          likeness = value;
          best = block;
        }
      }
      if (best != null) text.find(picture, best, _index);
    }
    free.removeWhere(
      (block) => _live.any(
        (text) =>
            text.last == _index &&
            !text.isReplaced &&
            block.isColoredLike(text.block) &&
            block.overlaps(text.block),
      ),
    );
    for (final block in free) {
      final text = _Live(picture, block, _index);
      for (final (back, earlier) in _recent.reversed.indexed) {
        if (!text.wasIn(earlier, _index - back - 1)) break;
      }
      _live.add(text);
    }
  }

  /// The text someone could read, in the order it appears. Without [keepLong],
  /// leaves out what is on screen for most of a long video, such as a logo.
  /// Ends early, with only some of the text, once [isStopped].
  List<TextTrack> finish({
    bool keepLong = false,
    bool Function() isStopped = _never,
  }) {
    _done.addAll(_live);
    _live.clear();
    final stills = _index + 1;
    final longest = !keepLong && stills > _longVideo * every
        ? stills * mostOfVideo
        : stills;
    final kept = [
      for (final text in _done)
        if (text.isKept(every, longest)) text,
    ];
    final tracks = <TextTrack>[];
    for (final parts in _joined(kept, isStopped)) {
      if (isStopped()) break;
      tracks.add(_trackOf(parts));
    }
    return [
      for (final track in tracks)
        if (!tracks.any((other) => other != track && other._shows(track)))
          track,
    ]..sort((a, b) => a.first.compareTo(b.first));
  }

  /// [texts], with those that are parts of one text together.
  static List<List<_Live>> _joined(
    List<_Live> texts,
    bool Function() isStopped,
  ) {
    final left = [...texts];
    final out = <List<_Live>>[];
    while (left.isNotEmpty && !isStopped()) {
      final parts = [left.removeAt(0)];
      for (var i = 0; i < parts.length; i++) {
        left.removeWhere((text) {
          if (!parts[i].continuesIn(text)) return false;
          parts.add(text);
          return true;
        });
      }
      out.add(parts);
    }
    return out;
  }

  TextTrack _trackOf(List<_Live> parts) {
    final first = parts.map((part) => part.first).reduce(min);
    final last = parts.map((part) => part.last).reduce(max);
    final clearest = parts.reduce((a, b) => a.found >= b.found ? a : b);
    if (clearest.hasMoved) {
      return TextTrack(
        first: first,
        last: last,
        block: clearest.best,
        moments: [clearest.bestAt],
      );
    }
    final block = boxAround([for (final part in parts) part.whole]);
    final moments = _momentsOf(block, first, last);
    return TextTrack(
      first: first,
      last: last,
      block: block,
      moments: moments.isEmpty ? [clearest.bestAt] : moments,
    );
  }

  /// The stills from [first] to [last] that together show the most of [block],
  /// away from the ends, where text can be fading.
  List<int> _momentsOf(TextBlock block, int first, int last) {
    final cell = block.lineHeight / 3;
    final columns = (block.width / cell).ceil();
    final rows = (block.height / cell).ceil();
    final dx = cos(block.angle), dy = sin(block.angle);

    Set<int> shown(List<TextLine> lines) => {
      for (var row = 0; row < rows; row++)
        for (var column = 0; column < columns; column++)
          if ((
                (column + 0.5) * cell - block.width / 2,
                (row + 0.5) * cell - block.height / 2,
              )
              case (final along, final across)
              when lines.any(
                (line) => line.holds(
                  block.x + along * dx - across * dy,
                  block.y + along * dy + across * dx,
                ),
              ))
            row * columns + column,
    };

    final looks = [
      for (final (index, lines) in _looks)
        if (index >= first && index <= last) (index, shown(lines)),
    ];
    final moments = <int>[];
    final seen = <int>{};
    int fromEnds(int index) => min(index - first, last - index);
    while (moments.length < _mostMoments) {
      final added = [
        for (final (index, cells) in looks)
          (index, cells, cells.difference(seen).length),
      ];
      final most = added.fold(0, (most, look) => max(most, look.$3));
      if (most <= (moments.isEmpty ? 0 : _newPart)) break;
      final (index, cells, _) = added
          .where((look) => look.$3 >= most - _newPart / 2)
          .reduce((a, b) => fromEnds(b.$1) > fromEnds(a.$1) ? b : a);
      moments.add(index);
      seen.addAll(cells);
    }
    return moments;
  }
}

/// Follows the text that [lines] of [frame] are part of, or what is in [box] of
/// it as one text, through [stills], of which the first [before] come before
/// it and the next one is the same picture.
List<TextTrack> followFrom(
  GrayPicture frame,
  List<TextLine> lines,
  Iterable<GrayPicture> stills, {
  required int before,
  ScreenBox? box,
}) {
  final List<TextBlock> texts, followed;
  if (box == null) {
    texts = followed = blocksOf(lines);
  } else {
    final whole = blockIn(box, frame.width, frame.height);
    final inside = blocksOf([
      for (final line in lines)
        if ((line.x - whole.x).abs() <= whole.width / 2 &&
            (line.y - whole.y).abs() <= whole.height / 2)
          line,
    ]);
    texts = [whole];
    followed = [if (inside.isEmpty) whole else boxAround(inside)];
  }
  if (texts.isEmpty) return const [];
  final earlier = <GrayPicture>[];
  final after = _Following(frame, followed);
  for (final still in stills) {
    earlier.length < before ? earlier.add(still) : after.add(still);
  }
  final back = _Following(frame, followed);
  earlier.reversed.forEach(back.add);
  final last = earlier.length;
  return [
    for (final (i, text) in texts.indexed)
      TextTrack(
        first: last - back.shownFor(i),
        last: last + max(0, after.shownFor(i) - 1),
        block: text,
        moments: [last],
      ),
  ];
}

/// Text of one picture that is followed through the next ones.
class _Following {
  _Following(GrayPicture picture, List<TextBlock> blocks)
    : _texts = [for (final block in blocks) _Live(picture, block, 0)];

  final List<_Live> _texts;
  final _ended = <_Live>{};
  var _index = 0;

  void add(GrayPicture picture) {
    _index++;
    (double, double)? shift;
    for (final text in _texts) {
      if (_ended.contains(text)) continue;
      shift = text.follow(picture, _index, shift) ?? shift;
      if (text.endedBefore(_index, _doubted) || _index - text.last > _lost) {
        _ended.add(text);
      }
    }
  }

  /// How many pictures the text at [index] shows in.
  int shownFor(int index) => _texts[index].last;
}

/// How many stills in a row miss text that is gone.
const _lost = 5;

/// A third of how many stills text can look like something else before it
/// counts as that.
const _doubted = 5;

bool _never() => false;

/// How many looks in a row miss text that has turned into something else.
const _missedLooks = 3;

/// The most stills that show one text.
const _mostMoments = 3;

/// How much more of a text a still shows to be one of its moments, in ninths of
/// a square one line high.
const _newPart = 18;

/// The share of a long video that text can show for.
const mostOfVideo = 0.6;

/// How many looks of the model make a long video.
const _longVideo = 60;

/// The lowest score of text that is kept.
const _sure = 0.9;

/// The lowest score of text that is kept when the model found it only once.
const _certain = 0.975;

/// The lowest likeness of two pictures of the same text.
const _sameText = 0.45;

/// The lowest likeness of two pictures of the same text while it moves.
const _sameMoving = 0.35;

/// How many stills apart the ends of the rows of one text can be.
const _together = 1;

/// How far text can move between two stills, in pixels.
const _reach = 24;

class _Live {
  _Live(GrayPicture picture, this.block, int index)
    : first = index,
      last = index,
      best = block,
      bestAt = index,
      _foundAt = index,
      whole = block,
      _start = block,
      look = .of(picture, block) {
    _foundLook = look;
    _foundIn = picture;
  }

  int first;
  int last;

  /// Where the text was last seen, and its look there.
  TextBlock block;
  TextLook look;

  /// The look of the text when the model last found it.
  late TextLook _foundLook;

  /// The still the model last found it in.
  late GrayPicture _foundIn;

  /// The first still since then where the text looks like something else.
  int? _doubtedFrom;

  /// Whether this had turned into something else by the still at [index], going
  /// by what the model found when it looked at one still in [every]. Takes back
  /// the stills the text only seemed to be in.
  bool endedBefore(int index, int every) {
    final from = _doubtedFrom;
    if (from == null || index - _foundAt < _missedLooks * every) return false;
    last = from - 1;
    return true;
  }

  TextBlock best;
  int bestAt;
  int found = 1;
  int _foundAt;

  /// The box around the text everywhere it was found, while it has not moved.
  TextBlock whole;
  final TextBlock _start;
  bool hasMoved = false;

  /// Whether [other] could be the rest of this text at the same time.
  bool continuesIn(_Live other) {
    if (hasMoved || other.hasMoved) return false;
    if ((first - other.first).abs() <= _together &&
        (last - other.last).abs() <= _together &&
        whole.isNextTo(other.whole)) {
      return true;
    }
    final shared = min(last, other.last) - max(first, other.first) + 1;
    final shorter = min(last - first, other.last - other.first) + 1;
    return shared * 2 > shorter && whole.continuesIn(other.whole);
  }

  void _moveTo(TextBlock place) {
    block = place;
    hasMoved = hasMoved || place.movedFrom(_start) > _start.lineHeight / 2;
  }

  /// Whether the model found other text in this one's place.
  bool get isReplaced => _isReplaced;
  var _isReplaced = false;

  /// Whether [part] of [picture] looks like something else than when the model
  /// last found this.
  bool _isOtherText(GrayPicture picture, TextBlock part) {
    final shared = block.sharedWith(part);
    if (shared == null) return false;
    final before = TextLook.of(_foundIn, shared);
    return before.likeness(.of(picture, shared)) < _sameText;
  }

  /// Counts [part], more or less of this text than before. Text that moves
  /// becomes [part] when that is more of it. Text that already looked like
  /// something else ends when [part] does too.
  void findPart(GrayPicture picture, TextBlock part, int index) {
    if (!part.isLetteredLike(block)) return;
    if (_doubtedFrom case final from? when !hasMoved) {
      if (_isOtherText(picture, part)) {
        _isReplaced = true;
        last = from - 1;
      }
      return;
    }
    _doubtedFrom = null;
    if (_foundAt < index) found++;
    _foundAt = index;
    if (hasMoved && part.area > block.area) {
      block = best = part;
      bestAt = index;
      look = .of(picture, part);
    }
    _foundLook = look;
    _foundIn = picture;
    if (!hasMoved) whole = boxAround([whole, part]);
  }

  /// Whether this is text shown for at most [longest] stills, going by how
  /// often the model found it when it looked at one still in [every].
  bool isKept(int every, num longest) {
    final length = last - first + 1;
    if (length < every - 1 || length > longest) return false;
    if (best.score < _sure || found * every * 5 < length) return false;
    return found > 1 || best.isLong || best.score >= _certain;
  }

  /// The lowest likeness of another picture of this text.
  double get _least => hasMoved ? _sameMoving : _sameText;

  double likenessAt(GrayPicture picture, TextBlock block, {int parts = 3}) =>
      look.likeness(.of(picture, block, rows: look.rows, parts: parts));

  /// Whether text that was lost could have moved to [other].
  bool canBe(TextBlock other) => other.isShapedLike(block);

  void find(GrayPicture picture, TextBlock found, int index) {
    _moveTo(found);
    _doubtedFrom = null;
    if (!hasMoved) whole = boxAround([whole, found]);
    _foundLook = look = .of(picture, found, rows: look.rows);
    _foundIn = picture;
    last = index;
    if (_foundAt < index) this.found++;
    _foundAt = index;
    if (found.score * found.lineHeight > best.score * best.lineHeight) {
      best = found;
      bestAt = index;
    }
  }

  /// Looks for the text where it last was, then where [shift] takes it, then
  /// near there. Returns how far it moved, or null when it did not or is gone.
  (double, double)? follow(
    GrayPicture picture,
    int index,
    (double, double)? shift,
  ) {
    final now = TextLook.of(picture, block, rows: look.rows);
    if (look.likeness(now) >= _least) {
      _see(now, index);
      return null;
    }
    if (index - last > 1) return null;
    final moved = _nearby(picture, shift);
    if (moved == null) return null;
    final by = (moved.x - block.x, moved.y - block.y);
    _moveTo(moved);
    _see(.of(picture, moved, rows: look.rows), index);
    return by;
  }

  /// Takes [now] as the look of the text in the still at [index].
  void _see(TextLook now, int index) {
    look = now;
    last = index;
    if (_foundLook.likeness(now) >= _least) {
      _doubtedFrom = null;
    } else {
      _doubtedFrom ??= index;
    }
  }

  /// Where the text moved to, trying [shift] first, or null when it is not
  /// within [_reach].
  TextBlock? _nearby(GrayPicture picture, (double, double)? shift) {
    var likeness = 0.0;
    var x = block.x, y = block.y;
    void search(double x0, double y0, int reach, int step) {
      for (var dy = -reach; dy <= reach; dy += step) {
        for (var dx = -reach; dx <= reach; dx += step) {
          final value = likenessAt(
            picture,
            block.movedTo(x0 + dx, y0 + dy),
            parts: 1,
          );
          if (value > likeness) {
            likeness = value;
            x = x0 + dx;
            y = y0 + dy;
          }
        }
      }
    }

    if (shift case (final dx, final dy)) search(x + dx, y + dy, 2, 1);
    for (final reach in [_reach ~/ 4, _reach]) {
      if (likeness >= _least) break;
      search(block.x, block.y, reach, 3);
      search(x, y, 1, 1);
    }
    return likeness >= _least ? block.movedTo(x, y) : null;
  }

  /// Moves the start to [index] when the text is already in [picture].
  bool wasIn(GrayPicture picture, int index) {
    if (likenessAt(picture, block) < _sameText) return false;
    first = index;
    return true;
  }
}
