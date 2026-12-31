import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../media/media_tools.dart';
import 'ignored_area.dart';
import 'rgb_picture.dart';
import 'screen_text.dart';
import 'text_block.dart';
import 'text_finder.dart';
import 'text_patch.dart';

/// Text shown in a video from [start] to [end] seconds.
class ScannedText {
  const ScannedText({
    required this.start,
    required this.end,
    required this.at,
    required this.box,
    required this.pictures,
    required this.patches,
  });

  final double start;
  final double end;

  /// The moment of the first of [pictures], in seconds.
  final double at;

  /// Where the text is when it shows best.
  final ScreenBox box;

  /// The text cut out of the video and turned upright, as PNG. There are more
  /// than one when something covers part of it, from moments that show
  /// different parts.
  final List<Uint8List> pictures;

  /// The same moments as [pictures], for telling whether texts are the same.
  final List<TextPatch> patches;
}

/// The longer side of the stills the text is looked for in.
const _stillSide = 960;

/// The longest side of the pictures the text is cut out of.
const _pictureSide = 1920;

/// The space kept around the text, in line heights.
const _margin = 0.25;

/// Text of one picture that shows for less than this was lost, in seconds, and
/// gets [_lostLength].
const _lostWithin = 1.0;
const _lostLength = 4.0;

/// The size of stills of a video [width] by [height] pixels. Both sides are
/// multiples of [textFinderStep].
({int width, int height}) stillSize(int width, int height) {
  final scale = _stillSide / max(width, height);
  int side(int length) =>
      max(1, (length * scale / textFinderStep).round()) * textFinderStep;
  return (width: side(width), height: side(height));
}

/// Finds the text shown in a video, without reading it.
class TextScan {
  TextScan(this._media, this._finder);

  final MediaTools _media;
  final TextFinder _finder;
  var _stopped = false;

  /// Looks through [length] seconds of [video] from second [from], or all of
  /// it. [onProgress] gets the seconds done, [onTiming] is called when the
  /// times are being worked out, and [onCut] gets how many pictures are cut out
  /// of how many. With [isPart], text that shows for most of the time is kept,
  /// and the picture can have ended before. Text in [ignored] is left out.
  /// Empty when [video] has no picture. Fails as cancelled after [stop].
  Future<List<ScannedText>> scan(
    File video, {
    double from = 0,
    double? length,
    bool isPart = false,
    List<IgnoredArea> ignored = const [],
    void Function(double seconds)? onProgress,
    void Function()? onTiming,
    void Function(int done, int total)? onCut,
  }) async {
    final size = await _media.videoSize(video);
    if (size == null) return const [];
    final still = stillSize(size.width, size.height);
    var seen = false;
    final tracks = await _media.readStills(
      video,
      width: still.width,
      height: still.height,
      fps: stillsPerSecond,
      at: length == null ? null : from,
      length: length,
      read: (pipe) async {
        _throwIfStopped();
        return _finder.find(
          pipe,
          width: still.width,
          height: still.height,
          keepLong: isPart,
          ignored: areasBetween(ignored, from, null),
          onStill: (done) {
            seen = true;
            onProgress?.call(done / stillsPerSecond);
          },
          onEnd: onTiming,
        );
      },
    );
    _throwIfStopped();
    if (!seen) {
      if (isPart && from > 0) return const [];
      throw const MediaException('reading the video failed');
    }
    final shown = [
      for (final track in tracks)
        if ((
              from + track.first / stillsPerSecond,
              from + (track.last + 1) / stillsPerSecond,
            )
            case (final start, final end))
          (track, start, end),
    ];
    final total = shown.fold(0, (sum, text) => sum + text.$1.moments.length);
    var cut = 0;
    final out = <ScannedText>[];
    for (final (track, start, end) in shown) {
      final cuts = <({Uint8List png, TextPatch patch})>[];
      for (final moment in track.moments) {
        _throwIfStopped();
        onCut?.call(cut++, total);
        cuts.add(
          await _cutOut(
            _media,
            video,
            size,
            still,
            track.block,
            from + moment / stillsPerSecond,
          ),
        );
      }
      out.add(
        ScannedText(
          start: start,
          end: end,
          at: from + track.moments.first / stillsPerSecond,
          box: track.block.boundsIn(still.width, still.height),
          pictures: [for (final cut in cuts) cut.png],
          patches: [for (final cut in cuts) cut.patch],
        ),
      );
    }
    _throwIfStopped();
    return out;
  }

  /// Finds the text in the picture of [video] at second [at], or takes [box] of
  /// it as one text, and looks for how long it shows through [around] seconds
  /// before and after. [onProgress] gets the seconds looked through and how
  /// many there are.
  Future<List<ScannedText>> scanAt(
    File video,
    double at, {
    required double around,
    ScreenBox? box,
    void Function(double seconds, double total)? onProgress,
  }) async {
    final size = await _media.videoSize(video);
    if (size == null) return const [];
    final still = stillSize(size.width, size.height);
    final frame = await _media.readStills(
      video,
      width: still.width,
      height: still.height,
      at: at,
      read: (pipe) => pipe.readAsBytes(),
    );
    if (frame.length < still.width * still.height * 3) {
      throw const MediaException('reading the video failed');
    }
    _throwIfStopped();
    final before = min(at, around);
    final total = before + around;
    final tracks = await _media.readStills(
      video,
      width: still.width,
      height: still.height,
      fps: stillsPerSecond,
      at: at - before,
      length: total,
      read: (pipe) async {
        _throwIfStopped();
        return _finder.findAt(
          frame,
          pipe,
          before: (before * stillsPerSecond).floor(),
          width: still.width,
          height: still.height,
          box: box,
          onStill: (done) =>
              onProgress?.call(min(total, done / stillsPerSecond), total),
        );
      },
    );
    _throwIfStopped();
    if (tracks.isEmpty) return const [];
    final picture = await _pictureAt(_media, video, size, at);
    final out = <ScannedText>[];
    for (final track in tracks) {
      _throwIfStopped();
      final cut = await _cutFrom(
        picture,
        still,
        track.block,
        exact: box != null,
      );
      final moment = track.moments.single;
      final start = max(0.0, at - (moment - track.first) / stillsPerSecond);
      final end = at + (track.last + 1 - moment) / stillsPerSecond;
      out.add(
        ScannedText(
          start: start,
          end: end - start < _lostWithin ? at + _lostLength : end,
          at: at,
          box: track.block.boundsIn(still.width, still.height),
          pictures: [cut.png],
          patches: [cut.patch],
        ),
      );
    }
    _throwIfStopped();
    return out;
  }

  void _throwIfStopped() {
    if (_stopped) throw const MediaException('cancelled');
  }

  void stop() {
    _stopped = true;
    _finder.stop();
    _media.cancel();
  }
}

/// What [video] shows in [box] at second [at], as PNG. Null when it has no
/// picture.
Future<Uint8List?> pictureIn(
  MediaTools media,
  File video,
  ScreenBox box,
  double at,
) async {
  final size = await media.videoSize(video);
  if (size == null) return null;
  final picture = await _pictureAt(media, video, size, at);
  final block = blockIn(box, size.width, size.height);
  return (await _cutFrom(picture, size, block, exact: true)).png;
}

/// The [block] of stills sized [still] in [video] at second [at].
Future<({Uint8List png, TextPatch patch})> _cutOut(
  MediaTools media,
  File video,
  ({int width, int height}) size,
  ({int width, int height}) still,
  TextBlock block,
  double at,
) async => _cutFrom(await _pictureAt(media, video, size, at), still, block);

/// The picture of [video], [size] big, at second [at].
Future<RgbPicture> _pictureAt(
  MediaTools media,
  File video,
  ({int width, int height}) size,
  double at,
) async {
  final scale = min(1, _pictureSide / max(size.width, size.height));
  final width = (size.width * scale).round();
  final height = (size.height * scale).round();
  final bytes = await media.readStills(
    video,
    width: width,
    height: height,
    at: at,
    read: (pipe) => pipe.readAsBytes(),
  );
  if (bytes.length < width * height * 3) {
    throw const MediaException('reading the video failed');
  }
  return RgbPicture(bytes, width, height);
}

/// The [block] of stills sized [still] in [picture]. Without [exact], with some
/// space around it.
Future<({Uint8List png, TextPatch patch})> _cutFrom(
  RgbPicture picture,
  ({int width, int height}) still,
  TextBlock block, {
  bool exact = false,
}) async {
  final RgbPicture(:width, :height) = picture;
  final box = block.boundsIn(still.width, still.height);
  final patch = TextPatch.of(
    picture,
    Rectangle(
      box.left * width,
      box.top * height,
      box.width * width,
      box.height * height,
    ),
    block.lineHeight * height / still.height,
  );
  final text = picture.upright(
    exact ? block : block.level.grownBy(block.lineHeight * _margin),
    scaleX: width / still.width,
    scaleY: height / still.height,
  );
  return (png: await _png(text.rgba, text.width, text.height), patch: patch);
}

Future<Uint8List> _png(Uint8List rgba, int width, int height) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: width,
    height: height,
    pixelFormat: .rgba8888,
  );
  final codec = await descriptor.instantiateCodec();
  final image = (await codec.getNextFrame()).image;
  try {
    final data = await image.toByteData(format: .png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
  }
}
