import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:thoth/export/end_card.dart';
import 'package:thoth/export/frame_renderer.dart';

void main() {
  const letters = [-0.8, -0.4, 0.0, 0.4, 0.8];
  final times = endCardLetterTimes;

  test('the card starts dark with nothing shown', () {
    final s = endCardState(0, letters);
    expect(s.glow, 0);
    expect(s.markOpacity, 0);
    expect(s.eyeOpacity, 0);
    expect(s.open, 0);
    expect(s.letters, 0);
    expect(s.cursor, isFalse);
    expect(s.credit, 0);
    expect(s.address, 0);
  });

  test('the card comes to rest as the still mark and name', () {
    final s = endCardState(endCardSeconds, letters);
    expect(s.glow, 1);
    expect(s.glowY, closeTo(0.08, 1e-9));
    expect(s.markOpacity, 1);
    expect(s.lift, closeTo(0, 1e-9));
    expect(s.eyeOpacity, 1);
    expect(s.open, 1);
    expect(s.pupil, isNull);
    expect(s.letters, 5);
    expect(s.cursor, isFalse);
    expect(s.credit, 1);
    expect(s.address, 1);
  });

  test('each letter is typed at its time', () {
    for (var i = 0; i < times.length; i++) {
      expect(endCardState(times[i] - 0.01, letters).letters, i);
      expect(endCardState(times[i], letters).letters, i + 1);
    }
  });

  test('the cursor stays on while typing and leaves after the last letter', () {
    for (final t in [times.first, 1.45, 1.8, times.last + 0.1]) {
      expect(endCardState(t, letters).cursor, isTrue, reason: '$t');
    }
    expect(endCardState(times.last + 0.25, letters).cursor, isFalse);
    expect(endCardState(2.8, letters).cursor, isFalse);
  });

  test('the pupil follows each letter as it is typed', () {
    for (var i = 0; i < times.length; i++) {
      final pupil = endCardState(times[i] + 0.05, letters).pupil!;
      expect(pupil.dx, closeTo(letters[i] * 3.2, 1e-6), reason: '$i');
      expect(pupil.dy, greaterThan(0));
    }
  });

  test('the eye shuts in the blink and opens without a pupil', () {
    final shut = endCardState(times.last + 0.47, letters);
    expect(shut.open, closeTo(0, 1e-9));
    expect(endCardState(times.last + 0.6, letters).pupil, isNull);
    expect(endCardState(times.last + 0.6, letters).open, lessThan(1));
  });

  test('the crescent and nib sink while the name is typed', () {
    expect(endCardState(1.7, letters).lift, closeTo(4, 1e-9));
  });

  test('the card paints at any moment', () async {
    final colors = ColorScheme.fromSeed(
      seedColor: Colors.teal,
      brightness: Brightness.dark,
    );
    for (final t in [0.0, 0.7, 1.6, 2.45, endCardSeconds]) {
      final frame = await renderFrame(
        EndCardPainter(colors: colors, subtitled: true, seconds: t),
        width: 90,
        height: 160,
      );
      expect(frame.length, 90 * 160 * 4);
    }
  });
}
