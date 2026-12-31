import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/media_information.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:path/path.dart' as p;

import '../voice_over/speech.dart';
import 'ffmpeg_runs.dart';

class MediaException implements Exception {
  const MediaException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A file's container and the codecs of its first sound and picture streams, as
/// `ffprobe` names them. Cover art is not a picture.
typedef MediaStreams = ({String format, String? audio, String? video});

/// In seconds.
typedef Silence = ({double start, double end});

/// [length] seconds of a recording from [start].
typedef Clip = ({double start, double length});

/// A file's first sound stream, or a [clip] of it.
typedef SoundPart = ({File file, Clip? clip});

/// Raw RGBA pictures with straight alpha, [width] by [height] pixels at [fps] a
/// second. Each call of [frames] starts from the first.
class Pictures {
  const Pictures(
    this.frames, {
    required this.width,
    required this.height,
    required this.fps,
  });

  final Stream<Uint8List> Function() frames;
  final int width;
  final int height;
  final int fps;

  /// The ffmpeg options that read the pictures from [pipe].
  List<String> _input(String pipe) => [
    '-f',
    'rawvideo',
    '-pix_fmt',
    'rgba',
    '-s',
    '${width}x$height',
    '-r',
    '$fps',
    '-i',
    pipe,
  ];
}

/// A logo [margin] pixels from the top left of a video.
typedef CornerLogo = ({Pictures pictures, int margin});

/// [pictures] over a video, [left] and [top] pixels from its corner.
typedef PlacedPictures = ({Pictures pictures, int left, int top});

/// Pictures shown after a video at its size, with [jingle], an Ogg Opus clip as
/// long as they last.
typedef EndCard = ({Pictures pictures, Uint8List jingle});

final _silenceStart = RegExp(r'silence_start[:=] ?(-?[\d.]+)');
final _silenceEnd = RegExp(r'silence_end[:=] ?([\d.]+)');

/// The silences in a `silencedetect` or `ametadata` [log]. One still running at
/// the end of the file ends at [end], or is left out when that is null.
List<Silence> parseSilences(String log, {double? end}) {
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
  if (start != null && end != null) {
    out.add((start: start < 0 ? 0 : start, end: end));
  }
  return out;
}

/// The loudness below which a mixed track is silent.
const trackSilenceNoise = '-40dB';

/// Cleans up speech.
const speechFilter = 'highpass=f=80,dynaudnorm';

/// Mixes as many inputs as there are [silenceFiles], printing each input's
/// silences to its file. [speech] adds [speechFilter].
String mixFilter(List<String> silenceFiles, {bool speech = false}) {
  final n = silenceFiles.length;
  return [
    for (var i = 0; i < n; i++)
      '[$i:a]silencedetect=noise=$trackSilenceNoise:d=0.5,'
          'ametadata=mode=print:file=${silenceFiles[i]}[s$i]',
    '${[for (var i = 0; i < n; i++) '[s$i]'].join()}'
        'amix=inputs=$n:duration=longest:normalize=0,'
        'alimiter=limit=0.95:level=0'
        '${speech ? ',$speechFilter' : ''}',
  ].join(';');
}

/// Lays the circle (input 1) on the middle of the background (input 0), and the
/// subtitle band (input 2) along the bottom when there is one.
String audioVideoFilter({
  required int size,
  required int circleSize,
  required int bandHeight,
  required int fps,
  required double seconds,
  required String pixelFormat,
}) {
  final at = (size - circleSize) ~/ 2;
  final banded = bandHeight > 0;
  return [
    '[0:v]format=yuv420p,loop=loop=-1:size=1,trim=duration=$seconds,'
        'fps=$fps,setsar=1[bg]',
    '[bg][1:v]overlay=$at:$at:eof_action=repeat:format=yuv420[lit]',
    if (banded)
      '[lit][2:v]overlay=0:${size - bandHeight}:eof_action=pass:'
          'format=yuv420[sub]',
    '[${banded ? 'sub' : 'lit'}]format=$pixelFormat[out]',
  ].join(';');
}

/// Scales a video (input 0) and lays the subtitle band along its bottom, the
/// on-screen texts at [textsAt] and the corner logo over its top left. The end
/// card's pictures and jingle follow. Without sound in the video, the jingle
/// starts [leadSeconds] in.
String videoSubtitlesFilter({
  required int width,
  required int height,
  required String pixelFormat,
  int band = 0,
  int? bandInput,
  int? textsInput,
  ({int left, int top}) textsAt = (left: 0, top: 0),
  int? cornerInput,
  int cornerMargin = 0,
  int? cardInput,
  int? jingleInput,
  double leadSeconds = 0,
  bool hasSound = false,
  int soundInput = 0,
}) {
  final graph = ['[0:v]scale=$width:$height,setsar=1[v]'];
  var picture = 'v';
  if (bandInput != null) {
    graph.add(
      '[v][$bandInput:v]overlay=0:${height - band}:eof_action=pass:'
      'format=yuv420[banded]',
    );
    picture = 'banded';
  }
  if (textsInput != null) {
    graph.add(
      '[$picture][$textsInput:v]overlay=${textsAt.left}:${textsAt.top}:'
      'eof_action=pass:format=yuv420[texted]',
    );
    picture = 'texted';
  }
  if (cornerInput != null) {
    graph.add(
      '[$picture][$cornerInput:v]overlay=$cornerMargin:$cornerMargin:'
      'eof_action=repeat:format=yuv420[marked]',
    );
    picture = 'marked';
  }
  graph.add('[$picture]format=$pixelFormat[main]');
  if (cardInput != null) {
    const stereo = 'aformat=sample_rates=48000:channel_layouts=stereo';
    graph.addAll([
      '[$cardInput:v]format=yuv420p,fps=30,setsar=1,'
          'fade=t=in:st=0:d=0.4,format=$pixelFormat[card]',
      '[main][card]concat=n=2:v=1:a=0,settb=1/60000[out]',
      if (hasSound) ...[
        '[$soundInput:a:0]$stereo[speech]',
        '[$jingleInput:a]$stereo[jingle]',
        '[speech][jingle]concat=n=2:v=0:a=1[sound]',
      ] else
        '[$jingleInput:a]$stereo,'
            'adelay=delays=${(leadSeconds * 1000).round()}:all=1[sound]',
    ]);
  } else {
    graph.add('[main]settb=1/60000[out]');
  }
  return graph.join(';');
}

/// Runs filter graphs on up to four threads.
List<String> get _filterThreads => [
  '-filter_complex_threads',
  '${math.min(4, Platform.numberOfProcessors)}',
];

/// The pixel format [codec]'s arguments ask for.
String _pixelFormat(List<String> codec) => codec[codec.indexOf('-pix_fmt') + 1];

Future<List<double>> _measure(Uint8List pcm, int sampleRate, int fps) =>
    Isolate.run(() => levelsFromPcm(pcm, sampleRate: sampleRate, fps: fps));

/// The bits per second for a picture of [pixels] a frame: 3 a pixel and at
/// least 2 Mbps. When a quarter above [source] is lower, that is used, and at
/// least 1 Mbps.
int videoBitrate(int pixels, int? source) {
  final most = math.max(2000000, pixels * 3);
  if (source == null || source <= 0) return most;
  return (source * 1.25).round().clamp(1000000, most);
}

/// 100 samples a frame at 24 frames a second.
const videoLevelSampleRate = 2400;

const levelSampleRate = 8000;

/// The loudness of 16-bit little-endian mono [pcm], [fps] values a second, each
/// from 0 at -50 dBFS or quieter to 1 at -10 dBFS or louder. Value k covers the
/// samples from k / [fps] seconds.
List<double> levelsFromPcm(
  Uint8List pcm, {
  int sampleRate = levelSampleRate,
  required int fps,
}) {
  final samples = ByteData.sublistView(pcm);
  final count = pcm.lengthInBytes ~/ 2;
  final out = <double>[];
  for (var k = 0; k * sampleRate ~/ fps < count; k++) {
    final from = k * sampleRate ~/ fps;
    final to = math.min((k + 1) * sampleRate ~/ fps, count);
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

/// Plays the first input at a fifth of its volume under the second.
const underneathFilter =
    '[0:a:0]volume=0.2,aresample=48000[low];'
    '[1:a:0]aresample=48000[voice];'
    '[voice][low]amix=inputs=2:duration=longest:normalize=0,'
    'alimiter=limit=0.95[out]';

/// The extension for [video]'s picture with AAC sound.
String pictureCopyExtension(File video) =>
    const {
      '.mp4',
      '.m4v',
      '.mov',
      '.3gp',
    }.contains(p.extension(video.path).toLowerCase())
    ? '.mp4'
    : '.mkv';

abstract class MediaTools {
  /// Null when [file] cannot be read.
  Future<MediaStreams?> streams(File file);

  /// Copies [input] with its sound as AAC and, with [keepPicture], its picture
  /// as it is.
  Future<void> convertForPlayback(
    File input,
    File output, {
    required bool keepPicture,
    void Function(double seconds)? onTime,
  });

  /// In seconds, or null when [file] cannot be read.
  Future<double?> duration(File file);

  /// The bits per second of the first sound stream, else of the whole file, or
  /// null when neither is known.
  Future<int?> bitrate(File file);

  /// Stretches of half a second or more below -35 dB in the first sound stream.
  Future<List<Silence>> silences(File file);

  /// Writes the sound of [input] as mono 16 kHz Opus at 32 kbps, with rumble
  /// below 80 Hz cut and the loudness evened out. [onTime] gets the seconds
  /// written. Returns the silences in [output].
  Future<List<Silence>> prepareForTranscription(
    File input,
    File output, {
    void Function(double seconds)? onTime,
  });

  /// Writes the sound of [input] as raw 16-bit mono at 16 kHz. [onTime] gets
  /// the seconds written.
  Future<void> decodeForRecognition(
    File input,
    File output, {
    void Function(double seconds)? onTime,
  });

  /// Joins [inputs] end to end without re-encoding.
  Future<void> concat(List<File> inputs, File output);

  /// Mixes the sound of [inputs], all from their start, as AAC, or as mono 48
  /// kHz Opus through [speechFilter] with [speech]. Peaks are limited. [onTime]
  /// gets the seconds written. Returns each input's silences, where one that
  /// lasts to the end of an input ends at infinity.
  Future<List<List<Silence>>> mix(
    List<File> inputs,
    File output, {
    bool speech = false,
    void Function(double seconds)? onTime,
  });

  /// Copies [length] seconds of [input] from [start] without re-encoding. A
  /// null [length] runs to the end.
  Future<void> split(
    File input,
    File output, {
    required double start,
    double? length,
  });

  /// Writes [clip] of [input]. Sound alone is copied, and a [picture] is
  /// encoded again as H.264 with AAC sound, from [sound] when given. [onRetry]
  /// is called before it starts over with another encoder. [onProgress] runs
  /// from 0 to 1.
  Future<void> trim(
    File input,
    File output, {
    required Clip clip,
    required bool picture,
    SoundPart? sound,
    void Function()? onRetry,
    void Function(double done)? onProgress,
  });

  /// The loudness of [length] seconds of [file] from [start], [fps] values a
  /// second, as [levelsFromPcm] gives it.
  Future<List<double>> levels(
    File file, {
    required double start,
    required double length,
    required int fps,
    int sampleRate = levelSampleRate,
  });

  /// Writes a square H.264 and AAC MP4 of [size] pixels: [background], one raw
  /// RGBA picture, with [circle] over its middle and [band] over its bottom.
  /// [onRetry] is called before it starts over with another encoder.
  Future<void> encodeVideo({
    required Uint8List background,
    required int size,
    required Pictures circle,
    required Pictures? band,
    required double seconds,
    required SoundPart sound,
    required File output,
    void Function()? onRetry,
  });

  /// The size the first picture stream shows at once rotated, or null when
  /// there is none.
  Future<({int width, int height})?> videoSize(File file);

  /// Writes an H.264 and AAC MP4 of [video], or a [clip] of it, scaled to
  /// [width] by [height], with [band] over its bottom, [texts] at their place
  /// and [corner] over its top left, then [endCard]. [sound] replaces the
  /// video's own. [onRetry] is called before it starts over with another
  /// encoder.
  Future<void> burnSubtitles({
    required File video,
    required File output,
    required int width,
    required int height,
    required double seconds,
    required bool hasSound,
    Clip? clip,
    SoundPart? sound,
    Pictures? band,
    PlacedPictures? texts,
    CornerLogo? corner,
    EndCard? endCard,
    void Function()? onRetry,
  });

  /// Gives [read] a pipe with the picture of [video] scaled to [width] by
  /// [height], as raw RGB: [fps] stills a second, or the one at [at] seconds.
  /// Each still is what shows at its time. [read] reads to the end, or stops
  /// after [cancel].
  Future<T> readStills<T>(
    File video, {
    required int width,
    required int height,
    int? fps,
    double? at,
    double? length,
    required Future<T> Function(File pipe) read,
  });

  /// Encodes [pcm], raw 16-bit mono at [speechRate], as AAC.
  Future<void> encodeSpeech(File pcm, File output);

  Future<void> decodeSpeech(File input, File pcm);

  /// Writes [pcm] [speed] times as fast at the same pitch.
  Future<void> speedUpSpeech(File pcm, File output, double speed);

  /// Writes [recording] with [voice] as its sound, keeping its [picture] as it
  /// is, or as sound alone. [underneath] keeps its own sound quietly under the
  /// voice. Without a [picture], [clip] keeps only that part. [onTime] gets the
  /// seconds written.
  Future<void> addVoiceOver(
    File recording,
    File voice,
    File output, {
    required bool picture,
    required bool underneath,
    Clip? clip,
    void Function(double seconds)? onTime,
  });

  /// Stops the operation in progress, which then fails as cancelled.
  void cancel();

  /// Tools whose [cancel] stops only their own work.
  MediaTools fresh();
}

class FfmpegMediaTools implements MediaTools {
  _Run? _current;

  /// Whether the phone's H.264 encoder works, or null before it has been tried.
  static bool? _hardwareH264;

  /// AAC sound, with the index at the start of the file.
  static const _mp4 = [
    '-c:a',
    'aac',
    '-b:a',
    '160k',
    '-movflags',
    '+faststart',
  ];

  /// Null when [file] cannot be read.
  Future<MediaInformation?> _info(File file) => FfmpegRuns.instance.run(
    () async =>
        (await FFprobeKit.getMediaInformation(file.path)).getMediaInformation(),
  );

  /// The arguments that open [video] to decode its picture, with Android's
  /// decoder for AV1.
  Future<List<String>> _pictureInput(
    File video, [
    List<String> options = const [],
  ]) async => [
    if ((await streams(video))?.video == 'av1') ...[
      '-c:v',
      'av1_mediacodec',
      '-ndk_codec',
      '1',
    ],
    ...options,
    '-i',
    video.path,
  ];

  @override
  Future<double?> duration(File file) async {
    final raw = (await _info(file))?.getDuration();
    return raw == null ? null : double.tryParse(raw);
  }

  @override
  Future<int?> bitrate(File file) async {
    final info = await _info(file);
    if (info == null) return null;
    final sound = info
        .getStreams()
        .where((s) => s.getType() == 'audio')
        .firstOrNull;
    return int.tryParse(sound?.getBitrate() ?? '') ??
        int.tryParse(info.getBitrate() ?? '');
  }

  @override
  Future<List<Silence>> prepareForTranscription(
    File input,
    File output, {
    void Function(double seconds)? onTime,
  }) async {
    final log = await _run(
      [
        '-i',
        input.path,
        '-map',
        '0:a:0',
        '-af',
        '$speechFilter,silencedetect=noise=-35dB:d=0.5',
        '-ac',
        '1',
        '-ar',
        '16000',
        '-c:a',
        'libopus',
        '-b:a',
        '32k',
        output.path,
      ],
      'preparing the audio',
      logLevel: 'info',
      onTime: onTime,
    );
    return parseSilences(log);
  }

  @override
  Future<void> decodeForRecognition(
    File input,
    File output, {
    void Function(double seconds)? onTime,
  }) => _run(
    [
      '-i',
      input.path,
      '-map',
      '0:a:0',
      '-ac',
      '1',
      '-ar',
      '16000',
      '-f',
      's16le',
      output.path,
    ],
    'preparing the audio',
    onTime: onTime,
  );

  @override
  Future<MediaStreams?> streams(File file) async {
    final info = await _info(file);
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
    void Function(double seconds)? onTime,
  }) {
    return _run(
      [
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
      ],
      'converting for playback',
      onTime: onTime,
    );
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

  static const _pcm = ['-f', 's16le', '-ar', '$speechRate', '-ac', '1'];

  @override
  Future<void> encodeSpeech(File pcm, File output) => _run([
    ..._pcm,
    '-i',
    pcm.path,
    '-c:a',
    'aac',
    '-b:a',
    '64k',
    output.path,
  ], 'saving the voice-over');

  @override
  Future<void> decodeSpeech(File input, File pcm) =>
      _run(['-i', input.path, ..._pcm, pcm.path], 'reading the voice-over');

  @override
  Future<void> speedUpSpeech(File pcm, File output, double speed) => _run([
    ..._pcm,
    '-i',
    pcm.path,
    '-af',
    'atempo=${speed.toStringAsFixed(4)}',
    ..._pcm,
    output.path,
  ], 'speeding up the speech');

  @override
  Future<void> addVoiceOver(
    File recording,
    File voice,
    File output, {
    required bool picture,
    required bool underneath,
    Clip? clip,
    void Function(double seconds)? onTime,
  }) async {
    final mix = underneath && (await streams(recording))?.audio != null;
    await _run(
      [
        ..._clipArgs(clip),
        '-i',
        recording.path,
        ..._clipArgs(clip),
        '-i',
        voice.path,
        if (mix) ...[
          '-filter_complex',
          underneathFilter,
          '-map',
          '[out]',
          '-c:a',
          'aac',
          '-b:a',
          '128k',
        ] else ...[
          '-map',
          '1:a:0',
          '-c:a',
          'copy',
        ],
        if (picture) ...['-map', '0:v:0', '-c:v', 'copy'],
        '-sn',
        '-dn',
        output.path,
      ],
      'adding the voice-over',
      onTime: onTime,
    );
  }

  /// Returns ffmpeg's log.
  Future<String> _run(
    List<String> arguments,
    String what, {
    String logLevel = 'error',
    void Function(double seconds)? onTime,
  }) async {
    final run = _current = _Run();
    try {
      return await FfmpegRuns.instance.run(
        () => _runNow(run, arguments, what, logLevel, onTime),
        cancelled: run.cancelled.future,
      );
    } finally {
      if (_current == run) _current = null;
    }
  }

  Future<String> _runNow(
    _Run run,
    List<String> arguments,
    String what,
    String logLevel,
    void Function(double seconds)? onTime,
  ) async {
    void throwIfCancelled() {
      if (run.cancelled.isCompleted) throw const MediaException('cancelled');
    }

    throwIfCancelled();
    final done = Completer<void>();
    final session = await FFmpegSession.create(
      ['-hide_banner', '-loglevel', logLevel, '-y', ...arguments],
      (_) => done.complete(),
      null,
      onTime == null ? null : (s) => onTime(s.getTime() / 1000),
    );
    throwIfCancelled();
    run.id = session.getSessionId();
    await FFmpegKitConfig.asyncFFmpegExecute(session);
    await done.future;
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
  Future<List<List<Silence>>> mix(
    List<File> inputs,
    File output, {
    bool speech = false,
    void Function(double seconds)? onTime,
  }) async {
    final dir = Directory.systemTemp.createTempSync('mix');
    try {
      final files = [
        for (var i = 0; i < inputs.length; i++) File('${dir.path}/$i.txt'),
      ];
      await _run(
        [
          for (final input in inputs) ...['-i', input.path],
          '-filter_complex',
          mixFilter([for (final f in files) f.path], speech: speech),
          '-vn',
          if (speech) ...[
            '-ac',
            '1',
            '-ar',
            '48000',
            '-c:a',
            'libopus',
            '-b:a',
            '30k',
            '-vbr',
            'constrained',
          ] else ...[
            '-c:a',
            'aac',
            '-b:a',
            '128k',
          ],
          output.path,
        ],
        'mixing',
        onTime: onTime,
      );
      return [
        for (final f in files)
          f.existsSync()
              ? parseSilences(f.readAsStringSync(), end: double.infinity)
              : const <Silence>[],
      ];
    } finally {
      dir.deleteSync(recursive: true);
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
  Future<void> trim(
    File input,
    File output, {
    required Clip clip,
    required bool picture,
    SoundPart? sound,
    void Function()? onRetry,
    void Function(double done)? onProgress,
  }) async {
    void time(double seconds) =>
        onProgress?.call((seconds / clip.length).clamp(0.0, 1.0));
    if (!picture) {
      await _run(
        [
          ..._clipArgs(clip),
          '-i',
          input.path,
          '-map',
          '0:a:0',
          '-c',
          'copy',
          output.path,
        ],
        'trimming',
        onTime: time,
      );
      return;
    }
    final size = await videoSize(input);
    final source = await _videoBitrate(input);
    final opened = await _pictureInput(input, _clipArgs(clip));
    await _withEncoder(
      (size?.width ?? 1280) * (size?.height ?? 720),
      output,
      onRetry,
      sourceBitrate: source,
      (codec) => _run(
        [
          ...opened,
          if (sound != null) ..._soundInput(sound),
          '-map',
          '0:v:0',
          '-map',
          sound == null ? '0:a:0?' : '1:a:0',
          ...codec,
          ..._mp4,
          output.path,
        ],
        'trimming',
        onTime: time,
      ),
    );
  }

  List<String> _soundInput(SoundPart sound) => [
    ..._clipArgs(sound.clip),
    '-i',
    sound.file.path,
  ];

  /// Input options that read only [clip].
  List<String> _clipArgs(Clip? clip) => clip == null
      ? const []
      : [
          '-ss',
          clip.start.toStringAsFixed(3),
          '-t',
          clip.length.toStringAsFixed(3),
        ];

  @override
  Future<List<double>> levels(
    File file, {
    required double start,
    required double length,
    required int fps,
    int sampleRate = levelSampleRate,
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
        '$sampleRate',
        '-f',
        's16le',
        out.path,
      ], 'measuring loudness');
      return await _measure(await out.readAsBytes(), sampleRate, fps);
    } finally {
      if (out.existsSync()) out.deleteSync();
    }
  }

  @override
  Future<void> encodeVideo({
    required Uint8List background,
    required int size,
    required Pictures circle,
    required Pictures? band,
    required double seconds,
    required SoundPart sound,
    required File output,
    void Function()? onRetry,
  }) => _withEncoder(
    size * size,
    output,
    onRetry,
    (codec) => _withFramePipes(
      [
        Pictures(
          () => Stream.value(background),
          width: size,
          height: size,
          fps: 1,
        ),
        circle,
        ?band,
      ],
      (pictures, _) => [
        ..._filterThreads,
        ...pictures,
        ..._soundInput(sound),
        '-filter_complex',
        audioVideoFilter(
          size: size,
          circleSize: circle.width,
          bandHeight: band?.height ?? 0,
          fps: circle.fps,
          seconds: seconds,
          pixelFormat: _pixelFormat(codec),
        ),
        '-map',
        '[out]',
        '-map',
        '${band == null ? 2 : 3}:a:0',
        ...codec,
        ..._mp4,
        output.path,
      ],
    ),
  );

  @override
  Future<({int width, int height})?> videoSize(File file) async {
    final info = await _info(file);
    final picture = info
        ?.getStreams()
        .where((s) => s.getType() == 'video')
        .firstOrNull;
    final width = picture?.getWidth();
    final height = picture?.getHeight();
    if (width == null || height == null) return null;
    final turned = _rotation(picture!.getAllProperties()) % 180 != 0;
    return turned
        ? (width: height, height: width)
        : (width: width, height: height);
  }

  /// The bits per second of the first picture stream, else of the whole file
  /// less its sound, or null when neither is known.
  Future<int?> _videoBitrate(File file) async {
    final info = await _info(file);
    if (info == null) return null;
    int? rateOf(String type) => int.tryParse(
      info
              .getStreams()
              .where((s) => s.getType() == type)
              .firstOrNull
              ?.getBitrate() ??
          '',
    );
    final picture = rateOf('video');
    if (picture != null) return picture;
    final total = int.tryParse(info.getBitrate() ?? '');
    if (total == null) return null;
    return total - (rateOf('audio') ?? 0);
  }

  /// In degrees.
  int _rotation(Map<dynamic, dynamic>? properties) {
    final sideData = properties?['side_data_list'];
    if (sideData is List) {
      for (final entry in sideData) {
        if (entry is Map && entry['rotation'] is num) {
          return (entry['rotation'] as num).round();
        }
      }
    }
    final tags = properties?['tags'];
    if (tags is Map) return int.tryParse('${tags['rotate']}') ?? 0;
    return 0;
  }

  @override
  Future<void> burnSubtitles({
    required File video,
    required File output,
    required int width,
    required int height,
    required double seconds,
    required bool hasSound,
    Clip? clip,
    SoundPart? sound,
    Pictures? band,
    PlacedPictures? texts,
    CornerLogo? corner,
    EndCard? endCard,
    void Function()? onRetry,
  }) async {
    var next = 1;
    final bandInput = band == null ? null : next++;
    final textsInput = texts == null ? null : next++;
    final cardInput = endCard == null ? null : next++;
    final cornerInput = corner == null ? null : next++;
    final jingleInput = endCard == null ? null : next++;
    final soundInput = sound == null ? 0 : next++;
    final source = await _videoBitrate(video);
    final opened = await _pictureInput(video, _clipArgs(clip));
    return _withEncoder(
      width * height,
      output,
      onRetry,
      sourceBitrate: source,
      (codec) => _withFramePipes(
        [?band, ?texts?.pictures, ?endCard?.pictures, ?corner?.pictures],
        jingle: endCard?.jingle,
        (pictures, jingle) => [
          ..._filterThreads,
          ...opened,
          ...pictures,
          if (jingle != null) ...['-f', 'ogg', '-i', jingle],
          if (sound != null) ..._soundInput(sound),
          '-filter_complex',
          videoSubtitlesFilter(
            width: width,
            height: height,
            pixelFormat: _pixelFormat(codec),
            band: band?.height ?? 0,
            bandInput: bandInput,
            textsInput: textsInput,
            textsAt: (left: texts?.left ?? 0, top: texts?.top ?? 0),
            cornerInput: cornerInput,
            cornerMargin: corner?.margin ?? 0,
            cardInput: cardInput,
            jingleInput: jingleInput,
            leadSeconds: seconds,
            hasSound: hasSound,
            soundInput: soundInput,
          ),
          '-map',
          '[out]',
          if (endCard != null) ...['-map', '[sound]'],
          if (endCard == null && hasSound) ...['-map', '$soundInput:a:0'],
          ...codec,
          ..._mp4,
          output.path,
        ],
      ),
    );
  }

  /// Runs [encode] with the phone's H.264 encoder, then with ffmpeg's MPEG-4
  /// encoder when that fails or leaves [output] without a picture. Once only
  /// MPEG-4 has worked, later calls go straight to it.
  Future<void> _withEncoder(
    int pixels,
    File output,
    void Function()? onRetry,
    Future<void> Function(List<String> codec) encode, {
    int? sourceBitrate,
  }) async {
    final bits = videoBitrate(pixels, sourceBitrate);
    final mpeg4 = [
      '-c:v',
      'mpeg4',
      ...sourceBitrate == null ? ['-q:v', '3'] : ['-b:v', '$bits'],
      '-pix_fmt',
      'yuv420p',
    ];
    if (_hardwareH264 == false) return encode(mpeg4);
    try {
      await encode([
        '-c:v',
        'h264_mediacodec',
        '-b:v',
        '$bits',
        '-g',
        '48',
        '-pix_fmt',
        'nv12',
      ]);
      if ((await streams(output))?.video == null) {
        throw const MediaException('the encoder wrote no picture');
      }
      _hardwareH264 = true;
    } on MediaException catch (e) {
      if (e.message == 'cancelled') rethrow;
      onRetry?.call();
      await encode(mpeg4);
      _hardwareH264 = false;
    }
  }

  /// Runs ffmpeg with [pictures] and [jingle] each written into a pipe while it
  /// runs. Fails when ffmpeg stops reading before the last picture.
  Future<void> _withFramePipes(
    List<Pictures> pictures,
    List<String> Function(List<String> pictures, String? jingle) arguments, {
    Uint8List? jingle,
  }) async {
    final streams = [
      for (final p in pictures) p.frames(),
      if (jingle != null) Stream.value(jingle),
    ];
    final pipes = <String>[];
    try {
      for (final _ in streams) {
        final pipe = await FFmpegKitConfig.registerNewFFmpegPipe();
        if (pipe == null) {
          throw const MediaException('making the video failed');
        }
        pipes.add(pipe);
      }
      var finished = false;
      final done = _run(
        arguments([
          for (final (i, p) in pictures.indexed) ...p._input(pipes[i]),
        ], jingle == null ? null : pipes.last),
        'making the video',
      ).whenComplete(() => finished = true);

      Future<bool> feed(String pipe, Stream<Uint8List> stream) async {
        final opening = File(pipe).open(mode: FileMode.writeOnly);
        await Future.any([opening, done.catchError((_) => '')]);
        if (finished) {
          final reader = await File(pipe).open();
          await reader.close();
          await (await opening).close();
          return false;
        }
        final sink = await opening;
        try {
          await for (final frame in stream) {
            if (finished) return false;
            await sink.writeFrom(frame);
          }
          return true;
        } on FileSystemException {
          // ffmpeg stopped reading. Its own error is reported below.
          return false;
        } finally {
          await sink.close().catchError((_) => sink);
        }
      }

      final fed = await Future.wait([
        for (final (i, stream) in streams.indexed) feed(pipes[i], stream),
      ]);
      await done;
      if (fed.contains(false)) {
        throw const MediaException(
          'making the video failed: the encoder stopped',
        );
      }
    } finally {
      for (final pipe in pipes) {
        await FFmpegKitConfig.closeFFmpegPipe(pipe);
      }
    }
  }

  @override
  Future<T> readStills<T>(
    File video, {
    required int width,
    required int height,
    int? fps,
    double? at,
    double? length,
    required Future<T> Function(File pipe) read,
  }) async {
    final path = await FFmpegKitConfig.registerNewFFmpegPipe();
    if (path == null) throw const MediaException('reading the video failed');
    final pipe = File(path);
    // Opening a pipe both ways never waits, and frees whoever waits for its
    // other end.
    Future<void> release() async =>
        (await pipe.open(mode: FileMode.write)).close();
    var wasRead = false;
    try {
      final opened = await _pictureInput(video, [
        if (at != null) ...['-ss', '$at'],
        if (length != null) ...['-t', '$length'],
      ]);
      final writing =
          _run([
            ...opened,
            '-map',
            '0:v:0',
            '-vf',
            [
              if (fps != null) 'fps=$fps:round=up',
              'scale=$width:$height',
              'format=rgb24',
            ].join(','),
            if (fps == null) ...['-frames:v', '1'],
            '-f',
            'rawvideo',
            path,
          ], 'reading the video').whenComplete(() async {
            while (!wasRead) {
              await release();
              await Future<void>.delayed(const Duration(milliseconds: 100));
            }
          });
      writing.ignore();
      final T result;
      try {
        result = await read(pipe).whenComplete(() => wasRead = true);
      } catch (_) {
        cancel();
        await release();
        rethrow;
      }
      await writing;
      return result;
    } finally {
      await FFmpegKitConfig.closeFFmpegPipe(path);
    }
  }

  @override
  MediaTools fresh() => FfmpegMediaTools();

  @override
  void cancel() {
    final run = _current;
    if (run == null) return;
    if (!run.cancelled.isCompleted) run.cancelled.complete();
    if (run.id case final id?) FFmpegKit.cancel(id);
  }
}

/// A run of ffmpeg.
class _Run {
  /// Null until it starts.
  int? id;
  final cancelled = Completer<void>();
}
