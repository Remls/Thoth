import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/ai/writing_progress.dart';

void main() {
  test('goes by the end of the last cue in the audio', () {
    final writing = WritingProgress.ofAudio(100);
    expect(writing.add('```srt\n1\n00:00:01,000 --'), isNull);
    expect(writing.add('> 00:00:10,000'), isNull);
    expect(writing.add('\nSpeaker 1: one\n\n2\n'), 0.1);
    expect(writing.add('00:10,000 --> 00:50,000\n'), 0.5);
  });

  test('never goes down, past the audio or up to the end', () {
    final writing = WritingProgress.ofAudio(100);
    expect(writing.add('00:00:10,000 --> 00:00:40,000\n'), 0.4);
    expect(writing.add('00:00:10,000 --> 00:00:20,000\n'), 0.4);
    expect(writing.add('01:00:10,000 --> 01:00:20,000\n'), 0.4);
    expect(writing.add('00:01:30,000 --> 00:01:41,000\n'), 0.99);
  });

  test('goes by the cues written', () {
    final writing = WritingProgress.ofCues(4);
    expect(writing.add('1\n'), isNull);
    expect(writing.add('00:00:01,000 --> 00:00:02,000\na\n'), 0.25);
    expect(
      writing.add(
        '00:00:03,000 --> 00:00:04,000\nb\n00:00:05,000 --> 00:00:06,000\n',
      ),
      0.75,
    );
    expect(writing.add('00:00:07,000 --> 00:00:08,000\n'), 0.99);
  });

  test('has no value without a total', () {
    const cue = '00:00:01,000 --> 00:00:02,000\n';
    expect(WritingProgress.ofAudio(0).add(cue), isNull);
    expect(WritingProgress.ofCues(0).add(cue), isNull);
  });
}
