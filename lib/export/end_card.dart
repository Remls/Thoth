import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'branding.dart';
import 'frame_renderer.dart';
import 'thoth_mark.dart';

/// How long the end card after a video with subtitles shows, in seconds.
const endCardSeconds = 3.0;

/// The end card's jingle, an Ogg Opus clip as long as the card.
const endCardJingle = 'assets/audio/end_card.opus';

/// End card pictures a second.
const endCardFps = 30;

/// When each letter of the app's name is typed on the end card, in seconds
/// from its start.
const endCardLetterTimes = [1.3, 1.5, 1.7, 1.9, 2.1];

/// The end card's raw RGBA pictures, [width] by [height], from its first
/// moment to its last, at [endCardFps] a second.
Stream<Uint8List> endCardFrames({
  required ColorScheme colors,
  required bool subtitled,
  required int width,
  required int height,
}) async* {
  final count = (endCardSeconds * endCardFps).round();
  for (var i = 0; i < count; i++) {
    yield await renderFrame(
      EndCardPainter(
        colors: colors,
        subtitled: subtitled,
        seconds: i * endCardSeconds / (count - 1),
      ),
      width: width,
      height: height,
    );
  }
}

/// How far the pupil moves from the disc's centre, in the mark's 72 units.
const _gazeReach = 3.2;

/// What the end card shows at one moment.
typedef EndCardState = ({
  double glowY,
  double glow,
  double markOpacity,
  double lift,
  double eyeOpacity,
  double open,
  Offset? pupil,
  int letters,
  bool cursor,
  double credit,
  double address,
});

/// The end card [seconds] from its start. [letters] are the centres of the
/// name's letters, from -1 at its left edge to 1 at its right.
///
/// The glow sweeps down from above the card. The crescent and nib rise into
/// place and the disc opens as an eye. The name is typed one letter at a
/// time behind a cursor while the crescent and nib sink a little and the
/// pupil follows each letter. Then they rise back, the eye blinks, the
/// pupil is gone when it opens, and the credit and address fade in.
EndCardState endCardState(double seconds, List<double> letters) {
  final t = seconds;
  final times = endCardLetterTimes;
  final first = times.first, last = times.last;
  final glow = _easeOut(_part(t, 0, 0.9));
  final blink = last + 0.2;
  final open = t < blink + 0.3
      ? math.min(
          _easeOut(_part(t, 0.55, 1.15)),
          1 - _easeInOut(_part(t, blink, blink + 0.25)),
        )
      : _easeOut(_part(t, blink + 0.3, blink + 0.7));
  final typed = times.where((time) => t >= time).length;
  return (
    glowY: _lerp(-0.35, 0.08, glow),
    glow: glow,
    markOpacity: _part(t, 0.2, 0.5),
    lift:
        18 * (1 - _backOut(_part(t, 0.2, 1.1))) +
        4 * _easeInOut(_part(t, first - 0.25, first + 0.1)) -
        4 * _backOut(_part(t, last + 0.15, last + 0.6)),
    eyeOpacity: _part(t, 0.4, 0.6),
    open: open,
    pupil: t < blink + 0.27 ? _gaze(t, letters) : null,
    letters: typed,
    cursor:
        t > first - 0.4 &&
        t < last + 0.2 &&
        (t >= first - 0.05 || ((t - first) * 5).floor().isOdd),
    credit: _part(t, last + 0.1, last + 0.5),
    address: _part(t, last + 0.2, last + 0.6),
  );
}

/// Where the pupil sits at [t]: down at the first letter before it is
/// typed, following each letter as it is typed, then back to the centre.
Offset _gaze(double t, List<double> letters) {
  final times = endCardLetterTimes;
  final look = _easeInOut(_part(t, times.first - 0.3, times.first - 0.05));
  var x = letters.first * look;
  var y = look;
  for (var i = 1; i < times.length; i++) {
    x +=
        (letters[i] - letters[i - 1]) *
        _easeInOut(_part(t, times[i] - 0.09, times[i] + 0.03));
  }
  final back = _easeInOut(_part(t, times.last + 0.15, times.last + 0.45));
  x -= letters.last * back;
  y -= back;
  return Offset(x * _gazeReach, y * _gazeReach * 0.9);
}

/// How far [t] is through [start] to [end], from 0 to 1.
double _part(double t, double start, double end) =>
    ((t - start) / (end - start)).clamp(0.0, 1.0);

double _lerp(double a, double b, double k) => a + (b - a) * k;

double _easeOut(double x) => 1 - math.pow(1 - x, 3).toDouble();

double _easeInOut(double x) =>
    x < 0.5 ? 4 * x * x * x : 1 - math.pow(-2 * x + 2, 3).toDouble() / 2;

/// Eases out past 1 and back.
double _backOut(double x) {
  const s = 1.70158;
  return 1 + (s + 1) * math.pow(x - 1, 3) + s * math.pow(x - 1, 2);
}

/// The card after a shared video [seconds] from its start: the app's mark,
/// its name and its address, centred on a dark background with a glow from
/// the top, in the dark scheme [colors]. It comes to rest at
/// [endCardSeconds].
class EndCardPainter extends CustomPainter {
  const EndCardPainter({
    required this.colors,
    this.subtitled = false,
    this.seconds = endCardSeconds,
  });

  final ColorScheme colors;

  /// Whether the card credits the app with the video's subtitles.
  final bool subtitled;

  final double seconds;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide;
    final logo = unit * 0.3;
    final nameSize = unit * 0.12;
    final nameStyle = brandNameStyle(colors.onSurface, nameSize);
    final name = TextPainter(
      text: TextSpan(text: 'Thoth', style: nameStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    final centres = [
      for (var i = 0; i < 5; i++) _letterCentre(name, i) / name.width * 2 - 1,
    ];
    final state = endCardState(seconds, centres);

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = colors.surfaceContainerLowest,
    );
    if (state.glow > 0) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ui.Gradient.radial(
            Offset(size.width / 2, size.height * state.glowY),
            math.max(size.width, size.height) * 0.6,
            [
              colors.primary.withValues(alpha: 0.24 * state.glow),
              colors.primary.withValues(alpha: 0),
            ],
            const [0, 0.6],
          ),
      );
    }

    final addressStyle = brandAddressStyle(
      colors.onSurfaceVariant,
      nameSize * brandAddressScale,
    );
    final address = TextPainter(
      text: TextSpan(
        text: 'remls.io/Thoth',
        style: _faded(addressStyle, state.address),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final credit = subtitled
        ? (TextPainter(
            text: TextSpan(
              text: 'Subtitled with',
              style: _faded(
                brandCreditStyle(colors, nameSize * brandCreditScale),
                state.credit,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout())
        : null;
    final gap = unit * 0.01;
    final creditGap = credit == null ? 0.0 : nameSize * brandCreditGapScale;
    final total =
        logo +
        gap +
        (credit?.height ?? 0) +
        creditGap +
        name.height +
        address.height;
    var top = (size.height - total) / 2;
    paintThothMark(
      canvas,
      Rect.fromLTWH((size.width - logo) / 2, top, logo, logo),
      colors.primary,
      lift: state.lift,
      opacity: state.markOpacity,
      eye: MarkEye(
        pupilColor: colors.surfaceContainerLowest,
        glintColor: colors.onSurface,
        open: state.open,
        pupil: state.pupil,
        opacity: state.eyeOpacity,
      ),
    );
    top += logo + gap;
    if (credit != null) {
      credit.paint(canvas, Offset((size.width - credit.width) / 2, top));
      top += credit.height + creditGap;
      credit.dispose();
    }
    final left = (size.width - name.width) / 2;
    if (state.letters > 0) {
      final typed = TextPainter(
        text: TextSpan(
          text: 'Thoth'.substring(0, state.letters),
          style: nameStyle,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      typed.paint(canvas, Offset(left, top));
      typed.dispose();
    }
    if (state.cursor) {
      final end = state.letters == 0
          ? 0.0
          : name
                .getBoxesForSelection(
                  TextSelection(baseOffset: 0, extentOffset: state.letters),
                )
                .last
                .right;
      canvas.drawRect(
        Rect.fromLTWH(
          left + end + nameSize * 0.05,
          top + name.height / 2 - nameSize * 0.42,
          math.max(2, nameSize * 0.06),
          nameSize * 0.84,
        ),
        Paint()..color = colors.primary,
      );
    }
    top += name.height;
    address.paint(canvas, Offset((size.width - address.width) / 2, top));
    name.dispose();
    address.dispose();
  }

  static double _letterCentre(TextPainter name, int i) {
    final box = name
        .getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1))
        .first;
    return (box.left + box.right) / 2;
  }

  static TextStyle _faded(TextStyle style, double opacity) {
    final color = style.color!;
    return style.copyWith(color: color.withValues(alpha: color.a * opacity));
  }

  @override
  bool shouldRepaint(EndCardPainter old) =>
      old.colors != colors ||
      old.subtitled != subtitled ||
      old.seconds != seconds;
}
