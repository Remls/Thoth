import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/media/cores.dart';

void main() {
  test('picks the cores close to the fastest', () {
    expect(fastCores([325, 325, 820, 950, 1024]), [3, 4]);
    expect(fastCores([325, 820, 950, 1024], share: 0.6), [1, 2, 3]);
    expect(fastCores([1024, 1024]), [0, 1]);
    expect(fastCores([0, 0]), isEmpty);
    expect(fastCores([]), isEmpty);
  });
}
