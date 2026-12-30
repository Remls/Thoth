import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../export/thoth_mark.dart';

/// Makes the pictures the media session shows.
abstract class ArtworkSource {
  /// Writes a frame of a video, or the cover inside a sound file, to [output]
  /// as a JPEG. Returns false when [file] has none.
  Future<bool> extract(File file, File output, {required bool video});

  /// Writes the default picture as a PNG.
  Future<void> writeDefault(File output);
}

/// In pixels.
const _defaultSide = 512;

/// Takes pictures from files with Android, and draws the default one.
class PlatformArtworkSource implements ArtworkSource {
  const PlatformArtworkSource();

  static const _channel = MethodChannel('thoth/artwork');

  @override
  Future<bool> extract(File file, File output, {required bool video}) async =>
      await _channel.invokeMethod<bool>('extract', {
        'path': file.path,
        'output': output.path,
        'video': video,
      }) ??
      false;

  @override
  Future<void> writeDefault(File output) async {
    const side = _defaultSide * 1.0;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..drawRect(
        const ui.Rect.fromLTWH(0, 0, side, side),
        ui.Paint()..color = const ui.Color(0xFF16203F),
      );
    paintThothMark(
      canvas,
      ui.Rect.fromCenter(
        center: const ui.Offset(side / 2, side / 2),
        width: side * 0.4,
        height: side * 0.4,
      ),
      const ui.Color(0xFFFFFFFF),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(_defaultSide, _defaultSide);
    picture.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    output.writeAsBytesSync(data!.buffer.asUint8List());
  }
}

const _defaultName = 'default-1.png';

/// The media session's pictures, kept in [dir] once made.
class Artwork {
  Artwork(this.dir, this._source);

  final Directory dir;
  final ArtworkSource _source;

  /// A picture taken from [file], or the default one.
  Future<Uri> of(File file, {required bool video}) async {
    dir.createSync(recursive: true);
    final own = File(p.join(dir.path, artworkName(file)));
    if (own.existsSync()) return own.uri;
    final tmp = File('${own.path}.tmp');
    if (await _source.extract(file, tmp, video: video)) {
      return tmp.renameSync(own.path).uri;
    }
    final fallback = File(p.join(dir.path, _defaultName));
    if (!fallback.existsSync()) {
      final tmp = File('${fallback.path}.tmp');
      await _source.writeDefault(tmp);
      tmp.renameSync(fallback.path);
    }
    return fallback.uri;
  }
}

/// A hash of [file]'s path, size and last change.
String artworkName(File file) {
  final stat = file.statSync();
  final key =
      '${file.absolute.path}|${stat.size}|'
      '${stat.modified.millisecondsSinceEpoch}';
  var hash = 0xcbf29ce484222325;
  for (final unit in key.codeUnits) {
    hash = ((hash ^ unit) * 0x100000001b3) & 0x7fffffffffffffff;
  }
  return '${hash.toRadixString(16).padLeft(16, '0')}.jpg';
}
