import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../library/library.dart';
import '../playback/playback.dart';
import '../playback/video_playback.dart';
import '../session.dart';
import '../subtitles/subtitle_tracks.dart';
import '../ui/notice.dart';
import 'trim.dart';
import 'trim_screen.dart';

/// Opens the trim screen on [recording] with the lines of its transcript and
/// translations, starting with [track] and [initial]. [splitAt] gives where
/// a track's long lines are cut. Resolves to what the screen pops with: the
/// range picked, unless [onDone] takes it.
Future<T?> openTrimScreen<T>(
  BuildContext context,
  Session session,
  Recording recording, {
  TrimRange? initial,
  SubtitleTrack? track,
  int? Function(SubtitleTrack track)? splitAt,
  String done = 'Done',
  void Function(BuildContext context, TrimRange range)? onDone,
}) async {
  final media = session.media.fresh();
  final seconds = await session.durations.measure(recording);
  if (!context.mounted) return null;
  if (seconds == null) {
    showNotice('Could not read the length of ${recording.name}');
    return null;
  }
  final open = session.recording?.file.path == recording.file.path;
  final tracks = subtitleTracks(
    session.library,
    recording.file,
    session.languages,
  );
  return Navigator.push<T>(
    context,
    MaterialPageRoute(
      builder: (_) => TrimScreen(
        file: recording.file,
        initial: initial ?? TrimRange.whole(seconds),
        tracks: [
          for (final track in tracks)
            (
              name: trackName(track, recording, session.languages),
              lines: subtitleCues(
                session.library,
                recording.file,
                track,
                splitAt: splitAt?.call(track),
              ),
              language: trackLanguage(track, recording, session.languages),
            ),
        ],
        initialTrack: math.max(0, tracks.indexWhere((t) => t == track)),
        media: media,
        player: open
            ? session.player
            : recording.isVideo
            ? VideoPlayback()
            : JustAudioPlayback(),
        loadPlayer: !open,
        picture: recording.isVideo,
        done: done,
        onDone: onDone,
      ),
    ),
  );
}
