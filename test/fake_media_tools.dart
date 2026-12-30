import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:thoth/media_tools.dart';
import 'package:thoth/tiny_asr.dart';

/// Media tools over text files: a file's length is its character count,
/// joining concatenates text and splitting takes a substring.
class FakeMediaTools implements MediaTools {
  final calls = <String>[];
  bool cancelled = false;
  String? failOn;

  void _record(String call) {
    calls.add(call);
    if (failOn != null && call.startsWith(failOn!)) {
      throw const MediaException('boom');
    }
  }

  /// What [streams] reports, by file name. Other files read as AAC sound
  /// with an H.264 picture in an MP4.
  final streamsByName = <String, MediaStreams?>{};

  @override
  Future<MediaStreams?> streams(File file) async {
    final name = p.basename(file.path);
    _record('streams $name');
    if (streamsByName.containsKey(name)) return streamsByName[name];
    return (format: 'mov,mp4,m4a,3gp,3g2,mj2', audio: 'aac', video: 'h264');
  }

  /// Holds [convertForPlayback] until it completes, when set.
  Completer<void>? convertHold;

  @override
  Future<void> convertForPlayback(
    File input,
    File output, {
    required bool keepPicture,
    void Function(double seconds)? onTime,
  }) async {
    onTime?.call(5);
    _record(
      'convert ${p.basename(input.path)} ${keepPicture ? 'picture' : 'sound'}',
    );
    await convertHold?.future;
    output.writeAsStringSync('playable ${input.readAsStringSync()}');
  }

  @override
  Future<double?> duration(File file) async {
    _record('duration ${p.basename(file.path)}');
    return file.existsSync() ? file.readAsStringSync().length.toDouble() : null;
  }

  /// What [bitrate] reports, by file name. Other files read as 128 kbps.
  final bitratesByName = <String, int?>{};

  @override
  Future<int?> bitrate(File file) async {
    final name = p.basename(file.path);
    _record('bitrate $name');
    return bitratesByName.containsKey(name) ? bitratesByName[name] : 128000;
  }

  /// What [silences], [prepareForTranscription] and [mix] report, by file
  /// name. Other files have none.
  final silencesByName = <String, List<Silence>>{};

  @override
  Future<List<Silence>> silences(File file) async {
    final name = p.basename(file.path);
    _record('silences $name');
    return silencesByName[name] ?? const [];
  }

  @override
  Future<List<Silence>> prepareForTranscription(
    File input,
    File output, {
    void Function(double seconds)? onTime,
  }) async {
    final name = p.basename(input.path);
    _record('prepare $name');
    output.writeAsStringSync('prepared ${input.readAsStringSync()}');
    return silencesByName[name] ?? const [];
  }

  @override
  Future<void> decodeForRecognition(
    File input,
    File output, {
    void Function(double seconds)? onTime,
  }) async {
    _record('decodeForRecognition ${p.basename(input.path)}');
    output.writeAsBytesSync(Uint8List(speechSampleRate * 2 * 10));
  }

  @override
  Future<void> concat(List<File> inputs, File output) async {
    _record('concat ${inputs.map((f) => p.basename(f.path)).join('+')}');
    output.writeAsStringSync(inputs.map((f) => f.readAsStringSync()).join());
  }

  @override
  Future<List<List<Silence>>> mix(
    List<File> inputs,
    File output, {
    bool speech = false,
    void Function(double seconds)? onTime,
  }) async {
    _record(
      'mix${speech ? ' speech' : ''} '
      '${inputs.map((f) => p.basename(f.path)).join('+')}',
    );
    final texts = [for (final f in inputs) f.readAsStringSync()];
    final longest = texts.reduce((a, b) => b.length > a.length ? b : a);
    onTime?.call(longest.length.toDouble());
    output.writeAsStringSync(longest);
    return [
      for (final f in inputs) silencesByName[p.basename(f.path)] ?? const [],
    ];
  }

  @override
  Future<void> split(
    File input,
    File output, {
    required double start,
    double? length,
  }) async {
    final text = input.readAsStringSync();
    final from = start.toInt();
    final to = length == null ? text.length : from + length.toInt();
    output.writeAsStringSync(text.substring(from, to));
    _record('split $start ${length ?? 'end'}');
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
    _record(
      'trim ${p.basename(input.path)} ${clip.start} ${clip.length} '
      '${picture ? 'picture' : 'sound'}${_sound(sound, soundClip)}',
    );
    final text = input.readAsStringSync();
    final from = clip.start.toInt();
    output.writeAsStringSync(
      text.substring(from, math.min(text.length, from + clip.length.toInt())),
    );
  }

  /// What [levels] reports, by file name. Other files are silent.
  final levelsByName = <String, List<double>>{};

  @override
  Future<List<double>> levels(
    File file, {
    required double start,
    required double length,
    required int fps,
    int sampleRate = levelSampleRate,
  }) async {
    final name = p.basename(file.path);
    _record('levels $name $start $length');
    return levelsByName[name] ?? List.filled((length * fps).ceil(), 0);
  }

  /// The sizes of the frames [encodeVideo] was given last.
  final frameSizes = <int>[];

  /// The sizes of the band pictures [encodeVideo] was given last.
  final bandSizes = <int>[];

  /// The size of the background [encodeVideo] was given last.
  int backgroundSize = 0;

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
  }) async {
    _record(
      'encode ${p.basename(audio.path)} $size $fps ${seconds}s '
      'circle $circleSize band $bandHeight $bandFps${_clip(clip)}',
    );
    backgroundSize = background.length;
    frameSizes.clear();
    await for (final frame in circle()) {
      frameSizes.add(frame.length);
    }
    bandSizes.clear();
    if (bandHeight > 0) {
      await for (final frame in band()) {
        bandSizes.add(frame.length);
      }
    }
    output.writeAsStringSync('video ${frameSizes.length}');
  }

  /// What [videoSize] reports for every file.
  ({int width, int height})? size = (width: 64, height: 36);

  @override
  Future<({int width, int height})?> videoSize(File file) async {
    _record('size ${p.basename(file.path)}');
    return size;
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
    final card = endCard == null ? null : await endCard().toList();
    _record(
      'burn ${p.basename(video.path)} ${width}x$height $band $fps '
      '${hasSound ? 'sound' : 'silent'}${_clip(clip)}'
      '${_sound(sound, soundClip)}'
      '${card == null ? '' : ' card ${card.length}x${card.first.length} $endFps ${endSeconds}s'}'
      '${jingle == null ? '' : ' jingle ${jingle.length} ${leadSeconds}s'}'
      '${corner == null ? '' : ' corner $cornerSize $cornerMargin $cornerFps'}',
    );
    frameSizes.clear();
    burnedFrames.clear();
    await for (final frame in frames()) {
      frameSizes.add(frame.length);
      burnedFrames.add(frame);
    }
    cornerFrames = corner == null ? 0 : await corner().length;
    output.writeAsStringSync('video ${frameSizes.length}');
  }

  /// The frames [burnSubtitles] was given last.
  final burnedFrames = <Uint8List>[];

  /// How many corner logo pictures [burnSubtitles] was given last.
  int cornerFrames = 0;

  String _sound(File? sound, Clip? clip) =>
      sound == null ? '' : ' with ${p.basename(sound.path)}${_clip(clip)}';

  String _clip(Clip? clip) =>
      clip == null ? '' : ' clip ${clip.start} ${clip.length}';

  @override
  Future<void> encodeSpeech(File pcm, File output) async {
    _record('encodeSpeech');
    pcm.copySync(output.path);
  }

  @override
  Future<void> decodeSpeech(File input, File pcm) async {
    _record('decodeSpeech ${p.basename(input.path)}');
    input.copySync(pcm.path);
  }

  @override
  Future<void> speedUpSpeech(File pcm, File output, double speed) async {
    _record('speedUp ${speed.toStringAsFixed(2)}');
    final samples = pcm.lengthSync() ~/ 2 ~/ speed;
    output.writeAsBytesSync(pcm.readAsBytesSync().sublist(0, samples * 2));
  }

  /// Holds [addVoiceOver] until it completes, when set.
  Completer<void>? voiceHold;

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
    onTime?.call(2);
    output.writeAsStringSync('partial');
    _record(
      'addVoiceOver ${p.basename(voice.path)}'
      '${picture ? ' picture' : ''}${underneath ? ' underneath' : ''}${_clip(clip)}',
    );
    await voiceHold?.future;
    output.writeAsStringSync('mixed ${voice.readAsStringSync()}');
  }

  @override
  void cancel() => cancelled = true;

  /// The same fake, so tests see every job's calls in one place.
  @override
  MediaTools fresh() => this;
}
