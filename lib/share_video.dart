import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'languages.dart';
import 'library.dart';
import 'ruby.dart';
import 'srt.dart';

/// The width and height, in pixels, of a video made from an audio recording.
const videoFrameSize = 720.0;

/// How the recording itself is shared: [asVideo] for an audio recording
/// made into a video, with [subtitles] burned in when set.
typedef RecordingShareOptions = ({bool asVideo, SubtitleTrack? subtitles});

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

/// The cues of [track] for [recording], without readings or speaker labels.
List<Cue> subtitleCues(Library library, File recording, SubtitleTrack track) {
  final file = track.isTranscript
      ? library.sidecarFile(recording, Sidecar.transcriptSrt)
      : library.translationFile(recording, track.lang!);
  if (!file.existsSync()) return const [];
  return parseSrt(stripRuby(file.readAsStringSync()));
}

/// The text of [cue] as subtitles: one line per item, without speakers.
String subtitleText(Cue cue) => cue.items.map((i) => i.text).join('\n');

/// The text shown at [seconds] in [cues], or null between cues.
String? subtitleAt(List<Cue> cues, double seconds) {
  for (final cue in cues) {
    if (cue.start <= seconds && seconds < cue.end) return subtitleText(cue);
  }
  return null;
}

const _background = Color(0xFF1C1F33);
const _accent = Color(0xFFB4C3FF);

/// One frame of a video made from an audio recording: [title] at the top, a
/// circle that grows with [level] (0 to 1) in the middle and [subtitle]
/// below it, written in [language]'s direction. Drawn on a square of any
/// size, laid out as [videoFrameSize] pixels.
class AudioFramePainter extends CustomPainter {
  const AudioFramePainter({
    required this.title,
    required this.level,
    this.subtitle,
    this.language,
  });

  final String title;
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
      Paint()..color = _background,
    );

    final hasSubtitle = subtitle != null && subtitle.trim().isNotEmpty;
    final center = Offset(side / 2, hasSubtitle ? 300 : 370);
    final pulse = level.clamp(0.0, 1.0);
    const base = 92.0;
    for (var ring = 3; ring >= 1; ring--) {
      canvas.drawCircle(
        center,
        base + ring * (14 + 34 * pulse),
        Paint()..color = _accent.withValues(alpha: 0.07 + 0.05 * (3 - ring)),
      );
    }
    canvas.drawCircle(center, base + 10 * pulse, Paint()..color = _accent);
    _icon(canvas, center);

    _text(
      canvas,
      title,
      top: 48,
      style: const TextStyle(
        color: Color(0xDDFFFFFF),
        fontSize: 30,
        fontWeight: FontWeight.w500,
      ),
      maxLines: 2,
    );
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
          color: _background,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      center - Offset(painter.width / 2, painter.height / 2),
    );
  }

  /// Lays out [text] centred across the frame from [top], returning its
  /// height.
  double _text(
    Canvas canvas,
    String text, {
    required double top,
    required TextStyle style,
    int? maxLines,
    TextDirection direction = TextDirection.ltr,
  }) {
    final painter = _layout(text, style, maxLines, direction);
    painter.paint(canvas, Offset((videoFrameSize - painter.width) / 2, top));
    return painter.height;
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
      old.level != level ||
      old.subtitle != subtitle ||
      old.title != title ||
      old.language != language;
}

/// Draws [text] as subtitles near the bottom of a frame of [size], in
/// [language]'s direction and text size: white on a dark rounded box, sized
/// for a frame whose shorter side is [videoFrameSize] pixels.
void paintSubtitle(
  Canvas canvas,
  Size size, {
  required String text,
  Language? language,
}) {
  final scale = size.shortestSide / videoFrameSize;
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: Colors.white,
        fontSize: 34 * (language?.textScale ?? 1),
        height: 1.35,
        fontFamilyFallback: const ['Faruma'],
      ),
    ),
    textAlign: TextAlign.center,
    textDirection: language?.rtl ?? false
        ? TextDirection.rtl
        : TextDirection.ltr,
    maxLines: 4,
    ellipsis: '…',
  )..layout(maxWidth: size.width / scale - 96);
  canvas.save();
  canvas.scale(scale);
  final width = size.width / scale;
  final bottom = size.height / scale - 48;
  final box = Rect.fromLTWH(
    (width - painter.width) / 2 - 20,
    bottom - painter.height - 24,
    painter.width + 40,
    painter.height + 24,
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(box, const Radius.circular(16)),
    Paint()..color = Colors.black.withValues(alpha: 0.45),
  );
  painter.paint(canvas, box.topLeft + const Offset(20, 12));
  canvas.restore();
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
const videoFps = 30;

/// [raw] loudness eased so the picture does not flicker: it rises quickly
/// and falls slowly.
List<double> smoothLevels(List<double> raw) {
  var current = 0.0;
  return [
    for (final v in raw) current += (v - current) * (v > current ? 0.6 : 0.15),
  ];
}
