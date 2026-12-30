import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:path/path.dart' as p;

import 'speech.dart';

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

/// [length] seconds of a recording from [start].
typedef Clip = ({double start, double length});

final _silenceStart = RegExp(r'silence_start[:=] ?(-?[\d.]+)');
final _silenceEnd = RegExp(r'silence_end[:=] ?([\d.]+)');

/// The silences `silencedetect` reports in [log], from its log lines or the
/// frame metadata `ametadata` prints. A silence still running at the end of
/// the file ends at [end], or is left out when [end] is null.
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

/// The loudness under which [FfmpegMediaTools.mix] counts a track as silent.
const trackSilenceNoise = '-40dB';

/// The filters that clean up speech.
const speechFilter = 'highpass=f=80,dynaudnorm';

/// The filter graph that mixes as many inputs as there are [silenceFiles],
/// printing each input's silences to its file, then applies [speechFilter]
/// when [speech] is set.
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

/// The filter graph that lays a [circleSize] circle stream (input 1) in
/// the middle of a [size] square background picture (input 0), and a
/// [bandHeight] subtitle band (input 2) along its bottom when there is one,
/// for [seconds] at [fps], in YUV, ending in [pixelFormat].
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

/// The filter graph that scales a video (input 0) to [width] by [height]
/// and lays over it a [band] pixel subtitle band from input [bandInput]
/// along the bottom and a corner logo from input [cornerInput] at
/// [cornerMargin] from the top left, in YUV, ending in [pixelFormat]. The
/// end card's pictures from input [cardInput] follow, fading in. Under
/// the card, the sound is padded by [endSeconds] of silence when [hasSound],
/// or the end card's jingle from input [jingleInput] plays. Without sound,
/// the jingle starts [leadSeconds] in, after the video. The sound is input
/// [soundInput]'s.
String videoSubtitlesFilter({
  required int width,
  required int height,
  required String pixelFormat,
  int band = 0,
  int? bandInput,
  int? cornerInput,
  int cornerMargin = 0,
  int? cardInput,
  double endSeconds = 0,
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
  if (cornerInput != null) {
    graph.add(
      '[$picture][$cornerInput:v]overlay=$cornerMargin:$cornerMargin:'
      'eof_action=repeat:format=yuv420[marked]',
    );
    picture = 'marked';
  }
  graph.add('[$picture]format=$pixelFormat[main]');
  if (cardInput != null) {
    graph.addAll([
      '[$cardInput:v]format=yuv420p,fps=30,setsar=1,'
          'fade=t=in:st=0:d=0.4,format=$pixelFormat[card]',
      '[main][card]concat=n=2:v=1:a=0,settb=1/60000[out]',
    ]);
    if (jingleInput != null) {
      const stereo = 'aformat=sample_rates=48000:channel_layouts=stereo';
      graph.addAll(
        hasSound
            ? [
                '[$soundInput:a:0]$stereo[speech]',
                '[$jingleInput:a]$stereo[jingle]',
                '[speech][jingle]concat=n=2:v=0:a=1[sound]',
              ]
            : [
                '[$jingleInput:a]$stereo,'
                    'adelay=delays=${(leadSeconds * 1000).round()}:all=1[sound]',
              ],
      );
    } else if (hasSound) {
      graph.add('[$soundInput:a:0]apad=pad_dur=$endSeconds[sound]');
    }
  } else {
    graph.add('[main]settb=1/60000[out]');
  }
  return graph.join(';');
}

/// The ffmpeg options that run filter graphs on up to four threads.
List<String> get _filterThreads => [
  '-filter_complex_threads',
  '${math.min(4, Platform.numberOfProcessors)}',
];

/// The pixel format [codec]'s arguments ask for.
String _pixelFormat(List<String> codec) => codec[codec.indexOf('-pix_fmt') + 1];

/// [levelsFromPcm] on another isolate.
Future<List<double>> _measure(Uint8List pcm, int sampleRate, int fps) =>
    Isolate.run(() => levelsFromPcm(pcm, sampleRate: sampleRate, fps: fps));

/// The bits per second to encode a picture of [pixels] a frame at: 3 a
/// pixel and at least 2 Mbps, or a quarter above [source], the bitrate of
/// the video it comes from, when that is lower, and at least 1 Mbps.
int videoBitrate(int pixels, int? source) {
  final most = math.max(2000000, pixels * 3);
  if (source == null || source <= 0) return most;
  return (source * 1.25).round().clamp(1000000, most);
}

/// A sample rate for loudness that video frames divide exactly: 100
/// samples a frame at 24 frames a second.
const videoLevelSampleRate = 2400;

/// The sample rate [MediaTools.levels] decodes at unless told otherwise.
const levelSampleRate = 8000;

/// The loudness of 16-bit little-endian mono [pcm] at [sampleRate], [fps]
/// values a second, each from 0 at -50 dBFS or quieter to 1 at -10 dBFS or
/// louder. Value k covers the samples from k / [fps] seconds, so the
/// values keep time with the sound however [sampleRate] divides.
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

/// The ffmpeg filter that plays the first input's sound at a fifth of its
/// volume under the second's.
const underneathFilter =
    '[0:a:0]volume=0.2,aresample=48000[low];'
    '[1:a:0]aresample=48000[voice];'
    '[voice][low]amix=inputs=2:duration=longest:normalize=0,'
    'alimiter=limit=0.95[out]';

/// The extension of a copy that keeps the picture of [video] as it is and
/// gets AAC sound.
String pictureCopyExtension(File video) =>
    const {
      '.mp4',
      '.m4v',
      '.mov',
      '.3gp',
    }.contains(p.extension(video.path).toLowerCase())
    ? '.mp4'
    : '.mkv';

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
    void Function(double seconds)? onTime,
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
  /// 32 kbps. [onTime] gets how many seconds of [input] are written.
  /// Returns the silences in [output], as [silences] finds them.
  Future<List<Silence>> prepareForTranscription(
    File input,
    File output, {
    void Function(double seconds)? onTime,
  });

  /// Writes the first sound stream of [input] to [output] as raw 16-bit mono
  /// at 16 kHz. [onTime] gets how many seconds of [input] are written.
  Future<void> decodeForRecognition(
    File input,
    File output, {
    void Function(double seconds)? onTime,
  });

  /// Joins [inputs] end to end into [output] without re-encoding.
  Future<void> concat(List<File> inputs, File output);

  /// Plays the sound of [inputs] over each other, all from their start, into
  /// [output] as AAC, as long as the longest. Each keeps its own volume, and
  /// peaks where they add up are limited. With [speech], the output goes
  /// through [speechFilter] into mono 48 kHz Opus at 30 kbps.
  /// [onTime] gets how many seconds are written. Returns each input's
  /// silences, in the order of [inputs]. A silence that lasts to the end of
  /// an input ends at infinity.
  Future<List<List<Silence>>> mix(
    List<File> inputs,
    File output, {
    bool speech = false,
    void Function(double seconds)? onTime,
  });

  /// Copies [length] seconds of [input] from [start] into [output] without
  /// re-encoding. Copies to the end when [length] is null.
  Future<void> split(
    File input,
    File output, {
    required double start,
    double? length,
  });

  /// Writes [clip] of [input] to [output]. Sound alone is copied as it is.
  /// With a [picture], the picture is encoded as H.264 and the first sound
  /// stream as AAC, so the cut falls where asked. The sound comes from
  /// [soundClip] of [sound] instead when given. [onRetry] is called before
  /// it starts over with another encoder. [onProgress] gets how much is
  /// written, from 0 to 1.
  Future<void> trim(
    File input,
    File output, {
    required Clip clip,
    required bool picture,
    File? sound,
    Clip? soundClip,
    void Function()? onRetry,
    void Function(double done)? onProgress,
  });

  /// The loudness of [length] seconds of [file]'s first sound stream from
  /// [start], [fps] values a second, as [levelsFromPcm] gives it, measured
  /// at [sampleRate].
  Future<List<double>> levels(
    File file, {
    required double start,
    required double length,
    required int fps,
    int sampleRate = levelSampleRate,
  });

  /// Writes an MP4 to [output], [size] pixels square at [fps] a second and
  /// [seconds] long, as H.264 with the first sound stream of [audio] as
  /// AAC, only its [clip] when given. The picture is [background], one raw
  /// RGBA picture, with the raw RGBA pictures [circle] gives, [circleSize]
  /// pixels square at [fps] a second, laid over its middle, and the ones
  /// [band] gives, [bandHeight] pixels tall at [bandFps] a second, over its
  /// bottom, or none when [bandHeight] is 0. Both have straight alpha.
  /// [circle] and [band] may be called again to start over with another
  /// encoder, after [onRetry] is called.
  Future<void> encodeVideo({
    required Uint8List background,
    required Stream<Uint8List> Function() circle,
    required int circleSize,
    required Stream<Uint8List> Function() band,
    required int bandHeight,
    required int bandFps,
    required int size,
    required int fps,
    required double seconds,
    required File audio,
    required File output,
    Clip? clip,
    void Function()? onRetry,
  });

  /// The width and height [file]'s first picture stream shows at, turned
  /// as it plays, or null when it has none.
  Future<({int width, int height})?> videoSize(File file);

  /// Writes an MP4 to [output] of [video], only its [clip] when given,
  /// scaled to [width] by [height] with a band [band] pixels tall laid over
  /// its bottom, or none when [band] is 0. [frames] gives the band's raw
  /// RGBA pictures, with straight alpha, at [fps] a second. With [corner],
  /// raw RGBA pictures [cornerSize] pixels square at [cornerFps] a second,
  /// they sit [cornerMargin] pixels in from the top left. With [endCard],
  /// raw RGBA pictures of the full size at [endFps] a second, lasting
  /// [endSeconds], it follows, faded in, with [jingle], an Ogg Opus clip
  /// as long as the card, under it. The picture is H.264 and the first
  /// sound stream, when [hasSound], AAC. Without sound, the jingle is the
  /// only sound, after [leadSeconds] of silence. With no jingle, the sound
  /// is silent under the end card. The sound comes from [soundClip] of
  /// [sound] instead of [video] when given.
  /// [frames], [endCard] and [corner] may be called again to start over with
  /// another encoder, after [onRetry] is called.
  Future<void> burnSubtitles({
    required File video,
    required File output,
    required int width,
    required int height,
    required int band,
    required int fps,
    required Stream<Uint8List> Function() frames,
    required bool hasSound,
    Clip? clip,
    File? sound,
    Clip? soundClip,
    Stream<Uint8List> Function()? endCard,
    int endFps = 30,
    double endSeconds = 0,
    Uint8List? jingle,
    double leadSeconds = 0,
    Stream<Uint8List> Function()? corner,
    int cornerSize = 0,
    int cornerMargin = 0,
    int cornerFps = 30,
    void Function()? onRetry,
  });

  /// Writes [pcm], raw 16-bit mono samples at [speechRate], to [output] as
  /// AAC.
  Future<void> encodeSpeech(File pcm, File output);

  /// Writes the sound of [input] to [pcm] as [encodeSpeech] takes it.
  Future<void> decodeSpeech(File input, File pcm);

  /// Writes [pcm], as [encodeSpeech] takes it, to [output] [speed] times as
  /// fast at the same pitch.
  Future<void> speedUpSpeech(File pcm, File output, double speed);

  /// Writes [recording] with [voice] as its sound to [output], keeping its
  /// [picture] as it is, or as sound alone. With [underneath], the
  /// recording's own sound plays quietly under the voice. Without a
  /// [picture], [clip] keeps only that part. [onTime] gets how many seconds
  /// are written.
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

  /// Media tools of their own for one job, so that cancelling it stops
  /// only that job's work.
  MediaTools fresh();
}

class FfmpegMediaTools implements MediaTools {
  int? _sessionId;

  /// Whether the phone's H.264 encoder has worked in this run of the app,
  /// or null before it has been tried.
  static bool? _hardwareH264;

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

  /// Runs ffmpeg with [arguments] and returns its log.
  Future<String> _run(
    List<String> arguments,
    String what, {
    String logLevel = 'error',
    void Function(double seconds)? onTime,
  }) async {
    final done = Completer<void>();
    final session = await FFmpegKit.executeWithArgumentsAsync(
      ['-hide_banner', '-loglevel', logLevel, '-y', ...arguments],
      (_) => done.complete(),
      null,
      onTime == null ? null : (s) => onTime(s.getTime() / 1000),
    );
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
    File? sound,
    Clip? soundClip,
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
    await _withEncoder(
      (size?.width ?? 1280) * (size?.height ?? 720),
      output,
      onRetry,
      sourceBitrate: source,
      (codec) => _run(
        [
          ..._clipArgs(clip),
          '-i',
          input.path,
          if (sound != null) ...[..._clipArgs(soundClip), '-i', sound.path],
          '-map',
          '0:v:0',
          '-map',
          sound == null ? '0:a:0?' : '1:a:0',
          ...codec,
          '-c:a',
          'aac',
          '-b:a',
          '160k',
          '-movflags',
          '+faststart',
          output.path,
        ],
        'trimming',
        onTime: time,
      ),
    );
  }

  /// Input options that read only [clip] of the next input.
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
    required Stream<Uint8List> Function() circle,
    required int circleSize,
    required Stream<Uint8List> Function() band,
    required int bandHeight,
    required int bandFps,
    required int size,
    required int fps,
    required double seconds,
    required File audio,
    required File output,
    Clip? clip,
    void Function()? onRetry,
  }) {
    final banded = bandHeight > 0;
    List<String> raw(String pipe, int w, int h, int rate) => [
      '-f',
      'rawvideo',
      '-pix_fmt',
      'rgba',
      '-s',
      '${w}x$h',
      '-r',
      '$rate',
      '-i',
      pipe,
    ];
    return _withEncoder(
      size * size,
      output,
      onRetry,
      (codec) => _withFramePipes(
        (pipes) => [
          ..._filterThreads,
          ...raw(pipes[0], size, size, 1),
          ...raw(pipes[1], circleSize, circleSize, fps),
          if (banded) ...raw(pipes[2], size, bandHeight, bandFps),
          ..._clipArgs(clip),
          '-i',
          audio.path,
          '-filter_complex',
          audioVideoFilter(
            size: size,
            circleSize: circleSize,
            bandHeight: bandHeight,
            fps: fps,
            seconds: seconds,
            pixelFormat: _pixelFormat(codec),
          ),
          '-map',
          '[out]',
          '-map',
          '${banded ? 3 : 2}:a:0',
          ...codec,
          '-c:a',
          'aac',
          '-b:a',
          '160k',
          '-movflags',
          '+faststart',
          output.path,
        ],
        [Stream.value(background), circle(), if (banded) band()],
      ),
    );
  }

  @override
  Future<({int width, int height})?> videoSize(File file) async {
    final info = (await FFprobeKit.getMediaInformation(file.path))
        .getMediaInformation();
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

  /// The bits per second of [file]'s first picture stream, else of the
  /// whole file less its sound, or null when neither is known.
  Future<int?> _videoBitrate(File file) async {
    final info = (await FFprobeKit.getMediaInformation(file.path))
        .getMediaInformation();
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

  /// The rotation in degrees a video stream's [properties] give it.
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
    required int band,
    required int fps,
    required Stream<Uint8List> Function() frames,
    required bool hasSound,
    Clip? clip,
    File? sound,
    Clip? soundClip,
    Stream<Uint8List> Function()? endCard,
    int endFps = 30,
    double endSeconds = 0,
    Uint8List? jingle,
    double leadSeconds = 0,
    Stream<Uint8List> Function()? corner,
    int cornerSize = 0,
    int cornerMargin = 0,
    int cornerFps = 30,
    void Function()? onRetry,
  }) async {
    var next = 1;
    final bandInput = band > 0 ? next++ : null;
    final cardInput = endCard != null ? next++ : null;
    final cornerInput = corner != null ? next++ : null;
    final jingleInput = endCard != null && jingle != null ? next++ : null;
    final soundInput = sound == null ? 0 : next++;
    final soundMap = cardInput == null
        ? (hasSound ? '$soundInput:a:0' : null)
        : (hasSound || jingleInput != null ? '[sound]' : null);
    List<String> raw(String pipe, int w, int h, int rate) => [
      '-f',
      'rawvideo',
      '-pix_fmt',
      'rgba',
      '-s',
      '${w}x$h',
      '-r',
      '$rate',
      '-i',
      pipe,
    ];
    final source = await _videoBitrate(video);
    return _withEncoder(
      width * height,
      output,
      onRetry,
      sourceBitrate: source,
      (codec) => _withFramePipes(
        (pipes) => [
          ..._filterThreads,
          ..._clipArgs(clip),
          '-i',
          video.path,
          if (bandInput != null) ...raw(pipes[bandInput - 1], width, band, fps),
          if (cardInput != null)
            ...raw(pipes[cardInput - 1], width, height, endFps),
          if (cornerInput != null)
            ...raw(pipes[cornerInput - 1], cornerSize, cornerSize, cornerFps),
          if (jingleInput != null) ...[
            '-f',
            'ogg',
            '-i',
            pipes[jingleInput - 1],
          ],
          if (sound != null) ...[..._clipArgs(soundClip), '-i', sound.path],
          '-filter_complex',
          videoSubtitlesFilter(
            width: width,
            height: height,
            pixelFormat: _pixelFormat(codec),
            band: band,
            bandInput: bandInput,
            cornerInput: cornerInput,
            cornerMargin: cornerMargin,
            cardInput: cardInput,
            endSeconds: endSeconds,
            jingleInput: jingleInput,
            leadSeconds: leadSeconds,
            hasSound: hasSound,
            soundInput: soundInput,
          ),
          '-map',
          '[out]',
          if (soundMap != null) ...['-map', soundMap],
          ...codec,
          '-c:a',
          'aac',
          '-b:a',
          '160k',
          '-movflags',
          '+faststart',
          output.path,
        ],
        [
          if (bandInput != null) frames(),
          if (endCard != null) endCard(),
          if (corner != null) corner(),
          if (jingleInput != null) Stream.value(jingle!),
        ],
      ),
    );
  }

  /// Runs [encode] with the phone's H.264 encoder at a bitrate for
  /// [pixels] a frame, or near [sourceBitrate] when the picture comes from
  /// a video, as [videoBitrate] gives it. Then with ffmpeg's MPEG-4 encoder
  /// if that fails or leaves [output] without a picture, calling [onRetry]
  /// before it starts over. Once H.264 has failed where MPEG-4 then
  /// worked, later calls go straight to MPEG-4.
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

  /// Runs ffmpeg with the arguments [arguments] gives for one pipe per
  /// stream in [streams], writing each stream into its pipe while it runs.
  /// Fails when ffmpeg stops reading before the last picture.
  Future<void> _withFramePipes(
    List<String> Function(List<String> pipes) arguments,
    List<Stream<Uint8List>> streams,
  ) async {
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
        arguments(pipes),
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
  MediaTools fresh() => FfmpegMediaTools();

  @override
  void cancel() {
    final id = _sessionId;
    if (id != null) FFmpegKit.cancel(id);
  }
}
