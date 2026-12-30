import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'playback.dart';

/// Plays [player] at 2×, or at 3× when it is already that fast, while a finger
/// holds the video. Letting go restores the speed and the pause. The value is
/// the speed held, else null.
class HoldSpeed extends ValueNotifier<double?> {
  HoldSpeed(this.player) : super(null);

  final Playback player;
  double _speed = 1;
  bool _wasPlaying = true;

  Future<void> start() async {
    if (value != null) return;
    _speed = player.speed;
    _wasPlaying = player.playing;
    final fast = _speed >= 2 ? 3.0 : 2.0;
    value = fast;
    unawaited(HapticFeedback.vibrate());
    await player.setSpeed(fast);
    if (!_wasPlaying) await player.play();
  }

  Future<void> end() async {
    if (value == null) return;
    value = null;
    await player.setSpeed(_speed);
    if (!_wasPlaying) await player.pause();
  }
}

/// The speed [hold] plays at, shown while it is held.
class HoldSpeedBadge extends StatelessWidget {
  const HoldSpeedBadge(this.hold, {super.key});

  final HoldSpeed hold;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double?>(
      valueListenable: hold,
      builder: (context, speed, _) {
        if (speed == null) return const SizedBox.shrink();
        return Align(
          alignment: .topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: .min,
                  children: [
                    Text(
                      '${speed.toStringAsFixed(0)}×',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(
                      Symbols.fast_forward,
                      fill: 1,
                      size: 18,
                      color: Colors.white,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
