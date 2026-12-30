import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/ui/swipe.dart';

void main() {
  int drag(double distance, {double velocity = 0}) {
    final swipe = SwipeTracker()
      ..start(DragStartDetails())
      ..update(
        DragUpdateDetails(
          globalPosition: Offset.zero,
          delta: Offset(distance, 0),
          primaryDelta: distance,
        ),
      );
    return swipe.end(
      DragEndDetails(
        velocity: Velocity(pixelsPerSecond: Offset(velocity, 0)),
        primaryVelocity: velocity,
      ),
    );
  }

  test('a long or fast drag is a swipe, and a small one is not', () {
    expect(drag(-120), 1);
    expect(drag(120), -1);
    expect(drag(-20, velocity: -800), 1);
    expect(drag(20, velocity: 800), -1);
    expect(drag(-30), 0);
  });

  test('a drag flicked back goes the way it ended', () {
    expect(drag(-120, velocity: 800), -1);
  });
}
