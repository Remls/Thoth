import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/hold_speed.dart';

import 'fake_playback.dart';

void main() {
  test(
    'holding plays at 2× and letting go puts back speed and pause',
    () async {
      final player = FakePlayback()..speed = 1.25;
      final hold = HoldSpeed(player);

      await hold.start();
      expect(hold.value, 2);
      expect(player.speed, 2);
      expect(player.playing, isTrue);

      await hold.end();
      expect(hold.value, isNull);
      expect(player.speed, 1.25);
      expect(player.playing, isFalse);
    },
  );

  test('holding at 2× or faster plays at 3× and keeps playing', () async {
    final player = FakePlayback()
      ..speed = 2
      ..playing = true;
    final hold = HoldSpeed(player);

    await hold.start();
    expect(player.speed, 3);
    await hold.end();
    expect(player.speed, 2);
    expect(player.playing, isTrue);
  });
}
