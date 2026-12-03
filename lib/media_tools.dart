import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';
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

/// A stretch of silence, in seconds from the start of a file.
typedef Silence = ({double start, double end});

final _silenceStart = RegExp(r'silence_start: (-?[\d.]+)');
final _silenceEnd = RegExp(r'silence_end: ([\d.]+)');

/// The silences `silencedetect` reports in [log]. A silence still running at
/// the end of the file is left out.
List<Silence> parseSilences(String log) {
  final out = <Silence>[];
  double? start;
  for (final line in log.split('\n')) {
    final opened = _silenceStart.firstMatch(line);
    if (opened != null) start = double.parse(opened[1]!);
    final closed = _silenceEnd.firstMatch(line);
    if (closed != null && start != null) {
      out.add((start: start < 0 ? 0 : start, end: double.parse(closed[1]!)));
      start = null;
    }
  }
  return out;
}

/// The sample rate [MediaTools.levels] decodes at.
const levelSampleRate = 8000;

/// The loudness of 16-bit little-endian mono [pcm] at [sampleRate], [fps]
/// values a second, each from 0 at -50 dBFS or quieter to 1 at -10 dBFS or
/// louder.
List<double> levelsFromPcm(
  Uint8List pcm, {
  int sampleRate = levelSampleRate,
  required int fps,
}) {
  final samples = ByteData.sublistView(pcm);
  final count = pcm.lengthInBytes ~/ 2;
  final perFrame = sampleRate ~/ fps;
  final out = <double>[];
  for (var from = 0; from < count; from += perFrame) {
    final to = math.min(from + perFrame, count);
    var sum = 0.0;
    for (var i = from; i < to; i++) {
      final v = samples.getInt16(i * 2, Endian.little) / 32768;
      sum += v * v;
    }
    final rms = math.sqrt(sum / (to - from));
    final db = rms <= 0 ? -100.0 : 20 * math.log(rms) / math.ln10;
    out.add(((db + 50) / 40).clamp(0.0, 1.0));
  }
  return out;
}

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

  /// The silences in the first sound stream of [file]: stretches of half a
  /// second or more below -35 dB.
  Future<List<Silence>> silences(File file);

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

  /// The loudness of [length] seconds of [file]'s first sound stream from
  /// [start], [fps] values a second, as [levelsFromPcm] gives it.
  Future<List<double>> levels(
    File file, {
    required double start,
    required double length,
    required int fps,
  });

  /// Writes an MP4 to [output] from the raw RGBA pictures that [frames]
  /// gives, [size] pixels square at [fps] a second, as H.264 with the first
  /// sound stream of [audio] as AAC. [frames] may be called again to start
  /// over with another encoder.
  Future<void> encodeVideo({
    required Stream<Uint8List> Function() frames,
    required int size,
    required int fps,
    required File audio,
    required File output,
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

  @override
  Future<List<Silence>> silences(File file) async {
    final log = await _run(
      [
        '-i',
        file.path,
        '-map',
        '0:a:0',
        '-af',
        'silencedetect=noise=-35dB:d=0.5',
        '-f',
        'null',
        '-',
      ],
      'finding silences',
      logLevel: 'info',
    );
    return parseSilences(log);
  }

  /// Runs ffmpeg with [arguments] and returns its log.
  Future<String> _run(
    List<String> arguments,
    String what, {
    String logLevel = 'error',
  }) async {
    final done = Completer<void>();
    final session = await FFmpegKit.executeWithArgumentsAsync([
      '-hide_banner',
      '-loglevel',
      logLevel,
      '-y',
      ...arguments,
    ], (_) => done.complete());
    _sessionId = session.getSessionId();
    await done.future;
    _sessionId = null;
    final code = await session.getReturnCode();
    if (ReturnCode.isCancel(code)) throw const MediaException('cancelled');
    final logs = (await session.getAllLogsAsString() ?? '').trim();
    if (ReturnCode.isSuccess(code)) return logs;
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
  Future<List<double>> levels(
    File file, {
    required double start,
    required double length,
    required int fps,
  }) async {
    final out = File(
      '${Directory.systemTemp.path}/levels-${DateTime.now().microsecondsSinceEpoch}.pcm',
    );
    try {
      await _run([
        '-ss',
        '$start',
        '-t',
        '$length',
        '-i',
        file.path,
        '-map',
        '0:a:0',
        '-ac',
        '1',
        '-ar',
        '$levelSampleRate',
        '-f',
        's16le',
        out.path,
      ], 'measuring loudness');
      return levelsFromPcm(out.readAsBytesSync(), fps: fps);
    } finally {
      if (out.existsSync()) out.deleteSync();
    }
  }

  @override
  Future<void> encodeVideo({
    required Stream<Uint8List> Function() frames,
    required int size,
    required int fps,
    required File audio,
    required File output,
  }) async {
    try {
      await _encodeVideo(frames(), size, fps, audio, output, const [
        '-c:v',
        'h264_mediacodec',
        '-b:v',
        '2M',
        '-g',
        '48',
        '-pix_fmt',
        'nv12',
      ]);
    } on MediaException catch (e) {
      if (e.message == 'cancelled') rethrow;
      await _encodeVideo(frames(), size, fps, audio, output, const [
        '-c:v',
        'mpeg4',
        '-q:v',
        '3',
        '-pix_fmt',
        'yuv420p',
      ]);
    }
  }

  Future<void> _encodeVideo(
    Stream<Uint8List> frames,
    int size,
    int fps,
    File audio,
    File output,
    List<String> codec,
  ) async {
    final pipe = await FFmpegKitConfig.registerNewFFmpegPipe();
    if (pipe == null) throw const MediaException('making the video failed');
    try {
      var finished = false;
      var complete = false;
      final done = _run([
        '-f',
        'rawvideo',
        '-pix_fmt',
        'rgba',
        '-s',
        '${size}x$size',
        '-r',
        '$fps',
        '-i',
        pipe,
        '-i',
        audio.path,
        '-map',
        '0:v',
        '-map',
        '1:a:0',
        ...codec,
        '-c:a',
        'aac',
        '-b:a',
        '160k',
        '-movflags',
        '+faststart',
        output.path,
      ], 'making the video').whenComplete(() => finished = true);
      final opening = File(pipe).open(mode: FileMode.writeOnly);
      await Future.any([opening, done.catchError((_) => '')]);
      if (finished) {
        final reader = await File(pipe).open();
        await reader.close();
        await (await opening).close();
        await done;
        return;
      }
      final sink = await opening;
      try {
        await for (final frame in frames) {
          if (finished) break;
          await sink.writeFrom(frame);
        }
        complete = true;
      } on FileSystemException {
        // ffmpeg stopped reading. Its own error is reported below.
      } finally {
        await sink.close().catchError((_) => sink);
      }
      await done;
      if (!complete) {
        throw const MediaException(
          'making the video failed: the encoder stopped',
        );
      }
    } finally {
      await FFmpegKitConfig.closeFFmpegPipe(pipe);
    }
  }

  @override
  void cancel() {
    final id = _sessionId;
    if (id != null) FFmpegKit.cancel(id);
  }
}
