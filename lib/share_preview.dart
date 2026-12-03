import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'languages.dart';
import 'library.dart';
import 'media_tools.dart';
import 'playback_source.dart';
import 'session.dart';
import 'share_video.dart';
import 'srt.dart';
import 'theme.dart';

/// How long the preview plays before it starts over, in seconds.
const _loopSeconds = 5.0;

/// A preview of how [recording] will look when shared: an audio card, the
/// video made from its sound when [asVideo], or the video itself, muted,
/// with [subtitles] over it, with furigana when [readings]. It loops a few
/// seconds from the first subtitle. [media] measures loudness and finds a
/// playable copy.
class SharePreview extends StatefulWidget {
  const SharePreview({
    super.key,
    required this.session,
    required this.media,
    required this.recording,
    required this.asVideo,
    required this.subtitles,
    required this.readings,
    this.watermark = Watermark.full,
  });

  final Session session;
  final MediaTools media;
  final Recording recording;
  final bool asVideo;
  final SubtitleTrack? subtitles;
  final bool readings;
  final Watermark watermark;

  @override
  State<SharePreview> createState() => _SharePreviewState();
}

class _SharePreviewState extends State<SharePreview>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  Duration _elapsed = Duration.zero;
  List<Cue> _cues = const [];
  List<Span> _spans = const [];

  /// Loudness from the loop start, [videoFps] values a second, or null
  /// while it is measured.
  List<double>? _levels;
  double? _levelsFrom;

  VideoPlayerController? _video;
  bool _videoFailed = false;

  @override
  void initState() {
    super.initState();
    _loadCues();
    if (widget.recording.isVideo) {
      unawaited(_openVideo());
    } else {
      _ticker.start();
      _loadLevels();
    }
  }

  @override
  void didUpdateWidget(SharePreview old) {
    super.didUpdateWidget(old);
    if (old.subtitles == widget.subtitles && old.readings == widget.readings) {
      return;
    }
    final start = _loopStart;
    _loadCues();
    if (_loopStart == start) return;
    _elapsed = Duration.zero;
    _ticker
      ..stop()
      ..start();
    _loadLevels();
    unawaited(_video?.seekTo(_seconds(_loopStart)));
  }

  @override
  void dispose() {
    _ticker.dispose();
    _video?.removeListener(_onVideo);
    unawaited(_video?.dispose());
    super.dispose();
  }

  void _loadCues() {
    final track = widget.subtitles;
    _cues = track == null
        ? const []
        : subtitleCues(
            widget.session.library,
            widget.recording.file,
            track,
            readings: widget.readings,
          );
    _spans = penSpans(_cues);
  }

  void _loadLevels() {
    if (widget.recording.isVideo) return;
    final from = _loopStart;
    if (_levelsFrom == from) return;
    _levelsFrom = from;
    _levels = null;
    widget.media
        .levels(
          widget.recording.file,
          start: from,
          length: _loopSeconds,
          fps: videoFps,
        )
        .then(
          (raw) {
            if (mounted && _levelsFrom == from) {
              setState(() => _levels = smoothLevels(raw));
            }
          },
          onError: (_) {
            if (mounted && _levelsFrom == from) {
              setState(() => _levels = const []);
            }
          },
        );
  }

  Future<void> _openVideo() async {
    try {
      final source = await playbackSource(
        widget.session.library,
        widget.media,
        widget.recording.file,
      );
      if (!mounted) return;
      if (source.pictureUnavailable) {
        setState(() => _videoFailed = true);
        return;
      }
      final controller = VideoPlayerController.file(source.file);
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      await controller.setVolume(0);
      await controller.seekTo(_seconds(_loopStart));
      await controller.play();
      controller.addListener(_onVideo);
      setState(() => _video = controller);
    } on Exception {
      if (mounted) setState(() => _videoFailed = true);
    }
  }

  void _onVideo() {
    final video = _video!;
    final position = video.value.position.inMicroseconds / 1e6;
    final end = _loopStart + _loopSeconds;
    if (position >= end || video.value.isCompleted) {
      unawaited(video.seekTo(_seconds(_loopStart)));
      unawaited(video.play());
    }
    setState(() {});
  }

  Duration _seconds(double s) => Duration(microseconds: (s * 1e6).round());

  void _tick(Duration elapsed) {
    if (widget.asVideo) setState(() => _elapsed = elapsed);
  }

  /// Where the loop starts in the recording, in seconds.
  double get _loopStart => _cues.isEmpty ? 0 : _cues.first.start;

  /// Seconds into the loop.
  double get _offset {
    final video = _video;
    if (video != null) {
      return video.value.position.inMicroseconds / 1e6 - _loopStart;
    }
    return (_elapsed.inMicroseconds / 1e6) % _loopSeconds;
  }

  double get _level {
    final levels = _levels;
    if (levels == null || levels.isEmpty) return 0;
    final i = (_offset * videoFps).floor().clamp(0, levels.length - 1);
    return levels[i];
  }

  Language? get _subtitleLanguage {
    final track = widget.subtitles;
    if (track == null) return null;
    return widget.session.languages.resolve(
      track.lang ?? widget.recording.lang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = BorderRadius.circular(16);
    if (!widget.recording.isVideo && !widget.asVideo) {
      return Container(
        width: 200,
        height: 200,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: radius,
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisAlignment: .center,
          children: [
            Icon(Icons.graphic_eq, size: 56, color: scheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              widget.recording.name,
              textAlign: .center,
              maxLines: 2,
              overflow: .ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      );
    }
    final subtitle = subtitleAt(_cues, _loopStart + _offset);
    if (!widget.recording.isVideo) {
      return ClipRRect(
        borderRadius: radius,
        child: SizedBox.square(
          dimension: 200,
          child: CustomPaint(
            painter: AudioFramePainter(
              colors: darkVariant(theme.colorScheme),
              watermark: widget.watermark,
              spans: _spans,
              seconds: _loopStart + _offset,
              level: _level,
              subtitle: subtitle,
              language: _subtitleLanguage,
            ),
          ),
        ),
      );
    }
    final video = _video;
    const height = 200.0;
    final aspect = video?.value.aspectRatio ?? 16 / 9;
    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        width: (height * aspect).clamp(100.0, 340.0),
        height: height,
        child: CustomPaint(
          foregroundPainter: SubtitlePainter(
            text: subtitle,
            language: _subtitleLanguage,
          ),
          child: Stack(
            fit: .expand,
            children: [
              ColoredBox(
                color: Colors.black,
                child: video != null
                    ? VideoPlayer(video)
                    : Center(
                        child: _videoFailed
                            ? const Icon(
                                Icons.videocam_off_outlined,
                                color: Colors.white54,
                              )
                            : const SizedBox.square(
                                dimension: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                      ),
              ),
              if (widget.watermark != Watermark.none)
                Positioned(
                  left: height * 0.04,
                  top: height * 0.04,
                  child: SizedBox.square(
                    dimension: height * 0.11,
                    child: CustomPaint(
                      painter: CornerLogoPainter(
                        colors: darkVariant(theme.colorScheme),
                        spans: _spans,
                        seconds: _loopStart + _offset,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
