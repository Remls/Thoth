import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/export/video_part.dart';

void main() {
  const hour = Duration(hours: 1);

  test('parseClock reads seconds, minutes and hours', () {
    expect(parseClock('90'), const Duration(seconds: 90));
    expect(parseClock(' 1:30 '), const Duration(seconds: 90));
    expect(parseClock('1:02:03'), const Duration(seconds: 3723));
    for (final junk in ['', 'abc', '1:60', '1:60:00', '1:2:3:4', '-5', '1.5']) {
      expect(parseClock(junk), isNull, reason: junk);
    }
  });

  test('readPart reads the two times, each empty for that end', () {
    expect(readPart('', '', hour), (part: null, problem: null));
    expect(readPart('0:00', '1:00:00', hour), (part: null, problem: null));
    expect(readPart('12:30', '25:00', hour).part, (
      start: const Duration(minutes: 12, seconds: 30),
      end: const Duration(minutes: 25),
    ));
    expect(readPart('50:00', '', hour).part, (
      start: const Duration(minutes: 50),
      end: null,
    ));
    expect(readPart('', '5:00', hour).part, (
      start: null,
      end: const Duration(minutes: 5),
    ));
  });

  test('readPart says why times cannot be used', () {
    expect(
      readPart('soon', '', hour).problem,
      'Write a time like 1:30 or 1:02:30',
    );
    expect(readPart('1:00:00', '', hour).problem, 'The video is 1:00:00 long');
    expect(readPart('', '1:00:01', hour).problem, 'The video is 1:00:00 long');
    expect(
      readPart('10:00', '10:00', hour).problem,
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
    expect(partFieldText(const Duration(seconds: 3723)), '1:02:03');
  });

  test('downloadSection writes a part for yt-dlp', () {
    expect(
      downloadSection((
        start: const Duration(minutes: 1),
        end: const Duration(minutes: 2),
      )),
      '*60-120',
    );
    expect(
      downloadSection((start: null, end: const Duration(seconds: 5))),
      '*0-5',
    );
    expect(
      downloadSection((start: const Duration(seconds: 5), end: null)),
      '*5-inf',
    );
  });

  test('partProgress shows the size, and the share when it is known', () {
    expect(partProgress(1024, 4096), (
      status: '1.0 KB of about 4.0 KB',
      progress: 0.25,
    ));
    expect(partProgress(4096, 4096).progress, 0.99);
    expect(partProgress(5120, 4096), (
      status: '5.0 KB downloaded',
      progress: null,
    ));
    expect(partProgress(1024, null), (
      status: '1.0 KB downloaded',
      progress: null,
    ));
  });
}
