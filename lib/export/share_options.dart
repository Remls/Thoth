import '../editing/trim.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../on_screen_text/screen_text.dart';
import '../subtitles/srt.dart';
import '../subtitles/subtitle_tracks.dart';
import 'export_recording.dart';
import 'exported_texts.dart';

/// [full] adds the app's name and address, or the end card after a video.
enum Watermark { none, icon, full }

/// As a share of the default.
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

/// How a recording itself is shared.
class RecordingShareOptions {
  const RecordingShareOptions({
    this.asVideo = false,
    this.subtitles,
    this.textsIn,
    this.readings = false,
    this.splitAt,
    this.subtitleSize = SubtitleSize.medium,
    this.watermark = Watermark.full,
    this.trim,
    this.voice,
  });

  final bool asVideo;

  final SubtitleTrack? subtitles;

  /// The language on-screen text is shown in, or null to leave it out.
  final String? textsIn;

  final bool readings;

  /// The line length long subtitles are cut at, or null to leave them whole.
  final int? splitAt;

  final SubtitleSize subtitleSize;
  final Watermark watermark;

  final TrimRange? trim;

  /// The voice-over used as the sound, or null for the recording's own.
  final VoiceTrack? voice;

  /// Whether sharing [recording] this way draws a new video.
  bool drawsVideo(Recording recording) =>
      asVideo ||
      subtitles != null ||
      textsIn != null ||
      recording.isVideo && watermark != Watermark.none;

  /// The lines of [subtitles], timed from the start of [trim].
  List<Cue> cues(Library library, Recording recording) {
    final track = subtitles;
    if (track == null) return const [];
    final cues = subtitleCues(
      library,
      recording.file,
      track,
      readings: readings,
      splitAt: splitAt,
    );
    final trim = this.trim;
    return trim == null ? cues : trimCues(cues, trim);
  }

  /// The translated on-screen text, timed from the start of [trim], or null
  /// without any.
  ExportedTexts? texts(
    Library library,
    Recording recording,
    LanguageList languages,
  ) {
    final lang = textsIn;
    if (lang == null || !recording.isVideo) return null;
    final all = readScreenTexts(library, recording.file);
    final clip = trim?.clip;
    return ExportedTexts(
      clip == null
          ? all
          : screenTextsBetween(all, clip.start, clip.start + clip.length),
      languages.resolve(lang),
      scale: subtitleSize.scale,
      subtitled: subtitles != null,
      logo: watermark != Watermark.none,
    );
  }
}
