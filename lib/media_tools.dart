import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';

class MediaException implements Exception {
  const MediaException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A file's container format and the codecs of its first sound and picture
/// streams, as `ffprobe` names them. Cover art does not count as a picture.
typedef MediaStreams = ({String format, String? audio, String? video});

/// The audio and video processing the app needs.
abstract class MediaTools {
  /// The container and codecs of [file], or null when it cannot be read.
  Future<MediaStreams?> streams(File file);

  /// Writes a copy of [input] that Android can play: the sound as AAC and,
  /// with [keepPicture], the picture as it is.
  Future<void> convertForPlayback(
    File input,
    File output, {
    required bool keepPicture,
  });

  /// The length of [file] in seconds, or null when it cannot be read.
  Future<double?> duration(File file);

  /// The bits per second of [file]'s first sound stream, else of the whole
  /// file, or null when neither is known.
  Future<int?> bitrate(File file);

  /// Writes the first sound stream of [input] to [output] as Ogg Opus for
  /// speech: rumble below 80 Hz cut, loudness evened out, mono at 16 kHz and
  /// 32 kbps.
  Future<void> prepareForTranscription(File input, File output);

  /// Joins [inputs] end to end into [output] without re-encoding.
  Future<void> concat(List<File> inputs, File output);

  /// Copies [length] seconds of [input] from [start] into [output] without
  /// re-encoding. Copies to the end when [length] is null.
  Future<void> split(
    File input,
    File output, {
    required double start,
    double? length,
  });

  /// Stops the operation in progress, which then fails as cancelled.
  void cancel();
}

class FfmpegMediaTools implements MediaTools {
  int? _sessionId;

  @override
  Future<double?> duration(File file) async {
    final session = await FFprobeKit.getMediaInformation(file.path);
    final raw = session.getMediaInformation()?.getDuration();
    return raw == null ? null : double.tryParse(raw);
  }

  @override
  Future<int?> bitrate(File file) async {
    final info = (await FFprobeKit.getMediaInformation(file.path))
        .getMediaInformation();
    if (info == null) return null;
    final sound = info
        .getStreams()
        .where((s) => s.getType() == 'audio')
        .firstOrNull;
    return int.tryParse(sound?.getBitrate() ?? '') ??
        int.tryParse(info.getBitrate() ?? '');
  }

  @override
  Future<void> prepareForTranscription(File input, File output) {
    return _run([
      '-i',
      input.path,
      '-map',
      '0:a:0',
      '-af',
      'highpass=f=80,loudnorm',
      '-ac',
      '1',
      '-ar',
      '16000',
      '-c:a',
      'libopus',
      '-b:a',
      '32k',
      output.path,
    ], 'preparing the audio');
  }

  @override
  Future<MediaStreams?> streams(File file) async {
    final info = (await FFprobeKit.getMediaInformation(file.path))
        .getMediaInformation();
    final format = info?.getFormat();
    if (info == null || format == null) return null;
    String? first(String type) {
      for (final s in info.getStreams()) {
        if (s.getType() != type) continue;
        final disposition = s.getAllProperties()?['disposition'];
        if (disposition is Map && disposition['attached_pic'] == 1) continue;
        return s.getCodec();
      }
      return null;
    }

    return (format: format, audio: first('audio'), video: first('video'));
  }

  @override
  Future<void> convertForPlayback(
    File input,
    File output, {
    required bool keepPicture,
  }) {
    return _run([
      '-i',
      input.path,
      if (keepPicture) ...['-map', '0:v:0', '-map', '0:a:0?', '-c:v', 'copy'],
      if (!keepPicture) '-vn',
      '-sn',
      '-dn',
      '-c:a',
      'aac',
      '-b:a',
      '160k',
      output.path,
    ], 'converting for playback');
  }

  Future<void> _run(List<String> arguments, String what) async {
    final done = Completer<void>();
    final session = await FFmpegKit.executeWithArgumentsAsync([
      '-hide_banner',
      '-loglevel',
      'error',
      '-y',
      ...arguments,
    ], (_) => done.complete());
    _sessionId = session.getSessionId();
    await done.future;
    _sessionId = null;
    final code = await session.getReturnCode();
    if (ReturnCode.isSuccess(code)) return;
    if (ReturnCode.isCancel(code)) throw const MediaException('cancelled');
    final logs = (await session.getAllLogsAsString() ?? '').trim();
    final tail = logs.length > 300 ? logs.substring(logs.length - 300) : logs;
    throw MediaException('$what failed: $tail');
  }

  @override
  Future<void> concat(List<File> inputs, File output) async {
    final list = File('${output.path}.list.txt');
    list.writeAsStringSync(
      inputs.map((f) => "file '${f.path.replaceAll("'", r"'\''")}'\n").join(),
    );
    try {
      await _run([
        '-f',
        'concat',
        '-safe',
        '0',
        '-i',
        list.path,
        '-c',
        'copy',
        output.path,
      ], 'joining');
    } finally {
      if (list.existsSync()) list.deleteSync();
    }
  }

  @override
  Future<void> split(
    File input,
    File output, {
    required double start,
    double? length,
  }) {
    return _run([
      '-ss',
      '$start',
      '-i',
      input.path,
      if (length != null) ...['-t', '$length'],
      '-c',
      'copy',
      output.path,
    ], 'splitting');
  }

  @override
  void cancel() {
    final id = _sessionId;
    if (id != null) FFmpegKit.cancel(id);
  }
}
