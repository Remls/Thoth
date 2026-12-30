import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// The width and height, in pixels, of a video made from an audio recording.
const videoFrameSize = 720.0;

/// What [paint] draws on a picture of [width] by [height], as raw RGBA
/// pixels.
Future<Uint8List> rawPixels(
  int width,
  int height,
  void Function(Canvas canvas) paint, {
  bool straightAlpha = false,
}) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final data = await image.toByteData(
      format: straightAlpha
          ? ui.ImageByteFormat.rawStraightRgba
          : ui.ImageByteFormat.rawRgba,
    );
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// [painter]'s picture as raw RGBA pixels, [width] by [height], square
/// frames of [videoFrameSize] pixels when not given.
Future<Uint8List> renderFrame(
  CustomPainter painter, {
  int width = videoFrameSize ~/ 1,
  int height = videoFrameSize ~/ 1,
}) => rawPixels(
  width,
  height,
  (canvas) => painter.paint(canvas, Size(width.toDouble(), height.toDouble())),
);

/// [painter]'s picture over a frame [videoFrameSize] pixels square, cut to
/// [region], as raw RGBA pixels with straight alpha.
Future<Uint8List> renderRegion(CustomPainter painter, Rect region) =>
    rawPixels(region.width.round(), region.height.round(), (canvas) {
      canvas.translate(-region.left, -region.top);
      painter.paint(canvas, const Size(videoFrameSize, videoFrameSize));
    }, straightAlpha: true);

/// [value] rounded down to an even number, as video encoders need.
int evenSize(num value) => value.floor() ~/ 2 * 2;
