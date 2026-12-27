import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'audio_sheet.dart';
import 'hold_speed.dart';
import 'font_runs.dart';
import 'languages.dart';
import 'pip.dart';
import 'playback.dart';
import 'player_bar.dart';
import 'ruby.dart';
import 'ruby_text.dart';
import 'session.dart';
import 'sheet.dart';
import 'srt.dart';
import 'swipe.dart';
import 'theme.dart';
import 'video_panel.dart';

const _hideAfter = Duration(seconds: 3);
const _fade = Duration(milliseconds: 200);

/// What fullscreen video shows as subtitles.
enum SubtitleMode { off, transcript, translation }

/// The first of [preferred] that the recording has, or off.
SubtitleMode firstSubtitles(
  List<SubtitleMode> preferred, {
  required bool hasTranscript,
  required bool hasTranslation,
}) {
  for (final mode in preferred) {
    if (mode == .transcript && hasTranscript) return mode;
    if (mode == .translation && hasTranslation) return mode;
  }
  return .off;
}

/// A choice in the subtitle menu: a mode, with the translation's language
/// for [SubtitleMode.translation].
typedef SubtitleChoice = (SubtitleMode, String?);

/// The subtitle menu's choices for a recording with a transcript when
/// [hasTranscript], translated into [translations]. Empty when there is
/// nothing to show.
List<SubtitleChoice> subtitleChoices({
  required bool hasTranscript,
  required List<String> translations,
}) => [
  if (hasTranscript) ...[
    (SubtitleMode.off, null),
    (SubtitleMode.transcript, null),
    for (final lang in translations) (SubtitleMode.translation, lang),
  ],
];

/// The choice [step] along from [shown] in [choices], leaving out off and
/// stopping at the first and last. The first when subtitles are off, and
/// null when there is nothing to show.
SubtitleChoice? swipedSubtitles(
  List<SubtitleChoice> choices,
  SubtitleChoice shown,
  int step,
) {
  final on = [
    for (final choice in choices)
      if (choice.$1 != .off) choice,
  ];
  if (on.isEmpty) return null;
  if (shown.$1 == .off) return on.first;
  final at = max(0, on.indexOf(shown));
  return on[(at + step).clamp(0, on.length - 1)];
}

/// The text lines of [cue], without speaker labels. When the lines come
/// from more than one speaker, each starts with a dash.
List<String> subtitleLines(Cue cue) {
  final shown = [
    for (final item in cue.items)
      if (item.text.trim().isNotEmpty) item,
  ];
  final dash = shown.map((i) => i.speaker).toSet().length > 1 ? '– ' : '';
  return [for (final item in shown) dash + item.text.trim()];
}

/// [cues] as subtitles: each line with its readings from [readings] where
/// they match it, and its speaker from [speakerOverrides], keyed by
/// "cueIndex:itemIndex", then cut by [splitLongCues] at [splitAt]
/// characters when set.
List<Cue> subtitleCuesShown(
  List<Cue> cues, {
  List<Cue>? readings,
  Map<String, String> speakerOverrides = const {},
  int? splitAt,
}) {
  String? readingAt(int i, int j, Cue cue) {
    if (readings == null || i >= readings.length) return null;
    final items = readings[i].items;
    return items.length == cue.items.length ? items[j].text.trim() : null;
  }

  final shown = [
    for (final (i, cue) in cues.indexed)
      Cue(cue.start, cue.end, [
        for (final (j, item) in cue.items.indexed)
          CueItem(
            speakerOverrides['$i:$j'] ?? item.speaker,
            withReadings(item.text.trim(), readingAt(i, j, cue)) ?? item.text,
          ),
      ]),
  ];
  return splitAt == null ? shown : splitLongCues(shown, maxChars: splitAt);
}

/// The narrowest width up to [maxWidth] that lays [span] out in as few
/// lines as [maxWidth] does, so that its lines come out about even.
/// [placeholders] are the sizes of its widgets, in order.
double balancedWidth(
  InlineSpan span,
  double maxWidth, {
  required TextScaler textScaler,
  required TextDirection textDirection,
  List<PlaceholderDimensions> placeholders = const [],
}) {
  final painter = TextPainter(
    text: span,
    textDirection: textDirection,
    textScaler: textScaler,
  )..setPlaceholderDimensions(placeholders);
  int lines(double width) {
    painter.layout(maxWidth: width);
    return painter.computeLineMetrics().length;
  }

  final target = lines(maxWidth);
  var width = maxWidth;
  if (target > 1) {
    var low = 0.0;
    while (width - low > 1) {
      final middle = (low + width) / 2;
      if (lines(middle) > target) {
        low = middle;
      } else {
        width = middle;
      }
    }
  }
  painter.dispose();
  return width.ceilToDouble();
}

/// How long fullscreen takes to open or close when not dragged.
const fullscreenTransition = Duration(milliseconds: 250);

/// [video] at [t] of the way from [from] to filling the screen, over black
/// that fades in with it. A wide video on an upright screen instead zooms
/// in with the bottom of [from] held in place, before the screen turns
/// sideways. [drop]
/// moves it down and shrinks it over the black, for a drag that closes
/// fullscreen.
class FullscreenFrame extends StatelessWidget {
  const FullscreenFrame({
    super.key,
    required this.t,
    required this.from,
    required this.aspectRatio,
    required this.video,
    this.drop = 0,
  });

  final double t;
  final Rect from;
  final double aspectRatio;
  final Widget video;
  final double drop;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final screen = constraints.biggest;
        final width = min(screen.width, screen.height * aspectRatio);
        final full = aspectRatio > 1 && screen.height > screen.width
            ? Rect.fromLTRB(
                from.center.dx - from.width * 0.65,
                from.bottom - from.height * 1.3,
                from.center.dx + from.width * 0.65,
                from.bottom,
              )
            : Rect.fromCenter(
                center: screen.center(Offset.zero),
                width: width,
                height: width / aspectRatio,
              );
        final dropped = (drop / screen.height).clamp(0.0, 1.0);
        final scale = 1 - dropped * 0.3;
        final open = Rect.fromCenter(
          center: full.center + Offset(0, drop),
          width: full.width * scale,
          height: full.height * scale,
        );
        return Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(color: Colors.black.withValues(alpha: t)),
            ),
            Positioned.fromRect(rect: Rect.lerp(from, open, t)!, child: video),
          ],
        );
      },
    );
  }
}

/// The route [FullscreenVideo] opens in. It is see-through, so the video can
/// grow out of the panel at [from] over the recording screen, and it starts
/// at [startProgress] to carry on from a drag that opened it.
class FullscreenRoute extends PageRoute<void> {
  FullscreenRoute({
    required this.from,
    required this.builder,
    this.startProgress = 0,
  });

  /// Where the video sits in the panel, in global coordinates.
  final Rect from;
  final WidgetBuilder builder;
  final double startProgress;

  @override
  bool get opaque => false;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => fullscreenTransition;

  @override
  AnimationController createAnimationController() =>
      super.createAnimationController()..value = startProgress;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => builder(context);

  /// Hands the route's progress to a drag.
  void startDrag() {
    navigator!.didStartUserGesture();
    controller!.stop();
  }

  double get dragProgress => controller!.value;
  set dragProgress(double value) => controller!.value = value.clamp(0, 1);

  /// Ends a drag by opening the route fully or closing it.
  void endDrag({required bool open}) {
    if (open) {
      controller!.forward();
    } else {
      navigator!.pop();
    }
    navigator!.didStopUserGesture();
  }
}

/// The video of [picture] filling the screen, with playback controls that
/// fade out while it plays, and subtitles. Opened in a [FullscreenRoute]; a
/// drag down closes it.
class FullscreenVideo extends StatefulWidget {
  const FullscreenVideo({
    super.key,
    required this.picture,
    required this.session,
    required this.pip,
    required this.subtitles,
  });

  final VideoPicture picture;
  final Session session;
  final PipController pip;

  /// The subtitles shown when the screen opens.
  final SubtitleMode subtitles;

  @override
  State<FullscreenVideo> createState() => _FullscreenVideoState();
}

class _FullscreenVideoState extends State<FullscreenVideo>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  bool _controlsShown = true;
  bool _exiting = false;
  bool _entered = false;
  FullscreenRoute? _route;

  /// How far a drag has moved the video down while the screen is landscape.
  late final _drop = AnimationController.unbounded(vsync: this);
  late final _hold = HoldSpeed(widget.session.player);

  /// Whether a drag down is moving the route itself, in portrait.
  bool _routeDrag = false;

  /// The least height of the strip along the top edge where drags are left to
  /// the system, in logical pixels.
  static const _topEdge = 48.0;

  /// Whether the current drag began in the strip along the top edge.
  bool _fromTopEdge = false;
  late SubtitleMode _subtitleMode = widget.subtitles;
  Completer<void>? _portrait;
  Timer? _hideTimer;
  StreamSubscription<bool>? _playingSub;

  /// The side of the last double-tap skip while its marker shows: -1 for
  /// back, 1 for forward.
  int? skipIntervalSide;
  Timer? skipIntervalTimer;
  double _doubleTapX = 0;

  final _swipe = SwipeTracker();

  /// The name of the subtitles last swiped to, while its marker shows.
  String? _swipedTo;

  /// The step of the swipe that chose the subtitles, or 0 when the menu did.
  int _swipedStep = 0;
  Timer? _swipedTimer;

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.picture.fullscreen = true;
    _playingSub = _session.player.playingStream.listen((playing) {
      if (playing) {
        _scheduleHide();
      } else {
        _hideTimer?.cancel();
        if (mounted) setState(() => _controlsShown = true);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_route != null) return;
    final route = _route = ModalRoute.of(context)! as FullscreenRoute;
    route.animation!.addStatusListener(_onRouteStatus);
    _onRouteStatus(route.animation!.status);
  }

  /// Once fully open, hides the system bars and turns wide videos sideways.
  void _onRouteStatus(AnimationStatus status) {
    if (status != .completed || _entered || _exiting) return;
    _entered = true;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (widget.picture.controller.value.aspectRatio > 1) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }

  @override
  void dispose() {
    _route?.animation?.removeStatusListener(_onRouteStatus);
    _drop.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _hideTimer?.cancel();
    skipIntervalTimer?.cancel();
    _swipedTimer?.cancel();
    _playingSub?.cancel();
    _hold
      ..end()
      ..dispose();
    widget.picture.fullscreen = false;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  bool get _isPortrait {
    final size =
        WidgetsBinding.instance.platformDispatcher.implicitView!.physicalSize;
    return size.height >= size.width;
  }

  @override
  void didChangeMetrics() {
    if (mounted) setState(() {});
    final portrait = _portrait;
    if (portrait != null && !portrait.isCompleted && _isPortrait) {
      portrait.complete();
    }
  }

  /// Leaves fullscreen, turning the screen back to portrait first so the
  /// recording screen is never drawn in landscape on the way out.
  Future<void> _exit() async {
    if (_exiting) return;
    setState(() => _exiting = true);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (!_isPortrait) {
      final portrait = _portrait = Completer<void>();
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
      await portrait.future.timeout(
        const Duration(seconds: 1),
        onTimeout: () {},
      );
      await WidgetsBinding.instance.endOfFrame;
    }
    if (mounted) Navigator.pop(context);
  }

  double get _dragDistance => MediaQuery.sizeOf(context).height * 0.6;

  void _dragDown(DragDownDetails details) {
    final edge = max(_topEdge, MediaQuery.systemGestureInsetsOf(context).top);
    _fromTopEdge = details.globalPosition.dy < edge;
  }

  void _dragStart(DragStartDetails details) {
    if (_exiting || !_entered || _fromTopEdge) return;
    _routeDrag = _isPortrait;
    if (_routeDrag) _route!.startDrag();
  }

  void _dragUpdate(DragUpdateDetails details) {
    if (_exiting || !_entered || _fromTopEdge) return;
    final delta = details.primaryDelta ?? 0;
    if (_routeDrag) {
      _route!.dragProgress -= delta / _dragDistance;
    } else {
      _drop.value = max(0, _drop.value + delta);
    }
  }

  void _dragEnd(DragEndDetails details) {
    if (_exiting || !_entered || _fromTopEdge) return;
    final velocity = details.primaryVelocity ?? 0;
    final progress = _routeDrag
        ? 1 - _route!.dragProgress
        : _drop.value / _dragDistance;
    final close = velocity > 700 || (progress > 0.3 && velocity >= -700);
    if (_routeDrag) {
      if (close) {
        setState(() => _exiting = true);
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
      _route!.endDrag(open: !close);
    } else if (close) {
      _exit();
    } else {
      _drop.animateTo(0, duration: fullscreenTransition, curve: Curves.easeOut);
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_session.player.playing) return;
    _hideTimer = Timer(_hideAfter, () {
      if (mounted) setState(() => _controlsShown = false);
    });
  }

  void _toggleControls() {
    setState(() => _controlsShown = !_controlsShown);
    if (_controlsShown) _scheduleHide();
  }

  void _doubleTapSkip(double width) {
    final side = _doubleTapX < width / 2 ? -1 : 1;
    _session.seekBy(skipInterval * side);
    skipIntervalTimer?.cancel();
    setState(() => skipIntervalSide = side);
    skipIntervalTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => skipIntervalSide = null);
    });
  }

  /// The subtitles the open recording has, in the menu's order.
  List<SubtitleChoice> get _choices => subtitleChoices(
    hasTranscript: _session.cues.isNotEmpty,
    translations: _session.languages.sorted(
      _session.recording?.translations ?? const [],
    ),
  );

  SubtitleChoice get _shownChoice => (
    _subtitleMode,
    _subtitleMode == .translation ? _session.translationLang : null,
  );

  String _choiceName(SubtitleChoice choice) {
    final languages = _session.languages;
    return switch (choice.$1) {
      .off => 'Off',
      .transcript =>
        'Transcript (${languages.resolve(_session.recording?.lang ?? defaultLang).name})',
      .translation => 'Translation (${languages.resolve(choice.$2!).name})',
    };
  }

  void _showChoice(SubtitleChoice choice, {int step = 0}) {
    final (mode, lang) = choice;
    if (lang != null) _session.showTranslation(lang);
    final split = _session.subtitleSplit;
    if (mode != .off &&
        split != null &&
        split.lang != _subtitleLanguage(mode).code) {
      _session.subtitleSplit = null;
    }
    setState(() {
      _subtitleMode = mode;
      _swipedStep = step;
    });
  }

  void _swipeEnd(DragEndDetails details) {
    final step = _swipe.end(details);
    if (step == 0 || _exiting || !_entered) return;
    final choice = swipedSubtitles(_choices, _shownChoice, step);
    if (choice == null) return;
    _showChoice(choice, step: step);
    _swipedTimer?.cancel();
    setState(() => _swipedTo = _choiceName(choice));
    _swipedTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _swipedTo = null);
    });
  }

  /// Says that a voice-over is being prepared, and how far it is.
  Widget _preparingMarker() => ListenableBuilder(
    listenable: Listenable.merge([_session, _session.audioProgress]),
    builder: (context, _) {
      if (!_session.makingAudioCopy) return const SizedBox.shrink();
      final done = _session.audioProgress.value;
      return _marker(
        done == null
            ? 'Preparing voice-over…'
            : 'Preparing voice-over… ${(done * 100).floor()}%',
      );
    },
  );

  Widget _swipedMarker(String name) =>
      KeyedSubtree(key: ValueKey(name), child: _marker(name));

  Widget _marker(String text) => Align(
    alignment: const Alignment(0, -0.6),
    child: IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    ),
  );

  Widget _subtitlesButton() {
    return Builder(
      builder: (buttonContext) => IconButton(
        tooltip: 'Subtitles',
        onPressed: () => _pickSubtitles(buttonContext),
        icon: Icon(
          _subtitleMode == .off
              ? Symbols.closed_caption_disabled
              : Symbols.closed_caption,
          fill: _subtitleMode == .off ? 0 : 1,
        ),
      ),
    );
  }

  /// Asks which subtitles to show: off, the transcript or a translation.
  /// The sheet takes its colors from [context], inside fullscreen's dark
  /// theme.
  Future<void> _pickSubtitles(BuildContext context) async {
    _hideTimer?.cancel();
    final choices = _choices;
    final shown = _shownChoice;
    final shownLanguage = _subtitleLanguage(_subtitleMode);
    final choice = await showSheet<SubtitleChoice>(
      context,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SheetBody(
          title: 'Subtitles',
          trailing: choices.isEmpty || _subtitleMode == .off
              ? null
              : SheetSwitch(
                  label: 'Split long lines',
                  value: _session.subtitleSplitAt(shownLanguage) != null,
                  onChanged: (split) =>
                      setSheetState(() => _setSplit(shownLanguage, split)),
                ),
          header: choices.isEmpty
              ? Text(
                  'Transcribe this recording to show subtitles.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                )
              : null,
          children: [
            for (final choice in choices)
              SheetOption(
                leading: Icon(switch (choice.$1) {
                  .off => Symbols.closed_caption_disabled,
                  .transcript => Symbols.subject,
                  .translation => Symbols.translate,
                }),
                title: _choiceName(choice),
                selected: choice == shown,
                onTap: () => Navigator.pop(context, choice),
              ),
          ],
        ),
      ),
    );
    if (choice != null && mounted) _showChoice(choice);
    _scheduleHide();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = darkVariant(Theme.of(context).colorScheme);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exit();
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.pip, widget.picture]),
        builder: (context, _) => widget.pip.inPip
            ? PipVideo(picture: widget.picture)
            : Theme(
                data: appTheme(scheme),
                child: Scaffold(
                  backgroundColor: Colors.transparent,
                  body: LayoutBuilder(
                    builder: (context, constraints) => AnimatedBuilder(
                      animation: Listenable.merge([_route!.animation, _drop]),
                      builder: (context, _) {
                        final t = _route!.animation!.value;
                        final turning =
                            _isPortrait &&
                            widget.picture.controller.value.aspectRatio > 1;
                        final settled = t >= 1 && _drop.value == 0 && !turning;
                        return Stack(
                          fit: .expand,
                          children: [
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: .opaque,
                                onTap: _toggleControls,
                                onDoubleTapDown: (d) =>
                                    _doubleTapX = d.localPosition.dx,
                                onDoubleTap: () =>
                                    _doubleTapSkip(constraints.maxWidth),
                                onVerticalDragDown: _dragDown,
                                onVerticalDragStart: _dragStart,
                                onVerticalDragUpdate: _dragUpdate,
                                onVerticalDragEnd: _dragEnd,
                                onHorizontalDragStart: _swipe.start,
                                onHorizontalDragUpdate: _swipe.update,
                                onHorizontalDragEnd: _swipeEnd,
                                onLongPressStart: (_) => _hold.start(),
                                onLongPressEnd: (_) => _hold.end(),
                                onLongPressCancel: _hold.end,
                                child: FullscreenFrame(
                                  t: t,
                                  from: _route!.from,
                                  drop: _drop.value,
                                  aspectRatio: widget
                                      .picture
                                      .controller
                                      .value
                                      .aspectRatio,
                                  video: Stack(
                                    fit: .expand,
                                    children: [
                                      VideoPlayer(widget.picture.controller),
                                      HoldSpeedBadge(_hold),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (settled && !_exiting) ...[
                              _subtitles(),
                              if (skipIntervalSide != null)
                                skipIntervalMarker(skipIntervalSide!),
                              _controls(context),
                              AnimatedSwitcher(
                                duration: _fade,
                                child: switch (_swipedTo) {
                                  final name? => _swipedMarker(name),
                                  null => _preparingMarker(),
                                },
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  void _setSplit(Language language, bool split) {
    setState(
      () => _session.subtitleSplit = (lang: language.code, split: split),
    );
  }

  /// The language of the subtitles [mode] shows.
  Language _subtitleLanguage(SubtitleMode mode) {
    final recording = _session.recording;
    final translated =
        mode == .translation && _session.translatedCues.isNotEmpty;
    return _session.languages.resolve(
      translated || recording == null
          ? _session.translationLang
          : recording.lang,
    );
  }

  Widget _subtitles() {
    return ListenableBuilder(
      listenable: Listenable.merge([_session, _session.settings]),
      builder: (context, _) {
        final mode = _subtitleMode;
        final translated =
            mode == .translation && _session.translatedCues.isNotEmpty;
        final language = _subtitleLanguage(mode);
        return SubtitleLayer(
          cues: switch (mode) {
            .off => const [],
            _ => translated ? _session.translatedCues : _session.cues,
          },
          readings: !_session.settings.readings || mode == .off
              ? null
              : translated
              ? _session.translationFuriganaCues.isEmpty
                    ? null
                    : _session.translationFuriganaCues
              : _session.furiganaCues.isEmpty
              ? null
              : _session.furiganaCues,
          seconds: _session.seconds,
          language: language,
          splitAt: _session.subtitleSplitAt(language),
          raised: _controlsShown,
          choice: _shownChoice,
          step: _swipedStep,
          aspectRatio: widget.picture.controller.value.aspectRatio,
          speakerOverrides: translated ? const {} : _session.speakerOverrides,
        );
      },
    );
  }

  Widget skipIntervalMarker(int side) {
    return Align(
      alignment: side < 0 ? const Alignment(-0.6, 0) : const Alignment(0.6, 0),
      child: IgnorePointer(
        child: _RoundButton(
          icon: side < 0 ? Symbols.replay_10 : Symbols.forward_10,
          size: 64,
        ),
      ),
    );
  }

  Widget _controls(BuildContext context) {
    final player = _session.player;
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !_controlsShown,
        child: AnimatedOpacity(
          opacity: _controlsShown ? 1 : 0,
          duration: _fade,
          child: Listener(
            behavior: .translucent,
            onPointerDown: (_) => _scheduleHide(),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: .topCenter,
                          end: .bottomCenter,
                          colors: [
                            Colors.black54,
                            Colors.transparent,
                            Colors.transparent,
                            Colors.black87,
                          ],
                          stops: [0, 0.25, 0.6, 1],
                        ),
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Exit fullscreen',
                        icon: const Icon(Symbols.arrow_back),
                        onPressed: _exit,
                      ),
                      Expanded(
                        child: Text(
                          _session.recording?.name ?? '',
                          maxLines: 1,
                          overflow: .ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                ),
                Center(
                  child: Row(
                    mainAxisSize: .min,
                    children: [
                      _RoundButton(
                        icon: Symbols.replay_10,
                        size: 56,
                        tooltip: 'Back 10 seconds',
                        onPressed: () => _session.seekBy(-skipInterval),
                      ),
                      const SizedBox(width: 40),
                      StreamBuilder<bool>(
                        stream: player.playingStream,
                        builder: (context, snap) {
                          final playing = snap.data ?? player.playing;
                          return _RoundButton(
                            icon: playing ? Symbols.pause : Symbols.play_arrow,
                            size: 76,
                            tooltip: playing ? 'Pause' : 'Play',
                            onPressed: playing ? player.pause : player.play,
                          );
                        },
                      ),
                      const SizedBox(width: 40),
                      _RoundButton(
                        icon: Symbols.forward_10,
                        size: 56,
                        tooltip: 'Forward 10 seconds',
                        onPressed: () => _session.seekBy(skipInterval),
                      ),
                    ],
                  ),
                ),
                Align(
                  alignment: .bottomCenter,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Column(
                        mainAxisSize: .min,
                        children: [
                          PositionBar(player: player),
                          Row(
                            children: [
                              SpeedButton(
                                session: _session,
                                onOpen: () => _hideTimer?.cancel(),
                                onClose: _scheduleHide,
                              ),
                              const Spacer(),
                              AudioButton(
                                session: _session,
                                onOpen: () => _hideTimer?.cancel(),
                                onClose: _scheduleHide,
                              ),
                              _subtitlesButton(),
                              IconButton(
                                tooltip: 'Exit fullscreen',
                                icon: const Icon(Symbols.fullscreen_exit),
                                onPressed: _exit,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The subtitle for the cue at [index] in [cues], above the bottom edge and
/// raised while the controls show. Empty [cues] show nothing. A change of
/// [choice] slides the old subtitle out and the new one in.
class SubtitleLayer extends StatelessWidget {
  const SubtitleLayer({
    super.key,
    required this.cues,
    required this.seconds,
    required this.language,
    required this.splitAt,
    required this.raised,
    this.readings,
    this.aspectRatio = 16 / 9,
    this.speakerOverrides = const {},
    this.choice,
    this.step = 0,
  });

  final List<Cue> cues;

  /// [cues] with readings above their kanji, shown where they match.
  final List<Cue>? readings;

  /// The playback position in seconds.
  final ValueListenable<double> seconds;
  final Language language;

  /// The line length long cues are cut at, or null to leave them whole.
  final int? splitAt;
  final bool raised;

  /// The video's width over its height, for sizing the text to the picture.
  final double aspectRatio;

  /// Speaker ids keyed by "cueIndex:itemIndex", replacing the SRT's own label.
  final Map<String, String> speakerOverrides;

  /// Which subtitles [cues] are.
  final SubtitleChoice? choice;

  /// The way a change of [choice] slides: 1 to the left, -1 to the right, and
  /// 0 to fade in place.
  final int step;

  @override
  Widget build(BuildContext context) {
    final key = ValueKey(choice);
    final screen = MediaQuery.sizeOf(context);
    final videoHeight = min(screen.height, screen.width / aspectRatio);
    final videoShorterSide = min(videoHeight, videoHeight * aspectRatio);
    final shown = subtitleCuesShown(
      cues,
      readings: readings,
      speakerOverrides: speakerOverrides,
      splitAt: splitAt,
    );
    return AnimatedPositioned(
      duration: _fade,
      left: 24,
      right: 24,
      bottom: raised ? 112 : 24,
      child: SafeArea(
        top: false,
        child: AnimatedSwitcher(
          duration: _fade,
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          layoutBuilder: (current, previous) => Stack(
            alignment: .bottomCenter,
            fit: .passthrough,
            clipBehavior: .none,
            children: [...previous, ?current],
          ),
          transitionBuilder: (child, animation) => SlideTransition(
            position: Tween(
              begin: Offset((child.key == key ? step : -step).toDouble(), 0),
              end: Offset.zero,
            ).animate(animation),
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: ValueListenableBuilder<double>(
            key: key,
            valueListenable: seconds,
            builder: (context, at, _) {
              final i = activeCueIndex(shown, at);
              return i < 0
                  ? const SizedBox.shrink()
                  : _SubtitleText(
                      lines: subtitleLines(shown[i]),
                      language: language,
                      fontSize: (videoShorterSide * 0.045).clamp(14, 30),
                    );
            },
          ),
        ),
      ),
    );
  }
}

/// A white icon on a dark circle.
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.size,
    this.tooltip,
    this.onPressed,
  });

  final IconData icon;
  final double size;
  final String? tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed ?? () {},
      iconSize: size * 0.55,
      style: IconButton.styleFrom(
        backgroundColor: Colors.black45,
        foregroundColor: Colors.white,
        fixedSize: Size.square(size),
      ),
      icon: Icon(icon, fill: 1),
    );
  }
}

/// The lines of one subtitle, each on a dark band, in the direction and size
/// [language] gives it. Each line is at most about 26 em wide, and lines that
/// wrap are evened out.
class _SubtitleText extends StatelessWidget {
  const _SubtitleText({
    required this.lines,
    required this.language,
    required this.fontSize,
  });

  final List<String> lines;
  final Language language;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleMedium!
        .merge(fontOf(language))
        .copyWith(
          color: Colors.white,
          fontSize: fontSize,
          fontWeight: .w500,
          height: 1.35,
        );
    final rubyStyle = style.copyWith(height: rubyLineHeight);
    final scaler = TextScaler.linear(language.textScale);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = min(
          constraints.maxWidth - 16,
          scaler.scale(fontSize) * 26,
        );
        return Column(
          mainAxisSize: .min,
          children: [
            for (final line in lines)
              _line(line, style, rubyStyle, scaler, maxWidth),
          ],
        );
      },
    );
  }

  Widget _line(
    String line,
    TextStyle style,
    TextStyle rubyStyle,
    TextScaler scaler,
    double maxWidth,
  ) {
    final ruby = hasRuby(line);
    final runs = latinRunsIn(ruby ? stripRuby(line) : line, language);
    final span = ruby
        ? rubySpan(
            line,
            rubyStyle,
            (text, offset) => [runSpan(text, offset, runs)],
          )
        : runSpan(line, 0, runs, style: style);
    final direction = lineIsRtl(line, rtl: language.rtl)
        ? TextDirection.rtl
        : TextDirection.ltr;
    final width = balancedWidth(
      span,
      maxWidth,
      textScaler: scaler,
      textDirection: direction,
      placeholders: [
        if (ruby)
          for (final segment in parseRuby(line))
            if (segment.reading != null)
              rubyWordDimensions(
                segment.base,
                segment.reading!,
                rubyStyle,
                scale: scaler.scale(fontSize) / fontSize,
              ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.75),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width),
            child: Text.rich(
              span,
              textAlign: .center,
              textDirection: direction,
              textScaler: scaler,
            ),
          ),
        ),
      ),
    );
  }
}
