import 'package:flutter/gestures.dart';

/// Follows one sideways drag and tells whether it was a swipe.
class SwipeTracker {
  /// How far a slow drag has to go to count, in logical pixels.
  static const _distance = 80.0;

  /// How fast a short drag has to end to count, in logical pixels a second.
  static const _speed = 300.0;

  double _moved = 0;

  void start(DragStartDetails details) => _moved = 0;

  void update(DragUpdateDetails details) => _moved += details.primaryDelta ?? 0;

  /// The step the drag asks for: 1 for the next item, swiped to the left,
  /// -1 for the one before, and 0 when it was not a swipe.
  int end(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() >= _speed) return velocity < 0 ? 1 : -1;
    if (_moved.abs() >= _distance) return _moved < 0 ? 1 : -1;
    return 0;
  }
}
