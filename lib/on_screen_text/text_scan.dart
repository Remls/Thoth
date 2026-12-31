import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../media/media_tools.dart';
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
    required this.box,
    required this.pictures,
    required this.patches,
  });

  final double start;
  final double end;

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
  /// it. [onProgress] gets the seconds done, [onTiming] is called when the times
  /// are being worked out, and [onCut] gets how many pictures are cut out of
  /// how many. Keeps the text that shows at
  /// second [at], or all of it. With [isPart], text that shows for most of the
  /// time is kept, and the picture can have ended before. Empty when [video]
  /// has no picture. Fails as cancelled after [stop].
  Future<List<ScannedText>> scan(
    File video, {
    double from = 0,
    double? length,
    double? at,
    bool isPart = false,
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
            case (final start, final end)
            when at == null || at >= start && at <= end)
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
          box: track.block.boundsIn(still.width, still.height),
          pictures: [for (final cut in cuts) cut.png],
          patches: [for (final cut in cuts) cut.patch],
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
  final (:width, :height) = size;
  final cut = await _cutOut(
    media,
    video,
    size,
    size,
    TextBlock(
      x: (box.left + box.width / 2) * width,
      y: (box.top + box.height / 2) * height,
      width: box.width * width,
      height: box.height * height,
      angle: 0,
      rows: 1,
      lineHeight: 0,
      score: 1,
    ),
    at,
  );
  return cut.png;
}

/// The [block] of stills sized [still] in [video] at second [at].
Future<({Uint8List png, TextPatch patch})> _cutOut(
  MediaTools media,
  File video,
  ({int width, int height}) size,
  ({int width, int height}) still,
  TextBlock block,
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
  final picture = RgbPicture(bytes, width, height);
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
    block.level.grownBy(block.lineHeight * _margin),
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
