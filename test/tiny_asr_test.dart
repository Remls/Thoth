import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/transcription/tiny_asr.dart';

void main() {
  test('reads the words TinyASR writes', () {
    final words = wordsFrom(
      '[{"text":"a","start":1,"end":1.5},'
      '{"text":"b","start":1.5,"end":2,"join":true}]',
    );
    expect(
      [for (final w in words) (w.text, w.start, w.end, w.joined)],
      [('a', 1.0, 1.5, false), ('b', 1.5, 2.0, true)],
    );
  });

  test('picks the cores close to the fastest', () {
    expect(fastCores([325, 325, 820, 950, 1024]), [3, 4]);
    expect(fastCores([1024, 1024]), [0, 1]);
    expect(fastCores([0, 0]), isEmpty);
    expect(fastCores([]), isEmpty);
  });
}
