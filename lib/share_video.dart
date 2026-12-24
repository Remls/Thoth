import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'end_card.dart';
import 'fullscreen_video.dart';
import 'font_runs.dart';
import 'font_store.dart';
import 'job.dart';
import 'languages.dart';
import 'library.dart';
import 'media_tools.dart';
import 'progress_text.dart';
import 'ruby.dart';
import 'ruby_text.dart';
import 'srt.dart';
import 'theme.dart';
import 'trim.dart';

/// The width and height, in pixels, of a video made from an audio recording.
const videoFrameSize = 720.0;

/// How much of the app's branding a shared video carries: none, its icon
/// only, or all of it (the name and address too, or the end card after a
/// video).
enum Watermark { none, icon, full }

/// How large a shared video's subtitles are, as a share of the default.
enum SubtitleSize {
  small(0.8),
  medium(1),
  large(1.25);

  const SubtitleSize(this.scale);

  final double scale;

  /// The size called [name], or [medium] when there is none.
  static SubtitleSize named(String? name) =>
      values.where((s) => s.name == name).firstOrNull ?? medium;
}

/// How the recording itself is shared: [asVideo] for an audio recording
/// made into a video, with [subtitles] burned in when set, with their
/// furigana when [readings] and at [subtitleSize], long lines cut at
/// [splitAt] characters when set, branded as [watermark] says, cut to
/// [trim] when set, with the sound of [voice] when set.
typedef RecordingShareOptions = ({
  bool asVideo,
  SubtitleTrack? subtitles,
  bool readings,
  int? splitAt,
  SubtitleSize subtitleSize,
  Watermark watermark,
  TrimRange? trim,
  VoiceTrack? voice,
});

/// A recording's voice-over in [lang] as a video's or a shared file's
/// sound, with the recording's own sound quietly under it when
/// [underneath].
typedef VoiceTrack = ({String lang, bool underneath});

/// The sound of [recording] with [voice], and the part of it that [clip]
/// is, or null when it is all of it. The voice-over is mixed with the
/// original into [dir] when they play together, with [onProgress] told how
/// far that is from 0 to 1.
Future<({File file, Clip? clip})> voicedSound(
  Library library,
  MediaTools media,
  File recording,
  VoiceTrack? voice,
  Clip? clip,
  Directory dir, {
  required double seconds,
  void Function(double done)? onProgress,
}) async {
  if (voice == null) return (file: recording, clip: clip);
  final file = library.voiceOverFile(recording, voice.lang);
  if (!voice.underneath) return (file: file, clip: clip);
  final mix = File(p.join(dir.path, 'sound.m4a'));
  await media.addVoiceOver(
    recording,
    file,
    mix,
    picture: false,
    underneath: true,
    clip: clip,
    onTime: seconds <= 0
        ? null
        : (at) => onProgress?.call((at / seconds).clamp(0.0, 1.0)),
  );
  return (file: mix, clip: null);
}

/// Writes [recording] with [voice] as its sound, cut to [trim], either of
/// them when set, into [dir] and returns the file. [onProgress] gets how
/// far it is from 0 to 1.
Future<File> exportRecording(
  Library library,
  MediaTools media,
  Recording recording,
  Directory dir, {
  VoiceTrack? voice,
  TrimRange? trim,
  void Function(double done)? onProgress,
}) async {
  final file = recording.file;
  final picture = recording.isVideo;
  final clip = trim?.clip;
  final seconds = clip?.length ?? await media.duration(file) ?? 0;
  File output(String extension) =>
      File(p.join(dir.path, '${recording.name}$extension'));
  if (voice != null && picture && clip == null) {
    final out = output(pictureCopyExtension(file));
    await media.addVoiceOver(
      file,
      library.voiceOverFile(file, voice.lang),
      out,
      picture: true,
      underneath: voice.underneath,
      onTime: seconds <= 0
          ? null
          : (at) => onProgress?.call((at / seconds).clamp(0.0, 1.0)),
    );
    return out;
  }
  final mixing = voice != null && voice.underneath;
  final half = mixing && picture;
  final work = dir.createTempSync('sound');
  try {
    final sound = await voicedSound(
      library,
      media,
      file,
      voice,
      clip,
      work,
      seconds: seconds,
      onProgress: (done) => onProgress?.call(half ? done / 2 : done),
    );
    if (!picture && sound.clip == null) {
      return await sound.file.copy(output(p.extension(sound.file.path)).path);
    }
    final out = output(
      trimmedExtension(picture ? file : sound.file, picture: picture),
    );
    await media.trim(
      picture ? file : sound.file,
      out,
      clip: clip!,
      picture: picture,
      sound: picture && voice != null ? sound.file : null,
      soundClip: sound.clip,
      onProgress: (done) => onProgress?.call(half ? 0.5 + done / 2 : done),
      onRetry: () => onProgress?.call(half ? 0.5 : 0),
    );
    return out;
  } finally {
    work.deleteSync(recursive: true);
  }
}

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
/// translation in the order of [languages].
List<SubtitleTrack> subtitleTracks(
  Library library,
  File recording,
  LanguageList languages,
) => [
  if (library.sidecarFile(recording, Sidecar.transcriptSrt).existsSync())
    const SubtitleTrack.transcript(),
  for (final lang in languages.sorted(library.translationLangs(recording)))
    SubtitleTrack.translation(lang),
];

/// The language [track] of [recording] is in.
Language trackLanguage(
  SubtitleTrack track,
  Recording recording,
  LanguageList languages,
) => languages.resolve(track.lang ?? recording.lang);

/// [track] of [recording] by name, with its language.
String trackName(
  SubtitleTrack track,
  Recording recording,
  LanguageList languages,
) =>
    '${track.isTranscript ? 'Transcript' : 'Translation'} '
    '(${trackLanguage(track, recording, languages).name})';

/// [wanted] when it is one of [tracks], else the first of them.
SubtitleTrack? startingTrack(
  List<SubtitleTrack> tracks,
  SubtitleTrack? wanted,
) => tracks.contains(wanted) ? wanted : tracks.firstOrNull;

/// The cues of [track] for [recording] as subtitles, with furigana in ruby
/// notation when [readings] and it has them, cut by [splitLongCues] at
/// [splitAt] characters when set.
List<Cue> subtitleCues(
  Library library,
  File recording,
  SubtitleTrack track, {
  bool readings = false,
  required int? splitAt,
}) {
  List<Cue> split(List<Cue> cues) =>
      splitAt == null ? cues : splitLongCues(cues, maxChars: splitAt);
  final marked = readings ? readingsFile(library, recording, track) : null;
  if (marked != null && marked.existsSync()) {
    return split(parseSrt(marked.readAsStringSync()));
  }
  final file = track.isTranscript
      ? library.sidecarFile(recording, Sidecar.transcriptSrt)
      : library.translationFile(recording, track.lang!);
  if (!file.existsSync()) return const [];
  return split(parseSrt(stripRuby(file.readAsStringSync())));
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

/// The layers of a frame of a video made from an audio recording.
enum FramePart { background, circle, subtitle }

/// One frame of a video made from an audio recording: a circle that grows
/// with [level] (0 to 1) in the middle, [subtitle] below it, written in
/// [language]'s direction, and the app's branding as [watermark] says,
/// crediting it with the subtitles when [subtitled]. Drawn on a square of
/// any size, laid out as [videoFrameSize] pixels, in the dark scheme
/// [colors].
class AudioFramePainter extends CustomPainter {
  const AudioFramePainter({
    required this.colors,
    required this.level,
    this.subtitle,
    this.language,
    this.watermark = Watermark.full,
    this.subtitled = false,
    this.subtitleScale = 1,
    this.spans = const [],
    this.seconds = 0,
    this.moon,
    this.parts = const {
      FramePart.background,
      FramePart.circle,
      FramePart.subtitle,
    },
  });

  final ColorScheme colors;
  final bool subtitled;

  /// How large [subtitle] is, as a share of the default.
  final double subtitleScale;

  /// The layers drawn, on a transparent canvas when the background is not
  /// one of them.
  final Set<FramePart> parts;

  /// When subtitles show, from [penSpans], so the app's mark can write
  /// around the circle while they do.
  final List<Span> spans;

  /// The moment this frame shows, in seconds from the start.
  final double seconds;

  /// How far the moon disc dips, as [moonAt] gives it for [seconds] when
  /// not given.
  final double? moon;

  /// Anything but [Watermark.none] puts the app's mark in the circle, and
  /// [Watermark.full] adds its name and address at the top.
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
    if (parts.contains(FramePart.background)) {
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, side, side),
        Paint()..color = colors.surfaceContainer,
      );
      if (watermark == Watermark.full) _brand(canvas);
    }
    if (parts.contains(FramePart.circle)) _circle(canvas);
    canvas.restore();
    final hasSubtitle = subtitle != null && subtitle.trim().isNotEmpty;
    if (hasSubtitle && parts.contains(FramePart.subtitle)) {
      paintSubtitle(
        canvas,
        size,
        text: subtitle.trim(),
        language: language,
        scale: subtitleScale,
      );
    }
  }

  /// The circle that grows with [level], with the app's mark or a sound
  /// icon in it.
  void _circle(Canvas canvas) {
    const side = videoFrameSize;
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
    if (watermark == Watermark.none) {
      _icon(canvas, center);
    } else {
      final box = Rect.fromCircle(center: center, radius: core);
      paintRecordStrokes(canvas, box, colors.onPrimary, spans, seconds);
      paintThothMark(
        canvas,
        box,
        colors.onPrimary,
        pen: penAt(spans, seconds),
        moon: moon ?? moonAt(spans, seconds),
      );
    }
  }

  void _icon(Canvas canvas, Offset center) {
    final icon = Symbols.graphic_eq;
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

  /// The app's name and address, centred at the top.
  void _brand(Canvas canvas) {
    final key = (colors.onSurface, colors.onSurfaceVariant, subtitled);
    var picture = _brandPictures[key];
    if (picture == null) {
      final recorder = ui.PictureRecorder();
      _drawBrand(Canvas(recorder));
      picture = _brandPictures[key] = recorder.endRecording();
    }
    canvas.drawPicture(picture);
  }

  void _drawBrand(Canvas canvas) {
    final name = _layout(
      'Thoth',
      brandNameStyle(colors.onSurface, _brandName),
      1,
      TextDirection.ltr,
    );
    final address = _layout(
      'remls.io/Thoth',
      brandAddressStyle(
        colors.onSurfaceVariant,
        _brandName * brandAddressScale,
      ),
      1,
      TextDirection.ltr,
    );
    var top = 44.0;
    if (subtitled) {
      final credit = _layout(
        'Subtitled with',
        brandCreditStyle(colors, _brandName * brandCreditScale),
        1,
        TextDirection.ltr,
      );
      credit.paint(canvas, Offset((videoFrameSize - credit.width) / 2, top));
      top += credit.height + _brandName * brandCreditGapScale;
    }
    name.paint(canvas, Offset((videoFrameSize - name.width) / 2, top));
    address.paint(
      canvas,
      Offset((videoFrameSize - address.width) / 2, top + name.height),
    );
  }

  TextPainter _layout(
    String text,
    TextStyle style,
    int? maxLines,
    TextDirection direction,
  ) => TextPainter(
    text: TextSpan(text: text, style: appFont.merge(style)),
    textAlign: TextAlign.center,
    textDirection: direction,
    maxLines: maxLines,
    ellipsis: '…',
  )..layout(maxWidth: videoFrameSize - 96);

  @override
  bool shouldRepaint(AudioFramePainter old) =>
      old.colors != colors ||
      old.watermark != watermark ||
      old.spans != spans ||
      old.seconds != seconds ||
      old.moon != moon ||
      old.level != level ||
      old.parts != parts ||
      old.subtitleScale != subtitleScale ||
      old.subtitled != subtitled ||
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
  double scale = 1,
}) {
  final key = (
    text,
    scale,
    size.width,
    size.height,
    language?.rtl ?? false,
    language?.textScale ?? 1.0,
  );
  var picture = _subtitlePictures.remove(key);
  if (picture == null) {
    final recorder = ui.PictureRecorder();
    _drawSubtitle(Canvas(recorder), size, text, language, scale);
    picture = recorder.endRecording();
  }
  _subtitlePictures[key] = picture;
  if (_subtitlePictures.length > 8) {
    _subtitlePictures.remove(_subtitlePictures.keys.first);
  }
  canvas.drawPicture(picture);
}

/// The app's name and address drawn in each pair of text colors.
final _brandPictures = <(Color, Color, bool), ui.Picture>{};

/// The readings of [text] laid out as [paintSubtitle] draws them in a
/// frame of [size], each with its box relative to its line's top left.
List<List<(String, Rect)>> subtitleReadings(
  String text,
  Size size,
  Language? language,
) {
  final block = _SubtitleBlock(size, text, language);
  final readings = [for (final line in block.lines) line.readingRects];
  block.dispose();
  return readings;
}

/// Subtitles drawn lately, reused while the same line shows from frame to
/// frame, the latest last.
final _subtitlePictures =
    <(String, double, double, double, bool, double), ui.Picture>{};

/// How far up from the bottom of a frame of [size] the subtitles of [text]
/// reach, in [language]'s text size, laid out as [paintSubtitle] draws
/// them.
double subtitleReach(
  String text,
  Size size,
  Language? language, {
  double scale = 1,
}) {
  final block = _SubtitleBlock(size, text, language, scale: scale);
  final reach = block.reach;
  block.dispose();
  return reach;
}

/// [text] laid out as subtitles at the bottom of a frame of [size]: one
/// dark box a line, in [language]'s text size and each line's direction,
/// sized from the frame's shorter side.
class _SubtitleBlock {
  _SubtitleBlock(Size size, String text, this.language, {double scale = 1})
    : fontSize = size.shortestSide * 0.045 * scale,
      margin = size.shortestSide / 30,
      width = size.width,
      height = size.height {
    final scaler = TextScaler.linear(language?.textScale ?? 1);
    final style = TextStyle(
      color: Colors.white,
      fontSize: fontSize,
      fontWeight: FontWeight.w500,
      height: 1.35,
    ).merge(fontOf(language));
    final maxWidth = math.min(
      size.width - 2 * margin - fontSize * 0.6,
      scaler.scale(fontSize) * 26,
    );
    lines = [
      for (final line in text.split('\n'))
        if (line.trim().isNotEmpty) _SubtitleLine(line.trim(), style, scaler),
    ];
    for (final line in lines) {
      line.layout(maxWidth, language: language);
    }
  }

  final Language? language;
  final double fontSize;
  final double margin;
  final double width;
  final double height;
  late final List<_SubtitleLine> lines;

  double get _padX => fontSize * 0.27;
  double get _padY => fontSize * 0.07;
  double get _gap => fontSize * 0.13;

  /// How far up from the bottom of the frame the boxes reach.
  double get reach =>
      margin +
      lines.fold(0.0, (sum, l) => sum + l.painter.height + 2 * _padY + _gap);

  void paint(Canvas canvas) {
    var top = height - reach;
    final band = Paint()..color = Colors.black.withValues(alpha: 0.75);
    for (final line in lines) {
      final painter = line.painter;
      top += _gap;
      final box = Rect.fromLTWH(
        (width - painter.width) / 2 - _padX,
        top,
        painter.width + 2 * _padX,
        painter.height + 2 * _padY,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, Radius.circular(fontSize * 0.13)),
        band,
      );
      line.paint(canvas, Offset(box.left + _padX, box.top + _padY));
      top = box.bottom;
    }
  }

  void dispose() {
    for (final line in lines) {
      line.painter.dispose();
    }
  }
}

void _drawSubtitle(
  Canvas canvas,
  Size size,
  String text,
  Language? language,
  double scale,
) {
  final block = _SubtitleBlock(size, text, language, scale: scale);
  block.paint(canvas);
  block.dispose();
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

  /// Where each of [segments] sits in the laid out text, as the start and
  /// end of its base.
  final List<(int, int)> _ranges = [];

  void layout(double maxWidth, {required Language? language}) {
    final plain = segments.map((s) => s.base).join();
    final runs = latinRunsIn(plain, language);
    final direction = lineIsRtl(plain, rtl: language?.rtl ?? false)
        ? TextDirection.rtl
        : TextDirection.ltr;
    final baseStyle = _ruby ? style.copyWith(height: rubyLineHeight) : style;
    _ranges.clear();
    final children = <InlineSpan>[];
    final gaps = <PlaceholderDimensions>[];
    var at = 0;
    var plainAt = 0;
    for (final segment in segments) {
      final gap = _gap(segment, baseStyle);
      void addGap() {
        children.add(
          const WidgetSpan(
            child: SizedBox.shrink(),
            alignment: .baseline,
            baseline: .alphabetic,
          ),
        );
        gaps.add(
          PlaceholderDimensions(
            size: Size(gap, 0),
            alignment: .baseline,
            baseline: .alphabetic,
            baselineOffset: 0,
          ),
        );
        at++;
      }

      if (gap > 0) addGap();
      children.add(runSpan(segment.base, plainAt, runs));
      _ranges.add((at, at + segment.base.length));
      at += segment.base.length;
      plainAt += segment.base.length;
      if (gap > 0) addGap();
    }
    final span = TextSpan(style: baseStyle, children: children);
    painter =
        TextPainter(
            text: span,
            textAlign: TextAlign.center,
            textDirection: direction,
            textScaler: scaler,
          )
          ..setPlaceholderDimensions(gaps)
          ..layout(
            maxWidth: balancedWidth(
              span,
              maxWidth,
              textScaler: scaler,
              textDirection: direction,
              placeholders: gaps,
            ),
          );
  }

  /// The room to leave on each side of [segment]'s base so that its
  /// reading fits over it.
  double _gap(RubySegment segment, TextStyle baseStyle) {
    final reading = segment.reading;
    if (reading == null) return 0;
    final base = TextPainter(
      text: TextSpan(text: segment.base, style: baseStyle),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final above = _reading(reading);
    final gap = math.max(0.0, (above.width - base.width) / 2);
    base.dispose();
    above.dispose();
    return gap;
  }

  /// [reading] laid out in the size readings are drawn in.
  TextPainter _reading(String reading) => TextPainter(
    text: TextSpan(
      text: reading,
      style: style.copyWith(
        fontSize: scaler.scale(style.fontSize!) * 0.5,
        height: 1,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  void paint(Canvas canvas, Offset offset) {
    painter.paint(canvas, offset);
    if (_ruby) _paintReadings(canvas, offset);
  }

  /// The readings and the boxes they are drawn in, relative to the line's
  /// top left.
  List<(String, Rect)> get readingRects {
    final fontSize = scaler.scale(style.fontSize!);
    final lines = painter.computeLineMetrics();
    final rects = <(String, Rect)>[];
    for (final (k, segment) in segments.indexed) {
      final reading = segment.reading;
      if (reading == null) continue;
      final (start, end) = _ranges[k];
      final boxes = painter.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );
      if (boxes.isEmpty) continue;
      final first = boxes.first.toRect();
      final word = boxes
          .map((b) => b.toRect())
          .where((r) => (r.center.dy - first.center.dy).abs() < 1)
          .reduce((a, b) => a.expandToInclude(b));
      final baseline = lines
          .firstWhere(
            (l) => word.center.dy < l.baseline + l.descent,
            orElse: () => lines.last,
          )
          .baseline;
      final text = _reading(reading);
      rects.add((
        reading,
        Offset(
              word.center.dx - text.width / 2,
              baseline - fontSize * 0.92 - text.height,
            ) &
            text.size,
      ));
      text.dispose();
    }
    return rects;
  }

  void _paintReadings(Canvas canvas, Offset offset) {
    for (final (reading, rect) in readingRects) {
      final text = _reading(reading);
      text.paint(canvas, offset + rect.topLeft);
      text.dispose();
    }
  }
}

/// Subtitles drawn over a frame, for laying over a video.
class SubtitlePainter extends CustomPainter {
  const SubtitlePainter({required this.text, this.language, this.scale = 1});

  final String? text;
  final Language? language;

  /// How large the subtitles are, as a share of the default.
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final text = this.text?.trim();
    if (text == null || text.isEmpty) return;
    paintSubtitle(canvas, size, text: text, language: language, scale: scale);
  }

  @override
  bool shouldRepaint(SubtitlePainter old) =>
      old.text != text || old.language != language || old.scale != scale;
}

/// The lines of [track] for [recording], with furigana when [readings], cut
/// at [splitAt] characters when set, cut to [trim] and timed from its start
/// when set.
List<Cue> _cues(
  Library library,
  Recording recording,
  SubtitleTrack? track,
  bool readings,
  TrimRange? trim,
  int? splitAt,
) {
  if (track == null) return const [];
  final cues = subtitleCues(
    library,
    recording.file,
    track,
    readings: readings,
    splitAt: splitAt,
  );
  return trim == null ? cues : trimCues(cues, trim);
}

/// A moment of a video being made, to show how far it has got: the
/// [frame] drawn for it as raw RGBA pixels [videoFrameSize] square, or for
/// a video recording, the [subtitle] in [language] over the recording at
/// [source] seconds.
typedef VideoMoment = ({
  Uint8List? frame,
  double source,
  String? subtitle,
  Language? language,
});

/// A job that makes a video, publishing the latest [moment] as it goes.
mixin MakesVideo on Job {
  final moment = ValueNotifier<VideoMoment?>(null);

  /// How large the video's subtitles are.
  SubtitleSize get subtitleSize;

  /// The downloaded fonts, or null to use only the bundled ones.
  FontStore? get fonts;

  /// The file being made.
  File get video;

  /// The voice-over the video has as its sound, if any.
  VoiceTrack? get voice;

  Directory? _mix;

  /// The video's sound, [seconds] long, as [voicedSound] gives it.
  Future<({File file, Clip? clip})> mixSound(
    Library library,
    MediaTools media,
    Recording recording,
    Clip? clip,
    double seconds,
  ) {
    final voice = this.voice;
    final Directory dir;
    if (voice != null && voice.underneath) {
      dir = _mix = video.parent.createTempSync('sound');
      setStatus('Adding the voice-over', progress: 0);
    } else {
      dir = video.parent;
    }
    return voicedSound(
      library,
      media,
      recording.file,
      voice,
      clip,
      dir,
      seconds: seconds,
      onProgress: (done) => setStatus('Adding the voice-over', progress: done),
    );
  }

  /// Deletes what [mixSound] made.
  void deleteMix() {
    _mix?.deleteSync(recursive: true);
    _mix = null;
  }

  /// Waits for [language]'s font to load, if it is downloading or not
  /// downloaded yet.
  Future<void> waitForFont(Language? language) async {
    final fonts = this.fonts;
    if (fonts == null || language == null) return;
    if (fonts.stateOf(language.font)
        case FontState.bundled || FontState.ready) {
      return;
    }
    setStatus('Waiting for the ${language.name} font');
    await fonts.ready(language.font);
  }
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

/// How far from the middle of an audio video's frame its circle reaches
/// at its loudest, rings included, in [videoFrameSize] pixels.
const _circleReach = 196.0;

/// [painter]'s picture over a frame [videoFrameSize] pixels square, cut to
/// [region], as raw RGBA pixels with straight alpha.
Future<Uint8List> renderRegion(CustomPainter painter, Rect region) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..translate(-region.left, -region.top);
  painter.paint(canvas, const Size(videoFrameSize, videoFrameSize));
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    region.width.round(),
    region.height.round(),
  );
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

/// Makes [recording], an audio recording, into a square video at [video],
/// with [subtitles] drawn in when set, with furigana when [readings].
class AudioVideoJob extends Job with MakesVideo {
  AudioVideoJob({
    required this.library,
    required this.recording,
    required this.languages,
    required this.media,
    required this.video,
    required this.colors,
    this.subtitles,
    this.readings = false,
    this.splitAt,
    this.watermark = Watermark.full,
    this.trim,
    this.voice,
    this.subtitleSize = SubtitleSize.medium,
    this.fonts,
  });

  final Library library;
  final Recording recording;
  final LanguageList languages;
  final MediaTools media;
  @override
  final File video;

  /// The dark scheme the frames are drawn in.
  final ColorScheme colors;
  final SubtitleTrack? subtitles;

  /// Whether the subtitles show their furigana.
  final bool readings;

  /// The line length long subtitles are cut at, or null to leave them whole.
  final int? splitAt;

  /// How much of the app's branding the frames carry.
  final Watermark watermark;

  /// The part of the recording to keep, or null for all of it.
  final TrimRange? trim;

  /// The voice-over the video has as its sound, or null for the
  /// recording's own.
  @override
  final VoiceTrack? voice;

  @override
  final SubtitleSize subtitleSize;

  @override
  final FontStore? fonts;

  @override
  Future<void> perform() async {
    var cancelled = false;
    onCancel = () {
      cancelled = true;
      media.cancel();
    };
    setStatus('Measuring loudness');
    final file = recording.file;
    final full = await media.duration(file);
    if (full == null) {
      throw const JobFailure('could not read the recording');
    }
    final clip = trim?.clip;
    final duration = clip?.length ?? full;
    final sound = await mixSound(library, media, recording, clip, duration);
    if (cancelled) throw const JobFailure('cancelled');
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
    if (cancelled) throw const JobFailure('cancelled');
    final track = subtitles;
    final language = track == null
        ? null
        : languages.resolve(track.lang ?? recording.lang);
    await waitForFont(language);
    if (cancelled) throw const JobFailure('cancelled');
    final cues = _cues(library, recording, subtitles, readings, trim, splitAt);
    final total = (duration * videoFps).ceil();
    final spans = penSpans(cues);
    const side = videoFrameSize;
    const frame = Size(side, side);
    var reach = 0.0;
    for (final cue in cues) {
      final text = subtitleText(cue).trim();
      if (text.isEmpty) continue;
      reach = math.max(
        reach,
        subtitleReach(text, frame, language, scale: subtitleSize.scale),
      );
    }
    final band = reach == 0
        ? 0
        : math.min(side.toInt(), _even(reach.ceil() + 3));
    final circle =
        _even(side / 2 + _circleReach) - _even(side / 2 - _circleReach);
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
        subtitled: track != null,
        parts: const {FramePart.background},
      ),
    );

    var making = 'Making the video';

    Stream<Uint8List> circles() async* {
      final spring = MoonSpring(spans);
      Future<Uint8List>? shownPicture;
      (int, int, int, int)? shown;

      /// Picture [i], drawn only when it differs from the one before.
      Future<Uint8List> picture(int i) {
        final seconds = i / videoFps;
        final level = levels.isEmpty
            ? 0.0
            : levels[i.clamp(0, levels.length - 1)];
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

      final throttle = Throttle();
      var next = total > 0 ? picture(0) : null;
      for (var i = 0; i < total && !cancelled; i++) {
        final current = await next!;
        if (i + 1 < total) next = picture(i + 1);
        yield current;
        if (i % (videoFps ~/ 2) == 0) {
          final seconds = i / videoFps;
          final level = levels.isEmpty
              ? 0.0
              : levels[i.clamp(0, levels.length - 1)];
          moment.value = (
            frame: await renderFrame(
              AudioFramePainter(
                colors: colors,
                watermark: watermark,
                subtitled: track != null,
                spans: spans,
                seconds: seconds,
                level: level,
                subtitle: subtitleAt(cues, seconds),
                language: language,
                subtitleScale: subtitleSize.scale,
              ),
            ),
            source: 0,
            subtitle: null,
            language: null,
          );
        }
        if (throttle.ready || i + 1 == total) {
          setStatus(
            '$making (${formatClock((i + 1) / videoFps)} of '
            '${formatClock(duration)})',
            progress: i / total,
          );
        }
      }
    }

    Stream<Uint8List> bands() async* {
      Uint8List? picture;
      String? drawn;
      var first = true;
      final count = (duration * _overlayFps).ceil();
      var cue = 0;
      for (var i = 0; i < count && !cancelled; i++) {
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
          picture = await renderSubtitleBand(
            text,
            width: side.toInt(),
            height: side.toInt(),
            band: band,
            language: language,
            scale: subtitleSize.scale,
          );
        }
        yield picture!;
      }
    }

    try {
      await media.encodeVideo(
        background: background,
        circle: circles,
        circleSize: circle,
        band: bands,
        bandHeight: band,
        bandFps: _overlayFps,
        onRetry: () => making = 'Making the video again with another encoder',
        size: side.toInt(),
        fps: videoFps,
        seconds: duration,
        audio: sound.file,
        output: video,
        clip: sound.clip,
      );
    } finally {
      onCancel = null;
      deleteMix();
    }
    if (cancelled) throw const JobFailure('cancelled');
  }
}

/// Corner logo pictures a second, enough for its nib to move smoothly.
const _cornerFps = 30;

/// How often the picture shown while a video recording is made moves on,
/// in seconds. Each move makes the player seek the recording, which slows
/// the export.
const _previewSeconds = 3;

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
  double scale = 1,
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
      scale: scale,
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
class VideoSubtitlesJob extends Job with MakesVideo {
  VideoSubtitlesJob({
    required this.library,
    required this.recording,
    required this.languages,
    required this.media,
    required this.video,
    required this.colors,
    this.subtitles,
    this.readings = false,
    this.splitAt,
    this.watermark = Watermark.full,
    this.trim,
    this.voice,
    this.subtitleSize = SubtitleSize.medium,
    this.fonts,
  });

  final Library library;
  final Recording recording;
  final LanguageList languages;
  final MediaTools media;
  @override
  final File video;
  final SubtitleTrack? subtitles;

  /// The dark scheme the end card and corner logo are drawn in.
  final ColorScheme colors;
  final bool readings;

  /// The line length long subtitles are cut at, or null to leave them whole.
  final int? splitAt;

  /// Anything but [Watermark.none] puts the app's logo in the top left
  /// corner, and [Watermark.full] adds the end card.
  final Watermark watermark;

  /// The spans the corner logo's pen follows, once the subtitles are read.
  List<Span> logoSpans = const [];

  /// The part of the recording to keep, or null for all of it.
  final TrimRange? trim;

  /// The voice-over the video has as its sound, or null for the
  /// recording's own.
  @override
  final VoiceTrack? voice;

  @override
  final SubtitleSize subtitleSize;

  @override
  final FontStore? fonts;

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
    final full = await media.duration(file);
    if (shown == null || full == null) {
      throw const JobFailure('could not read the video');
    }
    final clip = trim?.clip;
    final duration = clip?.length ?? full;
    final shorter = math.min(shown.width, shown.height);
    final scale = shorter > _maxShortSide ? _maxShortSide / shorter : 1.0;
    final width = _even(shown.width * scale);
    final height = _even(shown.height * scale);
    final track = subtitles;
    final language = languages.resolve(track?.lang ?? recording.lang);
    if (track != null) await waitForFont(language);
    if (cancelled) throw const JobFailure('cancelled');
    final cues = _cues(library, recording, subtitles, readings, trim, splitAt);
    final frame = Size(width.toDouble(), height.toDouble());
    var reach = 0.0;
    for (final cue in cues) {
      final text = subtitleText(cue).trim();
      if (text.isEmpty) continue;
      reach = math.max(
        reach,
        subtitleReach(text, frame, language, scale: subtitleSize.scale),
      );
    }
    final band = reach == 0 ? 0 : math.min(height, _even(reach.ceil() + 3));
    final total = (duration * _overlayFps).ceil();
    final hasSound =
        voice != null || (await media.streams(file))?.audio != null;
    final sound = await mixSound(library, media, recording, clip, duration);
    if (cancelled) throw const JobFailure('cancelled');
    final corner = cornerLogoBox(width, height);
    final spans = logoSpans = penSpans(cues);

    var making = 'Making the video';
    final throttle = Throttle();

    /// Reports how far the video has got at [seconds] in, with [subtitle]
    /// showing, every [every]th of [count] pictures.
    void report(int i, int count, int every, double seconds, String? text) {
      if (i % every == 0) {
        moment.value = (
          frame: null,
          source: (clip?.start ?? 0) + seconds,
          subtitle: text,
          language: language,
        );
      }
      if (throttle.ready || i + 1 == count) {
        setStatus(
          '$making (${formatClock(seconds)} of ${formatClock(duration)})',
          progress: i / count,
        );
      }
    }

    Stream<Uint8List> logo() async* {
      final spring = MoonSpring(spans);
      final pictures = <(int, int), Future<Uint8List>>{};
      final count = (duration * _cornerFps).ceil();

      /// Picture [i], reused while the mark rests in the same pose.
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
      for (var i = 0; i < count && !cancelled; i++) {
        final current = await next!;
        if (i + 1 < count) next = picture(i + 1);
        yield current;
        if (band == 0) {
          report(i, count, _cornerFps * _previewSeconds, i / _cornerFps, null);
        }
      }
    }

    Stream<Uint8List> frames() async* {
      Uint8List? frame;
      String? drawn;
      var first = true;
      var cue = 0;
      for (var i = 0; i < total && !cancelled && band > 0; i++) {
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
            scale: subtitleSize.scale,
          );
        }
        yield frame!;
        report(i, total, _overlayFps * _previewSeconds, seconds, text);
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
        endCard: watermark == Watermark.full
            ? () => endCardFrames(
                colors: colors,
                subtitled: track != null,
                width: width,
                height: height,
              )
            : null,
        endFps: endCardFps,
        endSeconds: endCardSeconds,
        jingle: watermark == Watermark.full
            ? (await rootBundle.load(endCardJingle)).buffer.asUint8List()
            : null,
        leadSeconds: duration,
        corner: watermark == Watermark.none ? null : logo,
        cornerSize: corner.size,
        cornerMargin: corner.margin,
        cornerFps: _cornerFps,
        hasSound: hasSound,
        clip: clip,
        sound: voice == null ? null : sound.file,
        soundClip: voice == null ? null : sound.clip,
      );
    } finally {
      onCancel = null;
      deleteMix();
    }
    if (cancelled) throw const JobFailure('cancelled');
  }
}

/// The app's mark, a moon disc in a crescent on a pen nib, in [color],
/// filling [box] the way it fills the launcher icon's circle. With [pen] at
/// 1 the whole mark dips until the nib touches the edge of that circle, as
/// if writing. Values between 0 and 1 move it part of the way. The moon
/// disc dips by [moon] instead, the same as [pen] when not given.
///
/// [lift] moves the crescent and nib down by that many of the mark's 72
/// units, and [opacity] fades them as one shape. With [eye], the disc is
/// drawn as that eye.
void paintThothMark(
  Canvas canvas,
  Rect box,
  Color color, {
  double pen = 0,
  double? moon,
  double lift = 0,
  double opacity = 1,
  MarkEye? eye,
}) {
  final dip = 4 * pen.clamp(0.0, 1.0);
  canvas.save();
  canvas.translate(box.left, box.top);
  canvas.scale(box.width / 72, box.height / 72);
  canvas.translate(-18, 4 + dip - 18);
  final paint = Paint()..color = color;
  if (opacity > 0) {
    if (opacity < 1) {
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    } else {
      canvas.save();
    }
    canvas.translate(0, lift);
    canvas.drawPath(_crescent, paint);
    canvas.drawPath(_nib, paint);
    canvas.restore();
  }
  final disc = Offset(54, 39 + 4 * (moon ?? pen) - dip);
  if (eye == null) {
    canvas.drawCircle(disc, _discRadius, paint);
  } else {
    eye._paint(canvas, disc, color);
  }
  canvas.restore();
}

final _crescent = Path()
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
  ..close();

final _nib = Path()
  ..moveTo(49.5, 65)
  ..lineTo(58.5, 65)
  ..lineTo(58.5, 73)
  ..lineTo(54, 82)
  ..lineTo(49.5, 73)
  ..close();

const _discRadius = 11.5;

/// The mark's disc drawn as an eye, in the mark's 72 units.
class MarkEye {
  const MarkEye({
    required this.pupilColor,
    required this.glintColor,
    this.open = 1,
    this.pupil,
    this.opacity = 1,
  });

  /// The pupil's color.
  final Color pupilColor;

  /// The color of the light caught in the eye, beside the pupil.
  final Color glintColor;

  /// How far apart the lids are, from 0 for shut to 1 for the whole disc.
  final double open;

  /// Where the pupil sits from the disc's centre, or none for no pupil.
  final Offset? pupil;

  /// How opaque the whole eye is.
  final double opacity;

  void _paint(Canvas canvas, Offset centre, Color color) {
    if (opacity <= 0) return;
    if (opacity < 1) {
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    } else {
      canvas.save();
    }
    const r = _discRadius;
    final lids = open.clamp(0.0, 1.0);
    if (lids < 0.2) {
      const thick = 1.4;
      canvas.drawRect(
        Rect.fromCenter(
          center: centre,
          width: 2 * math.sqrt(r * r - thick * thick / 4),
          height: thick,
        ),
        Paint()..color = color.withValues(alpha: color.a * (1 - lids / 0.2)),
      );
    }
    if (lids > 0) {
      if (lids < 1) {
        final h = lids * r;
        final arc = Radius.circular((r * r + h * h) / (2 * h));
        canvas.clipPath(
          Path()
            ..moveTo(centre.dx - r, centre.dy)
            ..arcToPoint(Offset(centre.dx + r, centre.dy), radius: arc)
            ..arcToPoint(Offset(centre.dx - r, centre.dy), radius: arc)
            ..close(),
        );
      }
      canvas.drawCircle(centre, r, Paint()..color = color);
      final pupil = this.pupil;
      if (pupil != null) {
        canvas.drawCircle(centre + pupil, 4.6, Paint()..color = pupilColor);
        canvas.drawCircle(
          centre + const Offset(-3.4, -3.8),
          1.5,
          Paint()..color = glintColor.withValues(alpha: glintColor.a * 0.9),
        );
      }
    }
    canvas.restore();
  }
}

/// A stretch of time, in seconds, that a subtitle shows.
typedef Span = ({double start, double end});

/// Seconds the nib takes to reach the circle or lift off it.
const _penSeconds = 0.25;

/// The stretches of [cues] that show a subtitle, in seconds, one per line.
List<Span> penSpans(List<Cue> cues) => [
  for (final cue in cues)
    if (subtitleText(cue).trim().isNotEmpty) (start: cue.start, end: cue.end),
];

/// How far the mark dips at [seconds], from 0 resting to 1 with the nib on
/// the circle. It eases down when a subtitle in [spans] appears and back up
/// when it goes, so between lines that follow closely it lifts only part of
/// the way.
double penAt(List<Span> spans, double seconds) {
  double ease(double x) {
    final t = x.clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  var pen = 0.0;
  for (final span in _around(spans, seconds, _penSeconds)) {
    final here = seconds < span.end
        ? ease((seconds - span.start) / _penSeconds)
        : 1 - ease((seconds - span.end) / _penSeconds);
    pen = math.max(pen, here);
  }
  return pen;
}

/// How far the moon disc dips at [seconds]: it follows [penAt] on a spring,
/// so it trails the nib, overshoots a little and settles.
double moonAt(List<Span> spans, double seconds) =>
    MoonSpring(spans).at(seconds);

/// The moon's spring over [spans], carried forward from the last moment
/// asked for when moments come in order, as frames do.
class MoonSpring {
  MoonSpring(this.spans);

  final List<Span> spans;
  double? _time;
  double _moon = 0;
  double _speed = 0;

  /// How far the moon disc dips at [seconds], as [moonAt] gives it.
  double at(double seconds) {
    const omega = 2 * math.pi * 3;
    const damping = 0.45;
    const step = 1 / 240;
    final last = _time;
    if (last == null || seconds < last || seconds - last > 1) {
      _time = seconds - 1;
      _moon = penAt(spans, _time!);
      _speed = 0;
    }
    var time = _time!;
    while (time < seconds) {
      final dt = math.min(step, seconds - time);
      final pull =
          omega * omega * (penAt(spans, time) - _moon) -
          2 * damping * omega * _speed;
      _speed += pull * dt;
      _moon += _speed * dt;
      time += dt;
    }
    _time = time;
    return _moon;
  }
}

/// Seconds the circle takes to turn once under the pen, like a record.
const _turnSeconds = 5.0;

/// Seconds a stroke takes to fade once the pen lifts.
const _strokeFadeSeconds = 1.5;

/// Whether any stroke shows on the circle at [seconds].
bool strokesShow(List<Span> spans, double seconds) =>
    _around(spans, seconds, _strokeFadeSeconds).any(
      (s) =>
          seconds >= s.start + _penSeconds &&
          seconds < s.end + _strokeFadeSeconds,
    );

/// The latest end among the first spans of a list, for [_around].
final _endsSoFar = Expando<List<double>>();

/// The spans in [spans] that started by [seconds] and ended less than
/// [after] seconds before it, found from the end without scanning the rest.
Iterable<Span> _around(List<Span> spans, double seconds, double after) sync* {
  final ends = _endsSoFar[spans] ??= () {
    var latest = double.negativeInfinity;
    return [for (final s in spans) latest = math.max(latest, s.end)];
  }();
  var low = 0;
  var high = spans.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (spans[middle].start <= seconds) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  for (var i = low - 1; i >= 0 && ends[i] + after > seconds; i--) {
    yield spans[i];
  }
}

/// Draws in [color] the strokes the pen has written by [seconds] around the
/// circle that [box] holds, as [paintThothMark] maps it. The pen touches
/// the bottom of the circle while a subtitle in [spans] shows, and the
/// circle turns clockwise under it, so each stroke grows from the bottom
/// and travels round. Older ink is thinner and fainter, a stroke is at
/// most one full turn long, and it fades once the pen lifts.
void paintRecordStrokes(
  Canvas canvas,
  Rect box,
  Color color,
  List<Span> spans,
  double seconds,
) {
  canvas.save();
  canvas.translate(box.left, box.top);
  canvas.scale(box.width / 72, box.height / 72);
  canvas.translate(-18, -18);
  const width = 3.0;
  const center = Offset(54, 54);
  const edge = 36.0;
  const turn = 2 * math.pi / _turnSeconds;
  for (final span in _around(spans, seconds, _strokeFadeSeconds)) {
    final touch = span.start + _penSeconds;
    final lift = math.max(span.end, touch);
    if (seconds < touch || seconds >= lift + _strokeFadeSeconds) continue;
    final fade = seconds <= lift
        ? 1.0
        : 1 - (seconds - lift) / _strokeFadeSeconds;
    final newest = math.min(seconds, lift);
    final sweep = math.min((newest - touch) * turn, 2 * math.pi);
    if (sweep <= 0) continue;
    final head = math.pi / 2 + (seconds - newest) * turn;
    final pieces = math.max(2, (sweep / (2 * math.pi) * 96).ceil());
    Offset at(double angle, double radius) =>
        center + Offset(math.cos(angle), math.sin(angle)) * radius;
    final round = sweep < 2 * math.pi;
    // How far the rounded head reaches: none under the nib while writing,
    // growing as the circle carries the head away after the pen lifts.
    final cap = round
        ? math.min(
            math.min(sweep / 2, width * 0.5 / (edge - width * 0.5)),
            (seconds - newest) * turn,
          )
        : 0.0;
    final outer = <Offset>[];
    final inner = <Offset>[];
    for (var i = 0; i <= pieces; i++) {
      final age = i / pieces;
      final angle = head + cap + (sweep - cap) * age;
      outer.add(at(angle, edge));
      inner.add(at(angle, edge - width * (1 - 0.5 * age)));
    }
    final tailHalf = width * 0.25;
    final headHalf = width * 0.5;
    final shape = Path()..moveTo(outer.first.dx, outer.first.dy);
    for (final point in outer.skip(1)) {
      shape.lineTo(point.dx, point.dy);
    }
    if (round) {
      shape.arcToPoint(inner.last, radius: Radius.circular(tailHalf));
    } else {
      shape.lineTo(inner.last.dx, inner.last.dy);
    }
    for (final point in inner.reversed.skip(1)) {
      shape.lineTo(point.dx, point.dy);
    }
    if (cap > 0) {
      shape.arcToPoint(outer.first, radius: Radius.circular(headHalf));
    }
    shape.close();
    canvas.drawPath(
      shape,
      Paint()
        ..shader = SweepGradient(
          endAngle: sweep,
          colors: [
            color.withValues(alpha: fade),
            color.withValues(alpha: fade * 0.3),
          ],
          transform: GradientRotation(head),
        ).createShader(Rect.fromCircle(center: center, radius: edge)),
    );
  }
  canvas.restore();
}

/// The app's name in shared videos, in Bricolage Grotesque ExtraBold.
TextStyle brandNameStyle(Color color, double size) => TextStyle(
  color: color,
  fontFamily: 'Bricolage Grotesque',
  fontSize: size,
  fontWeight: FontWeight.w800,
  fontVariations: const [FontVariation('wght', 800), FontVariation('opsz', 96)],
  letterSpacing: -size * 0.022,
  height: 1.1,
);

/// The size of the branding's address, as a share of its name's size.
const brandAddressScale = 0.5;

/// The size of the line crediting the app with a video's subtitles, as a
/// share of the branding's name size.
const brandCreditScale = 0.4;

/// The space under that credit line, as a share of the name's size.
const brandCreditGapScale = 0.18;

/// The size of the app's name at the top of an audio video's frame.
const _brandName = 46.0;

/// The app's address in shared videos, in Instrument Sans Medium.
TextStyle brandAddressStyle(Color color, double size) => TextStyle(
  color: color,
  fontFamily: 'Instrument Sans',
  fontSize: size,
  fontWeight: FontWeight.w500,
  fontVariations: const [FontVariation('wght', 500)],
  height: 1.3,
);

/// The line that credits the app with a video's subtitles, [size] pixels
/// tall, quieter than its address.
TextStyle brandCreditStyle(ColorScheme colors, double size) =>
    brandAddressStyle(colors.onSurfaceVariant.withValues(alpha: 0.6), size);

/// The size of the logo in the corner of a picture [width] by [height],
/// and its distance from the top and left edges, in the same units.
({double size, double margin}) cornerLogoSize(double width, double height) {
  final shorter = math.min(width, height);
  return (size: shorter * 0.11, margin: shorter * 0.04);
}

/// [cornerLogoSize] for a video [width] by [height] pixels, in even pixels.
({int size, int margin}) cornerLogoBox(int width, int height) {
  final box = cornerLogoSize(width.toDouble(), height.toDouble());
  return (size: _even(box.size), margin: _even(box.margin));
}

/// The app's logo for the corner of a video: its mark on a circle in the
/// dark scheme [colors], filling the square it is drawn in.
class CornerLogoPainter extends CustomPainter {
  const CornerLogoPainter({
    required this.colors,
    this.spans = const [],
    this.seconds = 0,
    this.moon,
  });

  final ColorScheme colors;

  /// When subtitles show, from [penSpans].
  final List<Span> spans;

  /// The moment this picture shows, in seconds from the start.
  final double seconds;

  /// How far the moon disc dips, as [moonAt] gives it for [seconds] when
  /// not given.
  final double? moon;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    canvas.drawCircle(
      box.center,
      size.shortestSide / 2,
      Paint()..color = colors.primary,
    );
    paintRecordStrokes(canvas, box, colors.onPrimary, spans, seconds);
    paintThothMark(
      canvas,
      box,
      colors.onPrimary,
      pen: penAt(spans, seconds),
      moon: moon ?? moonAt(spans, seconds),
    );
  }

  @override
  bool shouldRepaint(CornerLogoPainter old) =>
      old.colors != colors ||
      old.spans != spans ||
      old.seconds != seconds ||
      old.moon != moon;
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

  /// How far up the mark moves, as a share of the icon's height, to centre
  /// it on its own bounds rather than the launcher icon's circle.
  static const _lift = 4.75 / 72;

  @override
  void paint(Canvas canvas, Size size) =>
      paintThothMark(canvas, Offset(0, -size.height * _lift) & size, color);

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}
