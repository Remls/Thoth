import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../media/media_tools.dart';
import 'rgb_picture.dart';
import 'screen_text.dart';
import 'text_block.dart';
import 'text_finder.dart';

/// Text shown in a video from [start] to [end] seconds.
class ScannedText {
  const ScannedText({
    required this.start,
    required this.end,
    required this.box,
    required this.pictures,
  });

  final double start;
  final double end;

  /// Where the text is when it shows best.
  final ScreenBox box;

  /// The text cut out of the video and turned upright, as PNG. There are more
  /// than one when something covers part of it, from moments that show
  /// different parts.
  final List<Uint8List> pictures;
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

  /// [onProgress] gets the seconds of [video] done. Empty when [video] has no
  /// picture. Fails as cancelled after [stop].
  Future<List<ScannedText>> scan(
    File video, {
    void Function(double seconds)? onProgress,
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
      read: (pipe) => _finder.find(
        pipe,
        width: still.width,
        height: still.height,
        onStill: (done) {
          seen = true;
          onProgress?.call(done / stillsPerSecond);
        },
      ),
    );
    if (!seen) throw const MediaException('reading the video failed');
    final out = <ScannedText>[];
    for (final track in tracks) {
      _throwIfStopped();
      out.add(
        ScannedText(
          start: track.first / stillsPerSecond,
          end: (track.last + 1) / stillsPerSecond,
          box: track.block.boundsIn(still.width, still.height),
          pictures: [
            for (final moment in track.moments)
              await _cutOut(video, size, still, track.block, moment),
          ],
        ),
      );
    }
    _throwIfStopped();
    return out;
  }

  Future<Uint8List> _cutOut(
    File video,
    ({int width, int height}) size,
    ({int width, int height}) still,
    TextBlock block,
    int moment,
  ) async {
    _throwIfStopped();
    final scale = min(1, _pictureSide / max(size.width, size.height));
    final width = (size.width * scale).round();
    final height = (size.height * scale).round();
    final bytes = await _media.readStills(
      video,
      width: width,
      height: height,
      at: moment / stillsPerSecond,
      read: (pipe) => pipe.readAsBytes(),
    );
    if (bytes.length < width * height * 3) {
      throw const MediaException('reading the video failed');
    }
    final text = RgbPicture(bytes, width, height).upright(
      block.level.grownBy(block.lineHeight * _margin),
      scaleX: width / still.width,
      scaleY: height / still.height,
    );
    return _png(text.rgba, text.width, text.height);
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
