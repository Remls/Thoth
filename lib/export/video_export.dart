import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../jobs/job.dart';
import '../jobs/job_bar.dart';
import '../library/library.dart';
import '../playback/playback_source.dart';
import '../session.dart';
import '../subtitles/subtitle_painter.dart';
import 'branding.dart';
import 'exported_texts.dart';
import 'frame_renderer.dart';
import 'save_file.dart';
import 'share_options.dart';
import 'video_job.dart';

/// The app's navigator.
final appNavigator = GlobalKey<NavigatorState>();

class VideoExport {
  VideoExport({
    required this.session,
    required this.recording,
    required this.job,
    required this.file,
  });

  final Session session;
  final Recording recording;
  final VideoJob job;
  final File file;
}

final _live = <String>{};

/// The folders of videos still being made or not yet dealt with.
Set<String> get liveVideoFolders => Set.of(_live);

/// A file to make a video of [name] into, in a new folder. Folders of earlier
/// videos that are done with are deleted.
Future<File> videoExportFile(String name) async {
  final root = Directory(
    p.join((await getTemporaryDirectory()).path, 'videos'),
  );
  if (root.existsSync()) {
    for (final dir in root.listSync().whereType<Directory>()) {
      if (!_live.contains(dir.path)) dir.deleteSync(recursive: true);
    }
  }
  final dir = Directory(
    p.join(root.path, '${DateTime.now().microsecondsSinceEpoch}'),
  )..createSync(recursive: true);
  _live.add(dir.path);
  return File(p.join(dir.path, '$name.mp4'));
}

/// Exports whose dialog is due, in order.
final _due = <VideoExport>[];

/// The export whose dialog is open.
VideoExport? _open;

/// How many [openingRecording] calls are running.
int _opening = 0;

/// The recording whose finished video is shown before the others.
String? _firstRecording;

/// Shows [export] being made, then lets the user save or share it. A hidden
/// dialog comes back once the video is done and the app is on screen.
void showVideoExport(VideoExport export) {
  _due.insert(0, export);
  showDueVideos();
}

/// Whether the dialog of a finished video of the recording at [relPath] is
/// open.
bool isShowingVideoOf(String relPath) => switch (_open) {
  final export? => _isFinishedVideoOf(export, relPath),
  null => false,
};

bool _isFinishedVideoOf(VideoExport export, String relPath) =>
    export.recording.relPath == relPath && export.job.state != JobState.running;

/// Runs [open], which opens the recording at [relPath], then shows the videos
/// that are due, starting with the recording's own.
Future<void> openingRecording(
  String relPath,
  Future<void> Function() open,
) async {
  _opening++;
  _firstRecording = relPath;
  try {
    await open();
  } finally {
    _opening--;
    showDueVideos();
  }
}

/// Shows the dialogs that are due, one at a time, while the app is on screen.
void showDueVideos() {
  if (_open != null || _opening > 0) return;
  final first = _firstRecording;
  _firstRecording = null;
  if (_due.isEmpty) return;
  final context = appNavigator.currentContext;
  if (context == null ||
      WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    return;
  }
  final own = first == null
      ? -1
      : _due.indexWhere((export) => _isFinishedVideoOf(export, first));
  unawaited(_show(context, _due.removeAt(own < 0 ? 0 : own)));
}

Future<void> _show(BuildContext context, VideoExport export) async {
  _open = export;
  final hidden = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _VideoExportDialog(export),
  );
  _open = null;
  switch (hidden) {
    case true:
      _showWhenDone(export);
    case false:
      _live.remove(export.file.parent.path);
    case null:
      _due.insert(0, export);
  }
  showDueVideos();
}

void _showWhenDone(VideoExport export) {
  void onChange() {
    if (export.job.state == JobState.running) return;
    export.job.removeListener(onChange);
    if (export.job.state == JobState.cancelled) {
      _live.remove(export.file.parent.path);
      return;
    }
    _due.add(export);
    showDueVideos();
  }

  export.job.addListener(onChange);
  onChange();
}

/// Pops with whether to hide it, or with null when the app closes it.
class _VideoExportDialog extends StatefulWidget {
  const _VideoExportDialog(this.export);

  final VideoExport export;

  @override
  State<_VideoExportDialog> createState() => _VideoExportDialogState();
}

class _VideoExportDialogState extends State<_VideoExportDialog> {
  bool _saved = false;

  Job get _job => widget.export.job;

  Future<void> _save() async {
    final saved = await saveFileAs(
      widget.export.file,
      '${widget.export.recording.name}.mp4',
      'video/mp4',
    );
    if (saved && mounted) setState(() => _saved = true);
  }

  Future<void> _share() => SharePlus.instance.share(
    ShareParams(files: [XFile(widget.export.file.path, mimeType: 'video/mp4')]),
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _job,
      builder: (context, _) {
        final state = _job.state;
        if (state == JobState.cancelled) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) Navigator.pop(context, false);
          });
        }
        final moment = _MomentView(widget.export);
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && state != JobState.running) {
              Navigator.pop(context, false);
            }
          },
          child: switch (state) {
            JobState.running => AlertDialog(
              title: const Text('Making video'),
              content: _Content(
                children: [
                  moment,
                  const SizedBox(height: 16),
                  JobBar(_job),
                  const SizedBox(height: 8),
                  Text(_job.status),
                ],
              ),
              actions: [
                TextButton(onPressed: _job.cancel, child: const Text('Cancel')),
                TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Hide'),
                ),
              ],
            ),
            JobState.failed => AlertDialog(
              title: const Text('Could not make the video'),
              content: Text(_job.error ?? 'Failed'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Close'),
                ),
              ],
            ),
            _ => AlertDialog(
              title: const Text('Video ready'),
              content: _Content(children: [_Finished(widget.export.file)]),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Close'),
                ),
                TextButton.icon(
                  onPressed: _saved ? null : _save,
                  icon: Icon(_saved ? Symbols.check : Symbols.download),
                  label: Text(_saved ? 'Saved' : 'Save'),
                ),
                FilledButton.icon(
                  onPressed: _share,
                  icon: const Icon(Symbols.share),
                  label: const Text('Share'),
                ),
              ],
            ),
          },
        );
      },
    );
  }
}

/// The latest moment of [export]'s video.
class _MomentView extends StatelessWidget {
  const _MomentView(this.export);

  final VideoExport export;

  @override
  Widget build(BuildContext context) {
    return _Box(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: export.recording.isVideo
            ? _RecordingMoment(export)
            : _FrameMoment(export.job.moment),
      ),
    );
  }
}

class _FrameMoment extends StatefulWidget {
  const _FrameMoment(this.moment);

  final ValueNotifier<VideoMoment?> moment;

  @override
  State<_FrameMoment> createState() => _FrameMomentState();
}

class _FrameMomentState extends State<_FrameMoment> {
  ui.Image? _image;
  Object? _decoding;

  @override
  void initState() {
    super.initState();
    widget.moment.addListener(_decode);
    _decode();
  }

  @override
  void dispose() {
    widget.moment.removeListener(_decode);
    _image?.dispose();
    super.dispose();
  }

  void _decode() {
    final frame = widget.moment.value?.frame;
    if (frame == null || _decoding != null) return;
    _decoding = frame;
    final size = videoFrameSize.toInt();
    ui.decodeImageFromPixels(frame, size, size, ui.PixelFormat.rgba8888, (
      image,
    ) {
      _decoding = null;
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() {
        _image?.dispose();
        _image = image;
      });
      if (!identical(widget.moment.value?.frame, frame)) _decode();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: _image == null
          ? const ColoredBox(
              color: Colors.black,
              child: Center(child: CircularProgressIndicator()),
            )
          : RawImage(image: _image, fit: BoxFit.cover),
    );
  }
}

class _RecordingMoment extends StatefulWidget {
  const _RecordingMoment(this.export);

  final VideoExport export;

  @override
  State<_RecordingMoment> createState() => _RecordingMomentState();
}

class _RecordingMomentState extends State<_RecordingMoment> {
  VideoPlayerController? _video;
  bool _seeking = false;

  ValueNotifier<VideoMoment?> get _moment => widget.export.job.moment;

  @override
  void initState() {
    super.initState();
    _moment.addListener(_onMoment);
    unawaited(_open());
  }

  @override
  void dispose() {
    _moment.removeListener(_onMoment);
    unawaited(_video?.dispose());
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final source = await playbackSource(
        widget.export.session.library,
        widget.export.session.media,
        widget.export.recording.file,
      );
      if (!mounted || source.pictureUnavailable) return;
      final controller = VideoPlayerController.file(source.file);
      await controller.initialize();
      await controller.setVolume(0);
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _video = controller);
      _onMoment();
    } on Exception {
      return;
    }
  }

  Future<void> _onMoment() async {
    final video = _video;
    final moment = _moment.value;
    if (video == null || moment == null || _seeking) return;
    _seeking = true;
    await video.seekTo(Duration(milliseconds: (moment.source * 1000).round()));
    _seeking = false;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    final moment = _moment.value;
    return AspectRatio(
      aspectRatio: video?.value.aspectRatio ?? 16 / 9,
      child: CustomPaint(
        foregroundPainter: SubtitlePainter(
          text: moment?.subtitle,
          language: moment?.language,
          scale: widget.export.job.options.subtitleSize.scale,
        ),
        child: Stack(
          fit: .expand,
          children: [
            ColoredBox(
              color: Colors.black,
              child: video == null
                  ? const Center(child: CircularProgressIndicator())
                  : VideoPlayer(video),
            ),
            if (widget.export.job case VideoSubtitlesJob(:final texts?))
              CustomPaint(
                painter: ExportedTextsPainter(texts, _seconds(moment)),
              ),
            ?_logo(moment),
          ],
        ),
      ),
    );
  }

  /// How far into the shared video [moment] is.
  double _seconds(VideoMoment? moment) =>
      (moment?.source ?? 0) - (widget.export.job.options.trim?.clip.start ?? 0);

  /// The corner logo at [moment], or null when it has none.
  Widget? _logo(VideoMoment? moment) {
    final job = widget.export.job;
    if (job is! VideoSubtitlesJob || job.options.watermark == Watermark.none) {
      return null;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final box = cornerLogoBox(
          constraints.maxWidth.round(),
          constraints.maxHeight.round(),
        );
        return Stack(
          children: [
            Positioned(
              left: box.margin.toDouble(),
              top: box.margin.toDouble(),
              child: SizedBox.square(
                dimension: box.size.toDouble(),
                child: CustomPaint(
                  painter: CornerLogoPainter(
                    colors: job.colors,
                    spans: job.logoSpans,
                    seconds: _seconds(moment),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Finished extends StatefulWidget {
  const _Finished(this.file);

  final File file;

  @override
  State<_Finished> createState() => _FinishedState();
}

class _FinishedState extends State<_Finished> {
  late final _video = VideoPlayerController.file(widget.file);
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void dispose() {
    unawaited(_video.dispose());
    super.dispose();
  }

  Future<void> _open() async {
    try {
      await _video.initialize();
      await _video.setVolume(0);
      await _video.setLooping(true);
      await _video.play();
      if (mounted) setState(() => _ready = true);
    } on Exception {
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return _Box(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: AspectRatio(
          aspectRatio: _ready ? _video.value.aspectRatio : 16 / 9,
          child: ColoredBox(
            color: Colors.black,
            child: _ready
                ? VideoPlayer(_video)
                : const Center(child: CircularProgressIndicator()),
          ),
        ),
      ),
    );
  }
}

/// The body of the video dialog, at one width.
class _Content extends StatelessWidget {
  const _Content({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 280,
    child: Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: children,
    ),
  );
}

/// A fixed-height box a picture of any shape fits into.
class _Box extends StatelessWidget {
  const _Box({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: 200, child: Center(child: child));
}
