import 'rgb_picture.dart';
import 'text_block.dart';
import 'text_look.dart';

/// Text that stays on screen from the still at [first] to the one at [last].
class TextTrack {
  const TextTrack({
    required this.first,
    required this.last,
    required this.block,
    required this.at,
    required this.found,
  });

  final int first;
  final int last;

  /// Where the text is in the still at [at], the one it was found best in.
  final TextBlock block;
  final int at;

  /// How many times the model found it.
  final int found;

  int get length => last - first + 1;
}

/// Follows text through the stills of a video.
class TextTracker {
  TextTracker({required this.every});

  /// The model looks at one still out of this many.
  final int every;

  final _live = <_Live>[];
  final _done = <_Live>[];

  /// The stills since the last one the model looked at, oldest first.
  final _recent = <RgbPicture>[];
  var _index = -1;

  /// Whether the model looks at the next still.
  bool get isDue => (_index + 1) % every == 0;

  /// Takes the next still, with its [blocks] when [isDue]. [picture] may change
  /// after the call.
  void add(RgbPicture picture, List<TextBlock> blocks) {
    final due = isDue;
    _index++;
    for (final text in _live) {
      text.follow(picture, _index);
    }
    if (due) {
      _match(picture, blocks);
      _recent.clear();
    }
    _live.removeWhere((text) {
      if (_index - text.last <= every) return false;
      _done.add(text);
      return true;
    });
    _recent.add(picture.copy());
  }

  void _match(RgbPicture picture, List<TextBlock> blocks) {
    final free = [...blocks.where((block) => block.isReadable)];
    for (final text in _live) {
      final here = text.last == _index;
      TextBlock? best;
      var likeness = here ? -1.0 : _sameText;
      for (final block in free) {
        if (here ? !block.overlaps(text.block) : !text.canBe(block)) continue;
        if (here && !block.isShapedLike(text.block)) continue;
        final value = text.likenessAt(picture, block);
        if (value > likeness) {
          likeness = value;
          best = block;
        }
      }
      if (best != null) text.find(picture, best, _index);
      if (text.last == _index) {
        free.removeWhere((block) => block.overlaps(text.block));
      }
    }
    for (final block in free) {
      final text = _Live(picture, block, _index);
      for (final (back, earlier) in _recent.reversed.indexed) {
        if (!text.wasIn(earlier, _index - back - 1)) break;
      }
      _live.add(text);
    }
  }

  /// The text someone could read, in the order it appears. Leaves out what is
  /// on screen for most of a long video, such as a logo.
  List<TextTrack> finish() {
    _done.addAll(_live);
    _live.clear();
    final stills = _index + 1;
    final longest = stills > _longVideo * every ? stills * 0.6 : stills;
    return [
      for (final text in _done)
        if (text.isKept(every, longest))
          TextTrack(
            first: text.first,
            last: text.last,
            block: text.best,
            at: text.bestAt,
            found: text.found,
          ),
    ]..sort((a, b) => a.first.compareTo(b.first));
  }
}

/// How many looks of the model make a long video.
const _longVideo = 60;

/// The lowest score of text that is kept.
const _sure = 0.9;

/// The lowest likeness of two pictures of the same text.
const _sameText = 0.35;

/// How far text can move between two stills, in pixels.
const _reach = 24;

class _Live {
  _Live(RgbPicture picture, this.block, int index)
    : first = index,
      last = index,
      best = block,
      bestAt = index,
      look = .of(picture, block);

  int first;
  int last;

  /// Where the text was last seen, and its look there.
  TextBlock block;
  TextLook look;

  TextBlock best;
  int bestAt;
  int found = 1;

  /// Whether this is text shown for at most [longest] stills, going by how
  /// often the model found it when it looked at one still in [every].
  bool isKept(int every, num longest) {
    final length = last - first + 1;
    if (length < every - 1 || length > longest) return false;
    if (best.score < _sure || found * every * 5 < length) return false;
    return found > 1 || best.isLong;
  }

  double likenessAt(RgbPicture picture, TextBlock block, {int parts = 3}) =>
      look.likeness(TextLook.of(picture, block, rows: look.rows, parts: parts));

  /// Whether text that was lost could have moved to [other].
  bool canBe(TextBlock other) => other.isShapedLike(block);

  void find(RgbPicture picture, TextBlock found, int index) {
    block = found;
    look = .of(picture, found, rows: look.rows);
    last = index;
    this.found++;
    if (found.score * found.lineHeight > best.score * best.lineHeight) {
      best = found;
      bestAt = index;
    }
  }

  /// Looks for the text near where it last was.
  void follow(RgbPicture picture, int index) {
    if (likenessAt(picture, block) >= _sameText) {
      look = .of(picture, block, rows: look.rows);
      last = index;
      return;
    }
    if (index - last > 1) return;
    final moved = _nearby(picture);
    if (moved == null) return;
    block = moved;
    look = .of(picture, moved, rows: look.rows);
    last = index;
  }

  /// Where the text moved to, or null when it is not within [_reach].
  TextBlock? _nearby(RgbPicture picture) {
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

    search(x, y, _reach, 3);
    search(x, y, 1, 1);
    return likeness >= _sameText ? block.movedTo(x, y) : null;
  }

  /// Moves the start to [index] when the text is already in [picture].
  bool wasIn(RgbPicture picture, int index) {
    if (likenessAt(picture, block) < _sameText) return false;
    first = index;
    return true;
  }
}
