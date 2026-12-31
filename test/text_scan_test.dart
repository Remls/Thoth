import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/media/media_tools.dart';
import 'package:thoth/on_screen_text/ignored_area.dart';
import 'package:thoth/on_screen_text/screen_text.dart';
import 'package:thoth/on_screen_text/text_block.dart';
import 'package:thoth/on_screen_text/text_finder.dart';
import 'package:thoth/on_screen_text/text_scan.dart';
import 'package:thoth/on_screen_text/text_tracker.dart';

import 'fake_media_tools.dart';

class _Finder implements TextFinder {
  _Finder(this.tracks);

  final List<TextTrack> tracks;
  int seen = 6;
  void Function()? onFind;
  bool stopped = false;

  @override
  Future<List<TextTrack>> find(
    File stills, {
    required int width,
    required int height,
    bool keepLong = false,
    List<IgnoredArea> ignored = const [],
    void Function(int done)? onStill,
    void Function()? onEnd,
  }) async {
    if (seen > 0) onStill?.call(seen);
    onFind?.call();
    return tracks;
  }

  int? before;

  @override
  Future<List<TextTrack>> findAt(
    Uint8List frame,
    File stills, {
    required int before,
    required int width,
    required int height,
    ScreenBox? box,
    void Function(int done)? onStill,
  }) async {
    this.before = before;
    onStill?.call(seen);
    return tracks;
  }

  @override
  void stop() => stopped = true;
}

class _Video extends FakeMediaTools {
  _Video(this._size);

  final ({int width, int height})? _size;

  @override
  Future<({int width, int height})?> videoSize(File file) async => _size;
}

const _track = TextTrack(
  first: 10,
  last: 24,
  block: TextBlock(
    x: 480,
    y: 480,
    width: 400,
    height: 40,
    angle: 0,
    rows: 1,
    lineHeight: 40,
    score: 0.99,
  ),
  moments: [15, 20],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File video;

  setUp(() {
    dir = Directory.systemTemp.createTempSync();
    video = File('${dir.path}/a.mp4')..writeAsStringSync('x');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('sizes stills in steps of the model', () {
    expect(stillSize(1920, 1080), (width: 960, height: 544));
    expect(stillSize(1080, 1920), (width: 544, height: 960));
    expect(stillSize(4000, 20), (width: 960, height: 32));
  });

  testWidgets('cuts each text out of the full picture', (tester) async {
    final media = _Video((width: 1280, height: 720))
      ..stills = (fps, width, height) =>
          Uint8List(fps == null ? width * height * 3 : 0);
    final progress = <double>[];
    final found = (await tester.runAsync(
      () => TextScan(
        media,
        _Finder([_track]),
      ).scan(video, onProgress: progress.add),
    ))!.single;
    expect((found.start, found.end), (2, 5));
    expect(progress, [1.2]);
    expect(found.box.left, closeTo(280 / 960, 0.001));
    expect(found.box.width, closeTo(400 / 960, 0.001));
    expect(media.calls, [
      'stills a.mp4 960x544 fps 5',
      'stills a.mp4 1280x720 at 3.0',
      'stills a.mp4 1280x720 at 4.0',
    ]);
    expect(found.pictures, hasLength(2));
    final header = ByteData.sublistView(found.pictures.first);
    expect(header.getUint32(16), 560);
    expect(header.getUint32(20), closeTo(79, 1));
  });

  testWidgets('reads the text of one picture', (tester) async {
    final media = _Video((width: 1280, height: 720))
      ..stills = (fps, width, height) =>
          Uint8List(fps == null ? width * height * 3 : 0);
    TextTrack shown(int first, int last) => TextTrack(
      first: first,
      last: last,
      block: _track.block,
      moments: const [125],
    );
    final finder = _Finder([shown(115, 134), shown(125, 126)]);
    final found = (await tester.runAsync(
      () => TextScan(media, finder).scanAt(video, 103, around: 25),
    ))!;
    expect(finder.before, 125);
    expect(
      [for (final text in found) (text.start, text.end)],
      [(101, 105), (103, 107)],
    );
    expect(media.calls, [
      'stills a.mp4 960x544 at 103.0',
      'stills a.mp4 960x544 fps 5 for 50.0 from 78.0',
      'stills a.mp4 1280x720 at 103.0',
    ]);
  });

  testWidgets('cuts a stored place out of the picture', (tester) async {
    final media = _Video((width: 1280, height: 720))
      ..stills = (_, width, height) => Uint8List(width * height * 3);
    const box = (left: 0.25, top: 0.5, width: 0.5, height: 0.1);
    final picture = await tester.runAsync(
      () => pictureIn(media, video, box, 3),
    );
    final header = ByteData.sublistView(picture!);
    expect((header.getUint32(16), header.getUint32(20)), (640, 72));
  });

  test('finds nothing in a file without a picture', () async {
    final media = _Video(null);
    expect(await TextScan(media, _Finder([_track])).scan(video), isEmpty);
    expect(media.calls, isEmpty);
  });

  test('fails when the video gives no stills', () async {
    final media = _Video((width: 1280, height: 720));
    await expectLater(
      TextScan(media, _Finder([])..seen = 0).scan(video),
      throwsA(isA<MediaException>()),
    );
  });

  test('a later part can be past the end of the picture', () async {
    final media = _Video((width: 1280, height: 720));
    expect(
      await TextScan(
        media,
        _Finder([])..seen = 0,
      ).scan(video, from: 600, length: 600, isPart: true),
      isEmpty,
    );
  });

  test('does not look for text once stopped', () async {
    final finder = _Finder([_track]);
    var looked = false;
    finder.onFind = () => looked = true;
    final scan = TextScan(_Video((width: 1920, height: 1080)), finder)..stop();
    await expectLater(
      scan.scan(video),
      throwsA(
        isA<MediaException>().having((e) => e.message, 'message', 'cancelled'),
      ),
    );
    expect(looked, isFalse);
  });

  test('fails as cancelled once stopped', () async {
    final media = _Video((width: 1280, height: 720));
    final finder = _Finder([_track]);
    final scan = TextScan(media, finder);
    finder.onFind = scan.stop;
    await expectLater(
      scan.scan(video),
      throwsA(
        isA<MediaException>().having((e) => e.message, 'message', 'cancelled'),
      ),
    );
    expect(finder.stopped, isTrue);
  });
}
