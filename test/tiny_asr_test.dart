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
}
