import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../library/library.dart';
import '../media/media_tools.dart';
import '../session.dart';
import '../subtitles/srt.dart';
import '../ui/zoom_grid.dart';
import 'area_picker.dart';
import 'detected_texts.dart';
import 'frame_screen.dart';
import 'screen_text.dart';

/// The width of a tile by its height.
const _tileAspect = 1.3;

/// The most columns whose tiles have room for more than a tick.
const _roomyColumns = 3;

/// Which of [texts] are chosen to be read.
class TextChoice extends ChangeNotifier {
  TextChoice(this.texts) : _chosen = texts.chosen;

  final DetectedTexts texts;
  Set<String> _chosen;

  /// What was chosen before a drag, and what the drag does from where.
  Set<String>? _before;
  bool _choosing = true;
  int _from = 0;

  Set<String> get chosen => _chosen;

  int get count => _chosen.length;

  String _id(int index) => texts.texts[index].id;

  bool has(int index) => _chosen.contains(_id(index));

  void _change(Set<String> chosen) {
    _chosen = chosen;
    notifyListeners();
  }

  void _save() => texts.choose(_chosen);

  void toggle(int index) {
    final id = _id(index);
    _change(has(index) ? ({..._chosen}..remove(id)) : {..._chosen, id});
    _save();
  }

  void all() {
    _change({for (final text in texts.texts) text.id});
    _save();
  }

  void none() {
    _change({});
    _save();
  }

  /// Starts a drag at [index] that gives each text the opposite of what that
  /// one has now.
  void startDrag(int index) {
    _before = _chosen;
    _choosing = !has(index);
    _from = index;
    dragTo(index);
  }

  void dragTo(int index) {
    final before = _before;
    if (before == null) return;
    final (first, last) = index < _from ? (index, _from) : (_from, index);
    final ids = [for (var i = first; i <= last; i++) _id(i)];
    _change(_choosing ? {...before, ...ids} : ({...before}..removeAll(ids)));
  }

  void endDrag() {
    _before = null;
    _save();
  }
}

/// Shows what was detected in [recording]. Returns the ids of the texts to
/// read, or null.
Future<Set<String>?> showTextChoice(
  BuildContext context,
  Session session,
  Recording recording,
  DetectedTexts texts,
) => Navigator.push(
  context,
  MaterialPageRoute<Set<String>>(
    builder: (_) => ChooseTextScreen(
      media: session.media,
      recording: recording,
      texts: texts,
    ),
  ),
);

class ChooseTextScreen extends StatefulWidget {
  const ChooseTextScreen({
    super.key,
    required this.media,
    required this.recording,
    required this.texts,
  });

  final MediaTools media;
  final Recording recording;
  final DetectedTexts texts;

  @override
  State<ChooseTextScreen> createState() => _ChooseTextScreenState();
}

class _ChooseTextScreenState extends State<ChooseTextScreen> {
  late final _choice = TextChoice(widget.texts);
  final _grid = GlobalKey<ZoomGridState>();

  @override
  void dispose() {
    _choice.dispose();
    super.dispose();
  }

  Future<void> _open(int index) async {
    final screen = MediaQuery.sizeOf(context);
    final from = ValueNotifier(_grid.currentState!.rectOf(index));
    await Navigator.push(
      context,
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 280),
        reverseTransitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (_, _, _) => _TextView(
          media: widget.media,
          recording: widget.recording,
          choice: _choice,
          index: index,
          onShown: (index) {
            final grid = _grid.currentState!..reveal(index);
            from.value = grid.rectOf(index);
          },
        ),
        transitionsBuilder: (_, animation, _, child) {
          final moved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return AnimatedBuilder(
            animation: moved,
            builder: (_, child) {
              final done = moved.value;
              final tile = from.value;
              final scale = tile.width / screen.width;
              final at = Offset.lerp(
                tile.center - screen.center(.zero),
                .zero,
                done,
              )!;
              return Opacity(
                opacity: (animation.value * 3).clamp(0, 1),
                child: Transform.translate(
                  offset: at,
                  child: Transform.scale(
                    scale: scale + (1 - scale) * done,
                    child: child,
                  ),
                ),
              );
            },
            child: child,
          );
        },
      ),
    );
    from.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = widget.texts.texts;
    final largest = ZoomGrid.largestTile(MediaQuery.widthOf(context));
    final pixels = (largest * MediaQuery.devicePixelRatioOf(context)).round();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Text to read'),
        actions: [
          TextButton(onPressed: _choice.all, child: const Text('All')),
          TextButton(onPressed: _choice.none, child: const Text('None')),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            Expanded(
              child: ZoomGrid(
                key: _grid,
                count: texts.length,
                aspect: _tileAspect,
                onTap: _choice.toggle,
                onHold: _choice.startDrag,
                onHoldOver: _choice.dragTo,
                onHoldEnd: _choice.endDrag,
                tile: (index, columns) => _TextTile(
                  key: ValueKey(index),
                  choice: _choice,
                  index: index,
                  roomy: columns <= _roomyColumns,
                  pixels: pixels,
                  onOpen: () => _open(index),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: ListenableBuilder(
                listenable: _choice,
                builder: (context, _) => FilledButton(
                  onPressed: _choice.count == 0
                      ? null
                      : () => Navigator.pop(context, _choice.chosen),
                  child: Text('Read ${_choice.count} of ${texts.length}'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TextTile extends StatefulWidget {
  const _TextTile({
    super.key,
    required this.choice,
    required this.index,
    required this.roomy,
    required this.pixels,
    required this.onOpen,
  });

  final TextChoice choice;
  final int index;
  final bool roomy;

  /// The longest side its picture is decoded at.
  final int pixels;
  final VoidCallback onOpen;

  @override
  State<_TextTile> createState() => _TextTileState();
}

class _TextTileState extends State<_TextTile> {
  late bool _on = widget.choice.has(widget.index);

  @override
  void initState() {
    super.initState();
    widget.choice.addListener(_changed);
  }

  @override
  void dispose() {
    widget.choice.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final on = widget.choice.has(widget.index);
    if (on != _on) setState(() => _on = on);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final texts = widget.choice.texts;
    final text = texts.texts[widget.index];
    final roomy = widget.roomy;
    final radius = BorderRadius.circular(roomy ? 8 : 4);
    final start = formatClock(text.times.first.$1);
    final times = text.times.length;
    final when = times == 1 ? start : '$start, $times times';
    return Semantics(
      label: 'Text at $when',
      checked: _on,
      onTap: () => widget.choice.toggle(widget.index),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: .expand,
          children: [
            ColoredBox(color: scheme.surfaceContainerHighest),
            Padding(
              padding: EdgeInsets.all(roomy ? 6 : 3),
              child: Image(
                image: ResizeImage(
                  FileImage(texts.picture(text)),
                  width: widget.pixels,
                  height: widget.pixels,
                  policy: .fit,
                ),
                fit: .contain,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) =>
                    Icon(Symbols.broken_image, color: scheme.onSurfaceVariant),
              ),
            ),
            if (!_on) ColoredBox(color: scheme.surface.withValues(alpha: 0.55)),
            if (_on)
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                    color: scheme.primary,
                    width: roomy ? 3 : 2,
                  ),
                ),
              ),
            Positioned(
              right: 3,
              top: 3,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surface,
                  shape: .circle,
                ),
                child: Icon(
                  _on ? Symbols.check_circle : Symbols.circle,
                  fill: _on ? 1 : 0,
                  size: roomy ? 20 : 14,
                  color: _on ? scheme.primary : scheme.outline,
                ),
              ),
            ),
            if (roomy) ...[
              if (texts.read.contains(text.id))
                const Positioned(left: 4, top: 4, child: _Pill('Read')),
              Positioned(left: 4, bottom: 4, child: _Pill(when)),
              Positioned(
                right: 0,
                bottom: 0,
                child: GestureDetector(
                  behavior: .opaque,
                  onTap: widget.onOpen,
                  child: const Tooltip(
                    message: 'Full picture',
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(12, 12, 4, 4),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          shape: .circle,
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(
                            Symbols.open_in_full,
                            size: 14,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 11),
      ),
    ),
  );
}

/// The picture a detected text is in, with a box around the text.
class _TextView extends StatefulWidget {
  const _TextView({
    required this.media,
    required this.recording,
    required this.choice,
    required this.index,
    required this.onShown,
  });

  final MediaTools media;
  final Recording recording;
  final TextChoice choice;
  final int index;

  /// Called with the index of each other text that is shown.
  final ValueChanged<int> onShown;

  @override
  State<_TextView> createState() => _TextViewState();
}

class _TextViewState extends State<_TextView> {
  late int _index = widget.index;
  late MediaTools _media;
  late Future<Uint8List?> _frame;

  List<DetectedText> get _texts => widget.choice.texts.texts;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _media.cancel();
    super.dispose();
  }

  void _load() {
    _media = widget.media.fresh();
    _frame = frameOf(_media, widget.recording.file, _texts[_index].at)
      ..ignore();
  }

  void _go(int index) {
    _media.cancel();
    setState(() {
      _index = index;
      _load();
    });
    widget.onShown(index);
  }

  @override
  Widget build(BuildContext context) {
    final text = _texts[_index];
    final (start, end) = text.times.first;
    return Scaffold(
      appBar: AppBar(
        title: Text('${_index + 1} of ${_texts.length}'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Text('${formatClock(start)} to ${formatClock(end)}'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            Expanded(
              child: FutureBuilder(
                key: ValueKey(_index),
                future: _frame,
                builder: (context, snapshot) {
                  if (snapshot.data case final png?) {
                    return _Frame(png, text.box);
                  }
                  final ended =
                      snapshot.connectionState == ConnectionState.done;
                  return Column(
                    mainAxisAlignment: .center,
                    children: [
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Image.file(widget.choice.texts.picture(text)),
                        ),
                      ),
                      if (ended)
                        const Text('Could not read this frame')
                      else
                        const CircularProgressIndicator(),
                    ],
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: .spaceBetween,
                children: [
                  IconButton(
                    tooltip: 'Previous',
                    onPressed: _index == 0 ? null : () => _go(_index - 1),
                    icon: const Icon(Symbols.chevron_left),
                  ),
                  ListenableBuilder(
                    listenable: widget.choice,
                    builder: (_, _) => FilterChip(
                      label: const Text('Read this text'),
                      selected: widget.choice.has(_index),
                      onSelected: (_) => widget.choice.toggle(_index),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next',
                    onPressed: _index == _texts.length - 1
                        ? null
                        : () => _go(_index + 1),
                    icon: const Icon(Symbols.chevron_right),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame(this.png, this.box);

  final Uint8List png;
  final ScreenBox box;

  @override
  Widget build(BuildContext context) => InteractiveViewer(
    maxScale: 8,
    child: Center(
      child: AspectRatio(
        aspectRatio: aspectOf(png),
        child: LayoutBuilder(
          builder: (_, constraints) {
            final Size(:width, :height) = constraints.biggest;
            return Stack(
              children: [
                Positioned.fill(child: Image.memory(png, fit: .fill)),
                Positioned.fromRect(
                  rect: Rect.fromLTWH(
                    box.left * width,
                    box.top * height,
                    box.width * width,
                    box.height * height,
                  ).inflate(5),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(context).colorScheme.primaryFixedDim,
                        width: 2.5,
                      ),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
