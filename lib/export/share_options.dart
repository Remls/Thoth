import '../editing/trim.dart';
import '../library/library.dart';
import '../subtitles/srt.dart';
import '../subtitles/subtitle_tracks.dart';
import 'export_recording.dart';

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
    this.readings = false,
    this.splitAt,
    this.subtitleSize = SubtitleSize.medium,
    this.watermark = Watermark.full,
    this.trim,
    this.voice,
  });

  final bool asVideo;

  final SubtitleTrack? subtitles;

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
}
