import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'fullscreen_video.dart';
import 'job.dart';
import 'languages.dart';
import 'library.dart';
import 'media_tools.dart';
import 'ruby.dart';
import 'ruby_text.dart';
import 'srt.dart';

/// The width and height, in pixels, of a video made from an audio recording.
const videoFrameSize = 720.0;

/// How much of the app's branding a shared video carries: none, its icon
/// only, or all of it (the name and address too, or the end card after a
/// video).
enum Watermark { none, icon, full }

/// How the recording itself is shared: [asVideo] for an audio recording
/// made into a video, with [subtitles] burned in when set, with their
/// furigana when [readings], branded as [watermark] says.
typedef RecordingShareOptions = ({
  bool asVideo,
  SubtitleTrack? subtitles,
  bool readings,
  Watermark watermark,
});

/// Subtitles to put in a shared video: the transcript, or the translation
/// into [lang].
class SubtitleTrack {
  const SubtitleTrack.transcript() : lang = null;
  const SubtitleTrack.translation(String this.lang);

  /// The translation's language, or null for the transcript.
  final String? lang;

  bool get isTranscript => lang == null;

  @override
  bool operator ==(Object other) =>
      other is SubtitleTrack && other.lang == lang;

  @override
  int get hashCode => lang.hashCode;
}

/// The subtitle tracks [recording] has: its transcript, then each
/// translation.
List<SubtitleTrack> subtitleTracks(Library library, File recording) => [
  if (library.sidecarFile(recording, Sidecar.transcriptSrt).existsSync())
    const SubtitleTrack.transcript(),
  for (final lang in library.translationLangs(recording))
    SubtitleTrack.translation(lang),
];

/// The cues of [track] for [recording], with furigana in ruby notation when
/// [readings] and it has them.
List<Cue> subtitleCues(
  Library library,
  File recording,
  SubtitleTrack track, {
  bool readings = false,
}) {
  final marked = readings ? readingsFile(library, recording, track) : null;
  if (marked != null && marked.existsSync()) {
    return parseSrt(marked.readAsStringSync());
  }
  final file = track.isTranscript
      ? library.sidecarFile(recording, Sidecar.transcriptSrt)
      : library.translationFile(recording, track.lang!);
  if (!file.existsSync()) return const [];
  return parseSrt(stripRuby(file.readAsStringSync()));
}

/// [track] with furigana for [recording], which exists only when it has
/// readings.
File readingsFile(Library library, File recording, SubtitleTrack track) =>
    track.isTranscript
    ? library.sidecarFile(recording, Sidecar.furigana)
    : library.translationFuriganaFile(recording, track.lang!);

/// The text of [cue] as subtitles: one line per item, as the video player
/// shows it.
String subtitleText(Cue cue) => subtitleLines(cue).join('\n');

/// The text shown at [seconds] in [cues], or null between cues.
String? subtitleAt(List<Cue> cues, double seconds) {
  for (final cue in cues) {
    if (cue.start <= seconds && seconds < cue.end) return subtitleText(cue);
  }
  return null;
}

/// One frame of a video made from an audio recording: a circle that grows
/// with [level] (0 to 1) in the middle, [subtitle] below it, written in
/// [language]'s direction, and the app's branding as [watermark] says.
/// Drawn on a square of any size, laid out as [videoFrameSize] pixels, in
/// the dark scheme [colors].
class AudioFramePainter extends CustomPainter {
  const AudioFramePainter({
    required this.colors,
    required this.level,
    this.subtitle,
    this.language,
    this.watermark = Watermark.full,
  });

  final ColorScheme colors;

  /// [Watermark.full] adds the app's name at the top, and [Watermark.icon]
  /// puts its mark in the circle instead.
  final Watermark watermark;
  final double level;
  final String? subtitle;
  final Language? language;

  @override
  void paint(Canvas canvas, Size size) {
    final subtitle = this.subtitle;
    final scale = size.shortestSide / videoFrameSize;
    canvas.save();
    canvas.scale(scale);
    const side = videoFrameSize;
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, side, side),
      Paint()..color = colors.surfaceContainer,
    );

    final hasSubtitle = subtitle != null && subtitle.trim().isNotEmpty;
    const center = Offset(side / 2, side / 2);
    final pulse = level.clamp(0.0, 1.0);
    const base = 80.0;
    for (var ring = 3; ring >= 1; ring--) {
      canvas.drawCircle(
        center,
        base + ring * (12 + 26 * pulse),
        Paint()
          ..color = colors.primary.withValues(alpha: 0.07 + 0.05 * (3 - ring)),
      );
    }
    final core = base + 8 * pulse;
    canvas.drawCircle(center, core, Paint()..color = colors.primary);
    if (watermark != Watermark.icon) {
      _icon(canvas, center);
    } else {
      paintThothMark(
        canvas,
        Rect.fromCircle(center: center, radius: core),
        colors.onPrimary,
      );
    }
    if (watermark == Watermark.full) _brand(canvas);
    canvas.restore();
    if (hasSubtitle) {
      paintSubtitle(canvas, size, text: subtitle.trim(), language: language);
    }
  }

  void _icon(Canvas canvas, Offset center) {
    final icon = Icons.graphic_eq;
    final painter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: 84,
          color: colors.onPrimary,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      center - Offset(painter.width / 2, painter.height / 2),
    );
  }

  /// The app's icon, name and address, centred at the top.
  void _brand(Canvas canvas) {
    const icon = 64.0;
    const gap = 18.0;
    final name = _layout(
      'Thoth',
      TextStyle(
        color: colors.onSurface,
        fontSize: 32,
        fontWeight: FontWeight.w600,
        height: 1.1,
      ),
      1,
      TextDirection.ltr,
    );
    final address = _layout(
      'remls.io/thoth',
      TextStyle(color: colors.onSurfaceVariant, fontSize: 20, height: 1.2),
      1,
      TextDirection.ltr,
    );
    final textWidth = name.width > address.width ? name.width : address.width;
    final left = (videoFrameSize - icon - gap - textWidth) / 2;
    const top = 44.0;
    _appIcon(canvas, Rect.fromLTWH(left, top, icon, icon));
    final textTop = top + (icon - name.height - address.height) / 2;
    name.paint(canvas, Offset(left + icon + gap, textTop));
    address.paint(canvas, Offset(left + icon + gap, textTop + name.height));
  }

  /// The app's mark on a circle in [box], in [colors].
  void _appIcon(Canvas canvas, Rect box) {
    canvas.drawCircle(
      box.center,
      box.width / 2,
      Paint()..color = colors.primary,
    );
    paintThothMark(canvas, box, colors.onPrimary);
  }

  TextPainter _layout(
    String text,
    TextStyle style,
    int? maxLines,
    TextDirection direction,
  ) => TextPainter(
    text: TextSpan(
      text: text,
      style: style.copyWith(fontFamilyFallback: const ['Faruma']),
    ),
    textAlign: TextAlign.center,
    textDirection: direction,
    maxLines: maxLines,
    ellipsis: '…',
  )..layout(maxWidth: videoFrameSize - 96);

  @override
  bool shouldRepaint(AudioFramePainter old) =>
      old.colors != colors ||
      old.watermark != watermark ||
      old.level != level ||
      old.subtitle != subtitle ||
      old.language != language;
}

/// Draws [text] as subtitles near the bottom of a frame of [size] the way
/// the video player shows them: each line on its own dark band, in
/// [language]'s text size and each line's own direction, sized to the
/// frame's height.
void paintSubtitle(
  Canvas canvas,
  Size size, {
  required String text,
  Language? language,
}) {
  final fontSize = size.height * 0.045;
  final scaler = TextScaler.linear(language?.textScale ?? 1);
  final style = TextStyle(
    color: Colors.white,
    fontSize: fontSize,
    fontWeight: FontWeight.w500,
    height: 1.35,
    fontFamilyFallback: const ['Faruma'],
  );
  final margin = size.height / 30;
  final maxWidth = math.min(
    size.width - 2 * margin - fontSize * 0.6,
    scaler.scale(fontSize) * 26,
  );
  final padX = fontSize * 0.27;
  final padY = fontSize * 0.07;
  final gap = fontSize * 0.13;
  final lines = [
    for (final line in text.split('\n'))
      if (line.trim().isNotEmpty) _SubtitleLine(line.trim(), style, scaler),
  ];
  for (final line in lines) {
    line.layout(maxWidth, rtl: language?.rtl ?? false);
  }
  var top =
      size.height -
      margin -
      lines.fold(0.0, (sum, l) => sum + l.painter.height + 2 * padY + gap);
  final band = Paint()..color = Colors.black.withValues(alpha: 0.75);
  for (final line in lines) {
    final painter = line.painter;
    top += gap;
    final box = Rect.fromLTWH(
      (size.width - painter.width) / 2 - padX,
      top,
      painter.width + 2 * padX,
      painter.height + 2 * padY,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, Radius.circular(fontSize * 0.13)),
      band,
    );
    line.paint(canvas, Offset(box.left + padX, box.top + padY));
    top = box.bottom;
  }
}

/// One subtitle line, with readings above its words when it has them in
/// ruby notation.
class _SubtitleLine {
  _SubtitleLine(String text, this.style, this.scaler)
    : segments = parseRuby(text);

  final List<RubySegment> segments;
  final TextStyle style;
  final TextScaler scaler;
  late final TextPainter painter;

  bool get _ruby => segments.any((s) => s.reading != null);

  void layout(double maxWidth, {required bool rtl}) {
    final plain = segments.map((s) => s.base).join();
    final direction = lineIsRtl(plain, rtl: rtl)
        ? TextDirection.rtl
        : TextDirection.ltr;
    final span = TextSpan(
      text: plain,
      style: _ruby ? style.copyWith(height: rubyLineHeight) : style,
    );
    painter =
        TextPainter(
          text: span,
          textAlign: TextAlign.center,
          textDirection: direction,
          textScaler: scaler,
        )..layout(
          maxWidth: balancedWidth(
            span,
            maxWidth,
            textScaler: scaler,
            textDirection: direction,
          ),
        );
  }

  void paint(Canvas canvas, Offset offset) {
    painter.paint(canvas, offset);
    if (_ruby) _paintReadings(canvas, offset);
    painter.dispose();
  }

  void _paintReadings(Canvas canvas, Offset offset) {
    final fontSize = scaler.scale(style.fontSize!);
    final lines = painter.computeLineMetrics();
    var start = 0;
    for (final segment in segments) {
      final end = start + segment.base.length;
      final reading = segment.reading;
      if (reading != null) {
        final boxes = painter.getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: end),
        );
        if (boxes.isNotEmpty) {
          final word = boxes.first.toRect();
          final baseline = lines
              .firstWhere(
                (l) => word.center.dy < l.baseline + l.descent,
                orElse: () => lines.last,
              )
              .baseline;
          final text = TextPainter(
            text: TextSpan(
              text: reading,
              style: style.copyWith(fontSize: fontSize * 0.5, height: 1),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          text.paint(
            canvas,
            offset +
                Offset(
                  word.center.dx - text.width / 2,
                  baseline - fontSize * 0.92 - text.height,
                ),
          );
          text.dispose();
        }
      }
      start = end;
    }
  }
}

/// Subtitles drawn over a frame, for laying over a video.
class SubtitlePainter extends CustomPainter {
  const SubtitlePainter({required this.text, this.language});

  final String? text;
  final Language? language;

  @override
  void paint(Canvas canvas, Size size) {
    final text = this.text?.trim();
    if (text == null || text.isEmpty) return;
    paintSubtitle(canvas, size, text: text, language: language);
  }

  @override
  bool shouldRepaint(SubtitlePainter old) =>
      old.text != text || old.language != language;
}

/// Frames a second in a video made from an audio recording.
const videoFps = 24;

/// [raw] loudness eased so the picture does not flicker: it rises quickly
/// and falls slowly.
List<double> smoothLevels(List<double> raw) {
  var current = 0.0;
  return [
    for (final v in raw) current += (v - current) * (v > current ? 0.6 : 0.15),
  ];
}

/// [painter]'s picture as raw RGBA pixels, [width] by [height], square
/// frames of [videoFrameSize] pixels when not given.
Future<Uint8List> renderFrame(
  CustomPainter painter, {
  int width = videoFrameSize ~/ 1,
  int height = videoFrameSize ~/ 1,
}) async {
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), Size(width.toDouble(), height.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// Makes [recording], an audio recording, into a square video at [video],
/// with [subtitles] drawn in when set, with furigana when [readings].
class AudioVideoJob extends Job {
  AudioVideoJob({
    required this.library,
    required this.recording,
    required this.languages,
    required this.media,
    required this.video,
    required this.colors,
    this.subtitles,
    this.readings = false,
    this.watermark = Watermark.full,
  });

  final Library library;
  final Recording recording;
  final LanguageList languages;
  final MediaTools media;
  final File video;

  /// The dark scheme the frames are drawn in.
  final ColorScheme colors;
  final SubtitleTrack? subtitles;

  /// Whether the subtitles show their furigana.
  final bool readings;

  /// How much of the app's branding the frames carry.
  final Watermark watermark;

  @override
  Future<void> perform() async {
    var cancelled = false;
    onCancel = () {
      cancelled = true;
      media.cancel();
    };
    setStatus('Measuring loudness');
    final file = recording.file;
    final duration = await media.duration(file);
    if (duration == null) {
      throw const JobFailure('could not read the recording');
    }
    final levels = smoothLevels(
      await media.levels(file, start: 0, length: duration, fps: videoFps),
    );
    if (cancelled) throw const JobFailure('cancelled');
    final track = subtitles;
    final cues = track == null
        ? const <Cue>[]
        : subtitleCues(library, file, track, readings: readings);
    final language = track == null
        ? null
        : languages.resolve(track.lang ?? recording.lang);
    final total = (duration * videoFps).ceil();

    var making = 'Making the video';

    Stream<Uint8List> frames() async* {
      Uint8List? frame;
      (int, String?)? shown;
      var cue = 0;
      var percent = -1;
      for (var i = 0; i < total && !cancelled; i++) {
        final seconds = i / videoFps;
        while (cue < cues.length && cues[cue].end <= seconds) {
          cue++;
        }
        final subtitle = cue < cues.length && cues[cue].start <= seconds
            ? subtitleText(cues[cue])
            : null;
        final level = levels.isEmpty
            ? 0.0
            : levels[i.clamp(0, levels.length - 1)];
        final key = ((level * 100).round(), subtitle);
        if (key != shown) {
          shown = key;
          frame = await renderFrame(
            AudioFramePainter(
              colors: colors,
              watermark: watermark,
              level: key.$1 / 100,
              subtitle: subtitle,
              language: language,
            ),
          );
        }
        yield frame!;
        final done = i * 100 ~/ total;
        if (done != percent) {
          percent = done;
          setStatus('$making ($done%)');
        }
      }
    }

    try {
      await media.encodeVideo(
        frames: frames,
        onRetry: () => making = 'Making the video again with another encoder',
        size: videoFrameSize.toInt(),
        fps: videoFps,
        audio: file,
        output: video,
      );
    } finally {
      onCancel = null;
    }
    if (cancelled) throw const JobFailure('cancelled');
  }
}

/// Overlay pictures a second when subtitles are laid over a video.
const _overlayFps = 10;

/// The most pixels the shorter side of a video keeps when subtitles are laid
/// over it. Larger videos are scaled down.
const _maxShortSide = 1080;

/// [text] as subtitles on a transparent band [band] pixels tall, cut from
/// the bottom of a frame of [width] by [height], as raw RGBA pixels with
/// straight alpha.
Future<Uint8List> renderSubtitleBand(
  String? text, {
  required int width,
  required int height,
  required int band,
  Language? language,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.translate(0, (band - height).toDouble());
  if (text != null && text.trim().isNotEmpty) {
    paintSubtitle(
      canvas,
      Size(width.toDouble(), height.toDouble()),
      text: text.trim(),
      language: language,
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, band);
  try {
    final data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// [value] rounded down to an even number, as video encoders need.
int _even(num value) => value.floor() ~/ 2 * 2;

/// Makes a copy of [recording], a video recording, at [video] with
/// [subtitles] drawn over it when set, with furigana when [readings],
/// branded as [watermark] says.
class VideoSubtitlesJob extends Job {
  VideoSubtitlesJob({
    required this.library,
    required this.recording,
    required this.languages,
    required this.media,
    required this.video,
    required this.colors,
    this.subtitles,
    this.readings = false,
    this.watermark = Watermark.full,
  });

  final Library library;
  final Recording recording;
  final LanguageList languages;
  final MediaTools media;
  final File video;
  final SubtitleTrack? subtitles;

  /// The dark scheme the end card and corner logo are drawn in.
  final ColorScheme colors;
  final bool readings;

  /// [Watermark.full] adds the end card, [Watermark.icon] the app's logo in
  /// the top left corner.
  final Watermark watermark;

  @override
  Future<void> perform() async {
    var cancelled = false;
    onCancel = () {
      cancelled = true;
      media.cancel();
    };
    setStatus('Reading the video');
    final file = recording.file;
    final shown = await media.videoSize(file);
    final duration = await media.duration(file);
    if (shown == null || duration == null) {
      throw const JobFailure('could not read the video');
    }
    final shorter = math.min(shown.width, shown.height);
    final scale = shorter > _maxShortSide ? _maxShortSide / shorter : 1.0;
    final width = _even(shown.width * scale);
    final height = _even(shown.height * scale);
    final band = _even(height * 0.42);
    final track = subtitles;
    final cues = track == null
        ? const <Cue>[]
        : subtitleCues(library, file, track, readings: readings);
    final language = languages.resolve(track?.lang ?? recording.lang);
    final total = (duration * _overlayFps).ceil();
    final hasSound = (await media.streams(file))?.audio != null;
    final endCard = watermark == Watermark.full
        ? await renderFrame(
            EndCardPainter(colors: colors),
            width: width,
            height: height,
          )
        : null;
    final corner = cornerLogoBox(width, height);
    final logo = watermark == Watermark.icon
        ? await renderFrame(
            CornerLogoPainter(colors: colors),
            width: corner.size,
            height: corner.size,
          )
        : null;

    var making = 'Making the video';

    Stream<Uint8List> frames() async* {
      Uint8List? frame;
      String? drawn;
      var first = true;
      var cue = 0;
      var percent = -1;
      for (var i = 0; i < total && !cancelled; i++) {
        final seconds = i / _overlayFps;
        while (cue < cues.length && cues[cue].end <= seconds) {
          cue++;
        }
        final text = cue < cues.length && cues[cue].start <= seconds
            ? subtitleText(cues[cue])
            : null;
        if (first || text != drawn) {
          first = false;
          drawn = text;
          frame = await renderSubtitleBand(
            text,
            width: width,
            height: height,
            band: band,
            language: language,
          );
        }
        yield frame!;
        final done = i * 100 ~/ total;
        if (done != percent) {
          percent = done;
          setStatus('$making ($done%)');
        }
      }
    }

    try {
      await media.burnSubtitles(
        video: file,
        output: video,
        width: width,
        height: height,
        band: band,
        fps: _overlayFps,
        frames: frames,
        onRetry: () => making = 'Making the video again with another encoder',
        endCard: endCard,
        endSeconds: endCardSeconds,
        corner: logo,
        cornerSize: corner.size,
        cornerMargin: corner.margin,
        hasSound: hasSound,
      );
    } finally {
      onCancel = null;
    }
    if (cancelled) throw const JobFailure('cancelled');
  }
}

/// The app's mark, a moon disc in a crescent on a pen nib, in [color],
/// filling [box] the way it fills the launcher icon's circle.
void paintThothMark(Canvas canvas, Rect box, Color color) {
  canvas.save();
  canvas.translate(box.left, box.top);
  canvas.scale(box.width / 72, box.height / 72);
  canvas.translate(-18, -18);
  final paint = Paint()..color = color;
  canvas.drawPath(
    Path()
      ..moveTo(35.75, 33.71)
      ..arcToPoint(
        const Offset(72.25, 33.71),
        radius: const Radius.circular(22),
        largeArc: true,
        clockwise: false,
      )
      ..arcToPoint(
        const Offset(35.75, 33.71),
        radius: const Radius.circular(19),
        largeArc: true,
      )
      ..close(),
    paint,
  );
  canvas.drawCircle(const Offset(54, 39), 11.5, paint);
  canvas.drawPath(
    Path()
      ..moveTo(49.5, 65)
      ..lineTo(58.5, 65)
      ..lineTo(58.5, 73)
      ..lineTo(54, 82)
      ..lineTo(49.5, 73)
      ..close(),
    paint,
  );
  canvas.restore();
}

/// How long the end card after a video with subtitles shows, in seconds.
const endCardSeconds = 3.0;

/// The card after a shared video: the app's mark on a circle, its name and
/// its address, centred in the dark scheme [colors].
class EndCardPainter extends CustomPainter {
  const EndCardPainter({required this.colors});

  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = colors.surfaceContainer,
    );
    final unit = size.shortestSide;
    final logo = unit * 0.26;
    final name = TextPainter(
      text: TextSpan(
        text: 'Thoth',
        style: TextStyle(
          color: colors.onSurface,
          fontSize: unit * 0.08,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final address = TextPainter(
      text: TextSpan(
        text: 'remls.io/thoth',
        style: TextStyle(color: colors.onSurfaceVariant, fontSize: unit * 0.04),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final gap = unit * 0.05;
    final total = logo + gap + name.height + address.height;
    var top = (size.height - total) / 2;
    final circle = Rect.fromLTWH((size.width - logo) / 2, top, logo, logo);
    canvas.drawCircle(circle.center, logo / 2, Paint()..color = colors.primary);
    paintThothMark(canvas, circle, colors.onPrimary);
    top += logo + gap;
    name.paint(canvas, Offset((size.width - name.width) / 2, top));
    top += name.height;
    address.paint(canvas, Offset((size.width - address.width) / 2, top));
    name.dispose();
    address.dispose();
  }

  @override
  bool shouldRepaint(EndCardPainter old) => old.colors != colors;
}

/// The size of the logo in the corner of a video [width] by [height]
/// pixels, and its distance from the top and left edges, in pixels.
({int size, int margin}) cornerLogoBox(int width, int height) {
  final shorter = math.min(width, height);
  return (size: _even(shorter * 0.11), margin: _even(shorter * 0.04));
}

/// The app's logo for the corner of a video: its mark on a circle in the
/// dark scheme [colors], filling the square it is drawn in.
class CornerLogoPainter extends CustomPainter {
  const CornerLogoPainter({required this.colors});

  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    canvas.drawCircle(
      box.center,
      size.shortestSide / 2,
      Paint()..color = colors.primary,
    );
    paintThothMark(canvas, box, colors.onPrimary);
  }

  @override
  bool shouldRepaint(CornerLogoPainter old) => old.colors != colors;
}

/// The app's mark as an icon, in the surrounding icon color and size.
class ThothMarkIcon extends StatelessWidget {
  const ThothMarkIcon({super.key});

  @override
  Widget build(BuildContext context) {
    final icon = IconTheme.of(context);
    final size = icon.size ?? 24;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _MarkPainter(icon.color ?? Colors.black)),
    );
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) =>
      paintThothMark(canvas, Offset.zero & size, color);

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}
