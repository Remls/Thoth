import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../editing/range_controls.dart';
import '../editing/trim.dart';
import '../library/library.dart';
import '../session.dart';
import '../subtitles/srt.dart';
import '../ui/notice.dart';
import 'area_picker.dart';
import 'frame_screen.dart';
import 'ignored_area.dart';
import 'screen_text.dart';

/// Shows the ignored areas of the open video on its picture at second [at], to
/// change them. Playback pauses.
Future<void> showIgnoredAreas(
  BuildContext context,
  Session session, {
  required double at,
}) async {
  final navigator = Navigator.of(context);
  if (session.player.playing) await session.player.pause();
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => _IgnoredAreasScreen(
        session: session,
        recording: session.recording!,
        at: at,
      ),
    ),
  );
}

class _IgnoredAreasScreen extends StatefulWidget {
  const _IgnoredAreasScreen({
    required this.session,
    required this.recording,
    required this.at,
  });

  final Session session;
  final Recording recording;
  final double at;

  @override
  State<_IgnoredAreasScreen> createState() => _IgnoredAreasScreenState();
}

class _IgnoredAreasScreenState extends State<_IgnoredAreasScreen> {
  late final _media = widget.session.media.fresh();
  late final _frame = frameOf(_media, widget.recording.file, widget.at);
  late var _areas = widget.session.ignoredAreas;

  @override
  void dispose() {
    _media.cancel();
    super.dispose();
  }

  void _set(List<IgnoredArea> areas) {
    if (widget.session.recording?.relPath != widget.recording.relPath) return;
    widget.session.setIgnoredAreas(areas);
    if (mounted) setState(() => _areas = areas);
  }

  void _remove(int index) {
    final area = _areas[index];
    _set([..._areas]..removeAt(index));
    showNotice(
      'Area ${index + 1} removed',
      action: (
        label: 'Undo',
        onPressed: () =>
            _set([..._areas]..insert(min(index, _areas.length), area)),
      ),
    );
  }

  /// Edits the area at [index], or a new one past the end.
  Future<void> _edit(int index) async {
    final _IgnoredAreasScreen(:session, :recording, :at) = widget;
    final seconds = await session.durations.measure(recording);
    if (!mounted) return;
    if (seconds == null) {
      showNotice('Could not read the length of ${recording.name}');
      return;
    }
    final edited = await Navigator.push(
      context,
      MaterialPageRoute<IgnoredArea>(
        builder: (_) => _AreaScreen(
          number: index + 1,
          existing: index < _areas.length ? _areas[index] : null,
          others: [
            for (final (i, area) in _areas.indexed)
              if (i != index) (i + 1, area.box),
          ],
          session: session,
          recording: recording,
          at: at,
          seconds: seconds,
          frame: _frame,
        ),
      ),
    );
    unawaited(session.player.seek(Duration(milliseconds: (at * 1000).round())));
    if (edited == null || !mounted) return;
    _set([..._areas.take(index), edited, ..._areas.skip(index + 1)]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ignored areas')),
    body: SafeArea(
      child: ListView(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.45,
            ),
            child: FrameView(
              frame: _frame,
              builder: (context, png) => Center(
                heightFactor: 1,
                child: IgnoredAreasPicture(
                  png: png,
                  ignored: [
                    for (final (i, area) in _areas.indexed) (i + 1, area.box),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final (i, area) in _areas.indexed)
            ListTile(
              leading: const Icon(Symbols.hide_image),
              title: Text('Area ${i + 1}'),
              subtitle: Text(switch (area.span) {
                final span? => _spanText(span),
                null => 'Whole video',
              }),
              trailing: IconButton(
                tooltip: 'Remove',
                onPressed: () => _remove(i),
                icon: const Icon(Symbols.close),
              ),
              onTap: () => _edit(i),
            ),
          ListTile(
            leading: const Icon(Symbols.add),
            title: const Text('Add area'),
            onTap: () => _edit(_areas.length),
          ),
        ],
      ),
    ),
  );
}

String _spanText(AreaSpan span) =>
    '${formatClock(span.start)} to ${formatClock(span.end)}';

class _AreaScreen extends StatefulWidget {
  const _AreaScreen({
    required this.number,
    required this.existing,
    required this.others,
    required this.session,
    required this.recording,
    required this.at,
    required this.seconds,
    required this.frame,
  });

  final int number;
  final IgnoredArea? existing;
  final List<(int, ScreenBox)> others;
  final Session session;
  final Recording recording;

  /// Where the video shows at first, in seconds.
  final double at;

  /// How long the video is.
  final double seconds;

  /// Shows while the player has no picture.
  final Future<Uint8List?> frame;

  @override
  State<_AreaScreen> createState() => _AreaScreenState();
}

class _AreaScreenState extends State<_AreaScreen> {
  late final _media = widget.session.media.fresh();
  late final RangeController _part;
  late var _box = widget.existing?.box;

  @override
  void initState() {
    super.initState();
    final whole = TrimRange.whole(widget.seconds);
    _part = RangeController(
      file: widget.recording.file,
      initial: switch (widget.existing?.span) {
        (:final start, :final end) =>
          whole.withEnd((end * 1000).round()).withStart((start * 1000).round()),
        null => whole,
      },
      cursor: (widget.at * 1000).round(),
      media: _media,
      player: widget.session.player,
      picture: true,
    );
  }

  @override
  void dispose() {
    _part.dispose();
    _media.cancel();
    super.dispose();
  }

  void _save() {
    final range = _part.finish();
    if (range == null) return;
    Navigator.pop(
      context,
      IgnoredArea(
        box: _box!,
        span: range.isWhole
            ? null
            : (start: range.start / 1000, end: range.end / 1000),
      ),
    );
  }

  Widget _picker(Widget picture, double aspect) => AreaPicker(
    picture: picture,
    aspect: aspect,
    area: _box,
    number: widget.number,
    ignored: widget.others,
    onChanged: (box) => setState(() => _box = box),
  );

  @override
  Widget build(BuildContext context) {
    final video = widget.session.player.video;
    return Scaffold(
      appBar: AppBar(
        title: Text('Area ${widget.number}'),
        actions: [
          ListenableBuilder(
            listenable: _part,
            builder: (context, _) => Row(
              children: [
                Text(formatClock(_part.playhead / 1000)),
                IconButton(
                  tooltip: 'Whole video',
                  onPressed: _part.range.isWhole ? null : _part.reset,
                  icon: const Icon(Symbols.restart_alt),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: .stretch,
            children: [
              Expanded(
                child: video != null && video.value.isInitialized
                    ? _picker(VideoPlayer(video), video.value.aspectRatio)
                    : FrameView(
                        frame: widget.frame,
                        builder: (context, png) => _picker(
                          Image.memory(png, fit: .fill),
                          aspectOf(png),
                        ),
                      ),
              ),
              if (widget.existing == null)
                Visibility(
                  visible: _box == null,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: const Text(
                    'Draw a box around what to ignore.',
                    textAlign: .center,
                  ),
                ),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * 0.6,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: .stretch,
                    children: [
                      RangeControls(_part),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                        child: Row(
                          mainAxisAlignment: .end,
                          spacing: 8,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Cancel'),
                            ),
                            FilledButton(
                              onPressed: _box == null ? null : _save,
                              child: const Text('Save'),
                            ),
                          ],
                        ),
                      ),
                    ],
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
