import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/srt.dart';
import 'package:thoth/trim.dart';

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

  group('tenths', () {
    test('rounds without float drift', () {
      expect(tenthsDown(4.3), 43);
      expect(tenthsUp(4.3), 43);
      expect(tenthsDown(9.009), 90);
      expect(tenthsUp(9.009), 91);
      expect(tenthsUp(9.0), 90);
    });
  });

  group('TrimRange', () {
    test('whole covers the recording, rounded up', () {
      final r = TrimRange.whole(95.04);
      expect((r.start, r.end, r.total), (0, 951, 951));
      expect(r.isWhole, isTrue);
    });

    test('keeps at least a tenth inside the recording', () {
      expect(TrimRange(-5, 2000, 950), TrimRange(0, 950, 950));
      expect(TrimRange(500, 400, 950).end, 501);
      expect(TrimRange(950, 950, 950).start, 949);
      final r = TrimRange(100, 200, 950);
      expect(r.withStart(300), TrimRange(199, 200, 950));
      expect(r.withEnd(50), TrimRange(100, 101, 950));
    });

    test('lines widens to whole tenths in either order', () {
      expect(TrimRange.lines(cues, 2, 1, 240), TrimRange(40, 165, 240));
      expect(TrimRange.lines(cues, 1, 1, 240), TrimRange(40, 91, 240));
    });

    test('clip is in seconds', () {
      final c = TrimRange(43, 241, 950).clip;
      expect(c.start, 4.3);
      expect(c.length, closeTo(19.8, 1e-9));
    });
  });

  group('snapToLines', () {
    test('moves to a line edge within three tenths', () {
      expect(snapToLines(88, cues, start: true), 90);
      expect(snapToLines(88, cues, start: false), 91);
      expect(snapToLines(42, cues, start: true), 40);
    });

    test('leaves a marker far from every edge', () {
      expect(snapToLines(120, cues, start: true), 120);
    });
  });

  test('lineCover', () {
    final r = TrimRange(40, 165, 240);
    expect(lineCover(cues[0], r), LineCover.partly);
    expect(lineCover(cues[1], r), LineCover.inside);
    expect(lineCover(cues[2], r), LineCover.inside);
    expect(lineCover(cues[3], r), LineCover.outside);
    expect(lineCover(cues[1], TrimRange(50, 165, 240)), LineCover.partly);
  });

  group('trimCues', () {
    test('shifts kept lines to the range start in whole milliseconds', () {
      final out = trimCues(cues, TrimRange(43, 200, 240));
      expect(out.map((c) => (c.start, c.end)), [
        (0.0, 4.709),
        (4.709, 12.2),
        (12.2, 15.7),
      ]);
    });

    test('leaves out lines that keep under a tenth', () {
      final out = trimCues(cues, TrimRange(40, 91, 240));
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

  test('formatTenths and parseTenths', () {
    expect(formatTenths(43), '0:04.3');
    expect(formatTenths(9504), '15:50.4');
    expect(formatTenths(36010), '1:00:01.0');
    expect(parseTenths('4.3'), 43);
    expect(parseTenths('1:05'), 650);
    expect(parseTenths(' 1:00:01.27 '), 36012);
    expect(parseTenths('1:75'), isNull);
    expect(parseTenths('a'), isNull);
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
}
