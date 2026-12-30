import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/editing/trim.dart';
import 'package:thoth/subtitles/srt.dart';

import 'fake_media_tools.dart';

Cue cue(double start, double end) =>
    Cue(start, end, const [CueItem(null, 'a')]);

void main() {
  final cues = [
    cue(0, 4.03),
    cue(4.03, 9.009),
    cue(9.009, 16.5),
    cue(16.5, 24),
  ];

  test('msUp rounds up without float drift', () {
    expect(msUp(4.3), 4300);
    expect(msUp(9.0091), 9010);
    expect(msUp(24), 24000);
  });

  test('nextTenth steps to the next whole tenth', () {
    expect(nextTenth(15237, up: true), 15300);
    expect(nextTenth(15237, up: false), 15200);
    expect(nextTenth(15200, up: true), 15300);
    expect(nextTenth(15200, up: false), 15100);
  });

  group('TrimRange', () {
    test('whole covers the recording, rounded up', () {
      final r = TrimRange.whole(95.0401);
      expect((r.start, r.end, r.total), (0, 95041, 95041));
      expect(r.isWhole, isTrue);
    });

    test('keeps at least a millisecond inside the recording', () {
      expect(TrimRange(-5, 20000, 9500), TrimRange(0, 9500, 9500));
      expect(TrimRange(5000, 4000, 9500).end, 5001);
      expect(TrimRange(9500, 9500, 9500).start, 9499);
      final r = TrimRange(1000, 2000, 9500);
      expect(r.withStart(3000), TrimRange(1999, 2000, 9500));
      expect(r.withEnd(500), TrimRange(1000, 1001, 9500));
    });

    test('lines keeps exact line times in either order', () {
      expect(TrimRange.lines(cues, 2, 1, 24000), TrimRange(4030, 16500, 24000));
      expect(TrimRange.lines(cues, 1, 1, 24000), TrimRange(4030, 9009, 24000));
    });

    test('clip is in seconds', () {
      final c = TrimRange(4300, 24100, 95000).clip;
      expect(c.start, 4.3);
      expect(c.length, closeTo(19.8, 1e-9));
    });
  });

  group('snapToLines', () {
    test('moves to a line edge within 300 ms', () {
      expect(snapToLines(8800, cues), 9009);
      expect(snapToLines(4200, cues), 4030);
    });

    test('leaves a marker far from every edge', () {
      expect(snapToLines(12000, cues), 12000);
    });
  });

  test('lineCover', () {
    final r = TrimRange(4000, 16500, 24000);
    expect(lineCover(cues[0], r), LineCover.partly);
    expect(lineCover(cues[1], r), LineCover.inside);
    expect(lineCover(cues[2], r), LineCover.inside);
    expect(lineCover(cues[3], r), LineCover.outside);
    expect(lineCover(cues[1], TrimRange(5000, 16500, 24000)), LineCover.partly);
  });

  group('trimCues', () {
    test('shifts kept lines to the range start in whole milliseconds', () {
      final out = trimCues(cues, TrimRange(4300, 20000, 24000));
      expect(out.map((c) => (c.start, c.end)), [
        (0.0, 4.709),
        (4.709, 12.2),
        (12.2, 15.7),
      ]);
    });

    test('leaves out lines that keep under a tenth', () {
      final out = trimCues(cues, TrimRange(4000, 9100, 24000));
      expect(out.map((c) => (c.start, c.end)), [(0.03, 5.009)]);
    });

    test('keeps every line of the whole recording unchanged', () {
      final out = trimCues(cues, TrimRange.whole(24));
      expect(
        out.map((c) => (c.start, c.end)),
        cues.map((c) => (c.start, c.end)),
      );
    });
  });

  test('times show tenths, or milliseconds between them', () {
    expect(formatTime(4300), '0:04.3');
    expect(formatTime(4237), '0:04.237');
    expect(formatTime(950400), '15:50.4');
    expect(formatTime(3601000), '1:00:01.0');
    expect(formatTimeExact(4300), '0:04.300');
    expect(formatTimeExact(3601005), '1:00:01.005');
  });

  test('typed digits fill a time from the right', () {
    expect(timeFromDigits('5'), '0:00.005');
    expect(timeFromDigits('15237'), '0:15.237');
    expect(timeFromDigits('123456'), '1:23.456');
    expect(timeFromDigits('1234567'), '12:34.567');
    expect(timeFromDigits('123456789'), '12:34:56.789');
    expect(msFromTime('1:23.456'), 83456);
    expect(msFromTime('1:00:01.005'), 3601005);
    expect(timeError('1:59.999'), isNull);
    expect(timeError('1:75.000'), 'Seconds over 59');
    expect(timeError('75:00.000'), isNull);
    expect(timeError('1:75:00.000'), 'Minutes over 59');
  });

  test('a typed time moves the other marker out of its way', () {
    final range = TrimRange(0, 600, 3000);
    expect(range.typedStart(100), TrimRange(100, 600, 3000));
    expect(range.typedStart(1200), TrimRange(1200, 3000, 3000));
    expect(range.typedStart(5000), TrimRange(2999, 3000, 3000));
    final later = TrimRange(1200, 1800, 3000);
    expect(later.typedEnd(1500), TrimRange(1200, 1500, 3000));
    expect(later.typedEnd(600), TrimRange(0, 600, 3000));
    expect(later.typedEnd(9000), TrimRange(1200, 3000, 3000));
  });

  test('the time formatter keeps digits and the caret at the end', () {
    final formatter = TimeDigitsFormatter();
    TextEditingValue edit(String from, String to) => formatter.formatEditUpdate(
      TextEditingValue(text: from),
      TextEditingValue(text: to),
    );
    expect(edit('1:23.456', '5').text, '0:00.005');
    expect(edit('0:00.005', '0:00.0053').text, '0:00.053');
    expect(edit('1:23.456', '1:23.45').text, '0:12.345');
    expect(edit('0:00.005', '0:00.00').text, '');
    expect(edit('', '0').text, '0:00.000');
    expect(edit('1:23.456', '').text, '');
    expect(edit('', 'a').text, '');
    expect(edit('0:00.005', '0:00.0053').selection.baseOffset, 8);
  });

  test('timeline levels are measured once until the file changes', () async {
    final dir = Directory.systemTemp.createTempSync('timeline');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/a.mp3')..writeAsStringSync('abc');
    final media = FakeMediaTools();
    await timelineLevels(media, file, 3);
    await timelineLevels(media, file, 3);
    expect(media.calls, ['levels a.mp3 0.0 3.0']);
    file.writeAsStringSync('abcd');
    await timelineLevels(media, file, 4);
    expect(media.calls, hasLength(2));
  });

  test('zoomView zooms around a point and stays inside the recording', () {
    const whole = (from: 0, to: 6000);
    expect(zoomView(whole, 6000, scale: 2, focal: 0.5), (from: 1500, to: 4500));
    expect(zoomView(whole, 6000, scale: 4, focal: 0), (from: 0, to: 1500));
    expect(zoomView(whole, 6000, scale: 100, focal: 0.5), (
      from: 2850,
      to: 3150,
    ));
    expect(zoomView(whole, 6000, scale: 0.5, focal: 0.5), whole);
    const near = (from: 1500, to: 4500);
    expect(zoomView(near, 6000, scale: 1, focal: 0.5, shift: 0.5), (
      from: 3000,
      to: 6000,
    ));
    expect(zoomView(near, 6000, scale: 1, focal: 0.5, shift: 2), (
      from: 3000,
      to: 6000,
    ));
  });
}
