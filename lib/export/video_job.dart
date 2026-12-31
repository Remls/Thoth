import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../jobs/job.dart';
import '../languages/font_store.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../library/recording_meta.dart';
import '../media/media_tools.dart';
import '../on_screen_text/screen_text.dart';
import '../subtitles/srt.dart';
import '../subtitles/subtitle_painter.dart';
import '../subtitles/subtitle_tracks.dart';
import '../ui/progress_text.dart';
import 'audio_frame.dart';
import 'branding.dart';
import 'end_card.dart';
import 'export_recording.dart';
import 'exported_texts.dart';
import 'frame_renderer.dart';
import 'pen_strokes.dart';
import 'share_options.dart';

/// A moment of a video being made: the raw RGBA [frame] drawn for it, or for a
/// video recording, the [subtitle] over the recording at [source] seconds.
typedef VideoMoment = ({
  Uint8List? frame,
  double source,
  String? subtitle,
  Language? language,
});

/// Makes a video of [recording], publishing the latest [moment].
sealed class VideoJob extends Job {
  VideoJob._({
    required this.library,
    required this.recording,
    required this.languages,
    required this.media,
    required this.video,
    required this.colors,
    required this.options,
    required this.fonts,
  });

  /// The job for [recording]'s kind.
  factory VideoJob({
    required Library library,
    required Recording recording,
    required LanguageList languages,
    required MediaTools media,
    required File video,
    required ColorScheme colors,
    RecordingShareOptions options = const RecordingShareOptions(),
    FontStore? fonts,
  }) => (recording.isVideo ? VideoSubtitlesJob._ : AudioVideoJob._)(
    library: library,
    recording: recording,
    languages: languages,
    media: media,
    video: video,
    colors: colors,
    options: options,
    fonts: fonts,
  );

  final Library library;
  final Recording recording;
  final LanguageList languages;
  final MediaTools media;

  final File video;

  /// The scheme the branding is drawn in.
  final ColorScheme colors;
  final RecordingShareOptions options;

  final FontStore? fonts;

  final moment = ValueNotifier<VideoMoment?>(null);

  final _throttle = Throttle();
  String _making = 'Making the video';
  Directory? _mix;

  /// Null for all of the recording.
  Clip? get _clip => options.trim?.clip;

  @override
  Future<void> perform() async {
    onCancel = media.cancel;
    try {
      await _make();
    } finally {
      onCancel = null;
      _mix?.deleteSync(recursive: true);
    }
    _stopIfCancelled();
  }

  Future<void> _make();

  void _stopIfCancelled() {
    if (isCancelled) throw const JobFailure('cancelled');
  }

  void _onRetry() => _making = 'Making the video again with another encoder';

  /// Shows that picture [i] of [count] has been made.
  void _showMade(int i, int count, int fps) {
    if (!_throttle.ready && i + 1 < count) return;
    setStatus(
      _making,
      done: clockOf((i + 1) / fps, count / fps),
      progress: i / count,
    );
  }

  /// The sound of [seconds] of video.
  Future<SoundPart> _sound(double seconds) async {
    final voice = options.voice;
    var dir = video.parent;
    void showAdded(double done) => setStatus(
      addingVoiceOver,
      done: clockOf(done * seconds, seconds),
      progress: done,
    );
    if (voice != null && voice.underneath) {
      dir = _mix = dir.createTempSync('sound');
      showAdded(0);
    }
    final sound = await voicedSound(
      library,
      media,
      recording.file,
      voice,
      _clip,
      dir,
      seconds: seconds,
      onProgress: showAdded,
    );
    _stopIfCancelled();
    return sound;
  }

  /// The subtitles for a picture [width] by [height], once their font has
  /// loaded.
  Future<_SubtitleBand> _subtitles(int width, int height) async {
    final track = options.subtitles;
    final language = track == null
        ? null
        : languages.resolve(track.lang ?? recording.lang);
    await _waitForFont(language);
    _stopIfCancelled();
    return _SubtitleBand(
      options.cues(library, recording),
      language,
      width: width,
      height: height,
      scale: options.subtitleSize.scale,
    );
  }

  /// Waits for [language]'s font to load.
  Future<void> _waitForFont(Language? language) async {
    final fonts = this.fonts;
    if (fonts == null || language == null) return;
    if (fonts.stateOf(language.font)
        case FontState.bundled || FontState.ready) {
      return;
    }
    setStatus('Waiting for the ${language.name} font');
    await fonts.ready(language.font);
  }

  /// The pictures of [subtitles] over [seconds] of video, or null when it has
  /// none. [onPicture] hears of each one used.
  Pictures? _band(
    _SubtitleBand subtitles,
    double seconds, {
    void Function(int i, int count, String? text)? onPicture,
  }) => subtitles.band == 0
      ? null
      : Pictures(
          () => _bands(subtitles, seconds, onPicture),
          width: subtitles.width,
          height: subtitles.band,
          fps: _overlayFps,
        );

  Stream<Uint8List> _bands(
    _SubtitleBand subtitles,
    double seconds,
    void Function(int i, int count, String? text)? onPicture,
  ) async* {
    Uint8List? picture;
    String? drawn;
    final count = (seconds * _overlayFps).ceil();
    for (var i = 0; i < count && !isCancelled; i++) {
      final text = subtitleAt(subtitles.cues, i / _overlayFps);
      if (picture == null || text != drawn) {
        drawn = text;
        picture = await subtitles.render(text);
      }
      yield picture;
      onPicture?.call(i, count, text);
    }
  }
}

/// The subtitles [cues] on a band along the bottom of a picture.
class _SubtitleBand {
  _SubtitleBand(
    this.cues,
    this.language, {
    required this.width,
    required this.height,
    required this.scale,
  });

  final List<Cue> cues;
  final Language? language;
  final int width;
  final int height;
  final double scale;

  late final int band = () {
    final frame = Size(width.toDouble(), height.toDouble());
    var reach = 0.0;
    for (final cue in cues) {
      final text = subtitleText(cue).trim();
      if (text.isEmpty) continue;
      reach = math.max(
        reach,
        subtitleReach(text, frame, language, scale: scale),
      );
    }
    return reach == 0 ? 0 : math.min(height, evenSize(reach.ceil() + 3));
  }();

  /// The band showing [text], as raw RGBA pixels with straight alpha.
  Future<Uint8List> render(String? text) => rawPixels(width, band, (canvas) {
    canvas.translate(0, (band - height).toDouble());
    if (text == null || text.trim().isEmpty) return;
    paintSubtitle(
      canvas,
      Size(width.toDouble(), height.toDouble()),
      text: text.trim(),
      language: language,
      scale: scale,
    );
  }, straightAlpha: true);
}

/// Frames a second in an audio recording's video.
const videoFps = 24;

/// [raw] loudness eased to rise quickly and fall slowly.
List<double> smoothLevels(List<double> raw) {
  var current = 0.0;
  return [
    for (final v in raw) current += (v - current) * (v > current ? 0.6 : 0.15),
  ];
}

/// How far an audio video's circle reaches from the middle at its loudest.
const _circleReach = 196.0;

class AudioVideoJob extends VideoJob {
  AudioVideoJob._({
    required super.library,
    required super.recording,
    required super.languages,
    required super.media,
    required super.video,
    required super.colors,
    required super.options,
    required super.fonts,
  }) : super._();

  @override
  Future<void> _make() async {
    setStatus('Measuring loudness');
    final full = await media.duration(recording.file);
    if (full == null) {
      throw const JobFailure('could not read the recording');
    }
    final duration = _clip?.length ?? full;
    final sound = await _sound(duration);
    setStatus('Measuring loudness');
    final levels = smoothLevels(
      await media.levels(
        sound.file,
        start: sound.clip?.start ?? 0,
        length: duration,
        fps: videoFps,
        sampleRate: videoLevelSampleRate,
      ),
    );
    _stopIfCancelled();
    double levelAt(int i) =>
        levels.isEmpty ? 0.0 : levels[i.clamp(0, levels.length - 1)];
    const side = videoFrameSize;
    final subtitles = await _subtitles(side.toInt(), side.toInt());
    final cues = subtitles.cues;
    final watermark = options.watermark;
    final subtitled = options.subtitles != null;
    final total = (duration * videoFps).ceil();
    final spans = penSpans(cues);
    final circle =
        evenSize(side / 2 + _circleReach) - evenSize(side / 2 - _circleReach);
    final region = Rect.fromCenter(
      center: const Offset(side / 2, side / 2),
      width: circle.toDouble(),
      height: circle.toDouble(),
    );
    final background = await renderFrame(
      AudioFramePainter(
        colors: colors,
        level: 0,
        watermark: watermark,
        subtitled: subtitled,
        parts: const {FramePart.background},
      ),
    );

    Stream<Uint8List> circles() async* {
      final spring = MoonSpring(spans);
      Future<Uint8List>? shownPicture;
      (int, int, int, int)? shown;

      /// Picture [i], drawn only when it differs from the one before.
      Future<Uint8List> picture(int i) {
        final seconds = i / videoFps;
        final level = levelAt(i);
        final moon = spring.at(seconds);
        final key = (
          (level * 100).round(),
          (penAt(spans, seconds) * 20).round(),
          (moon * 40).round(),
          strokesShow(spans, seconds) ? i : -1,
        );
        if (key != shown || shownPicture == null) {
          shown = key;
          shownPicture = renderRegion(
            AudioFramePainter(
              colors: colors,
              watermark: watermark,
              spans: spans,
              seconds: seconds,
              moon: moon,
              level: key.$1 / 100,
              parts: const {FramePart.circle},
            ),
            region,
          );
        }
        return shownPicture!;
      }

      var next = total > 0 ? picture(0) : null;
      for (var i = 0; i < total && !isCancelled; i++) {
        final current = await next!;
        if (i + 1 < total) next = picture(i + 1);
        yield current;
        if (i % (videoFps ~/ 2) == 0) {
          final seconds = i / videoFps;
          moment.value = (
            frame: await renderFrame(
              AudioFramePainter(
                colors: colors,
                watermark: watermark,
                subtitled: subtitled,
                spans: spans,
                seconds: seconds,
                level: levelAt(i),
                subtitle: subtitleAt(cues, seconds),
                language: subtitles.language,
                subtitleScale: subtitles.scale,
              ),
            ),
            source: 0,
            subtitle: null,
            language: null,
          );
        }
        _showMade(i, total, videoFps);
      }
    }

    await media.encodeVideo(
      background: background,
      size: side.toInt(),
      circle: Pictures(circles, width: circle, height: circle, fps: videoFps),
      band: _band(subtitles, duration),
      seconds: duration,
      sound: sound,
      output: video,
      onRetry: _onRetry,
    );
  }
}

/// Corner logo pictures a second.
const _cornerFps = 30;

/// How often the preview of a video being made moves on, in seconds. Each move
/// seeks the recording, which slows the export.
const _previewSeconds = 3;

/// Subtitle pictures a second over a video.
const _overlayFps = 10;

/// On-screen text pictures a second over a video.
const _textsFps = 5;

/// The most pixels a subtitled video's shorter side keeps.
const _maxShortSide = 1080;

/// Copies a video recording with its subtitles, corner logo and end card.
class VideoSubtitlesJob extends VideoJob {
  VideoSubtitlesJob._({
    required super.library,
    required super.recording,
    required super.languages,
    required super.media,
    required super.video,
    required super.colors,
    required super.options,
    required super.fonts,
  }) : super._();

  /// When subtitles show, from [penSpans].
  List<Span> logoSpans = const [];

  late final ExportedTexts? texts = options.texts(
    library,
    recording,
    languages,
  );

  /// The pictures of [texts] over [seconds] of a video [size] big, or null when
  /// none shows. [onPicture] hears of each one used.
  PlacedPictures? _texts(
    Size size,
    double seconds,
    void Function(int i, int count) onPicture,
  ) {
    final placed = texts?.placedIn(size);
    if (placed == null || placed.places.isEmpty) return null;
    final area = placed.places.values
        .reduce((a, b) => a.expandToInclude(b))
        .intersect(Offset.zero & size);
    final left = evenSize(area.left);
    final top = evenSize(area.top);
    final width = evenSize(math.min(size.width, area.right.ceil() + 1) - left);
    final height = evenSize(
      math.min(size.height, area.bottom.ceil() + 1) - top,
    );
    Stream<Uint8List> pictures() async* {
      Uint8List? picture;
      List<ScreenText> drawn = const [];
      final count = (seconds * _textsFps).ceil();
      for (var i = 0; i < count && !isCancelled; i++) {
        final shown = placed.at(i / _textsFps);
        if (picture == null || !listEquals(shown, drawn)) {
          drawn = shown;
          picture = await rawPixels(width, height, (canvas) {
            canvas.translate(-left.toDouble(), -top.toDouble());
            placed.paint(canvas, shown);
          }, straightAlpha: true);
        }
        yield picture;
        onPicture(i, count);
      }
    }

    return (
      pictures: Pictures(
        pictures,
        width: width,
        height: height,
        fps: _textsFps,
      ),
      left: left,
      top: top,
    );
  }

  @override
  Future<void> _make() async {
    setStatus('Reading the video');
    final file = recording.file;
    final shown = await media.videoSize(file);
    final full = await media.duration(file);
    if (shown == null || full == null) {
      throw const JobFailure('could not read the video');
    }
    final clip = _clip;
    final duration = clip?.length ?? full;
    final shorter = math.min(shown.width, shown.height);
    final scale = shorter > _maxShortSide ? _maxShortSide / shorter : 1.0;
    final width = evenSize(shown.width * scale);
    final height = evenSize(shown.height * scale);
    final subtitles = await _subtitles(width, height);
    final cues = subtitles.cues;
    await _waitForFont(texts?.language);
    _stopIfCancelled();
    final voice = options.voice;
    final watermark = options.watermark;
    final hasSound =
        voice != null || (await media.streams(file))?.audio != null;
    final sound = await _sound(duration);
    final corner = cornerLogoBox(width, height);
    final spans = logoSpans = penSpans(cues);

    /// Reports that picture [i] of [count] has been made.
    void report(int i, int count, int fps, String? subtitle) {
      if (i % (fps * _previewSeconds) == 0) {
        moment.value = (
          frame: null,
          source: (clip?.start ?? 0) + i / fps,
          subtitle: subtitle,
          language: subtitles.language,
        );
      }
      _showMade(i, count, fps);
    }

    Stream<Uint8List> logo() async* {
      final spring = MoonSpring(spans);
      final pictures = <(int, int), Future<Uint8List>>{};
      final count = (duration * _cornerFps).ceil();

      /// Reused while the mark rests in the same pose.
      Future<Uint8List> picture(int i) {
        final seconds = i / _cornerFps;
        final moon = spring.at(seconds);
        Future<Uint8List> render() => renderFrame(
          CornerLogoPainter(
            colors: colors,
            spans: spans,
            seconds: seconds,
            moon: moon,
          ),
          width: corner.size,
          height: corner.size,
        );
        if (strokesShow(spans, seconds)) return render();
        final pose = (
          (penAt(spans, seconds) * 20).round(),
          (moon * 40).round(),
        );
        return pictures[pose] ??= render();
      }

      var next = count > 0 ? picture(0) : null;
      for (var i = 0; i < count && !isCancelled; i++) {
        final current = await next!;
        if (i + 1 < count) next = picture(i + 1);
        yield current;
        if (subtitles.band == 0) report(i, count, _cornerFps, null);
      }
    }

    await media.burnSubtitles(
      video: file,
      output: video,
      width: width,
      height: height,
      seconds: duration,
      hasSound: hasSound,
      clip: clip,
      sound: voice == null ? null : sound,
      band: _band(
        subtitles,
        duration,
        onPicture: (i, count, text) => report(i, count, _overlayFps, text),
      ),
      texts: _texts(Size(width.toDouble(), height.toDouble()), duration, (
        i,
        count,
      ) {
        if (subtitles.band == 0 && watermark == Watermark.none) {
          report(i, count, _textsFps, null);
        }
      }),
      corner: watermark == Watermark.none
          ? null
          : (
              pictures: Pictures(
                logo,
                width: corner.size,
                height: corner.size,
                fps: _cornerFps,
              ),
              margin: corner.margin,
            ),
      endCard: watermark == Watermark.full
          ? (
              pictures: Pictures(
                () => endCardFrames(
                  colors: colors,
                  subtitled: options.subtitles != null,
                  width: width,
                  height: height,
                ),
                width: width,
                height: height,
                fps: endCardFps,
              ),
              jingle: (await rootBundle.load(endCardJingle)).buffer
                  .asUint8List(),
            )
          : null,
      onRetry: _onRetry,
    );
  }
}
