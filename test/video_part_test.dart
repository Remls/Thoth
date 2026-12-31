import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/export/video_part.dart';

void main() {
  const hour = Duration(hours: 1);

  test('readPart reads the two times, each empty for that end', () {
    expect(readPart('', '', hour), (part: null, problem: null));
    expect(readPart('0:00.000', '1:00:00.000', hour), (
      part: null,
      problem: null,
    ));
    expect(readPart('12:30.500', '25:00.000', hour).part, (
      start: const Duration(minutes: 12, seconds: 30, milliseconds: 500),
      end: const Duration(minutes: 25),
    ));
    expect(readPart('50:00.000', '', hour).part, (
      start: const Duration(minutes: 50),
      end: null,
    ));
    expect(readPart('', '5:00.000', hour).part, (
      start: null,
      end: const Duration(minutes: 5),
    ));
  });

  test('readPart says why times cannot be used', () {
    expect(
      readPart('1:00:00.000', '', hour).problem,
      'The video is 1:00:00 long',
    );
    expect(
      readPart('', '1:00:01.000', hour).problem,
      'The video is 1:00:00 long',
    );
    expect(
      readPart('10:00.000', '10:00.000', hour).problem,
      'The end must come after the start',
    );
  });

  test('partLabel and partFieldText write a part out', () {
    expect(partLabel(null, hour), 'Whole video');
    expect(
      partLabel((
        start: const Duration(minutes: 12, seconds: 30),
        end: const Duration(minutes: 25),
      ), hour),
      'Roughly 12:30 to 25:00',
    );
    expect(
      partLabel((start: const Duration(minutes: 50), end: null), hour),
      'Roughly 50:00 to 1:00:00',
    );
    expect(partFieldText(null), '');
    expect(partFieldText(const Duration(seconds: 3723)), '1:02:03.000');
  });

  test('downloadSection writes a part for yt-dlp', () {
    expect(
      downloadSection((
        start: const Duration(minutes: 1),
        end: const Duration(minutes: 2),
      )),
      '*60.0-120.0',
    );
    expect(
      downloadSection((start: null, end: const Duration(seconds: 5))),
      '*0.0-5.0',
    );
    expect(
      downloadSection((start: const Duration(milliseconds: 5250), end: null)),
      '*5.25-inf',
    );
  });

  test('partProgress shows the size, and the share when it is known', () {
    expect(partProgress(1024, 4096), (
      done: '1.0 KB of about 4.0 KB',
      progress: 0.25,
    ));
    expect(partProgress(4096, 4096).progress, 0.99);
    expect(partProgress(5120, 4096), (done: '5.0 KB', progress: null));
    expect(partProgress(1024, null), (done: '1.0 KB', progress: null));
  });
}
