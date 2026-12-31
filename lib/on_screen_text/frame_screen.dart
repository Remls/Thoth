import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../library/library.dart';
import '../media/media_tools.dart';
import '../session.dart';
import '../subtitles/srt.dart';
import 'area_picker.dart';
import 'screen_text.dart';
import 'text_scan.dart';

/// What to read of a frame. A null [area] is all of it.
typedef FrameChoice = ({ScreenBox? area});

/// Shows the picture of [recording] at second [at] to choose what to read.
/// Null when the user goes back.
Future<FrameChoice?> chooseFrameArea(
  NavigatorState navigator,
  Session session,
  Recording recording,
  double at,
) => navigator.push(
  MaterialPageRoute<FrameChoice>(
    builder: (_) =>
        _FrameScreen(session: session, recording: recording, at: at),
  ),
);

class _FrameScreen extends StatefulWidget {
  const _FrameScreen({
    required this.session,
    required this.recording,
    required this.at,
  });

  final Session session;
  final Recording recording;
  final double at;

  @override
  State<_FrameScreen> createState() => _FrameScreenState();
}

/// The picture of [video] at second [at] as PNG, or null when it has none.
Future<Uint8List?> frameOf(MediaTools media, File video, double at) =>
    pictureIn(media, video, (left: 0, top: 0, width: 1, height: 1), at);

/// Shows [builder] with the [frame] once it is read.
class FrameView extends StatelessWidget {
  const FrameView({super.key, required this.frame, required this.builder});

  final Future<Uint8List?> frame;
  final Widget Function(BuildContext context, Uint8List png) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: frame,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      final png = snapshot.data;
      return png == null
          ? const Center(child: Text('Could not read this frame'))
          : builder(context, png);
    },
  );
}

class _FrameScreenState extends State<_FrameScreen> {
  late final _media = widget.session.media.fresh();
  late final _picture = frameOf(_media, widget.recording.file, widget.at);
  ScreenBox? _area;

  @override
  void dispose() {
    _media.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Add from this frame'),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: Text(formatClock(widget.at)),
        ),
      ],
    ),
    body: SafeArea(
      child: FrameView(
        frame: _picture,
        builder: (context, png) {
          final area = _area;
          return Column(
            crossAxisAlignment: .stretch,
            children: [
              Expanded(
                child: AreaPicker(
                  picture: Image.memory(png, fit: .fill),
                  aspect: aspectOf(png),
                  area: area,
                  onChanged: (area) => setState(() => _area = area),
                ),
              ),
              Visibility(
                visible: area == null,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Draw a box around the text, or read the whole frame.',
                    textAlign: .center,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  mainAxisAlignment: .end,
                  spacing: 8,
                  children: [
                    if (area != null)
                      TextButton(
                        onPressed: () => setState(() => _area = null),
                        child: const Text('Remove box'),
                      ),
                    FilledButton(
                      onPressed: () =>
                          Navigator.pop<FrameChoice>(context, (area: area)),
                      child: Text(
                        area == null ? 'Read whole frame' : 'Read box',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
